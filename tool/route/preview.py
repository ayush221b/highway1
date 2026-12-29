"""Visual checks on 2 km square mosaics centred on representative stations."""

from pathlib import Path

import numpy as np
from common import ROAD, ROOT, read
from PIL import Image, ImageDraw

OUT = Path(__file__).resolve().parents[2] / ".work" / "previews"


def stitch():
    OUT.mkdir(parents=True, exist_ok=True)
    r = np.fromfile(ROOT / "road.bin", ROAD)
    places = {p["name"]: p["s"] for p in read(ROOT / "features.json")["places"]}
    spots = {
        "city": places["Lake Street"] + 1200,
        "devils-slide": places["Devil’s Slide"],
        "pigeon-point": places["Pigeon Point"],
        "monterey": places["Monterey"],
        "bixby": places["Bixby Creek Bridge"] + 240,
        "ragged-point": places["Ragged Point"],
    }
    xy = np.column_stack((r["x"], r["z"]))
    for name, s in spots.items():
        center = xy[s // 4].round().astype(int)
        origin = center - 1024
        image = Image.new("RGB", (2048, 2048))
        raw = []
        for i in range(origin[0] // 1024, (center[0] + 1023) // 1024 + 1):
            for j in range(origin[1] // 1024, (center[1] + 1023) // 1024 + 1):
                path = ROOT / "n" / f"{i}_{j}.jpg"
                if path.is_file():
                    with Image.open(path) as im:
                        photo = im.convert("RGB").resize((1024, 1024), Image.Resampling.LANCZOS)
                else:
                    # This also allows visual checks before terrain publication.
                    from buildings import photo as reproject

                    raw.append(path.stem)
                    photo = Image.fromarray(reproject(i, j))
                image.paste(photo, (i * 1024 - origin[0], j * 1024 - origin[1]))
        image = image.resize((768, 768), Image.Resampling.LANCZOS)
        # Mark the route unobtrusively so its fit to the photo can be inspected.
        draw = ImageDraw.Draw(image, "RGBA")
        local = (xy[max(0, s // 4 - 1500) : s // 4 + 1500] - origin) * 0.375
        draw.line([tuple(p) for p in local], fill=(250, 72, 24, 195), width=2)
        image.save(OUT / (name + ".jpg"), quality=93)
        print(name, s, "raw NAIP fallback" if raw else "published", raw)


if __name__ == "__main__":
    stitch()
