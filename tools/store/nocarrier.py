# Takes the "Carrier" label off a Lock Screen capture: the sky behind it, blurred, over it.
import sys
from PIL import Image, ImageFilter
im = Image.open(sys.argv[1]).convert("RGB")
box = (110, 40, 360, 160)
# Fill the label's box from the wallpaper just below it, then soften the seam.
below = im.crop((box[0], box[3], box[2], box[3] + (box[3] - box[1])))
im.paste(below.transpose(Image.FLIP_TOP_BOTTOM), box)
area = (box[0] - 40, box[1] - 30, box[2] + 40, box[3] + 30)
im.paste(im.crop(area).filter(ImageFilter.GaussianBlur(18)), area[:2])
im.save(sys.argv[2])
