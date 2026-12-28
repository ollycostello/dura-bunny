# Draws Resources/AppIcon.png and AppIcon.icns, which build.sh copies into the
# app (python3 Resources/make-icon.py; needs Pillow).
# The rabbit's shape is the same as MenuBarIcon in App/DuraBunnyApp.swift:
# change both together.
from PIL import Image, ImageDraw, ImageFilter, ImageChops
S = 4
N = 1024 * S
gold = (217, 161, 33, 255)

START = (295, 650)
CURVES = [  # (control, control, end)
    ((300, 560), (360, 480), (450, 465)),  # rump up to back
    ((520, 456), (560, 450), (585, 420)),  # back to nape
    ((560, 370), (470, 330), (415, 260)),  # ear, back edge
    ((385, 215), (400, 185), (440, 192)),  # ear tip
    ((520, 210), (610, 300), (652, 362)),  # ear, front edge
    ((720, 355), (790, 400), (815, 470)),  # forehead and nose
    ((835, 515), (800, 555), (735, 560)),  # chin
    ((715, 600), (720, 660), (712, 740)),  # chest down
    ((715, 765), (760, 765), (775, 785)),  # front paw
    ((785, 810), (760, 815), (730, 815)),
    ((690, 815), (655, 815), (650, 790)),
    ((645, 750), (645, 720), (628, 690)),  # behind front leg
    ((620, 740), (590, 780), (545, 790)),  # belly to back foot
    ((600, 790), (625, 795), (625, 808)),
    ((622, 825), (590, 825), (540, 825)),
    ((440, 825), (370, 815), (325, 752)),  # under the haunch
    ((290, 775), (232, 752), (232, 702)),  # tail
    ((232, 660), (262, 645), (295, 650)),
]

points, a = [], START
for c1, c2, b in CURVES:
    for i in range(61):
        t = i / 60
        u = 1 - t
        points.append(tuple((u**3 * a[k] + 3 * u * u * t * c1[k] + 3 * u * t * t * c2[k] + t**3 * b[k]) * S for k in (0, 1)))
    a = b

mask = Image.new('L', (N, N), 0)
ImageDraw.Draw(mask).polygon(points, fill=255)
half = 2048
small = mask.resize((half, half), Image.LANCZOS).point(lambda v: 255 if v > 127 else 0)
edge = ImageChops.subtract(small, small.filter(ImageFilter.MinFilter(33))).resize((N, N), Image.LANCZOS)
box = mask.getbbox()
split = box[2] - (box[2] - box[0]) // 3  # front third is gold
print("bounds", [round(v / S) for v in box])
front = Image.new('L', (N, N), 0)
ImageDraw.Draw(front).rectangle([split, 0, N, N], fill=255)

img = Image.new('RGBA', (N, N), (0, 0, 0, 0))
d = ImageDraw.Draw(img)
d.rounded_rectangle([v * S for v in (100, 100, 924, 924)], radius=185 * S, fill=(0, 0, 0, 255), outline=(70, 70, 74, 255), width=4 * S)
img.paste(Image.new('RGBA', (N, N), gold), (0, 0), ImageChops.multiply(mask, front))
img.paste(Image.new('RGBA', (N, N), gold), (0, 0), edge)  # gold outline all round, on black
ImageDraw.Draw(img).ellipse([v * S for v in (718, 432, 750, 464)], fill=(0, 0, 0, 255))
icon = img.resize((1024, 1024), Image.LANCZOS)
icon.save('Resources/AppIcon.png')
icon.save('Resources/AppIcon.icns')
