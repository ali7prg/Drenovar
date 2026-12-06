#!/usr/bin/env python3
"""Battle effect textures for the creature fights (build 1035, round 2): small flipbook atlases and masks that
the pooled effect quads of src/battle_fx.gd play, so a hit looks like fire, dust and torn earth instead of flat
shapes. Deterministic (fixed seeds): running it again writes the same files.

  python3 godot/tools/battle_fx/make_fx_atlases.py godot/project/assets/fx

Writes (RGBA PNG, imported VRAM-compressed with mipmaps by texture_import_policy.py, directory "fx/"):
  fx_fire_4x4.png    512x512  16 frames of a fiery impact: white-hot core, yellow-orange flame tongues breaking
                              up in fbm turbulence, cooling to dark red at the edge. RGB colour, A density.
  fx_smoke_4x4.png   512x512  16 frames of a dust / smoke puff: billowing fbm cloud that swells and thins; RGB the
                              cloud lit from the scene's sun side (upper left on screen, the city camera looks from
                              +X+Z with the sun at -32 deg yaw, -48 deg pitch), A density.
  fx_streaks.png     512x128  two horizontal streaks, x along, y across: top half a ragged energy / claw streak
                              (A soft falloff, R hot core), bottom half a thin spark streak.
  fx_ground.png      512x256  two ground marks: left earth cracks running out from the centre (+X longest),
                              right three claw gouges along X. R: dark torn earth, G: hot / glowing core, A: mark.
"""
import os
import sys

import numpy as np
from PIL import Image


def value_noise(shape, cells, rng):
    """Smooth value noise on a grid of `cells` (bicubic-ish via smoothstep interpolation)."""
    h, w = shape
    grid = rng.random((cells + 2, cells + 2))
    y = np.linspace(0, cells, h, endpoint=False)
    x = np.linspace(0, cells, w, endpoint=False)
    yi, xi = np.floor(y).astype(int), np.floor(x).astype(int)
    yf, xf = y - yi, x - xi
    yf = yf * yf * (3 - 2 * yf)
    xf = xf * xf * (3 - 2 * xf)
    a = grid[yi][:, xi]
    b = grid[yi][:, xi + 1]
    c = grid[yi + 1][:, xi]
    d = grid[yi + 1][:, xi + 1]
    top = a + (b - a) * xf[None, :]
    bot = c + (d - c) * xf[None, :]
    return top + (bot - top) * yf[:, None]


def fbm(shape, base, octaves, rng, gain=0.5):
    total = np.zeros(shape)
    amp, norm = 1.0, 0.0
    for o in range(octaves):
        total += value_noise(shape, base * 2 ** o, rng) * amp
        norm += amp
        amp *= gain
    return total / norm


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / np.maximum(np.asarray(e1) - e0, 1e-6), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def ramp(t, stops):
    """Colour ramp: stops = [(pos, (r, g, b)), ...] for t in 0..1."""
    t = np.clip(t, 0.0, 1.0)
    out = np.zeros(t.shape + (3,))
    for (p0, c0), (p1, c1) in zip(stops[:-1], stops[1:]):
        m = (t >= p0) & (t <= p1)
        k = ((t - p0) / max(p1 - p0, 1e-6))[m][:, None]
        out[m] = np.array(c0) * (1 - k) + np.array(c1) * k
    return out


def polar(n):
    y, x = np.mgrid[0:n, 0:n]
    px = (x + 0.5) / n * 2 - 1
    py = (y + 0.5) / n * 2 - 1
    return px, py, np.sqrt(px * px + py * py), np.arctan2(py, px)


def warp_sample(field, px, py, n):
    """Samples `field` (n x n over -1..1) at the warped coordinates px, py (nearest, clamped)."""
    ix = np.clip(((px + 1) * 0.5 * n).astype(int), 0, n - 1)
    iy = np.clip(((py + 1) * 0.5 * n).astype(int), 0, n - 1)
    return field[iy, ix]


def fire_atlas(rng):
    n, cols = 128, 4
    px, py, r, a = polar(n)
    turb = fbm((n, n), 4, 5, rng)
    turb2 = fbm((n, n), 9, 4, rng)
    wx = fbm((n, n), 3, 3, rng) - 0.5
    wy = fbm((n, n), 3, 3, rng) - 0.5
    atlas = np.zeros((n * cols, n * cols, 4))
    for f in range(cols * cols):
        t = f / (cols * cols - 1)
        grow = 1 - (1 - t) ** 2.4
        radius = 0.22 + 0.7 * grow
        # domain-warped turbulence, pushed outward as the fire grows (flame tongues licking out)
        k = 0.55 + 0.6 * grow
        sx = px * (1 - 0.35 * grow) + wx * k
        sy = py * (1 - 0.35 * grow) + wy * k
        tq = warp_sample(turb, sx, sy, n) * 0.65 + warp_sample(turb2, sx * 1.3, sy * 1.3, n) * 0.35
        falloff = 1 - r / radius
        density = smoothstep(-0.05, 0.35, falloff + (tq - 0.5) * 0.9)
        # dissolve: the cooling fire breaks into wisps (a rising threshold on the turbulence)
        dissolve = smoothstep(0.25, 1.0, t)
        density *= smoothstep(dissolve * 0.8 - 0.05, dissolve * 0.8 + 0.12, tq + falloff * 0.25)
        heat = np.clip(falloff * (1.5 - 1.2 * t) + (tq - 0.5) * 0.7, 0, 1)
        colour = ramp(heat, [(0.0, (0.3, 0.03, 0.01)), (0.28, (0.8, 0.18, 0.02)), (0.5, (1.0, 0.5, 0.08)),
                             (0.75, (1.0, 0.82, 0.35)), (1.0, (1.0, 0.98, 0.9))])
        cell = np.dstack([colour, np.clip(density, 0, 1)])
        cy, cx = divmod(f, cols)
        atlas[cy * n:(cy + 1) * n, cx * n:(cx + 1) * n] = cell
    return atlas


def smoke_atlas(rng):
    n, cols = 128, 4
    px, py, r, a = polar(n)
    f1 = fbm((n, n), 4, 5, rng)
    f2 = fbm((n, n), 10, 3, rng)
    # a cauliflower cloud: soft blobs around the centre, each swelling at its own pace
    blobs = [((rng.random() - 0.5) * 0.8, (rng.random() - 0.4) * 0.55, 0.3 + 0.2 * rng.random(), 0.7 + 0.6 * rng.random())
             for _ in range(9)]
    light = np.array([-0.62, -0.55, 0.56])  # from the upper left, toward the viewer (screen: +x right, +y down)
    light /= np.linalg.norm(light)
    atlas = np.zeros((n * cols, n * cols, 4))
    for f in range(cols * cols):
        t = f / (cols * cols - 1)
        grow = 1 - (1 - t) ** 1.7
        height = np.zeros((n, n))
        for bx, by, br, speed in blobs:
            rad = br * (0.45 + 0.9 * grow ** (1 / speed))
            cx_, cy_ = bx * (0.6 + 0.6 * grow), by * (0.6 + 0.6 * grow) - 0.15 * grow
            d2 = ((px - cx_) ** 2 + (py - cy_) ** 2) / (rad * rad)
            height = np.maximum(height, np.sqrt(np.clip(1 - d2, 0, 1)))
        # wispy, eroded edges: the noise eats into the cloud's rim
        inside = height > 0
        height = height * (0.65 + 0.35 * f1) + (f2 - 0.5) * 0.22 * inside - (1 - height) * np.maximum(f1 - 0.3, 0) * 0.5
        height = np.clip(height, 0, 1)
        gy, gx = np.gradient(height * 5.0)
        normal = np.dstack([-gx, -gy, np.ones_like(gx)])
        normal /= np.linalg.norm(normal, axis=2, keepdims=True)
        lit = np.clip((normal * light).sum(axis=2), 0, 1)
        shade = 0.38 + 0.72 * lit
        thin = 1 - smoothstep(0.35, 1.0, t)
        density = smoothstep(0.0, 0.75, height) * (0.6 + 0.4 * f2) * thin * smoothstep(0.0, 0.08, t + 0.04)
        colour = np.dstack([shade, shade * 0.97, shade * 0.92])
        cell = np.dstack([np.clip(colour, 0, 1), np.clip(density, 0, 1)])
        cy, cx = divmod(f, cols)
        atlas[cy * n:(cy + 1) * n, cx * n:(cx + 1) * n] = cell
    return atlas


def streaks(rng):
    w, h = 512, 64
    out = np.zeros((h * 2, w, 4))
    y, x = np.mgrid[0:h, 0:w]
    u = (x + 0.5) / w
    v = (y + 0.5) / h * 2 - 1
    # energy / claw streak: thick in the middle, tapered ends, ragged edges, a hot core
    taper = np.sin(np.pi * np.clip(u, 0, 1)) ** 0.7
    rag = fbm((h, w), 8, 4, rng)
    width = 0.55 * taper * (0.75 + 0.5 * rag)
    falloff = np.exp(-(np.abs(v) / np.maximum(width, 1e-3)) ** 2 * 2.2)
    core = np.exp(-(np.abs(v) / np.maximum(width * 0.25, 1e-3)) ** 2 * 2.0) * taper
    fibres = 0.75 + 0.25 * fbm((h, w), 32, 2, rng)
    out[:h, :, 0] = np.clip(core * 1.2, 0, 1)
    out[:h, :, 1] = np.clip(core, 0, 1)
    out[:h, :, 2] = np.clip(core, 0, 1)
    out[:h, :, 3] = np.clip(falloff * fibres * taper ** 0.5, 0, 1)
    # spark streak: a thin bright line, hot at its head (u = 1), fading to the tail
    head = u ** 1.6
    line = np.exp(-(v / 0.14) ** 2) * head
    out[h:, :, 0] = np.clip(line * 1.4, 0, 1)
    out[h:, :, 1] = np.clip(line * 1.1, 0, 1)
    out[h:, :, 2] = np.clip(line * 0.8, 0, 1)
    out[h:, :, 3] = np.clip(np.exp(-(v / 0.32) ** 2) * head, 0, 1)
    return out


def ground_marks(rng):
    n = 256
    px, py, r, a = polar(n)
    out = np.zeros((n, n * 2, 4))
    # cracks: jagged lines out of the centre, most of them toward +X (the struck soldiers)
    cracks = np.zeros((n, n))
    glow = np.zeros((n, n))
    j = fbm((n, n), 10, 4, rng)
    for k in range(11):
        base = (rng.random() - 0.5) * (1.4 if k < 6 else 5.6)
        reach = 0.55 + 0.42 * rng.random()
        ang = base + (j - 0.5) * 0.9 * r + 0.18 * np.sin(r * (9 + 6 * rng.random()) + k)
        off = np.abs(np.sin(a - ang)) * r
        front = np.cos(a - ang) > 0
        width = 0.05 * (1 - np.clip(r / reach, 0, 1)) + 0.006
        inside = (r < reach) & front
        line = (1 - smoothstep(width * 0.4, width, off)) * inside
        cracks = np.maximum(cracks, line)
        glow = np.maximum(glow, (1 - smoothstep(0.0, width * 0.45, off)) * inside * (1 - r / reach))
        # a branch half way out
        if rng.random() < 0.7:
            b_ang = ang + (rng.random() - 0.5) * 1.6
            b_start = reach * (0.3 + 0.3 * rng.random())
            rr = r - b_start
            b_off = np.abs(np.sin(a - b_ang)) * r
            b_in = (rr > 0) & (rr < reach * 0.35) & (np.cos(a - b_ang) > 0)
            b_w = 0.02 * (1 - np.clip(rr / (reach * 0.35), 0, 1)) + 0.004
            cracks = np.maximum(cracks, (1 - smoothstep(b_w * 0.4, b_w, b_off)) * b_in)
    scorch = np.exp(-r * r * 10) * 0.65 * (0.7 + 0.3 * j)
    rubble = (fbm((n, n), 24, 2, rng) > 0.62) * np.exp(-r * r * 6) * 0.5
    mark = np.clip(np.maximum(np.maximum(cracks, scorch), rubble), 0, 1)
    out[:, :n, 0] = np.clip(cracks * 0.9 + scorch * 0.6 + rubble * 0.5, 0, 1)
    out[:, :n, 1] = np.clip(glow * 1.3, 0, 1)
    out[:, :n, 3] = mark
    # claw gouges: three torn furrows along X with a raised, lighter lip
    y, x = np.mgrid[0:n, 0:n]
    u = (x + 0.5) / n * 2 - 1
    v = (y + 0.5) / n * 2 - 1
    gouge = np.zeros((n, n))
    lip = np.zeros((n, n))
    wob = fbm((n, n), 12, 3, rng)
    for k in range(3):
        centre = (k - 1) * 0.34 + 0.1 * u * u + 0.05 * (wob - 0.5)
        span = np.clip((u + 0.92) / 1.84, 0, 1)
        width = 0.075 * np.sin(np.pi * span) ** 0.6 * (0.8 + 0.4 * wob)
        d = np.abs(v - centre)
        gouge = np.maximum(gouge, 1 - smoothstep(width * 0.35, width, d))
        lip = np.maximum(lip, (1 - smoothstep(width, width * 1.9, d)) * smoothstep(width * 0.6, width, d) * np.sin(np.pi * span))
    out[:, n:, 0] = np.clip(gouge, 0, 1)
    out[:, n:, 1] = np.clip(gouge * 0.85, 0, 1)
    out[:, n:, 2] = np.clip(lip, 0, 1)
    out[:, n:, 3] = np.clip(np.maximum(gouge, lip * 0.5), 0, 1)
    return out


def save(path, data):
    img = Image.fromarray((np.clip(data, 0, 1) * 255 + 0.5).astype(np.uint8), "RGBA")
    img.save(path, optimize=True)
    print("wrote", path, img.size)


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else "godot/project/assets/fx"
    os.makedirs(out, exist_ok=True)
    save(os.path.join(out, "fx_fire_4x4.png"), fire_atlas(np.random.default_rng(1035)))
    save(os.path.join(out, "fx_smoke_4x4.png"), smoke_atlas(np.random.default_rng(1036)))
    save(os.path.join(out, "fx_streaks.png"), streaks(np.random.default_rng(1037)))
    save(os.path.join(out, "fx_ground.png"), ground_marks(np.random.default_rng(1038)))


if __name__ == "__main__":
    main()
