// From the repository root:
// npm install --prefix .work meshoptimizer@1.0.1
// node tool/cars/prepare.mjs [.work/CarConcept.glb]
// Input and modifications credited in docs/CREDITS.md. No glTF loader needed at runtime.
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { MeshoptSimplifier as opt } from '../../.work/node_modules/meshoptimizer/index.js';

const url = 'https://raw.githubusercontent.com/KhronosGroup/glTF-Sample-Assets/main/Models/CarConcept/glTF-Binary/CarConcept.glb';
const file = process.argv[2] ? readFileSync(process.argv[2]) :
  Buffer.from(await (await fetch(url, { signal: AbortSignal.timeout(60000) })).arrayBuffer());
if (createHash('sha256').update(file).digest('hex') !==
    'c272098089d78c5cd9fd9f24ff50ee8acf8d932c55f2d55fc10adb6c8998966b') {
  throw Error('CarConcept has changed. Check the hierarchy, materials and marks before baking.');
}
await opt.ready;
const end = 20 + file.readUInt32LE(12);
const gltf = JSON.parse(file.toString('utf8', 20, end));
function view(id) {
  const { byteOffset = 0, byteLength } = gltf.bufferViews[id];
  return file.subarray(end + 8 + byteOffset, end + 8 + byteOffset + byteLength);
}

function read(id) {
  const { bufferView, componentType, count, type, byteOffset = 0 } = gltf.accessors[id];
  const data = view(bufferView);
  const ArrayType = {5123: Uint16Array, 5125: Uint32Array, 5126: Float32Array}[componentType];
  return new ArrayType(data.buffer, data.byteOffset + byteOffset,
    count * {SCALAR: 1, VEC2: 2, VEC3: 3, VEC4: 4}[type]);
}

// Whitelist three unbranded surface details. Sidewall normals as well
// as the colour and emissive maps contain excluded marks.
for (const [surface, material] of [['tread',19],['upholstery',6],['flake',11]]) {
  const id = gltf.materials[material].normalTexture.index;
  const image = gltf.images[gltf.textures[id].source];
  writeFileSync('assets/world/cars/' + surface + '.png', view(image.bufferView));
}

// Column-major source transforms. The few TRS nodes have identity rotation and scale.
const identity = [1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1];
function multiply(a, b) {
  return b.map((_, i) => {
    let x = 0;
    for (let k = 0; k < 4; ++k) x += a[k*4 + i%4] * b[i - i%4 + k];
    return x;
  });
}
const nodes = gltf.nodes;
const front = (nodes[80].matrix[13] + nodes[85].matrix[13]) / 2;
const rear = nodes[90].matrix[13];
const scale = 2.70 / (rear - front);
const centre = (front + rear) / 2;
const spindle = nodes[90].matrix.slice(12, 15);
const column = nodes[22].matrix.slice(12, 15);
const sin = nodes[22].matrix[6], cos = nodes[22].matrix[5];
const slot = ['steel','glass','trim','leather','trim','steel','saddle','leather',
  'display','plate','graphite','paint','reverse','stop','head','mirror',
  'caliper','disc','rubber','tread','alloy','rim','', '', '', '', '', '', 'trim'];
const groups = new Map();

function visit(i, parent, part = 'body') {
  const n = nodes[i];
  // Closed hood, fixed pedals out of sight, no axle through the moving hubs.
  // Delete InteriorSteeringEmblem, and reuse one unsteered wheel on all corners.
  if ([5,11,12,13,14,15,23,100,80,85,95].includes(i)) return;
  let matrix = n.matrix ?? [...identity.slice(0,12), ...n.translation ?? [0,0,0], 1];
  // Cancel the sample's 15-degree turn but retain the column's rake.
  if (i === 22) {
    matrix = [1,0,0,0, 0,cos,sin,0, 0,-sin,cos,0, ...column,1];
    part = 'steering';
  }
  if (i === 90) part = 'wheel';
  if (i === 92) part = 'brake';
  // The authoring frame already has +Y towards the tail, +X to the left.
  const world = i === 0 ? identity : multiply(parent, matrix);
  for (const child of n.children ?? []) visit(child, world, part);
  if (n.mesh === undefined) return;
  for (const p of gltf.meshes[n.mesh].primitives) {
    const key = part + '/' + slot[p.material];
    const batch = groups.get(key) ?? [];
    groups.set(key, batch);
    batch.push({world, p, i, part});
  }
}
visit(0, identity);

// Preserve tyre circumference and light apertures. The smallest machined parts,
// hidden wiper linkages and the spoke backs can lose many more edges than panels.
function reduce(mesh, pos, nor, indices, ratio) {
  const {i, p} = mesh;
  if ([18,19,12,13,14,8,9].includes(p.material)) return indices;
  let fraction = ratio;
  if (i === 3) fraction *= .08;
  if ([92,93].includes(i)) fraction *= .54;
  if (i >= 22 && i <= 27) fraction *= 1.8;
  if (fraction >= 1 || indices.length < 150) return indices;
  const target = 3 * Math.max(16, Math.floor(indices.length / 3 * fraction));
  return opt.simplifyWithAttributes(indices, pos, 3, nor, 3, [.025,.025,.025],
    null, target, .25, ['Permissive'])[0];
}

function bake(ratio) {
  const parts = [], chunks = [];
  let triangles = 0;
  for (const [name, meshes] of groups) {
    const positions = [], normals = [], faces = [], uv = [], tangents = [];
    const textured = ['tread', 'leather', 'saddle', 'paint'].includes(name.split('/')[1]);
    for (const mesh of meshes) {
      const {p, world: m, part} = mesh;
      const a = p.attributes, pos = read(a.POSITION), nor = read(a.NORMAL);
      const idx = reduce(mesh, pos, nor, new Uint32Array(read(p.indices)), ratio);
      const tex = textured && read(a.TEXCOORD_0), tan = textured && read(a.TANGENT);
      const offset = part === 'body' ? [0, centre, 0] : part === 'steering' ? column : spindle;
      const remap = new Map();
      function transform(out, v, j, translated) {
        for (const axis of [0,2,1]) {
          let x = v[j]*m[axis] + v[j+1]*m[4+axis] + v[j+2]*m[8+axis];
          if (translated) x = (x + m[12+axis] - offset[axis]) * scale;
          out.push(axis === 0 ? -x : x);
        }
      }
      for (const k of idx) {
        if (!remap.has(k)) {
          remap.set(k, positions.length/3);
          transform(positions, pos, 3*k, true);
          transform(normals, nor, 3*k, false);
          if (textured) {
            const [u,v,bias] = p.material === 19 ? [1,4,1.5] :
              p.material === 11 ? [30,30,0] : [150,300,0];
            uv.push(u*tex[2*k], v*tex[2*k+1] + bias);
            transform(tangents, tan, 4*k, false);
            tangents.push(tan[4*k+3]);
          }
        }
        faces.push(remap.get(k));
      }
    }
    parts.push({name, textured, vertices: positions.length/3, indices: faces.length});
    for (const data of [positions, normals, uv, tangents]) {
      chunks.push(Buffer.from(Float32Array.from(data).buffer));
    }
    chunks.push(Buffer.from(Uint32Array.from(faces).buffer));
    triangles += faces.length / 3 * (name.startsWith('wheel/') || name.startsWith('brake/') ? 4 : 1);
  }
  const header = JSON.stringify({parts, radius: .37043, track: spindle[0]*scale,
    steering: [-column[0]*scale, column[2]*scale, (column[1]-centre)*scale], rake: Math.asin(sin)});
  const bytes = Buffer.from(header.padEnd(Math.ceil(header.length/4)*4));
  const length = Buffer.alloc(4);
  length.writeUInt32LE(bytes.length);
  return {triangles, data: Buffer.concat([length,bytes,...chunks])};
}

for (const [name, ratio, limit] of [['concept', 1, 250000], ['concept_light', .24, 40000]]) {
  let result = bake(ratio);
  // Account for seam and boundary constraints on the low mesh.
  if (limit === 40000) {
    let lo = .03, hi = .45;
    for (let i = 0; i < 9; i++) {
      const mid = (lo + hi) / 2;
      const candidate = bake(mid);
      if (candidate.triangles <= limit) {
        lo = mid;
        result = candidate;
      } else {
        hi = mid;
      }
    }
  }
  const {triangles, data} = result;
  console.log(name, triangles, 'triangles including all four wheels,', data.length, 'bytes');
  if (triangles > limit || data.length > 12000000) throw Error('Over budget');
  writeFileSync('assets/world/cars/' + name + '.bin', data);
}
