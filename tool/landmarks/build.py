"""blender -b --factory-startup --python-exit-code 1 -P tool/landmarks/build.py"""
import json
import struct
import sys
from pathlib import Path

import bpy
import numpy as np

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from mesh import Model
from street_index import write_index
import gate
import city
import coast
import south

OUT = Path('assets/world/landmarks')


def export(name, level, model):
    """LM01. One common bounding box to keep shared edges exact across batches."""
    mesh = model.blender(name)
    xyz = np.empty(3*len(mesh.vertices), dtype='f4')
    mesh.vertices.foreach_get('co', xyz)
    xyz = xyz.reshape((-1,3))[:,[0,2,1]]
    xyz[:,2] *= -1
    base = xyz.min(0)
    step = np.maximum(np.ptp(xyz,axis=0), .01)/65535
    packed = np.rint((xyz-base)/step).clip(0,65535).astype('<u2')
    path = OUT/f'{name}{level}.bin'
    # Local indices keep a vertex at six bytes even for the longest span.
    with path.open('wb') as f:
        f.write(struct.pack('<4s6fII',b'LM01',*base,*step,len(model.blocks),len(mesh.polygons)))
        for ring in model.blocks:
            f.write(struct.pack('<B'+'f'*len(ring),(len(ring)-2)//2,*ring))
        for start in range(0,len(mesh.polygons),1536):
            indices, faces = {}, bytearray()
            end = min(len(mesh.polygons),start+1536)
            for i in range(start,end):
                ids = [indices.setdefault(v,len(indices)) for v in mesh.polygons[i].vertices]
                if len(ids)==3:
                    ids.append(ids[-1])
                faces.extend(struct.pack('<4HB',*ids,model.paint[i]))
            f.write(struct.pack('<HH',len(indices),end-start))
            f.write(packed[list(indices)].tobytes())
            f.write(faces)
    bpy.data.meshes.remove(mesh)
    return path.stat().st_size


def generate():
    catalog = json.loads(Path('.work/catalog.json').read_text())
    for name in catalog:
        build = next(getattr(mod,name) for mod in [gate,city,coast,south] if hasattr(mod,name))
        if name=='gate':
            catalog[name]['footprints'] = gate.footprints()
        sizes = []
        for lod in range(3):
            model = Model(lod)
            build(model)
            assert model.blocks or lod>0, name
            if lod==0 and catalog[name]['ground']=='land':
                # Keep the static footprint of each major structure available
                # before either its render mesh or the ground tile arrives.
                footprints = []
                for low, high, *ring in model.blocks:
                    if high-low<2.5 or low>8:
                        continue
                    x,z = ring[::2],ring[1::2]
                    if (max(x)-min(x))*(max(z)-min(z))>=15:
                        footprints.append([round(v,2) for v in ring])
                catalog[name]['footprints'] = footprints
            sizes.append(export(name,lod,model))
        print(name,sizes,sum(sizes),flush=True)
        assert sizes[0]>sizes[1]>sizes[2] and sum(sizes)<2_000_000, (name,sizes)
    (OUT/'sites.json').write_text(json.dumps(catalog,separators=(',',':')))
    write_index(OUT)
    size = sum(p.stat().st_size for p in OUT.iterdir())
    print(len(catalog),'sites;',size,'bytes including paint and lights')
    assert size<15_000_000


if __name__=='__main__':
    generate()
