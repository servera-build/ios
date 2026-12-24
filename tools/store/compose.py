# One App Store screenshot: a headline over a framed screen, black, white type with a gray lead-in.
import sys
from PIL import Image, ImageDraw, ImageFont, ImageFilter
W, H = 1206, 2622
raw, out, lead, main = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]

def font(size, weight):
    f = ImageFont.truetype("/System/Library/Fonts/SFNS.ttf", size)
    try:
        f.set_variation_by_name(weight)
    except Exception:
        pass
    return f

img = Image.new("RGB", (W, H), (0, 0, 0))
d = ImageDraw.Draw(img)

# Headline: the lead-in in gray, the point in white, centred.
size = 108
big = font(size, "Bold")
while max(d.textlength(t, font=big) for t in (lead, main)) > W - 140:
    size -= 4
    big = font(size, "Bold")
y = 190
for text, color in ((lead, (134, 134, 139)), (main, (245, 245, 247))):
    w = d.textlength(text, font=big)
    d.text(((W - w) / 2, y), text, font=big, fill=color)
    y += 128

# The screen, in a thin bezel, whole.
shot = Image.open(raw).convert("RGB")
# The Dynamic Island: a capture has it only while something is in it, the phone always.
ImageDraw.Draw(shot).rounded_rectangle((415, 42, 790, 151), radius=55, fill=(0, 0, 0))
scale = 0.75
sw, sh = int(shot.width * scale), int(shot.height * scale)
shot = shot.resize((sw, sh), Image.LANCZOS)
bezel = 22
radius = int(150 * scale)
x0 = (W - sw) // 2
top = 556
frame = Image.new("RGBA", (sw + 2 * bezel, sh + 2 * bezel), (0, 0, 0, 0))
fd = ImageDraw.Draw(frame)
fd.rounded_rectangle((0, 0, frame.width - 1, frame.height - 1), radius=radius + bezel, fill=(28, 28, 30, 255))
fd.rounded_rectangle((1, 1, frame.width - 2, frame.height - 2), radius=radius + bezel, outline=(58, 58, 60, 255), width=3)
mask = Image.new("L", (sw, sh), 0)
ImageDraw.Draw(mask).rounded_rectangle((0, 0, sw - 1, sh - 1), radius=radius, fill=255)
frame.paste(shot, (bezel, bezel), mask)

# A soft glow under the device, barely there, to lift it off the black.
glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
ImageDraw.Draw(glow).rounded_rectangle((x0 - 40, top + 80, x0 + sw + 40, top + sh + 60), radius=radius + 60, fill=(255, 255, 255, 16))
glow = glow.filter(ImageFilter.GaussianBlur(70))
img = Image.alpha_composite(img.convert("RGBA"), glow)
img.alpha_composite(frame, (x0 - bezel, top - bezel))
img.convert("RGB").save(out, optimize=True)
print(out, img.size)
