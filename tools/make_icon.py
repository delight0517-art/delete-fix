#!/usr/bin/env python3
"""Generate Delete Fix app icon (1024x1024 PNG) — bright, soft, recognizable."""
from PIL import Image, ImageDraw, ImageFilter
import os, sys, math

SIZE = 1024
out_path = sys.argv[1] if len(sys.argv) > 1 else "tools/icon_master.png"
os.makedirs(os.path.dirname(out_path), exist_ok=True)


def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))


img = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
draw = ImageDraw.Draw(img)

# 1) Rounded square base with vertical sky gradient
radius = int(SIZE * 0.22)
top = (135, 206, 250)        # light sky blue
bot = (66, 165, 245)         # rich sky blue
grad = Image.new("RGB", (SIZE, SIZE), top)
gd = ImageDraw.Draw(grad)
for y in range(SIZE):
    gd.line([(0, y), (SIZE, y)], fill=lerp(top, bot, y / (SIZE - 1)))

mask = Image.new("L", (SIZE, SIZE), 0)
ImageDraw.Draw(mask).rounded_rectangle([0, 0, SIZE, SIZE], radius=radius, fill=255)
img.paste(grad, (0, 0), mask)

# 2) Soft inner glow (highlight at top)
glow = Image.new("L", (SIZE, SIZE), 0)
gg = ImageDraw.Draw(glow)
gg.ellipse(
    [int(SIZE * 0.05), int(-SIZE * 0.45), int(SIZE * 0.95), int(SIZE * 0.55)],
    fill=140,
)
glow = glow.filter(ImageFilter.GaussianBlur(80))
hi = Image.new("RGBA", (SIZE, SIZE), (255, 255, 255, 0))
hi.putalpha(glow)
hi = Image.composite(hi, Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0)), mask)
img = Image.alpha_composite(img, hi)
draw = ImageDraw.Draw(img)

# 3) Phone silhouette — large rounded rectangle, white
phone_w = int(SIZE * 0.50)
phone_h = int(SIZE * 0.70)
phone_x = (SIZE - phone_w) // 2
phone_y = int(SIZE * 0.18)
phone_radius = int(phone_w * 0.18)

# soft shadow
shadow = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
ImageDraw.Draw(shadow).rounded_rectangle(
    [phone_x + 14, phone_y + 26, phone_x + phone_w + 14, phone_y + phone_h + 26],
    radius=phone_radius,
    fill=(20, 60, 110, 90),
)
shadow = shadow.filter(ImageFilter.GaussianBlur(22))
img = Image.alpha_composite(img, shadow)
draw = ImageDraw.Draw(img)

# phone body (white)
draw.rounded_rectangle(
    [phone_x, phone_y, phone_x + phone_w, phone_y + phone_h],
    radius=phone_radius,
    fill=(255, 255, 255, 255),
)
# phone screen (subtle blue)
inset = int(phone_w * 0.08)
draw.rounded_rectangle(
    [
        phone_x + inset,
        phone_y + int(inset * 1.1),
        phone_x + phone_w - inset,
        phone_y + phone_h - int(inset * 1.4),
    ],
    radius=int(phone_radius * 0.6),
    fill=(220, 240, 255, 255),
)
# small notch
notch_w = int(phone_w * 0.30)
notch_h = int(phone_h * 0.025)
draw.rounded_rectangle(
    [
        phone_x + (phone_w - notch_w) // 2,
        phone_y + int(inset * 0.5),
        phone_x + (phone_w - notch_w) // 2 + notch_w,
        phone_y + int(inset * 0.5) + notch_h,
    ],
    radius=notch_h // 2,
    fill=(180, 210, 240, 255),
)
# home indicator
hi_w = int(phone_w * 0.34)
hi_h = int(phone_h * 0.014)
draw.rounded_rectangle(
    [
        phone_x + (phone_w - hi_w) // 2,
        phone_y + phone_h - int(inset * 1.0),
        phone_x + (phone_w - hi_w) // 2 + hi_w,
        phone_y + phone_h - int(inset * 1.0) + hi_h,
    ],
    radius=hi_h,
    fill=(180, 210, 240, 255),
)

# 4) Sparkle/checkmark overlay — bright accent, lower-right
ck_size = int(SIZE * 0.36)
ck_cx = int(SIZE * 0.72)
ck_cy = int(SIZE * 0.72)

# halo behind check
halo = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
ImageDraw.Draw(halo).ellipse(
    [
        ck_cx - ck_size // 2 - 30,
        ck_cy - ck_size // 2 - 30,
        ck_cx + ck_size // 2 + 30,
        ck_cy + ck_size // 2 + 30,
    ],
    fill=(255, 255, 255, 70),
)
halo = halo.filter(ImageFilter.GaussianBlur(28))
img = Image.alpha_composite(img, halo)
draw = ImageDraw.Draw(img)

# circle base
draw.ellipse(
    [
        ck_cx - ck_size // 2,
        ck_cy - ck_size // 2,
        ck_cx + ck_size // 2,
        ck_cy + ck_size // 2,
    ],
    fill=(70, 200, 130, 255),  # fresh green = "clean / done"
    outline=(255, 255, 255, 255),
    width=int(SIZE * 0.018),
)
# checkmark stroke
p1 = (ck_cx - int(ck_size * 0.22), ck_cy + int(ck_size * 0.02))
p2 = (ck_cx - int(ck_size * 0.04), ck_cy + int(ck_size * 0.18))
p3 = (ck_cx + int(ck_size * 0.24), ck_cy - int(ck_size * 0.16))
stroke = int(SIZE * 0.030)
draw.line([p1, p2], fill=(255, 255, 255, 255), width=stroke)
draw.line([p2, p3], fill=(255, 255, 255, 255), width=stroke)
# rounded caps
for p in (p1, p2, p3):
    r = stroke // 2
    draw.ellipse([p[0] - r, p[1] - r, p[0] + r, p[1] + r], fill=(255, 255, 255, 255))

img.save(out_path, "PNG")
print(f"wrote {out_path} ({SIZE}x{SIZE})")
