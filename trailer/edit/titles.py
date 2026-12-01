#!/usr/bin/env python3
"""Title cards and the end card of the DRENOVAR trailer (RGBA PNG sequences, 1920x1080, 60 fps).

Type: Noto Serif, the game's own title face (res://assets/ui/NotoSerif-Regular.ttf, SIL OFL), set in
capitals with wide tracking like the launch screen's «LANDS OF THE SEVEN BANNERS»; ivory text, a thin
gold rule, soft shadow. Titles arrive with a short digital glitch (the reference's title language),
then hold steady.

    python3 titles.py <out_dir> <fonts_dir> <emblem.png>
"""
import json
import math
import os
import random
import sys

from PIL import Image, ImageDraw, ImageFilter, ImageFont

W, H = 1920, 1080
FPS = 30
IVORY = (241, 230, 207)
GOLD = (201, 162, 92)


def tracked(draw, xy, text, font, fill, tracking):
    x, y = xy
    for ch in text:
        draw.text((x, y), ch, font=font, fill=fill)
        x += draw.textlength(ch, font=font) + tracking
    return x


def text_width(draw, text, font, tracking):
    return sum(draw.textlength(ch, font=font) for ch in text) + tracking * (len(text) - 1)


def title_layer(lines, font_path, size=88, tracking=11, rule=True):
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    font = ImageFont.truetype(font_path, size)
    line_h = int(size * 1.32)
    total = line_h * len(lines)
    y0 = (H - total) // 2 - 10
    for i, line in enumerate(lines):
        w = text_width(d, line, font, tracking)
        tracked(d, ((W - w) / 2, y0 + i * line_h), line, font, IVORY + (255,), tracking)
    if rule:
        ry = y0 + total + 18
        d.line([(W / 2 - 120, ry), (W / 2 + 120, ry)], fill=GOLD + (230,), width=2)
        d.polygon([(W / 2, ry - 6), (W / 2 + 6, ry), (W / 2, ry + 6), (W / 2 - 6, ry)], fill=GOLD + (255,))
    # shadow
    alpha = img.split()[3]
    shadow = Image.new("RGBA", (W, H), (6, 10, 12, 0))
    shadow.putalpha(alpha.filter(ImageFilter.GaussianBlur(10)).point(lambda a: int(a * 0.85)))
    out = Image.alpha_composite(shadow, img)
    return out


def glitch_frame(base, strength, rnd):
    """Horizontal slice displacement + RGB split; strength 0..1."""
    if strength <= 0:
        return base
    img = base.copy()
    r, g, b, a = img.split()
    shift = int(14 * strength)
    r = r.transform(img.size, Image.AFFINE, (1, 0, -shift, 0, 1, 0))
    b = b.transform(img.size, Image.AFFINE, (1, 0, shift, 0, 1, 0))
    img = Image.merge("RGBA", (r, g, b, a))
    out = img.copy()
    for _ in range(int(10 * strength) + 2):
        y = rnd.randint(380, 700)
        h = rnd.randint(4, 30)
        dx = rnd.randint(-int(90 * strength), int(90 * strength))
        strip = img.crop((0, y, W, y + h))
        out.paste((0, 0, 0, 0), (0, y, W, y + h))
        out.paste(strip, (dx, y))
    if rnd.random() < 0.5 * strength:
        out.putalpha(out.split()[3].point(lambda v: int(v * rnd.uniform(0.3, 0.9))))
    return out


def render_title(name, lines, out_dir, frames, font_path, seed=7):
    rnd = random.Random(seed)
    base = title_layer(lines, font_path)
    path = os.path.join(out_dir, name)
    os.makedirs(path, exist_ok=True)
    glitch_in, fade_out = 5, 3
    for i in range(frames):
        if i < glitch_in:
            s = 1.0 - i / glitch_in
            f = glitch_frame(base, s, rnd)
        elif i >= frames - fade_out:
            k = (frames - i) / fade_out
            f = base.copy()
            f.putalpha(base.split()[3].point(lambda v: int(v * k)))
        else:
            f = base
        f.save(os.path.join(path, "%04d.png" % i))


def render_end_card(out_dir, frames, font_path, emblem_path):
    path = os.path.join(out_dir, "endcard")
    os.makedirs(path, exist_ok=True)
    emblem = Image.open(emblem_path).convert("RGBA")
    eh = 560
    emblem = emblem.resize((int(emblem.width * eh / emblem.height), eh), Image.LANCZOS)
    font = ImageFont.truetype(font_path, 44)
    for i in range(frames):
        t = i / FPS
        img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        k = min(1.0, t / 0.5)                    # fade in over 0.5 s
        k = k * k * (3 - 2 * k)
        scale = 1.04 - 0.04 * min(1.0, t / 2.9)  # slow settle
        e = emblem.resize((int(emblem.width * scale), int(emblem.height * scale)), Image.LANCZOS)
        ea = e.split()[3].point(lambda v: int(v * k))
        e.putalpha(ea)
        img.alpha_composite(e, ((W - e.width) // 2, 150 + (eh - e.height) // 2))
        d = ImageDraw.Draw(img)
        sub = "LANDS OF THE SEVEN BANNERS"
        k2 = max(0.0, min(1.0, (t - 0.35) / 0.5))
        w = text_width(d, sub, font, 8)
        tracked(d, ((W - w) / 2, 760), sub, font, IVORY + (int(255 * k2),), 8)
        img.save(os.path.join(path, "%04d.png" % i))


def render_logo(out_dir, frames, emblem_path):
    """A3: the DRENOVAR emblem over the settlement — fades in, holds, fades out."""
    path = os.path.join(out_dir, "logo")
    os.makedirs(path, exist_ok=True)
    emblem = Image.open(emblem_path).convert("RGBA")
    eh = 520
    emblem = emblem.resize((int(emblem.width * eh / emblem.height), eh), Image.LANCZOS)
    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    gpos = ((W - emblem.width) // 2, (H - eh) // 2 - 20)
    shadow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    shadow.paste((0, 0, 0, 255), gpos, emblem.split()[3])
    shadow = shadow.filter(ImageFilter.GaussianBlur(28))
    for i in range(frames):
        t = i / FPS
        k = min(1.0, t / 0.6) * min(1.0, max(0.0, (frames / FPS - t) / 0.35))
        k = k * k * (3 - 2 * k)
        s = 1.0 + 0.03 * (1 - min(1.0, t / 2.5))
        e = emblem.resize((int(emblem.width * s), int(emblem.height * s)), Image.LANCZOS)
        img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        sh = shadow.copy()
        sh.putalpha(sh.split()[3].point(lambda v: int(v * 0.6 * k)))
        img.alpha_composite(sh)
        e.putalpha(e.split()[3].point(lambda v: int(v * k)))
        img.alpha_composite(e, ((W - e.width) // 2, (H - e.height) // 2 - 20))
        img.save(os.path.join(path, "%04d.png" % i))


if __name__ == "__main__":
    out_dir, fonts_dir, emblem = sys.argv[1], sys.argv[2], sys.argv[3]
    font = os.path.join(fonts_dir, "NotoSerif-Regular.ttf")
    spec = json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "titles.json")))
    for t in spec["titles"]:
        render_title(t["name"], t["lines"], out_dir, int(round(t["seconds"] * FPS)), font, seed=sum(map(ord, t["name"])))
    render_end_card(out_dir, int(round(spec["endcard_seconds"] * FPS)), font, emblem)
    render_logo(out_dir, int(round(spec.get("logo_seconds", 2.7) * FPS)), emblem)
    print("ok")
