#!/usr/bin/env python3
"""Creature window art (animals task, after build 1034): the owner's concept art of the four
hunted creatures staged as epic key art for the creature window (src/world_cards.gd), in the
manner of the owner's Viking Rise reference (the dire wolf bursting out of the top of its card).

Sources (godot/art/creatures-concept): the owner's concept images <species>_concept.* and their
cut-outs <species>_cut.png (background removed with rembg isnet-general-use; kept so this script
is reproducible without the model). Writes into godot/project/assets/ui/creatures:

  <species>_scene.webp   the card's backdrop: a night forest in the creature's light (opaque)
  <species>_beast.webp   the creature, graded into that light, rim-lit, eyes glowing (alpha)
  <species>_glow.webp    a soft white halo of its silhouette (alpha; the window tints it per level)
  <species>_head.webp    the head on its backdrop (square; badges, lists, the fight's health plate)
  item_<id>.webp         reward items: claws, antlers, bones, heartwood, hide_<species>,
                         crystal_dusk / crystal_forest / crystal_stone

  python3 -I godot/tools/creature_art/make_creature_art.py [--preview DIR]

numpy, scipy (gaussian blur) and Pillow; deterministic (fixed seeds).
"""
import math
import os
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter
from scipy import ndimage

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.abspath(os.path.join(HERE, "..", "..", "art", "creatures-concept"))
OUT = os.path.abspath(os.path.join(HERE, "..", "..", "project", "assets", "ui", "creatures"))

SCENE = (1920, 720)          # rendered at 2x, written at 960x360 (the card's art window is ~2.67:1)
BEAST_MAX = 1100             # the creature's longest side as written

# Per species: light, palette and the points of its concept art (cut-out coordinates).
SPECIES = {
    "tenerys": {   # twilight dire wolf: cold moonlight, icy blue
        "sky": ("#0e1a2c", "#2b4462"), "fog": "#5d7c9c", "near": "#060a10", "ground": "#141c26",
        "light": (0.22, 0.26), "light_colour": "#cfe6ff", "rim": "#8fd4ff", "motes": "#9fdcff",
        "eyes": [((1377, 323), 11)], "eye_colour": "#7fd8ff",
        "head": (1090, 90, 1520, 520), "grade": 0.92, "seed": 11, "trees": "pine",
    },
    "kamneklyk": { # stone-plated boar: ember dusk, orange
        "sky": ("#1c0f08", "#5a2c12"), "fog": "#9a5a2e", "near": "#0a0503", "ground": "#22140b",
        "light": (0.18, 0.34), "light_colour": "#ffc58a", "rim": "#ffa452", "motes": "#ffb35c",
        "eyes": [((1190, 372), 14)], "eye_colour": "#ff9a2e",
        "head": (1030, 180, 1510, 660), "grade": 0.9, "seed": 23, "trees": "mixed",
    },
    "velkor": {    # antlered forest guardian: emerald mystic forest, green runes
        "sky": ("#06140d", "#1d4a33"), "fog": "#3f8a62", "near": "#030906", "ground": "#0d1a12",
        "light": (0.78, 0.24), "light_colour": "#c9ffd9", "rim": "#86ffad", "motes": "#7dff9c",
        "eyes": [((1288, 262), 16)], "eye_colour": "#6dff8a",
        "head": (990, 60, 1390, 460), "grade": 0.92, "seed": 37, "trees": "broad",
    },
    "kornelom": {  # ancient walking oak: amber swamp light, golden spores
        "sky": ("#120f06", "#4a3a16"), "fog": "#8a7a3e", "near": "#070502", "ground": "#1a140a",
        "light": (0.80, 0.30), "light_colour": "#ffe2a0", "rim": "#ffcf6e", "motes": "#ffd27a",
        "eyes": [((286, 372), 58)], "eye_colour": "#ffb347",
        "head": (110, 170, 470, 530), "grade": 0.95, "seed": 41, "trees": "dead",
    },
}


def rgb(hex_colour):
    h = hex_colour.lstrip("#")
    return np.array([int(h[i:i + 2], 16) / 255.0 for i in (0, 2, 4)], dtype=np.float32)


def blur(a, radius):
    """Gaussian blur of a float image (H, W) or (H, W, C), in float (Pillow's radius = sigma)."""
    if radius <= 0:
        return a
    sigma = (radius, radius) if a.ndim == 2 else (radius, radius, 0)
    return ndimage.gaussian_filter(a.astype(np.float32), sigma=sigma, mode="nearest")


def value_noise(w, h, cell, rng):
    gw, gh = w // cell + 3, h // cell + 3
    grid = rng.random((gh, gw)).astype(np.float32)
    im = Image.fromarray((grid * 255).astype(np.uint8)).resize((gw * cell, gh * cell), Image.BICUBIC)
    return np.asarray(im, dtype=np.float32)[:h, :w] / 255.0


def fbm(w, h, base, octaves, rng):
    total = np.zeros((h, w), np.float32)
    amp, norm, cell = 1.0, 0.0, base
    for _ in range(octaves):
        total += amp * value_noise(w, h, max(2, cell), rng)
        norm += amp
        amp *= 0.5
        cell //= 2
    return total / norm


# ----------------------------------------------------------------------------- backdrop
def fuzz(mask, rng, grain, strength=1.0):
    """Organic edges: the silhouette's soft edge thresholded against fine noise (needles, leaves)."""
    h, w = mask.shape
    soft = blur(mask, grain)
    noise = fbm(w, h, max(4, int(grain * 4)), 3, rng)
    return np.clip((soft - 0.5) * 3.2 + (noise - 0.5) * 2.2 * strength + 0.5, 0, 1)


def tree_layer(w, h, horizon, kind, count, height, rng, depth_blur=0.8, grain=2.5):
    """A silhouette mask (0..1) of a row of trees standing on y=horizon."""
    mask = Image.new("L", (w, h), 0)
    d = ImageDraw.Draw(mask)
    d.rectangle([0, horizon, w, h], fill=255)
    xs = np.sort(rng.random(count) * w * 1.1 - w * 0.05)
    for x in xs:
        th = height * (0.6 + 0.6 * rng.random())
        top = horizon - th
        k = kind if kind != "mixed" else ("pine" if rng.random() < 0.65 else "broad")
        if k == "pine":
            # Trunk, then drooping branch tiers drawn as fans of needled strokes.
            d.line([(x, top + th * 0.05), (x, horizon)], fill=255, width=max(1, int(th * 0.025)))
            tiers = int(9 + rng.random() * 6)
            half = th * (0.17 + 0.07 * rng.random())
            for i in range(tiers):
                f = (i + 1) / tiers
                y0 = top + f * th * 0.88
                reach = half * (0.12 + 0.88 * f ** 0.9) * (0.8 + 0.4 * rng.random())
                for side in (-1, 1):
                    for j in range(5):
                        r = reach * (0.55 + 0.45 * j / 4)
                        droop = th * (0.035 + 0.03 * rng.random()) * (0.4 + j / 4)
                        x1 = x + side * r
                        y1 = y0 + droop
                        d.line([(x, y0 - th * 0.012 * j), (x1, y1)], fill=255, width=max(1, int(th * (0.018 + 0.01 * (1 - f)))))
                    d.polygon([(x, y0 - th * 0.05), (x + side * reach * 0.9, y0 + th * 0.05), (x, y0 + th * 0.03)], fill=255)
        elif k == "broad":
            trunk = th * 0.035
            d.polygon([(x - trunk * 1.8, horizon), (x - trunk, top + th * 0.4), (x + trunk, top + th * 0.4), (x + trunk * 1.8, horizon)], fill=255)
            for _ in range(int(40 + rng.random() * 30)):
                r = th * (0.035 + 0.05 * rng.random())
                ang = rng.random() * 2 * math.pi
                rad = th * 0.28 * math.sqrt(rng.random())
                cx = x + math.cos(ang) * rad * 1.15
                cy = top + th * 0.32 + math.sin(ang) * rad * 0.9
                d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=255)
        else:  # dead: bare, twisted trunks with branches
            def branch(x0, y0, ang, length, width, depth):
                if depth == 0 or length < 4:
                    return
                bend = (rng.random() - 0.5) * 0.5
                xm = x0 + math.cos(ang + bend) * length * 0.5
                ym = y0 - math.sin(ang + bend) * length * 0.5
                x1 = x0 + math.cos(ang) * length
                y1 = y0 - math.sin(ang) * length
                d.line([(x0, y0), (xm, ym), (x1, y1)], fill=255, width=max(1, int(width)), joint="curve")
                for s in (-1, 1):
                    branch(x1, y1, ang + s * (0.3 + 0.45 * rng.random()), length * (0.6 + 0.17 * rng.random()), width * 0.6, depth - 1)
            # Roots flaring into the ground.
            for s in (-1, 1):
                d.line([(x, horizon - th * 0.08), (x + s * th * 0.12, horizon + 4)], fill=255, width=max(1, int(th * 0.03)))
            branch(x, horizon, math.pi / 2 + (rng.random() - 0.5) * 0.3, th * 0.4, th * 0.065, 7)
    m = np.asarray(mask, dtype=np.float32) / 255.0
    if kind != "dead":
        m = fuzz(m, rng, grain)
    return blur(m, depth_blur)


def scene(sp, cfg):
    w, h = SCENE
    rng = np.random.default_rng(cfg["seed"])
    y = np.linspace(0.0, 1.0, h, dtype=np.float32)[:, None]
    x = np.linspace(0.0, 1.0, w, dtype=np.float32)[None, :]
    top, horizon_colour = rgb(cfg["sky"][0]), rgb(cfg["sky"][1])
    t = np.clip(y / 0.62, 0, 1) ** 1.3
    img = top[None, None, :] * (1 - t[..., None]) + horizon_colour[None, None, :] * t[..., None]
    img = np.broadcast_to(img, (h, w, 3)).copy()
    lx, ly = cfg["light"]
    aspect = w / h
    dist = np.sqrt(((x - lx) * aspect) ** 2 + (y - ly) ** 2)
    light = rgb(cfg["light_colour"])
    # The light source: a soft disc and a wide halo (moon, low sun or a spirit light).
    img += light * (np.exp(-(dist / 0.05) ** 2) * 0.9 + np.exp(-(dist / 0.35) ** 2) * 0.35)[..., None]
    # Clouds lit near the light.
    clouds = fbm(w, h, 256, 5, rng)
    band = np.exp(-((y - 0.22) / 0.2) ** 2)
    cloud = np.clip((clouds - 0.48) * 2.4, 0, 1) * band
    img = img * (1 - cloud[..., None] * 0.35) + light * (cloud * np.exp(-(dist / 0.45) ** 2) * 0.35)[..., None]
    # God rays from the light.
    ang = np.arctan2(y - ly, (x - lx) * aspect)
    rays = value_noise(720, 4, 12, rng)[0]
    ray = rays[((ang + math.pi) / (2 * math.pi) * 719).astype(int)]
    ray = np.clip((ray - 0.45) * 2.2, 0, 1) * np.exp(-dist * 2.2) * (dist > 0.04)
    img += light * (ray * 0.22)[..., None]
    # Tree rows, far to near, each sunk into the fog of the next.
    fog = rgb(cfg["fog"])
    near = rgb(cfg["near"])
    # (horizon, trees, height, depth, focus blur, foliage grain)
    layers = [(0.58, 70, 0.30, 0.10, 3.5, 1.5), (0.65, 54, 0.38, 0.30, 2.6, 2.0), (0.73, 40, 0.48, 0.52, 1.6, 2.5),
              (0.84, 24, 0.64, 0.76, 1.0, 3.0), (0.99, 12, 0.90, 0.96, 5.0, 4.0)]
    kind = cfg["trees"]
    for horizon, count, height, depth, focus, grain in layers:
        mask = tree_layer(w, h, horizon * h, kind, count, height * h, rng, focus, grain)
        colour = fog * (1 - depth) + near * depth
        colour = colour * (1 + 0.6 * light * np.exp(-(dist / 0.5) ** 2)[..., None] * (1 - depth))
        img = img * (1 - mask[..., None]) + colour * mask[..., None]
        mist = fbm(w, h, 192, 4, rng)
        haze = np.clip((mist - 0.35) * 1.6, 0, 1) * np.exp(-((y - horizon + 0.02) / 0.06) ** 2) * (0.55 - depth * 0.4)
        img = img * (1 - haze[..., None]) + fog * haze[..., None]
    # The clearing where the creature stands: a lit patch and its ground.
    ground = rgb(cfg["ground"])
    gmask = np.clip((y - 0.80) / 0.06, 0, 1)
    img = img * (1 - gmask[..., None] * 0.6) + ground * (gmask * 0.6)[..., None]
    patch = np.exp(-(((x - 0.5) * aspect / 1.15) ** 2 + ((y - 0.9) / 0.10) ** 2) * 2.4)
    img += light * (patch * 0.16)[..., None]
    # Low mist rolling over the ground.
    low = fbm(w, h, 160, 5, rng)
    lowmist = np.clip((low - 0.4) * 1.8, 0, 1) * np.clip((y - 0.72) / 0.2, 0, 1) * 0.45
    img = img * (1 - lowmist[..., None]) + (fog * 0.8 + light * 0.1) * lowmist[..., None]
    # Motes: sparks, spores or fireflies in the creature's colour, a few out of focus.
    motes = np.zeros((h, w), np.float32)
    canvas = Image.new("F", (w, h), 0.0)
    dm = ImageDraw.Draw(canvas)
    for _ in range(90):
        mx, my = rng.random() * w, (0.15 + rng.random() * 0.85) * h
        r = 1.5 + rng.random() * 3.5 if rng.random() < 0.8 else 6 + rng.random() * 10
        dm.ellipse([mx - r, my - r, mx + r, my + r], fill=float(0.5 + rng.random() * 0.5) * (0.35 if r > 6 else 1.0))
    motes = blur(np.asarray(canvas, np.float32), 2.2)
    img += rgb(cfg["motes"]) * np.clip(motes, 0, 1)[..., None] * 1.1
    # Vignette and a fine grain.
    vig = np.clip(1.0 - 0.55 * (((x - 0.5) * 1.6) ** 2 + ((y - 0.55) * 1.4) ** 2), 0.25, 1.0)
    img *= vig[..., None]
    img += (rng.random((h, w, 1)).astype(np.float32) - 0.5) * 0.018
    return np.clip(img, 0, 1)


# ----------------------------------------------------------------------------- creature
def load_cut(sp):
    im = Image.open(os.path.join(SRC, sp + "_cut.png")).convert("RGBA")
    a = np.asarray(im, np.float32) / 255.0
    return a[:, :, :3].copy(), a[:, :, 3].copy()


def recolour_leaves(rgb_img, alpha):
    """Kornelom's concept leaves are pale grey outlines; in the night they read as paper. They
    become dark moss with a few amber leaves catching the light."""
    mx = rgb_img.max(axis=2)
    mn = rgb_img.min(axis=2)
    sat = (mx - mn) / np.maximum(mx, 1e-4)
    leaf = np.clip((0.16 - sat) / 0.08, 0, 1) * np.clip((mx - 0.42) / 0.15, 0, 1)
    h = rgb_img.shape[0]
    leaf *= np.clip((0.62 * h - np.arange(h)[:, None]) / (0.08 * h), 0, 1)   # canopy only
    rng = np.random.default_rng(5)
    flecks = blur((rng.random(alpha.shape) > 0.993).astype(np.float32), 3) * 4
    moss = np.array([0.24, 0.29, 0.12], np.float32) * (0.55 + 0.45 * rgb_img.mean(axis=2, keepdims=True))
    amber = np.array([1.0, 0.70, 0.28], np.float32)
    target = moss * (1 - np.clip(flecks, 0, 1)[..., None]) + amber * np.clip(flecks, 0, 1)[..., None]
    return rgb_img * (1 - leaf[..., None]) + target * leaf[..., None]


def fill_leaves(rgb_img, alpha):
    """The concept draws the oak's leaves as hollow outlines: their small enclosed holes in the
    canopy are filled with dark moss (shaded, a few amber), so the crown reads as foliage."""
    h, w = alpha.shape
    solid = alpha > 0.45
    filled = ndimage.binary_fill_holes(solid)
    holes = filled & ~solid
    labels, count = ndimage.label(holes)
    sizes = ndimage.sum(holes, labels, index=np.arange(1, count + 1))
    keep = np.zeros(count + 1, bool)
    keep[1:] = sizes < 900
    leaf_holes = keep[labels]
    leaf_holes &= (np.arange(h)[:, None] < 0.66 * h)
    rng = np.random.default_rng(9)
    tone = blur(rng.random((h, w)).astype(np.float32), 6)
    moss = np.array([0.20, 0.25, 0.10], np.float32)[None, None, :] * (0.7 + 0.8 * tone[..., None])
    shade = np.clip(1 - ndimage.distance_transform_edt(leaf_holes) / 6.0, 0.55, 1.0)
    fill = moss * shade[..., None]
    a2 = np.where(leaf_holes, 1.0, alpha).astype(np.float32)
    soft = blur(a2, 0.6)
    a2 = np.maximum(alpha, np.minimum(soft, a2))
    out = np.where(leaf_holes[..., None], fill, rgb_img)
    return out.astype(np.float32), a2


def beast(sp, cfg):
    col, a = load_cut(sp)
    if sp == "kornelom":
        col = recolour_leaves(col, a)
        col, a = fill_leaves(col, a)
    h, w = a.shape
    ys, xs = np.where(a > 0.5)
    top, bottom = ys.min(), ys.max()
    # Grade into the night: a little darker and denser, the colour pulled toward the scene's light.
    light = rgb(cfg["light_colour"])
    col = np.clip(col * cfg["grade"], 0, 1)
    col = col ** 1.08
    col = col * (0.86 + 0.14 * light)
    # Feet in shadow, the back in the light.
    yy = (np.arange(h, dtype=np.float32)[:, None] - top) / max(1, bottom - top)
    col *= (1.08 - 0.42 * np.clip((yy - 0.55) / 0.45, 0, 1) ** 1.2)[..., None]
    # Rim light from the scene's light (upper left or right, behind the creature).
    lx = -0.75 if cfg["light"][0] < 0.5 else 0.75
    ldir = np.array([lx, -0.66], np.float32)
    ldir /= np.linalg.norm(ldir)
    soft = blur(a, 5)
    gy, gx = np.gradient(soft)
    norm = np.sqrt(gx * gx + gy * gy) + 1e-5
    nx, ny = -gx / norm, -gy / norm
    facing = np.clip(nx * ldir[0] + ny * ldir[1], 0, 1) ** 1.4
    band = np.clip((a - blur(a, 9)) * 3.0, 0, 1) + np.clip((1 - blur(a, 3)) * a * 1.5, 0, 1) * 0.6
    rim = np.clip(facing * band, 0, 1)
    rim_colour = rgb(cfg["rim"])
    col = 1 - (1 - col) * (1 - rim_colour * rim[..., None] * 0.95)   # screen
    # A faint cool fill on the shadow side keeps the silhouette readable.
    shadow_side = np.clip(-(nx * ldir[0] + ny * ldir[1]), 0, 1) * band
    col = col + rgb(cfg["fog"]) * shadow_side[..., None] * 0.18
    # Eyes (or Kornelom's maw) burning.
    yy2, xx2 = np.mgrid[0:h, 0:w].astype(np.float32)
    pad = 0
    glow = np.zeros((h, w), np.float32)
    for (ex, ey), r in cfg["eyes"]:
        d2 = ((xx2 - ex) ** 2 + (yy2 - ey) ** 2) / (r * r)
        glow += np.exp(-d2 * 1.6) * 0.9 + np.exp(-d2 * 0.08) * 0.22
    eye = rgb(cfg["eye_colour"])
    col = col + eye * glow[..., None] * a[..., None] * 0.85 + np.clip(glow - 0.75, 0, 1)[..., None] * 0.5
    # Ambient: the scene's fog colour creeps into the mid-tones away from the light.
    away = np.clip(1 - facing * 1.5, 0, 1) * a
    col = col * (1 - 0.12 * away[..., None]) + rgb(cfg["fog"]) * (0.05 * away)[..., None]
    # A soft contact shadow under the feet, so the creature stands in the clearing.
    shadow = np.zeros_like(a)
    cx = (xs.min() + xs.max()) / 2
    sw, sh = (xs.max() - xs.min()) * 0.5, max(8.0, (bottom - top) * 0.045)
    shadow = np.exp(-(((xx2 - cx) / sw) ** 2 + ((yy2 - bottom + sh * 0.3) / sh) ** 2) * 2.2) * 0.72
    out_a = a + shadow * (1 - a)
    col = col * (a / np.maximum(out_a, 1e-4))[..., None]
    out = np.dstack([np.clip(col, 0, 1), out_a])
    # The eye glow spills just past the silhouette as light, not as body.
    spill = np.clip(glow * 0.5 - a, 0, 1) * 0.0
    out[:, :, 3] = np.clip(out[:, :, 3] + spill, 0, 1)
    halo = np.clip(blur(a, 26) * 1.6, 0, 1) * (1 - a * 0.0)
    bbox = (max(0, xs.min() - 60), max(0, top - 60), min(w, xs.max() + 60), min(h, bottom + 60))
    return out, halo, bbox


def to_image(arr):
    return Image.fromarray(np.clip(arr * 255.0 + 0.5, 0, 255).astype(np.uint8))


def save(img, name, quality=88, lossless=False):
    path = os.path.join(OUT, name)
    img.save(path, "WEBP", quality=quality, method=6, lossless=lossless)
    return path


# ----------------------------------------------------------------------------- items
def gem(colour_a, colour_b, glow, size=320, seed=0):
    """A faceted crystal on transparency: polygon facets with light and dark planes and a glow."""
    rng = np.random.default_rng(seed)
    im = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    halo = Image.new("L", (size, size), 0)
    ImageDraw.Draw(halo).ellipse([size * 0.12, size * 0.12, size * 0.88, size * 0.88], fill=170)
    halo = halo.filter(ImageFilter.GaussianBlur(size * 0.12))
    g = rgb(glow)
    glow_layer = Image.new("RGBA", (size, size), tuple(int(c * 255) for c in g) + (0,))
    glow_layer.putalpha(halo)
    im.alpha_composite(glow_layer)
    cx, cy = size * 0.5, size * 0.52
    hgt, wid = size * 0.36, size * 0.2
    top = (cx, cy - hgt)
    bottom = (cx, cy + hgt * 0.95)
    ring = [(cx - wid, cy - hgt * 0.25), (cx - wid * 0.35, cy - hgt * 0.38), (cx + wid * 0.35, cy - hgt * 0.38), (cx + wid, cy - hgt * 0.25),
            (cx + wid * 0.55, cy + hgt * 0.1), (cx - wid * 0.55, cy + hgt * 0.1)]
    a, b = rgb(colour_a), rgb(colour_b)
    d = ImageDraw.Draw(im)
    facets = [
        ([top, ring[0], ring[1]], 0.95), ([top, ring[1], ring[2]], 1.15), ([top, ring[2], ring[3]], 0.8),
        ([ring[0], ring[5], bottom], 0.55), ([ring[0], ring[1], ring[5]], 0.85), ([ring[1], ring[2], ring[4], ring[5]], 1.0),
        ([ring[2], ring[3], ring[4]], 0.7), ([ring[3], ring[4], bottom], 0.45), ([ring[5], ring[4], bottom], 0.62),
    ]
    for poly, shade in facets:
        c = np.clip(a * shade + b * (1.2 - shade) * 0.5, 0, 1)
        d.polygon(poly, fill=tuple(int(v * 255) for v in c) + (255,))
    for p, q in [(top, ring[1]), (top, ring[2]), (ring[1], ring[5]), (ring[2], ring[4])]:
        d.line([p, q], fill=(255, 255, 255, 120), width=max(1, size // 160))
    # Two small companion shards.
    for sx, sh, s in [(-0.26, 0.55, 0.42), (0.27, 0.6, 0.36)]:
        bx, by = cx + sx * size, cy + hgt * 0.75
        tip = (bx + sx * size * 0.15, by - hgt * sh)
        d.polygon([(bx - wid * s, by), tip, (bx + wid * s, by)], fill=tuple(int(v * 255) for v in np.clip(a * 0.8, 0, 1)) + (255,))
        d.polygon([(bx, by), tip, (bx + wid * s, by)], fill=tuple(int(v * 255) for v in np.clip(a * 1.1 + 0.08, 0, 1)) + (255,))
    spark = Image.new("L", (size, size), 0)
    ds = ImageDraw.Draw(spark)
    ds.ellipse([cx - wid * 0.5 - 6, cy - hgt * 0.5 - 6, cx - wid * 0.5 + 6, cy - hgt * 0.5 + 6], fill=255)
    spark = spark.filter(ImageFilter.GaussianBlur(5))
    white = Image.new("RGBA", (size, size), (255, 255, 255, 0))
    white.putalpha(spark)
    im.alpha_composite(white)
    return im


def crop_item(sp, box, size=320):
    """A piece of the creature's own art as an item (a paw with its claws, a tusk, the antlers)."""
    im = Image.open(os.path.join(SRC, sp + "_cut.png")).convert("RGBA")
    piece = im.crop(box)
    if sp == "tenerys":
        # The far paw's claw tip pokes into the corner of the near paw's crop.
        ImageDraw.Draw(piece).rectangle([218, 0, piece.width, 62], fill=(0, 0, 0, 0))
    return on_tile(piece, size)


def on_tile(piece, size=320, fill=0.86):
    piece = piece.copy()
    piece.thumbnail((int(size * fill), int(size * fill)), Image.LANCZOS)
    out = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    shadow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    sh = piece.split()[3].point(lambda v: v * 0.55)
    shadow.paste((0, 0, 0, 255), ((size - piece.width) // 2 + 6, (size - piece.height) // 2 + 8), sh)
    out.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(6)))
    out.alpha_composite(piece, ((size - piece.width) // 2, (size - piece.height) // 2))
    return out


PELT = [(0.54, 0.03), (0.58, 0.12), (0.60, 0.21), (0.80, 0.15), (0.95, 0.20), (0.93, 0.27), (0.78, 0.33), (0.68, 0.38),
        (0.70, 0.52), (0.71, 0.64), (0.86, 0.70), (0.97, 0.80), (0.90, 0.85), (0.74, 0.82), (0.62, 0.84), (0.56, 0.93), (0.51, 0.99)]
SLAB = [(0.18, 0.12), (0.46, 0.05), (0.74, 0.08), (0.90, 0.22), (0.94, 0.48), (0.86, 0.78), (0.62, 0.94), (0.34, 0.92),
        (0.12, 0.76), (0.06, 0.46)]


def hide(sp, texture_box, size=320, seed=0):
    """A stretched pelt (Kornelom: a slab of bark) cut from the creature's own fur or bark."""
    rng = np.random.default_rng(seed)
    w = h = size
    if sp == "kornelom":
        tex = Image.fromarray((np.clip(bark_texture(w, h, 11, along_x=False), 0, 1) * 255).astype(np.uint8))
    else:
        tex = Image.open(os.path.join(SRC, sp + "_cut.png")).convert("RGB").crop(texture_box).resize((w, h), Image.LANCZOS)
    if sp == "kornelom":
        outline = [(x * w, y * h) for x, y in SLAB]
    else:
        right = [(x * w, y * h) for x, y in PELT]
        left = [((1 - x) * w, y * h) for x, y in reversed(PELT)]
        outline = right + left
    # A slightly ragged edge.
    ragged = []
    for i, (x, y) in enumerate(outline):
        j = outline[(i + 1) % len(outline)]
        for t in np.linspace(0, 1, 6, endpoint=False):
            px, py = x + (j[0] - x) * t, y + (j[1] - y) * t
            ragged.append((px + (rng.random() - 0.5) * size * 0.012, py + (rng.random() - 0.5) * size * 0.012))
    mask = Image.new("L", (w, h), 0)
    ImageDraw.Draw(mask).polygon(ragged, fill=255)
    mask = mask.filter(ImageFilter.GaussianBlur(1.2))
    m = np.asarray(mask, np.float32) / 255.0
    col = np.asarray(tex, np.float32) / 255.0
    # Edges curl into shadow; the top left catches the light.
    inner = ndimage.distance_transform_edt(m > 0.5)
    edge = np.clip(1 - inner / (size * 0.06), 0, 1)
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    light = 1.08 - 0.28 * ((xx / w + yy / h) * 0.5)
    col = col * light[..., None] * (1 - 0.45 * edge[..., None])
    out = Image.fromarray(np.dstack([np.clip(col, 0, 1) * 255, m * 255]).astype(np.uint8), "RGBA")
    return on_tile(out, size, 0.9)


def bark_texture(w, h, seed, along_x=True):
    """Furrowed oak bark with moss, in the tones of Kornelom's trunk."""
    rng = np.random.default_rng(seed)
    n = fbm(w if along_x else w * 4, h * 4 if along_x else h, 32, 4, rng)
    n = np.asarray(Image.fromarray((n * 255).astype(np.uint8)).resize((w, h), Image.BICUBIC), np.float32) / 255.0
    furrow = np.clip((n - 0.35) * 2.2, 0, 1)
    base = np.array([0.46, 0.36, 0.22], np.float32)
    dark = np.array([0.16, 0.12, 0.07], np.float32)
    col = dark * (1 - furrow[..., None]) + base * furrow[..., None]
    moss = np.clip((fbm(w, h, 48, 3, rng) - 0.58) * 4, 0, 1)
    col = col * (1 - moss[..., None] * 0.6) + np.array([0.36, 0.40, 0.16], np.float32) * moss[..., None] * 0.6
    return col


def heartwood(size=320):
    """A cut log of the old oak: bark from Kornelom's trunk, ring grain and a glowing amber heart."""
    w = h = size
    canvas = np.zeros((h, w, 4), np.float32)
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    # The log's side: a horizontal cylinder from the left to the end face on the right.
    cx, cy, rx, ry = w * 0.66, h * 0.5, w * 0.17, h * 0.3
    body = (xx > w * 0.14) & (xx < cx) & (np.abs(yy - cy) < ry)
    tex = bark_texture(w, h, 7, along_x=True)
    shade = 0.55 + 0.5 * np.cos(np.clip((yy - cy) / ry, -1, 1) * math.pi * 0.5) - 0.15 * ((yy - cy) / ry > 0.3)
    side = tex * shade[..., None]
    canvas[body, :3] = side[body]
    canvas[body, 3] = 1.0
    back = ((xx - w * 0.14) / (rx * 0.9)) ** 2 + ((yy - cy) / ry) ** 2 <= 1.0
    canvas[back & ~body, :3] = side[back & ~body] * 0.8
    canvas[back, 3] = 1.0
    # The end face: rings, cracks, and the heart glowing amber.
    face = ((xx - cx) / rx) ** 2 + ((yy - cy) / ry) ** 2
    disk = face <= 1.0
    r = np.sqrt(face)
    rng = np.random.default_rng(3)
    wobble = blur(rng.random((h, w)).astype(np.float32), 4) * 0.08
    rings = 0.5 + 0.5 * np.cos((r + wobble) * 46.0)
    wood = np.array([0.62, 0.42, 0.22], np.float32) * (0.72 + 0.28 * rings[..., None])
    wood = wood * (0.85 + 0.3 * (1 - r))[..., None]
    heart = np.exp(-(r / 0.38) ** 2)
    amber = np.array([1.0, 0.66, 0.2], np.float32)
    wood = wood * (1 - heart[..., None] * 0.7) + amber * heart[..., None] * 1.2
    rim = np.clip((r - 0.88) / 0.12, 0, 1)
    wood = wood * (1 - rim[..., None]) + tex * 0.55 * rim[..., None]
    canvas[disk, :3] = wood[disk]
    canvas[disk, 3] = 1.0
    glow = blur(heart * disk, 12) * 0.9
    glow_rgb = amber * glow[..., None]
    rgb_out = canvas[:, :, :3] * canvas[:, :, 3:4] + glow_rgb * (1 - canvas[:, :, 3:4])
    alpha = np.clip(canvas[:, :, 3] + glow * 0.8, 0, 1)
    rgb_out = rgb_out / np.maximum(alpha, 1e-4)[..., None] * (alpha > 0)[..., None]
    img = Image.fromarray(np.dstack([np.clip(rgb_out, 0, 1) * 255, alpha * 255]).astype(np.uint8), "RGBA")
    return on_tile(img, size, 0.95)


ITEMS = {
    "item_claws": ("tenerys", (1080, 792, 1332, 948)),
    "item_bones": ("kamneklyk", (1380, 330, 1525, 615)),
    "item_antlers": ("velkor", (770, 5, 1395, 250)),
}
HIDES = {
    "item_hide_tenerys": ("tenerys", (620, 300, 900, 520)),
    "item_hide_kamneklyk": ("kamneklyk", (420, 600, 640, 820)),
    "item_hide_velkor": ("velkor", (640, 520, 860, 740)),
    "item_hide_kornelom": ("kornelom", (300, 470, 430, 600)),
}
CRYSTALS = {
    "item_crystal_dusk": ("#6f7dff", "#c38bff", "#8d7bff"),
    "item_crystal_forest": ("#38e07a", "#b9ff6a", "#4dff8e"),
    "item_crystal_stone": ("#d79a52", "#ffe1a0", "#ffb25a"),
}


def main():
    preview = None
    if "--preview" in sys.argv:
        preview = sys.argv[sys.argv.index("--preview") + 1]
        os.makedirs(preview, exist_ok=True)
    os.makedirs(OUT, exist_ok=True)
    for sp, cfg in SPECIES.items():
        back = scene(sp, cfg)
        back_img = to_image(back).resize((SCENE[0] // 2, SCENE[1] // 2), Image.LANCZOS)
        save(back_img, sp + "_scene.webp", 90)
        body, halo, bbox = beast(sp, cfg)
        body_img = to_image(body).crop(bbox)
        halo_img = Image.fromarray(np.clip(halo * 255, 0, 255).astype(np.uint8)).crop(bbox)
        scale = BEAST_MAX / max(body_img.size)
        size = (round(body_img.width * scale), round(body_img.height * scale))
        body_img = body_img.resize(size, Image.LANCZOS)
        halo_img = halo_img.resize(size, Image.LANCZOS)
        save(body_img, sp + "_beast.webp", 92)
        white = Image.new("RGBA", size, (255, 255, 255, 0))
        white.putalpha(halo_img)
        save(white, sp + "_glow.webp", 85)
        # Head badge: the head over a piece of its scene.
        hx0, hy0, hx1, hy1 = cfg["head"]
        head = to_image(body).crop((hx0, hy0, hx1, hy1)).resize((256, 256), Image.LANCZOS)
        bg = back_img.resize((683, 256), Image.LANCZOS).crop((214, 0, 470, 256)).convert("RGBA")
        bg.alpha_composite(head)
        save(bg.convert("RGB"), sp + "_head.webp", 90)
        print("creature", sp, "scene", back_img.size, "beast", size, "bbox", bbox)
        if preview:
            card = back_img.convert("RGBA").copy()
            fit = body_img.copy()
            fit.thumbnail((int(card.width * 0.92), int(card.height * 1.45)), Image.LANCZOS)
            canvas = Image.new("RGBA", (card.width, card.height + 260), (0, 0, 0, 0))
            canvas.paste(card, (0, 260))
            glow = Image.new("RGBA", fit.size, tuple(int(c * 255) for c in rgb(cfg["rim"])) + (0,))
            glow.putalpha(halo_img.resize(fit.size).point(lambda v: v * 0.45))
            pos = ((card.width - fit.width) // 2, 260 + int(card.height * 0.93) - fit.height)
            canvas.alpha_composite(glow, pos)
            canvas.alpha_composite(fit, pos)
            out = Image.new("RGB", canvas.size, (226, 216, 196))
            out.paste(canvas, (0, 0), canvas)
            out.save(os.path.join(preview, sp + "_card.jpg"), quality=90)
    for name, (sp, box) in ITEMS.items():
        save(crop_item(sp, box), name + ".webp", 90)
    for name, (sp, box) in HIDES.items():
        save(hide(sp, box, seed=len(name)), name + ".webp", 90)
    save(heartwood(), "item_heartwood.webp", 90)
    for i, (name, (a, b, g)) in enumerate(CRYSTALS.items()):
        save(gem(a, b, g, seed=i), name + ".webp", 90)
    print("written to", OUT)


if __name__ == "__main__":
    main()
