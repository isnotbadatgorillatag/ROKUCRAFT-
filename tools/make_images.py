#!/usr/bin/env python3
"""Generates the channel icons and splash screen (original artwork: a simple
pixel grass cube on a TV-ish frame). Requires Pillow."""
import os, random
from PIL import Image, ImageDraw, ImageFont

OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "roku", "images")
os.makedirs(OUT, exist_ok=True)
BG = (27, 31, 36)

def font(size):
    for name in ("arialbd.ttf", "DejaVuSans-Bold.ttf", "arial.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            pass
    return ImageFont.load_default()

def cube(draw, cx, cy, s, seed=3):
    """Isometric pixel cube: green top, dirt sides with a grass fringe."""
    rnd = random.Random(seed)
    n = 8
    px = s / n
    def shade(c, k):
        return tuple(max(0, min(255, int(v * k))) for v in c)
    for i in range(n):
        for j in range(n):
            g = rnd.choice([(95, 159, 53), (84, 145, 46), (106, 170, 64)])
            x0 = cx + (i - j) * px
            y0 = cy + (i + j) * px / 2
            draw.polygon([(x0, y0), (x0 + px, y0 + px / 2), (x0, y0 + px), (x0 - px, y0 + px / 2)], fill=g)
    for side, k in ((0, 0.8), (1, 0.62)):
        for i in range(n):
            for j in range(n):
                if j < 2:
                    c = rnd.choice([(95, 159, 53), (84, 145, 46)]) if j == 0 or rnd.random() < 0.5 else (134, 96, 67)
                else:
                    c = rnd.choice([(134, 96, 67), (121, 85, 58), (150, 108, 74), (110, 110, 110) if rnd.random() < 0.05 else (134, 96, 67)])
                c = shade(c, k)
                if side == 0:
                    x0 = cx - s + i * px
                    y0 = cy + s / 2 + i * px / 2 + j * px
                    pts = [(x0, y0), (x0 + px, y0 + px / 2), (x0 + px, y0 + px * 1.5), (x0, y0 + px)]
                else:
                    x0 = cx + i * px
                    y0 = cy + s - i * px / 2 + j * px
                    pts = [(x0, y0), (x0 + px, y0 - px / 2), (x0 + px, y0 + px / 2), (x0, y0 + px)]
                draw.polygon(pts, fill=c)

def make(w, h, path, text=True, title_size=None):
    im = Image.new("RGB", (w, h), BG)
    d = ImageDraw.Draw(im)
    d.rectangle([0, int(h * 0.82), w, h], fill=(60, 133, 39))
    s = h * 0.30
    cube(d, w * 0.27, h * 0.14, s)
    if text:
        f = font(title_size or int(h * 0.16))
        d.text((w * 0.50, h * 0.30), "Roku", font=f, fill=(255, 255, 255))
        d.text((w * 0.50, h * 0.48), "Craft", font=f, fill=(143, 209, 106))
        f2 = font(int(h * 0.075))
        d.text((w * 0.05, h * 0.86), "Java 1.21.1 server", font=f2, fill=(255, 255, 255))
    im.save(path)

make(290, 218, os.path.join(OUT, "icon_focus_hd.png"))
make(540, 405, os.path.join(OUT, "icon_focus_fhd.png"))
make(1920, 1080, os.path.join(OUT, "splash_fhd.png"), title_size=170)
print("images written to", OUT)
