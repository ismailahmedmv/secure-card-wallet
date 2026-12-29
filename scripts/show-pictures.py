#!/usr/bin/env python3
"""Prints the pictures in a folder as text (base64), so they can be read from a log. .png files are put together on
small sheets first. The pictures only show made-up cards.  show-pictures.py <folder>"""
import base64, io, pathlib, sys

folder = pathlib.Path(sys.argv[1])


def show(name, data):
    print(f'PICTURE-START {name} {len(data)}')
    text = base64.b64encode(data).decode()
    for i in range(0, len(text), 4000):
        print('P:' + text[i:i + 4000])
    print(f'PICTURE-END {name}')


for f in sorted(folder.rglob('*.jpg')):
    show(f.name, f.read_bytes())
pngs = sorted(folder.rglob('*.png'))
if pngs:
    from PIL import Image, ImageDraw
    for n in range(0, len(pngs), 12):
        sheet = Image.new('RGB', (6 * 280, 2 * 640), 'gray')
        for i, f in enumerate(pngs[n:n + 12]):
            p = Image.open(f).convert('RGB'); p.thumbnail((270, 610))
            sheet.paste(p, (i % 6 * 280 + 5, i // 6 * 640 + 25)); ImageDraw.Draw(sheet).text((i % 6 * 280 + 5, i // 6 * 640 + 5), f.stem, fill='white')
        out = io.BytesIO(); sheet.save(out, 'JPEG', quality=60); show(f'{folder.name}-{n // 12}.jpg', out.getvalue())
