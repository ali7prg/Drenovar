"""Bake periodic height fields for DRENOVAR. Requires numpy, scipy and Pillow.

All three channels come from the same relief. Tile widths in metres are selected
by WeatheredSurfaces. Bake offline, never in the game loop.
"""
from pathlib import Path
import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter, map_coordinates

ROOT = Path(__file__).resolve().parents[1] / "project/assets/city/surfaces"
ROOT.mkdir(exist_ok=True)
rng = np.random.default_rng(10736)
N = 512
y, x = np.mgrid[:N, :N] / N
tau = np.pi * 2


def signal(rows, cols=None):
    lattice = rng.normal(size=(rows, cols or rows))
    a = map_coordinates(lattice, (y * rows, x * (cols or rows)), mode="grid-wrap")
    return (a - a.mean()) / a.std()


def blur(a, sigma):
    return gaussian_filter(a, sigma, mode="wrap")


def ramp(a):
    t = np.clip(a, 0, 1)
    return t * t * (3 - 2 * t)


def bake(name, rgb, h, rough, metal=0):
    # h is in texels, +Y is up in tangent space. Central differences wrap
    # at both seams. Multi-radius cavity estimate darkens recesses only.
    dx, dy = [(np.roll(h, -1, axis=i) - np.roll(h, 1, axis=i)) / 2 for i in (1, 0)]
    n = np.stack((-dx, dy, np.ones_like(dx)), axis=2)
    n /= np.linalg.norm(n, axis=2, keepdims=True)
    ao = np.exp(-sum(np.maximum(blur(h, s) - h, 0) * w for s, w in [(1.4, .32), (6, .17), (21, .06)]))
    orm = np.stack((ao, np.clip(rough, .14, 1), np.full_like(h, metal)), axis=2)
    for key, values in [('albedo', rgb), ('normal', n * .5 + .5), ('orm', orm)]:
        pixels = np.rint(np.clip(values, 0, 1) * 255).astype(np.uint8)
        Image.fromarray(pixels).save(ROOT / f"{name}-{key}.png")


def tint(col, value):
    return np.array(col) * value[..., None]


# Shared scales from weathering through mineral grit to pores.
grit = signal(90) * .48 + signal(195) * .35 + signal(512) * .28
cloud = signal(4) * .5 + signal(10) * .35 + signal(23) * .26 + signal(48) * .2
pores = ramp((grit - .81) * 2)
weather = ramp(cloud - .05)


def courses(name, rows, cols, col, slate=False):
    # Each course has a separate bond offset, widths and face wear.
    warp = (.15 if slate else .45) * (cloud + .55 * grit)
    v = rows * y + warp * .08
    row = np.floor(v).astype(int) % rows
    u = cols * x + row * .5 + rng.uniform(-.13, .13, rows)[row] + warp * .12
    u += np.sin(u * tau / cols * 2) * (.10 if slate else .21)
    face = rng.normal(size=(rows, cols))[row, np.floor(u).astype(int) % cols]
    dx = np.abs(u % 1 - .5)
    dy = np.abs(v % 1 - .5)
    rim = .5 - (dx ** 7 + dy ** 7) ** (1 / 7)
    chip = ramp((cloud + grit - .62) * 2) * ramp((.15 - rim) * 9)
    joint = ramp((rim - .009 - .041 * chip) * (24 if slate else 15))
    h = joint * (3.4 + .42 * face + (.85 * (v % 1) if slate else .7 * cloud))
    h += .38 * grit + .4 * cloud - .85 * chip - .4 * pores
    shade = 1 + .112 * face + .085 * cloud + .083 * grit - .12 * chip
    if slate:
        shade *= .80 + .25 * (v % 1)
    value = (.48 + .12 * grit) * (1 - joint) + joint * shade
    rgb = tint(col, value) + tint((-.06, -.034, -.01), weather)
    bake(name, rgb, h, .87 - .14 * joint + .075 * cloud + .14 * pores)


courses('ashlar', 8, 5, (.72, .71, .68))
courses('shakes', 10, 12, (.61, .49, .37), True)
courses('slate', 10, 12, (.58, .63, .67), True)
courses('tile', 10, 14, (.79, .48, .33), True)

# Split oak with annual rings deflected by knots and checks running along the grain.
along = signal(6, 70)
knots = np.zeros_like(y)
bend = np.zeros_like(y)
for cx, cy, r in rng.uniform([0, 0, .013], [1, 1, .038], (9, 3)):
    dx = ((x - cx + .5) % 1 - .5) / r
    dy = ((y - cy + .5) % 1 - .5) / (1.9 * r)
    d = np.hypot(dx, dy)
    bend += dx * np.exp(-.38 * d * d) * r
    knots += (.72 + .2 * np.cos(23 * d)) * ramp(1.35 - d)
u = x - bend + .006 * signal(3, 7) + .002 * along
grain = np.sin(tau * 64 * u + signal(5, 26))
fibre = signal(20, 260)
cracks = ramp((.11 - np.abs(np.cos(tau * 23 * u))) * 14) * ramp(along + .18)
tone = 1 + .065 * grain + .073 * fibre + .075 * cloud + .06 * grit - .52 * knots - .38 * cracks
bake('oak', tint((.68, .52, .38), tone) + tint((.01, .045, .06), weather),
     .17 * fibre + .28 * grain - 1.3 * cracks - .54 * knots + .17 * grit, .73 + .08 * cloud + .07 * fibre)
# Forge marks, fine scratches and rust. Oxides expose a rough dielectric layer.
rust = ramp((cloud + grit * .5 - .4) * 1.6)
cut = ramp((signal(200, 6) - 1.55) * 2)
bake('forge', tint((.86, .87, .88), 1 + .05 * cloud + .08 * grit - .15 * cut)
     + tint((.02, -.34, -.54), rust), signal(30) * .52 + grit * .14 - .31 * cut - .25 * pores,
     .39 + .07 * cloud + .08 * grit + .32 * rust, .94 - .83 * rust)
bake('lime', tint((.91, .88, .81), 1 + .048 * cloud + .046 * grit - .12 * pores),
     cloud * .46 + grit * .27 - .5 * pores, .85 + .06 * grit)
# RGBA noise field for large landscapes: sampled instead of per-pixel nested
# sine hashes. Independent scales and a sparse gravel height in alpha.
stones = ramp((signal(37) + .15 * grit - 1.1) * 2)
field = np.stack((signal(6), signal(17), signal(72) + .48 * grit, stones), axis=2)
field[:, :, :3] = .5 + field[:, :, :3] * .21
Image.fromarray(np.rint(np.clip(field, 0, 1) * 255).astype(np.uint8)).save(ROOT / 'terrain.png')

# Longitudinal, staggered bundles of reeds and frayed ends on thatched roofs.
bundle = signal(6, 39)
straw = signal(20, 343)
tufts = ramp((y * 7 + .09 * bundle) % 1 * 2.0)
bake('thatch', tint((.71, .62, .43), .77 + .19 * tufts + .06 * bundle + .104 * straw + .048 * cloud),
     .38 * straw + .68 * bundle + .7 * tufts + .1 * grit, .82 + .08 * grit)

# Loam with packed fines, tiny aggregate and eroded stones.
clod = signal(47)
stone = ramp((clod + .15 * grit - 1.13) * 2.5)
sand = .76 * signal(320) + .28 * signal(134)
soil = tint((.49, .40, .31), .94 + .12 * sand + .091 * cloud + .058 * clod - .16 * pores)
soil += tint((.06, .084, .11), stone) - tint((.09, .055, .03), weather)
bake('loam', soil, 1.45 * stone + .23 * sand + .12 * clod + .17 * cloud - .43 * pores,
     .84 - .11 * weather + .09 * grit - .06 * stone)

# Six metres of sward at ~6 mm / texel. Scatter radially from shared
# roots, taper towards the tips and wrap blades across all four edges.
N = 1024
y, x = np.mgrid[:N, :N] / N
grass = np.zeros_like(x)
dry_leaf = grass.copy()
root_y, root_x = rng.uniform(0, N, (2, 31500))
for k in range(7):
    angle = rng.uniform(0, tau, root_x.shape)
    length = rng.uniform(3, 14, root_x.shape)
    dry = rng.random(root_x.shape) < .12
    for t in np.linspace(.05, 1, 11):
        u = (root_x + length * t * np.cos(angle + .21 * t)).astype(int) % N
        v = (root_y + length * t * np.sin(angle + .21 * t)).astype(int) % N
        np.add.at(grass, (v, u), .26 + .55 * t)
        np.add.at(dry_leaf, (v[dry], u[dry]), .53 * t)
grass = np.minimum(blur(grass, .59), 3.4)
dry_leaf = np.minimum(blur(dry_leaf, .69), 1)
soil_patch = ramp((.71 * signal(7) + .4 * signal(27) + .29 * signal(62) - .74) * 1.13)
clumps = signal(71) * .48 + signal(26) * .54
stipple = signal(680)
leaf = tint((.258, .356, .184), .71 + grass * .24 + .123 * clumps + .057 * stipple)
leaf += tint((.29, .12, .051), dry_leaf)
mud = tint((.34, .282, .196), .78 + .14 * grass + .09 * stipple)
bake('sward', leaf + (mud - leaf) * soil_patch[..., None],
     (.57 * grass + .47 * clumps) * (1 - .7 * soil_patch) + .12 * stipple - .63 * soil_patch,
     .87 + .05 * stipple - .11 * soil_patch - .045 * grass)

# Plain weave and irregular dye depth. Warp and weft exchange height every crossing.
N = 512
y, x = np.mgrid[:N, :N] / N
warp = 65 * tau * x + .41 * signal(6)
weft = 62 * tau * y + .49 * signal(6)
interlace = np.cos(warp) * np.sin(weft)
linen = .24 * (np.cos(2 * warp) + np.cos(2 * weft)) + .39 * interlace + .17 * grit
bake('linen', tint((.94, .92, .9), .98 + .1 * linen + .052 * cloud - .084 * pores),
     linen + .25 * cloud, .91 + .056 * grit)
