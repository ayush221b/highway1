"""Assemble the ungraded screenshots taken by check.mjs."""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

source = Path('.work/sheet')
target = Path('.work/sky')
target.mkdir(exist_ok=True, parents=True)
hours = sorted({float(p.name.split('-')[0]) for p in source.glob('*-clear.png')})
assert len(hours) == 12
weather = [('clear', 'Clear'), ('highCloud', 'High cloud'),
           ('marineLayer', 'Marine layer'), ('rain', 'Rain')]
width, height, gap, left, top = 592, 333, 8, 118, 78
sheet = Image.new('RGB', (left + 4*(width+gap), top + 12*(height+gap)), '#15191c')
draw = ImageDraw.Draw(sheet)
font = ImageFont.truetype('/System/Library/Fonts/Supplemental/Arial.ttf', 30)
for col, (name, label) in enumerate(weather):
    x = left + col*(width+gap)
    draw.text((x, 40), label, fill='#f8f8f8', font=font, anchor='lm')
    for row, hour in enumerate(hours):
        y = top + row*(height+gap)
        if col == 0:
            text = f'{int(hour):02d}:{round(hour%1 * 60):02d}'
            draw.text((18, y+height//2), text, fill='#f8f8f8', font=font, anchor='lm')
        with Image.open(source / f'{hour:g}-{name}.png') as frame:
            sheet.paste(frame.resize((width, height), Image.Resampling.LANCZOS), (x, y))
sheet.save(target / 'bixby.jpg', quality=94, subsampling=0)
