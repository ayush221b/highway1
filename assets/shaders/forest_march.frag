// A small picture of what the air and the nearness of things do to the light
// of a forest: x how open a point is, y sunlight caught by mist on the way to
// it, z how much of it the mist hides, w its distance along the view.
uniform sampler2D input_depth;
uniform sampler2D input_shadow;

uniform PostCameraInfo {
  highp vec4 projection;
  highp vec4 camera_right;
  highp vec4 camera_up;
  highp vec4 camera_forward;
  highp vec4 camera_position;
}
cam;

uniform PostShadowInfo {
  highp mat4 light_space_matrix[4];
  highp vec4 cascade_splits;
  highp vec4 light_direction;
  highp vec4 light_color;
  highp vec4 cascade_atlas;
}
shadow;

uniform ForestInfo {
  highp vec4 texel;   // size of a pixel of the depth picture in uv; metres of the small and large search
  highp vec4 mist;    // per metre, height of its floor, thinning per metre, metres marched
  highp vec4 drift;   // phases of the banks, share that has no floor, sun on or off
}
info;

in vec2 v_uv;
out vec4 frag_color;

highp vec3 At(highp vec2 uv) {
  // A small pixel lies on the corner of four large ones. Take one of them,
  // and where that one is, or level ground shades itself in stripes.
  uv = (floor(uv / info.texel.xy) + 0.5) * info.texel.xy;
  highp float z = texture(input_depth, uv).r;
  return vec3((2.0 * uv.x - 1.0) * cam.projection.x * z,
              (1.0 - 2.0 * uv.y) * cam.projection.y * z, z);
}

float Lit(highp vec3 world, float bias) {
  int count = int(shadow.light_direction.w + 0.5);
  for (int i = 0; i < 2; i++) {
    if (i >= count) break;
    highp vec4 c = (i == 0 ? shadow.light_space_matrix[0] : shadow.light_space_matrix[1]) * vec4(world, 1.0);
    highp vec3 p = c.xyz / c.w;
    if (abs(p.x) < 0.99 && abs(p.y) < 0.99 && p.z >= 0.0 && p.z <= 1.0) {
      float cols = max(shadow.cascade_atlas.z, 1.0), row = floor((float(i) + 0.5) / cols);
      vec2 tile = p.xy * 0.5 + 0.5, cell = vec2(float(i) - row * cols, row);
      float caster = texture(input_shadow, (cell + vec2(tile.x, 1.0 - tile.y)) * shadow.cascade_atlas.xy).r;
      return p.z - bias <= caster ? 1.0 : 0.0;
    }
  }
  return 0.6;
}

void main() {
  highp vec2 mid = v_uv + 0.25 * info.texel.xy;
  highp vec3 p = At(mid);
  // Sixteen different starts in every four by four pixels, which the next
  // pass averages away without leaving any grain.
  vec2 cell = mod(floor(gl_FragCoord.xy), 4.0);
  float turn = (mod(cell.x * 5.0 + cell.y * 7.0 + 4.0 * mod(cell.x * cell.y, 3.0), 16.0) + 0.5) / 16.0;
  float start = (mod(cell.x * 4.0 + mod(cell.x, 2.0) * 9.0 + cell.y * 6.0 + 3.0, 16.0) + 0.5) / 16.0;

  float open = 1.0;
  if (p.z < 260.0) {
    highp vec2 one = info.texel.xy;
    highp vec3 l = At(mid - vec2(one.x, 0.0)), r = At(mid + vec2(one.x, 0.0));
    highp vec3 u = At(mid - vec2(0.0, one.y)), d = At(mid + vec2(0.0, one.y));
    highp vec3 dx = abs(l.z - p.z) < abs(r.z - p.z) ? p - l : r - p;
    highp vec3 dy = abs(u.z - p.z) < abs(d.z - p.z) ? p - u : d - p;
    vec3 n = normalize(cross(dy, dx));
    n *= dot(n, p) > 0.0 ? -1.0 : 1.0;
    float near = 0.0, far = 0.0;
    float per = 0.5 / (cam.projection.y * p.z);
    vec2 shape = vec2(cam.projection.y / cam.projection.x, 1.0);
    float small = clamp(info.texel.z * per, 2.5 * one.y, 0.10);
    float large = clamp(info.texel.w * per, 5.0 * one.y, 0.16);
    float lift = 0.012 + 0.0016 * p.z;
    for (int i = 0; i < 6; i++) {
      float a = (float(i) + turn) * 2.399963, s = sqrt((float(i) + 0.35 + 0.5 * start) / 6.0);
      vec2 way = vec2(cos(a), sin(a));
      highp vec3 q = At(mid + way * shape * small * s) - p;
      float qq = dot(q, q), reach = info.texel.z * info.texel.z;
      near += max(0.0, dot(q, n) - lift) / (sqrt(qq) + 0.05) * max(0.0, 1.0 - qq / (reach * 1.6));
      q = At(mid + way.yx * shape * large * s) - p;
      qq = dot(q, q);
      reach = info.texel.w * info.texel.w;
      far += max(0.0, dot(q, n) - 3.0 * lift) / (sqrt(qq) + 0.2) * max(0.0, 1.0 - qq / (reach * 1.6));
    }
    open = max(0.0, 1.0 - near * 0.35) * max(0.0, 1.0 - far * 0.29);
    open = mix(open, 1.0, smoothstep(170.0, 260.0, p.z));
  }

  highp vec3 ray = cam.camera_right.xyz * p.x + cam.camera_up.xyz * p.y + cam.camera_forward.xyz * p.z;
  float whole = length(ray), len = min(whole, info.mist.w);
  ray /= max(whole, 1e-3);
  // Short steps near the eye, where shafts are seen between trunks.
  const int kSteps = 16;
  float clear = 1.0, sun = 0.0, before = 0.0;
  for (int i = 0; i < kSteps; i++) {
    float f = (float(i) + 1.0) / float(kSteps), t = len * f * (0.35 + 0.65 * f), dt = t - before;
    highp vec3 w = cam.camera_position.xyz + ray * (before + dt * start);
    before = t;
    float bank = 0.62 + 0.24 * sin(w.x * 0.047 + 1.7 * sin(w.z * 0.031 + info.drift.y) + info.drift.x)
                      + 0.22 * sin(w.z * 0.071 + w.y * 0.09 + info.drift.y);
    float dens = info.mist.x * (info.drift.z + (1.0 - info.drift.z) * bank * exp(-info.mist.z * max(0.0, w.y - info.mist.y)));
    float pass = exp(-dens * dt), caught = clear * (1.0 - pass);
    if (info.drift.w > 0.0) sun += caught * Lit(w, 0.0012);
    clear *= pass;
  }
  frag_color = vec4(open, sun, 1.0 - clear, p.z);
}
