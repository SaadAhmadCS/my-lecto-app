"""Makes the icons the study site needs to install on a phone's home screen.

    py tool/build_study_icons.py

iOS ignores the web manifest's icons and uses apple-touch-icon, and it does
not respect transparency: anything see-through comes out black on the home
screen. So every icon here is flattened onto the brand coral the mascot
already sits on, which is also what the Android launcher icon does.
"""

import os
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SITE = os.path.join(os.path.dirname(ROOT), "lecto-site")
SOURCE = os.path.join(ROOT, "assets", "branding", "app_icon.png")
BRAND = (241, 103, 67, 255)          # #F16743, AppColors.primary

OUT = os.path.join(SITE, "icons")
os.makedirs(OUT, exist_ok=True)

src = Image.open(SOURCE).convert("RGBA")

# Square it off around the middle of the mascot before any resizing, so no
# resize has to guess what to crop.
side = max(src.size)
square = Image.new("RGBA", (side, side), BRAND)
square.paste(src, ((side - src.width) // 2, (side - src.height) // 2), src)


def write(name, size, padding=0.0, flatten=True):
    """One icon. `padding` leaves room for the circle iOS and Android cut."""
    inner = round(size * (1 - padding * 2))
    art = square.resize((inner, inner), Image.LANCZOS)
    canvas = Image.new("RGBA", (size, size), BRAND)
    canvas.paste(art, ((size - inner) // 2, (size - inner) // 2), art)
    if flatten:
        canvas = canvas.convert("RGB")
    path = os.path.join(OUT, name)
    canvas.save(path, "PNG", optimize=True)
    print(f"  {name:<28} {size}x{size}  {os.path.getsize(path):,} bytes")


print("icons for the study site:")
# iOS home screen. No transparency, no padding: iOS rounds the corners itself.
write("apple-touch-icon.png", 180)
# The manifest's two required sizes.
write("icon-192.png", 192)
write("icon-512.png", 512)
# Maskable: Android crops to a circle, so the art sits inside a safe area.
write("icon-maskable-512.png", 512, padding=0.1)
print(f"\nwritten to {OUT}")
