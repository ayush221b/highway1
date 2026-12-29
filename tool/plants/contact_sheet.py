"""Convert lands PNG shots to crisp JPEGs and build a caption-free journey contact sheet.

Run with Blender's bundled Python (no extra deps):
    blender --background --python tool/plants/contact_sheet.py -- <in_dir> <out_dir>
"""
import glob
import math
import os
import sys
import numpy as np
import bpy


def load_rgb(path: str) -> np.ndarray:
    img = bpy.data.images.load(path, check_existing=False)
    w, h = img.size
    arr = np.empty(w * h * 4, dtype=np.float32)
    img.pixels.foreach_get(arr)
    bpy.data.images.remove(img)
    return arr.reshape((h, w, 4))[::-1, :, :3].copy()


def resize_box(arr: np.ndarray, out_w: int, out_h: int) -> np.ndarray:
    h, w, _ = arr.shape
    ys = np.linspace(0, h - 1, out_h).astype(np.int32)
    xs = np.linspace(0, w - 1, out_w).astype(np.int32)
    return arr[ys][:, xs]


def save_jpg(path: str, rgb: np.ndarray, quality: int = 88) -> None:
    h, w, _ = rgb.shape
    rgba = np.ones((h, w, 4), dtype=np.float32)
    rgba[..., :3] = np.clip(rgb[::-1], 0.0, 1.0)
    img = bpy.data.images.new("out_jpg", width=w, height=h, alpha=False)
    img.colorspace_settings.name = "sRGB"
    img.pixels.foreach_set(rgba.ravel())
    scene = bpy.context.scene
    scene.render.image_settings.file_format = "JPEG"
    scene.render.image_settings.quality = quality
    img.save_render(path, scene=scene)
    bpy.data.images.remove(img)


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    in_dir = os.path.abspath(argv[0] if len(argv) > 0 else ".work/shots_raw")
    out_dir = os.path.abspath(argv[1] if len(argv) > 1 else ".work/lands")
    os.makedirs(out_dir, exist_ok=True)

    pngs = sorted(glob.glob(os.path.join(in_dir, "*.png")))
    journey_imgs = []
    for p in pngs:
        stem = os.path.splitext(os.path.basename(p))[0]
        rgb = load_rgb(p)
        if stem.startswith("km_"):
            journey_imgs.append((stem, rgb))
            save_jpg(
                os.path.join(out_dir, f"{stem}.jpg"),
                resize_box(rgb, 1720, 720),
                quality=82,
            )
        else:
            save_jpg(os.path.join(out_dir, f"{stem}.jpg"), rgb, quality=84)

    if journey_imgs:
        # Lay out all 15 km journey frames in order, no captions, 4 columns.
        cols = 4
        rows = math.ceil(len(journey_imgs) / cols)
        tw, th = 640, 268
        pad = 6
        sheet = np.full(
            (rows * th + (rows + 1) * pad, cols * tw + (cols + 1) * pad, 3),
            0.08,
            dtype=np.float32,
        )
        for idx, (_, img) in enumerate(journey_imgs):
            r, c = divmod(idx, cols)
            y0 = pad + r * (th + pad)
            x0 = pad + c * (tw + pad)
            sheet[y0:y0 + th, x0:x0 + tw] = resize_box(img, tw, th)
        save_jpg(os.path.join(out_dir, "journey.jpg"), sheet, quality=90)
        print(f"Wrote {len(pngs)} JPEGs + journey.jpg ({len(journey_imgs)} frames) to {out_dir}")
    else:
        print(f"Wrote {len(pngs)} JPEGs to {out_dir}")


if __name__ == "__main__":
    main()
