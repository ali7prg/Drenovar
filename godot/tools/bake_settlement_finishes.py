"""Periodic material maps for settlement I–V. Run once with numpy, scipy and Pillow.

All lengths below are fractions of the tile. Heights are in texels. Albedo carries
pigment only. Normals, local occlusion and roughness use the same relief, before
Godot compresses the maps and builds the mip chains. No client-side generation.
"""

from pathlib import Path

import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter, map_coordinates

ROOT = Path(__file__).resolve().parents[1] / "project/assets/city/surfaces/settlement"
SIZE = 512
Y, X = np.mgrid[:SIZE, :SIZE] / SIZE
TAU = np.pi * 2


def field(rng, rows, columns=None):
    """A periodic, unit-variance field, also used to bend the fibres."""
    columns = columns or rows
    lattice = rng.standard_normal((rows, columns))
    value = map_coordinates(lattice, (Y * rows, X * columns), mode="grid-wrap")
    return (value - value.mean()) / value.std()


def smooth(t):
    t = np.clip(t, 0, 1)
    return t * t * (3 - 2 * t)


def paint(rgb, mask):
    return np.asarray(rgb) * mask[..., None]


def bake(name, rgb, h, rough):
    # +Y up. Derivatives and cavities wrap across both tile boundaries.
    dx, dy = [(np.roll(h, -1, axis=i) - np.roll(h, 1, axis=i)) / 2 for i in (1, 0)]
    normal = np.stack((-dx, dy, np.ones_like(h)), axis=2)
    normal /= np.linalg.norm(normal, axis=2, keepdims=True)
    cavity = sum(np.maximum(gaussian_filter(h, sigma, mode="wrap") - h, 0) * w
                 for sigma, w in [(1.4, .37), (5, .21), (18, .12)])
    orm = np.stack((np.exp(-cavity), np.clip(rough, .45, 1), np.zeros_like(h)), axis=2)
    for key, values in (("albedo", rgb), ("normal", normal * .5 + .5), ("orm", orm)):
        data = np.rint(np.clip(values, 0, 1) * 255).astype(np.uint8)
        Image.fromarray(data).save(ROOT / f"{name}-{key}.png")


def boards():
    """Nine hand-split boards in 2.4 m. Separate silvered edges, sapwood and heartwood."""
    rng = np.random.default_rng(103625)
    warp = field(rng, 4, 9)
    worn = field(rng, 6, 26)
    fibre = field(rng, 17, 273)
    grit = field(rng, 375)
    u = 9 * X + .12 * np.sin(TAU * X * 3) + .017 * warp + .006 * fibre
    board = np.floor(u).astype(int) % 9
    edge = np.minimum(u % 1, 1 - u % 1)
    face = smooth((edge - .009) / .038)
    knot = np.zeros_like(X)
    bend = np.zeros_like(X)
    for cx, cy, r in rng.uniform([0, 0, .009], [1, 1, .022], (12, 3)):
        dx = ((X - cx + .5) % 1 - .5) / r
        dy = ((Y - cy + .5) % 1 - .5) / (1.6 * r)
        radius = np.hypot(dx, dy)
        bend += dx * np.exp(-.35 * radius ** 2) * r
        knot += (.7 + .3 * np.cos(radius * 17)) * smooth(1.45 - radius)
    grain = X - bend + .009 * warp + .0015 * worn
    ring = np.sin(TAU * 71 * grain + .7 * field(rng, 3, 31))
    checks = smooth((field(rng, 5, 182) - 1.24) * 2.8) * smooth(worn + .5)
    silver = smooth(.8 * worn + .17 * grit + .3) * smooth(1.35 - 3.1 * edge)
    tone = (1 + .092 * rng.normal(size=9)[board] + .061 * ring + .078 * fibre
            + .045 * grit + .061 * worn - .44 * knot - .27 * checks - .38 * (1 - face))
    rgb = paint((.66, .52, .399), tone) + paint((-.03, .027, .091), silver)
    h = .24 * fibre + .09 * grit + .21 * ring - .55 * knot - 1.6 * checks + 2.55 * face
    bake("boards", rgb, h, .75 + .082 * silver + .054 * fibre + .044 * grit)


def reed():
    """Bundled reeds with curved stems, split tips and a few bleached stalks."""
    rng = np.random.default_rng(103626)
    sheaf = field(rng, 5, 27)
    dry = field(rng, 9, 53)
    stalk = field(rng, 18, 240)
    hair = field(rng, 52, 432)
    u = X + .013 * field(rng, 3, 8) + .0028 * sheaf + .00065 * stalk
    stem = .5 + .5 * np.cos(TAU * 170 * u)
    ends = (Y * 5 + .13 * sheaf + .08 * stalk) % 1
    tip = smooth(ends * 5)
    split = smooth((.21 - stem) * 5) * smooth(stalk + .42)
    bleach = smooth(.57 * dry + .41 * hair + .14 * sheaf)
    tone = (.92 + .1 * sheaf + .071 * stalk + .084 * hair + .12 * stem + .048 * dry
            - .27 * split - .16 * (1 - tip))
    rgb = paint((.78, .667, .427), tone) + paint((.051, .081, .147), bleach)
    h = .39 * stalk + .78 * sheaf + 1.02 * tip + .43 * stem - .62 * split + .1 * hair
    bake("reed", rgb, h, .84 + .055 * stalk + .038 * hair - .072 * stem)


def cleft():
    """Mineral weathering on individual roof pieces. The mesh already has the joints."""
    rng = np.random.default_rng(103627)
    dust = field(rng, 14)
    grit = field(rng, 265)
    chip = field(rng, 77)
    flake = .64 * field(rng, 31, 9) + .44 * field(rng, 72, 18)
    vein = np.sin(TAU * 9 * Y + .74 * field(rng, 7) + .61 * flake)
    ridge = smooth((vein - .66) * 3.5)
    scale = smooth((flake + .15 * grit) * 3)
    pits = smooth((chip + .44 * grit - 1.42) * 2.5)
    tone = (1 + .054 * dust + .065 * grit + .05 * chip + .067 * flake
            + .035 * ridge - .18 * pits)
    h = .25 * grit + .41 * chip + .61 * scale + .23 * ridge - .72 * pits + .5 * dust
    bake("cleft", paint((.71, .704, .697), tone), h, .74 + .06 * flake + .055 * grit + .08 * pits)


def limestone():
    """Small lime joints and chipped arrises, dark mineral grains, pale inclusions."""
    rng = np.random.default_rng(103628)
    worn = field(rng, 7)
    sift = field(rng, 39)
    grit = field(rng, 225)
    pores = smooth((grit + .41 * sift - 1.33) * 2.8)
    v = 8 * Y + .024 * worn + .009 * sift + .005 * grit
    row = np.floor(v).astype(int) % 8
    u = 5 * X + .5 * row + rng.uniform(-.14, .14, 8)[row]
    u += .156 * np.sin(TAU * u * .4) + .016 * sift + .008 * grit
    block = rng.normal(size=(8, 5))[row, np.floor(u).astype(int) % 5]
    dx = np.abs(u % 1 - .5)
    dy = np.abs(v % 1 - .5)
    edge = .5 - (dx ** 6 + dy ** 6) ** (1 / 6)
    chips = smooth((grit + sift + .5 * worn - .7) * .8) * smooth((.18 - edge) * 9)
    face = smooth((edge - .009 - .057 * chips) * 19)
    patina = smooth(.69 * worn + .27 * sift - .41)
    tone = (1 + .068 * block + .061 * worn + .074 * sift + .07 * grit - .17 * pores
            - .087 * chips - .22 * (1 - face))
    rgb = paint((.735, .724, .689), tone) + paint((-.062, -.025, -.083), patina)
    h = face * (2.41 + .31 * block) + .21 * grit + .45 * sift - .54 * pores - .61 * chips
    bake("limestone", rgb, h, .85 + .037 * worn + .041 * grit + .054 * pores - .067 * face)


def gneiss():
    """Folded mineral bands, interrupted fractures and patches of grey lichen."""
    rng = np.random.default_rng(103629)
    rock = field(rng, 5)
    flakes = field(rng, 39, 22)
    chips = field(rng, 84)
    grit = field(rng, 321)
    # Integer windings keep the strata periodic even where they bend or thin.
    fold = 2 * X + 4 * Y + .21 * field(rng, 3) + .064 * field(rng, 9)
    stratum = np.sin(TAU * fold + .27 * flakes)
    quartz = smooth((np.cos(TAU * 3 * fold + .46 * flakes) - .51 + .18 * chips) * 2.3)
    quartz *= smooth(.85 * stratum + .42 * rock + .16)
    fault = field(rng, 4, 7) + .08 * field(rng, 21) + .033 * chips
    crack = smooth(1 - 7.6 * np.abs(fault)) * smooth(.71 + field(rng, 5))
    pits = smooth((chips + .5 * grit - 1.51) * 3.1)
    lichen = smooth((field(rng, 6) + .39 * flakes + .21 * chips + .14 * grit - .99) * 2.3)
    tone = (1 + .069 * rock + .064 * flakes + .043 * chips + .061 * grit
            + .073 * stratum + .13 * quartz - .28 * crack - .15 * pits)
    rgb = paint((.682, .668, .637), tone) + paint((-.104, -.065, -.182), lichen)
    h = (1.23 * rock + .76 * stratum + .55 * flakes + .34 * chips + .17 * grit
         + .49 * quartz - 2.34 * crack - .63 * pits + .28 * lichen)
    rough = .81 + .058 * flakes + .045 * grit - .13 * quartz + .084 * lichen + .07 * crack
    bake("gneiss", rgb, h, rough)


if __name__ == "__main__":
    ROOT.mkdir(parents=True, exist_ok=True)
    for material in (boards, reed, cleft, limestone, gneiss):
        material()
