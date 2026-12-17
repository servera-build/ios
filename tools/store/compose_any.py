# One App Store screenshot of any size: a headline over a framed screen, black, white type with a
# gray lead-in. Usage: compose_any.py <capture> <out> <W> <H> "<lead-in>" "<point>" [corner-radius-px]
import sys
from PIL import Image, ImageDraw, ImageFont, ImageFilter
raw, out = sys.argv[1], sys.argv[2]
W, H = int(sys.argv[3]), int(sys.argv[4])
lead, main = sys.argv[5], sys.argv[6]
corner = int(sys.argv[7]) if len(sys.argv) > 7 else 150

def font(size, weight):
    f = ImageFont.truetype("/System/Library/Fonts/SFNS.ttf", size)
    try:
        f.set_variation_by_name(weight)
    except Exception:
        pass
    return f

img = Image.new("RGB", (W, H), (0, 0, 0))
d = ImageDraw.Draw(img)
unit = min(W, H) / 1206          # the iPhone set's type, scaled to this canvas
size = int(108 * unit * (0.8 if W > H else 1))
big = font(size, "Bold")
while max(d.textlength(t, font=big) for t in (lead, main)) > W - 140 * unit:
    size -= 4
    big = font(size, "Bold")
y = int(90 * unit) if W > H else int(250 * unit)
for text, color in ((lead, (134, 134, 139)), (main, (245, 245, 247))):
    w = d.textlength(text, font=big)
    d.text(((W - w) / 2, y), text, font=big, fill=color)
    y += int(size * 1.18)

shot = Image.open(raw).convert("RGB")
top = y + int((50 if W > H else 70) * unit)
bezel = int(22 * unit)
room_h = H - top - bezel - int(40 * unit)
room_w = W - 2 * bezel - int(160 * unit)
scale = min(room_h / shot.height, room_w / shot.width)
sw, sh = int(shot.width * scale), int(shot.height * scale)
shot = shot.resize((sw, sh), Image.LANCZOS)
radius = int(corner * scale)
x0 = (W - sw) // 2
frame = Image.new("RGBA", (sw + 2 * bezel, sh + 2 * bezel), (0, 0, 0, 0))
fd = ImageDraw.Draw(frame)
fd.rounded_rectangle((0, 0, frame.width - 1, frame.height - 1), radius=radius + bezel, fill=(28, 28, 30, 255))
fd.rounded_rectangle((1, 1, frame.width - 2, frame.height - 2), radius=radius + bezel, outline=(58, 58, 60, 255), width=max(2, int(3 * unit)))
mask = Image.new("L", (sw, sh), 0)
ImageDraw.Draw(mask).rounded_rectangle((0, 0, sw - 1, sh - 1), radius=radius, fill=255)
frame.paste(shot, (bezel, bezel), mask)
glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
ImageDraw.Draw(glow).rounded_rectangle((x0 - 40, top + 80, x0 + sw + 40, top + sh + 60), radius=radius + 60, fill=(255, 255, 255, 16))
glow = glow.filter(ImageFilter.GaussianBlur(int(70 * unit)))
img = Image.alpha_composite(img.convert("RGBA"), glow)
img.alpha_composite(frame, (x0 - bezel, top - bezel))
img.convert("RGB").save(out, optimize=True)
print(out, img.size, "scale", round(scale, 3))
