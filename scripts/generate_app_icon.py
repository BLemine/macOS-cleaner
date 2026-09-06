#!/usr/bin/env python3
"""Remove only edge-connected white background; build macOS PNG icon assets.

Requires Pillow. The original artwork is never overwritten.
"""
from pathlib import Path
import json
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[1]
source = Image.open(ROOT / 'Resources/AppIconSource.png').convert('RGBA')
# Only near-neutral white connected to an outside edge is background.
# White broom/sparkles are enclosed by blue and therefore stay opaque.
mask = Image.new('L', source.size)
mask.putdata([
    255 if min(r, g, b) > 210 and max(r, g, b) - min(r, g, b) < 24 else 0
    for r, g, b, _ in source.getdata()
])
w, h = source.size
for point in [(x, y) for x in range(w) for y in (0, h - 1)] + [(x, y) for y in range(h) for x in (0, w - 1)]:
    if mask.getpixel(point) == 255:
        ImageDraw.floodfill(mask, point, 128)
alpha = mask.point(lambda value: 0 if value == 128 else 255)
# Remove one boundary pixel to avoid retaining a white antialiasing fringe.
alpha = alpha.filter(ImageFilter.MinFilter(3))
source.putalpha(alpha)
bounds = alpha.getbbox()
assert bounds is not None
artwork = source.crop(bounds)
artwork.thumbnail((840, 840), Image.Resampling.LANCZOS)
master = Image.new('RGBA', (1024, 1024), (0, 0, 0, 0))
master.alpha_composite(artwork, ((1024 - artwork.width) // 2, (1024 - artwork.height) // 2))
master.save(ROOT / 'Resources/AppIconTransparent.png')
assets = ROOT / 'Resources/Assets.xcassets/AppIcon.appiconset'
assets.mkdir(parents=True, exist_ok=True)
images = []
for size in (16, 32, 128, 256, 512):
    for scale in (1, 2):
        filename = f'icon_{size}x{size}@{scale}x.png'
        master.resize((size * scale, size * scale), Image.Resampling.LANCZOS).save(assets / filename)
        images.append(dict(filename=filename, idiom='mac', scale=f'{scale}x', size=f'{size}x{size}'))
(assets / 'Contents.json').write_text(json.dumps(dict(images=images, info=dict(author='xcode', version=1)), indent=2) + '\n')
assert master.getpixel((0, 0))[3] == 0
assert master.getpixel((512, 512))[3] == 255
print(f'Created transparent icon: {master.size}, artwork bounds {master.getchannel("A").getbbox()}')
