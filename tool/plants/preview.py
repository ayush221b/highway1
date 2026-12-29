"""Review the two near variants side by side in Blender.
Pass assets/world and the output folder. Use gallery.dart for in-engine LOD shots.
Add --update-cypress to also bake cell 12 of the existing distance atlas.
This mode needs Pillow on PYTHONPATH.
"""
import os
import math
import struct
import sys
from pathlib import Path

import bpy
import numpy as np
from mathutils import Vector

args = sys.argv[sys.argv.index("--") + 1:]
root, out = map(Path, args[:2])
scene = bpy.context.scene
bpy.ops.object.select_all(action="SELECT")
bpy.ops.object.delete()
scene.render.engine = "CYCLES"
scene.cycles.samples = 3
scene.cycles.max_bounces = 2
scene.cycles.transparent_max_bounces = 32
scene.cycles.use_denoising = True
scene.render.resolution_percentage = 100
scene.render.resolution_x, scene.render.resolution_y = 3440, 1440
scene.render.image_settings.file_format = "JPEG"
scene.render.image_settings.quality = 93
scene.world.use_nodes = True
scene.world.node_tree.nodes.get("Background").inputs[0].default_value = (.65, .76, .88, 1)
scene.view_settings.view_transform = "AgX"
bpy.ops.object.light_add(type="SUN", rotation=(.65, -.5, -.45))
bpy.context.object.data.energy = 3.4
bpy.context.object.data.angle = .1
bpy.ops.object.camera_add()
camera = scene.camera = bpy.context.object
camera.data.lens = 34
camera.data.clip_end = 1000
bpy.ops.mesh.primitive_plane_add(size=1000)
ground = bpy.data.materials.new("ground")
ground.diffuse_color = (.19, .17, .11, 1)
bpy.context.object.data.materials.append(ground)
ground_object = bpy.context.object
sheet = bpy.data.images.load(str((root / "sprays.png").resolve()))
skin = bpy.data.images.load(str((root / "trunks.jpg").resolve()))
out.mkdir(exist_ok=True, parents=True)


def material(image, rgb, cut):
    mat = bpy.data.materials.new("sample")
    mat.use_nodes = True
    nodes = mat.node_tree.nodes
    link = mat.node_tree.links.new
    bsdf = nodes.get("Principled BSDF")
    tex = nodes.new("ShaderNodeTexImage")
    tex.image = image
    tint = nodes.new("ShaderNodeMixRGB")
    tint.blend_type = "MULTIPLY"
    tint.inputs[0].default_value = 1
    tint.inputs[2].default_value = (*rgb, 1)
    link(tex.outputs[0], tint.inputs[1])
    link(tint.outputs[0], bsdf.inputs["Base Color"])
    if cut:
        link(tex.outputs[1], bsdf.inputs["Alpha"])
    return mat


def draw(p, n, uv, faces, mat):
    mesh = bpy.data.meshes.new("tree")
    mesh.from_pydata(p[:, [0, 2, 1]] * [1, -1, 1], [], faces.tolist())
    mesh.update()
    layer = mesh.uv_layers.new()
    coords = uv[faces.flatten()].copy()
    coords[:, 1] = 1 - coords[:, 1]
    layer.data.foreach_set("uv", np.array(coords, "f").ravel())
    mesh.materials.append(mat)
    mesh.polygons.foreach_set("use_smooth", [True] * len(faces))
    mesh.normals_split_custom_set_from_vertices((n[:, [0, 2, 1]] * [1, -1, 1]).tolist())
    obj = bpy.data.objects.new("tree", mesh)
    bpy.context.collection.objects.link(obj)
    return obj


def read(stream):
    nv, nw, nt, nl = struct.unpack("<HHHH", stream.read(8))
    buf = stream.read(nv * 14)
    p = np.frombuffer(buf, "<i2").reshape(-1, 7)[:, :3] / 16384
    n = np.frombuffer(buf, "i1").reshape(-1, 14)[:, 6:9] / 127
    uv = np.frombuffer(buf, "<u2").reshape(-1, 7)[:, 5:] / 32768
    f = np.frombuffer(stream.read(nt * 6), "<u2").reshape(-1, 3)
    return p, n, uv, f[:-nl], f[-nl:]


looks = [
    ("redwood", 49, .265, (.15, .32, .17)),
    ("cypress", 14, 1.19, (.15, .26, .13)),
    ("pine", 23, .57, (.23, .36, .15)),
    ("gum", 26, .52, (.25, .39, .29)),
    ("oak", 11, 1.36, (.21, .30, .12)),
    ("palm", 16, .32, (.33, .44, .16)),
    ("ornamental", 6, .82, (.20, .36, .17)),
    ("plane", 12, .91, (.37, .52, .16)),
    ("shrub", 1.4, 1.49, (.20, .31, .12)),
]
with (root / "trees.bin").open("rb") as stream:
    assert stream.read(4) == b"TRE1"
    for i, (name, height, aspect, rgb) in enumerate(looks):
        models = [read(stream) for _ in range(4)]
        if name == "cypress":
            cypress = models[0]
        leaves = material(sheet, rgb, True)
        wood = material(skin, (1, 1, 1), False)
        objects = []
        for variant in [0, 1]:
            p, n, uv, twigs, sprays = models[variant * 2]
            bark_uv = ((uv * [1, 5]) % 1 + [i % 3, i // 3]) / 3
            pair = [draw(p, n, bark_uv, twigs, wood), draw(p, n, uv, sprays, leaves)]
            for obj in pair:
                obj.scale = (height,) * 3
                obj.location.x = (variant - .5) * height * max(.53, aspect * 1.2)
                obj.rotation_euler.z = variant * .91
                objects.append(obj)
        camera.location = (0, -height * 3.35, height * .46)
        target = Vector((0, 0, height * .47))
        camera.rotation_euler = (target - camera.location).to_track_quat('-Z', 'Y').to_euler()
        scene.render.filepath = str((out / f"{name}-0.jpg").resolve())
        bpy.ops.render.render(write_still=True)
        for obj in objects:
            bpy.data.objects.remove(obj, do_unlink=True)

if "--update-cypress" in args:
    sys.path.extend(os.environ.get("PYTHONPATH", "").split(os.pathsep))
    from PIL import Image

    # Orthographic portrait of the same windward fork. Keep the foot at
    # the centre of the picture, even on the leeward side of the crown.
    bpy.data.objects.remove(ground_object, do_unlink=True)
    p, n, uv, twigs, sprays = cypress
    wood = material(skin, (1.7, 1.7, 1.7), False)
    leaves = material(sheet, (1, 1, 1), True)
    bark_uv = ((uv * [1, 5]) % 1 + [1, 0]) / 3
    for obj in (draw(p, n, bark_uv, twigs, wood), draw(p, n, uv, sprays, leaves)):
        obj.rotation_euler.z = 2.86
    camera.data.type = 'ORTHO'
    camera.data.ortho_scale = 1.22
    camera.location = (0, -2, .5)
    camera.rotation_euler = (math.pi / 2, 0, 0)
    scene.render.resolution_x, scene.render.resolution_y = 1220, 1020
    scene.render.image_settings.file_format = 'PNG'
    scene.render.image_settings.color_mode = 'RGBA'
    scene.render.film_transparent = True
    scene.cycles.samples = 12
    file = out / "cypress.png"
    scene.render.filepath = str(file.resolve())
    bpy.ops.render.render(write_still=True)
    atlas = Image.open(root / "plants.png").convert("RGBA")
    size = atlas.width // 4
    im = Image.open(file).convert("RGBA").resize((size, size), Image.Resampling.LANCZOS)
    # Keep coverage in alpha. The neutral padding stops mipmaps darkening
    # the finer sprays where they meet the sky.
    cell = Image.new("RGBA", im.size, (152, 157, 148, 0))
    cell.paste(im, mask=im.getchannel("A"))
    cell.putalpha(im.getchannel("A"))
    atlas.paste(cell, (0, size * 3))
    atlas.save(root / "plants.png")
