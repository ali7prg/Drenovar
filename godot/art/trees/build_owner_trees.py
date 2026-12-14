"""Game-ready versions of the owner's three Tripo trees (build 1035, «деревья как в Viking Rise»).

    python3 godot/art/trees/build_owner_trees.py --src <dir> [--out godot/project/assets/trees/owner]

<dir> holds the owner's GLBs as delivered (evergreen_tree_3d_model.glb, oak_tree_3d_model.glb,
green_leafy_tree_3d_model.glb, any prefix). The oak arrives meshopt-compressed: decode it first, e.g.
    npx @gltf-transform/cli dequantize <oak>.glb <dir>/oak_tree_3d_model.glb
Needs the `bpy` module (Blender 5.x as a Python module), numpy and Pillow. The 4096² originals stay
out of the repository; only these outputs are kept:

  owner_<species>.glb          four mesh nodes owner_<species>_LOD0..3 (no materials: the game
                               builds them), Y-up, origin at the trunk base, unit height
  owner_<species>_albedo.jpg   the Tripo atlas, padded past its UV islands, 2048²
  owner_cards.png              far cards (side view) and overview silhouettes (world camera tilt)
  owner_trees.json             triangles per LOD, crown shape, card / silhouette frames and the opaque
                               crop of each (the far quads are cut to it: less overdraw)

LODs (the Tripo atlas UVs are kept on every LOD):
  LOD0  ~6.5k triangles: collapse decimation of the mesh welded at 1e-5 (visually the original)
  LOD1  ~1.9k triangles: weld at ~2 % of the size, then collapse (the crown stays filled)
  LOD2  ~0.55k triangles: weld at ~4.5 %, then collapse (3D fallback where impostors are missing)
  LOD3  ~0.23k triangles: weld at ~7 %, then collapse (the world map's near view; its trees are 2–7 m)
The far look is the game's fixed-camera impostor (city) or the cards (world map).
The texture is not repainted: the islands' own colours are pushed outward into the empty atlas
(push-pull fill) so mipmaps and block compression do not bleed the dark background into the leaves.
"""

import argparse
import glob
import io
import json
import math
import os
import sys

import bpy  # noqa: E402  (bpy first: it provides bmesh and mathutils)
import bmesh
import mathutils
import numpy as np
from PIL import Image, ImageDraw

## Up axis: all three stand on glTF +Y (checked by rendering them: the oak's ±0.5 along glTF Z is the
## depth of its wide crown, its height is the Y extent −0.28…0.29 with the trunk at −Y). The oak is
## centred on its bounds instead of standing on y = 0: frame_of() puts every trunk base at the origin.
## A species that arrives lying down would get its rotation (degrees about Blender X) here.
UPRIGHT = {}
SPECIES = {
    # name: (file pattern, LOD targets [(weld, triangles)])
    "evergreen": ("*evergreen_tree_3d_model.glb", [(1e-5, 6500), (0.022, 1900), (0.045, 550), (0.07, 230)]),
    "oak": ("*oak_tree_3d_model.glb", [(1e-5, 6500), (0.022, 1900), (0.045, 550), (0.07, 230)]),
    "leafy": ("*green_leafy_tree_3d_model.glb", [(1e-5, 6500), (0.022, 1900), (0.045, 550), (0.07, 230)]),
}
TEXTURE_SIZE = 2048
CARD_PX = 512
WORLD_TILT = 0.88          # landscape.gd WORLD_CAMERA_TILT (world camera elevation, rad)


def log(*args):
    print("[owner-trees]", *args, flush=True)


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def import_mesh(path):
    bpy.ops.import_scene.gltf(filepath=path)
    objs = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    if len(objs) != 1:
        raise SystemExit("expected one mesh in %s, got %d" % (path, len(objs)))
    o = objs[0]
    bpy.context.view_layer.objects.active = o
    o.select_set(True)
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    image = None
    for slot in o.material_slots:
        if slot.material and slot.material.node_tree:
            for node in slot.material.node_tree.nodes:
                if node.type == "TEX_IMAGE" and node.image is not None:
                    image = node.image
    return o, image


def triangles(mesh):
    return sum(len(p.vertices) - 2 for p in mesh.polygons)


def weld(obj, dist):
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=dist)
    bmesh.ops.dissolve_degenerate(bm, dist=1e-7, edges=bm.edges)
    bmesh.ops.triangulate(bm, faces=bm.faces)
    bm.to_mesh(obj.data)
    bm.free()


def decimate(obj, target):
    n = triangles(obj.data)
    if n <= target:
        return
    m = obj.modifiers.new("decimate", "DECIMATE")
    m.decimate_type = "COLLAPSE"
    m.ratio = target / n
    m.use_collapse_triangulate = True
    bpy.ops.object.modifier_apply(modifier=m.name)


def make_lod(source_mesh, weld_dist, target):
    """Copy of the source mesh welded and collapsed to ~target triangles. The weld distance grows
    until the collapse can reach the target (Tripo meshes stall on open leaf plates)."""
    obj = bpy.context.view_layer.objects.active
    dist = weld_dist
    for attempt in range(8):
        obj.data = source_mesh.copy()
        weld(obj, dist)
        decimate(obj, target)
        got = triangles(obj.data)
        if got <= target * 1.08:
            return obj.data, dist
        dist *= 1.3
    return obj.data, dist


def mesh_arrays(mesh):
    co = np.empty(len(mesh.vertices) * 3, dtype=np.float64)
    mesh.vertices.foreach_get("co", co)
    return co.reshape(-1, 3)


def frame_of(mesh):
    """(base xy, zmin, height): trunk base = centroid of the lowest 2 % of the tree."""
    co = mesh_arrays(mesh)
    zmin, zmax = co[:, 2].min(), co[:, 2].max()
    height = zmax - zmin
    low = co[co[:, 2] < zmin + 0.02 * height]
    return low[:, :2].mean(axis=0), zmin, height


def normalise(mesh, base, zmin, height):
    m = mathutils.Matrix.Scale(1.0 / height, 4) @ mathutils.Matrix.Translation((-base[0], -base[1], -zmin))
    mesh.transform(m)
    for p in mesh.polygons:
        p.use_smooth = True


def crown_shape(mesh):
    """[crown base h0, top h1, radius, centre x, centre z] in game space (Y-up, unit height):
    the crown starts where the tree's horizontal spread exceeds 35 % of its widest spread; the
    radius is the 95th percentile distance of the crown vertices from the crown centre."""
    co = mesh_arrays(mesh)
    z = co[:, 2]
    bins = 40
    spread = []
    for i in range(bins):
        sel = co[(z >= i / bins) & (z < (i + 1) / bins)]
        spread.append(np.percentile(np.hypot(sel[:, 0], sel[:, 1]), 95) if len(sel) > 8 else 0.0)
    widest = max(spread)
    h0 = 0.0
    for i, s in enumerate(spread):
        if s > widest * 0.35:
            h0 = i / bins
            break
    crown = co[z >= h0]
    cx, cy = crown[:, 0].mean(), crown[:, 1].mean()
    radius = float(np.percentile(np.hypot(crown[:, 0] - cx, crown[:, 1] - cy), 95))
    # Blender (x, y, z) -> glTF / Godot (x, z, -y)
    return [round(h0, 4), round(float(z.max()), 4), round(radius, 4), round(float(cx), 4), round(float(-cy), 4)]


# ---------------------------------------------------------------------------------------- texture
def island_mask(meshes, size):
    mask = Image.new("L", (size, size), 0)
    draw = ImageDraw.Draw(mask)
    for mesh in meshes:
        uv = mesh.uv_layers.active.data
        for poly in mesh.polygons:
            pts = [(uv[i].uv[0] * size, (1.0 - uv[i].uv[1]) * size) for i in poly.loop_indices]
            draw.polygon(pts, fill=255, outline=255)
    return np.asarray(mask) > 0


def push_pull(rgb, mask):
    """Fills every texel outside the UV islands from the nearest island colours (pyramid push-pull)."""
    levels = []
    c = rgb.astype(np.float64) * mask[..., None]
    w = mask.astype(np.float64)
    while c.shape[0] > 1:
        levels.append((c, w))
        h, wd = c.shape[0] // 2, c.shape[1] // 2
        c = c[: h * 2, : wd * 2].reshape(h, 2, wd, 2, 3).sum(axis=(1, 3))
        w = w[: h * 2, : wd * 2].reshape(h, 2, wd, 2).sum(axis=(1, 3))
    filled = c / np.maximum(w, 1e-9)[..., None]
    for c_l, w_l in reversed(levels):
        up = filled.repeat(2, axis=0).repeat(2, axis=1)
        pad = ((0, max(0, c_l.shape[0] - up.shape[0])), (0, max(0, c_l.shape[1] - up.shape[1])), (0, 0))
        up = np.pad(up, pad, mode="edge")[: c_l.shape[0], : c_l.shape[1]]
        own = c_l / np.maximum(w_l, 1e-9)[..., None]
        known = (w_l > 0)[..., None]
        filled = np.where(known, own, up)
    out = np.where(mask[..., None], rgb.astype(np.float64), filled)
    return np.clip(out, 0, 255).astype(np.uint8)


def write_texture(image, meshes, path):
    # the GLB's own JPEG bytes (packed on import): no colour-space round trip through Blender
    source = Image.open(io.BytesIO(image.packed_file.data)).convert("RGB")
    rgb = np.asarray(source)
    mask = island_mask(meshes, source.size[0])
    padded = push_pull(rgb, mask)
    out = Image.fromarray(padded, "RGB").resize((TEXTURE_SIZE, TEXTURE_SIZE), Image.LANCZOS)
    out.save(path, quality=93, subsampling=0)
    return float(mask.mean())


# ---------------------------------------------------------------------------------------- cards
def emission_material(image):
    mat = bpy.data.materials.new("card")
    if mat.node_tree is None:
        mat.use_nodes = True
    nt = mat.node_tree
    for n in list(nt.nodes):
        nt.nodes.remove(n)
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = image
    em = nt.nodes.new("ShaderNodeEmission")
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    nt.links.new(tex.outputs["Color"], em.inputs["Color"])
    nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
    return mat


def render_view(obj, image, elevation, ortho, centre, path, px=CARD_PX):
    """Orthographic albedo render (emission = texture colour), transparent background. The camera
    looks from -Y (glTF +Z, the model's front) tilted down by `elevation`."""
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = 24
    sc.cycles.use_denoising = False
    sc.render.film_transparent = True
    sc.view_settings.view_transform = "Standard"
    sc.render.resolution_x = px
    sc.render.resolution_y = px
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGBA"
    obj.data.materials.clear()
    obj.data.materials.append(emission_material(image))
    cam_data = bpy.data.cameras.new("cam")
    cam_data.type = "ORTHO"
    cam_data.ortho_scale = ortho
    cam = bpy.data.objects.new("cam", cam_data)
    sc.collection.objects.link(cam)
    sc.camera = cam
    forward = mathutils.Vector((0.0, math.cos(elevation), -math.sin(elevation)))
    cam.location = mathutils.Vector(centre) - forward * 10.0
    cam.rotation_euler = forward.to_track_quat("-Z", "Y").to_euler()
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)
    bpy.data.objects.remove(cam)
    return cam, forward


def build(species, src, out, report):
    pattern, lods = SPECIES[species]
    files = sorted(glob.glob(os.path.join(src, pattern)))
    if not files:
        raise SystemExit("no source for %s (%s) in %s" % (species, pattern, src))
    reset()
    obj, image = import_mesh(files[0])
    if species in UPRIGHT:
        obj.data.transform(mathutils.Matrix.Rotation(math.radians(UPRIGHT[species]), 4, "X"))
    source = obj.data.copy()
    log(species, "source", files[0], triangles(source), "triangles, texture", image.size[:] if image else None)
    # Decimate in the delivered frame (largest extent 1.0 for all three), then normalise.
    base, zmin, height = frame_of(source)
    results = []
    for index, (dist, target) in enumerate(lods):
        mesh, used = make_lod(source, dist, target)
        mesh = mesh.copy()
        normalise(mesh, base, zmin, height)
        mesh.name = "owner_%s_LOD%d" % (species, index)
        results.append(mesh)
        log(species, "LOD%d" % index, triangles(mesh), "triangles (weld %.4f)" % used)
    # Export: one object per LOD, Blender Z-up -> glTF Y-up by the exporter.
    bpy.ops.object.select_all(action="DESELECT")
    bpy.data.objects.remove(obj)
    objects = []
    for mesh in results:
        o = bpy.data.objects.new(mesh.name, mesh)
        bpy.context.scene.collection.objects.link(o)
        o.select_set(True)
        objects.append(o)
    glb = os.path.join(out, "owner_%s.glb" % species)
    bpy.ops.export_scene.gltf(filepath=glb, export_format="GLB", use_selection=True, export_materials="NONE",
                              export_texcoords=True, export_normals=True, export_yup=True, export_apply=False)
    coverage = write_texture(image, results, os.path.join(out, "owner_%s_albedo.jpg" % species))
    lod0 = results[0]
    co = mesh_arrays(lod0)
    info = {
        "tris": [triangles(m) for m in results],
        "crown": crown_shape(lod0),
        # footprint of the unit-height tree in game space: x, z half extents round the trunk base
        "extent": [round(float(np.abs(co[:, 0]).max()), 4), round(float(np.abs(co[:, 1]).max()), 4)],
        "aabb": [[round(float(v), 4) for v in co.min(axis=0)], [round(float(v), 4) for v in co.max(axis=0)]],
        "atlasCoverage": round(coverage, 4),
        "source": os.path.basename(files[0]),
    }
    # Cards: side view (elevation 0) and the world camera's overview silhouette.
    for o in objects[1:]:
        bpy.data.objects.remove(o)
    card_obj = objects[0]
    reach = float(max(np.abs(co[:, 0]).max(), np.abs(co[:, 1]).max()))
    side = max(1.0, 2.0 * reach) * 1.04
    render_view(card_obj, image, 0.0, side, (0.0, 0.0, 0.5), os.path.join(out, "_card_%s.png" % species))
    # overview: frame the whole tree as seen from WORLD_TILT; the base projects at the anchor
    tilt = WORLD_TILT
    up = mathutils.Vector((0.0, math.sin(tilt), math.cos(tilt)))       # camera up in Blender space
    extent_v = [mathutils.Vector(v).dot(up) for v in co]
    lo, hi = min(extent_v), max(extent_v)
    size = max(hi - lo, 2.0 * reach) * 1.06
    centre_v = (lo + hi) * 0.5
    centre = up * centre_v
    render_view(card_obj, image, tilt, size, tuple(centre), os.path.join(out, "_top_%s.png" % species))
    # base (0,0,0) in the side card: camera centre at height 0.5 -> base at v = 0.5 + 0.5/side
    info["card"] = {"size": round(side, 4), "baseV": round(0.5 + 0.5 / side, 4)}
    info["top"] = {"size": round(size, 4), "anchor": [0.5, round(0.5 + centre_v / size, 4)]}
    report[species] = info


def pack_cards(out, names):
    """owner_cards.png: one row per species, [side card | overview silhouette], CARD_PX each."""
    sheet = Image.new("RGBA", (CARD_PX * 2, CARD_PX * len(names)), (0, 0, 0, 0))
    for row, name in enumerate(names):
        for col, prefix in enumerate(["_card_", "_top_"]):
            path = os.path.join(out, prefix + name + ".png")
            im = Image.open(path).convert("RGBA")
            sheet.paste(im, (col * CARD_PX, row * CARD_PX))
            os.remove(path)
    # colour bleed under transparent texels (mip halos): push-pull on the colour, alpha kept
    arr = np.asarray(sheet).copy()
    mask = arr[..., 3] > 8
    arr[..., :3] = push_pull(arr[..., :3], mask)
    Image.fromarray(arr, "RGBA").save(os.path.join(out, "owner_cards.png"), optimize=True)
    # opaque crop of every cell, [u0, u1, v0, v1] in the cell (0..1), 3 px margin
    crops = {}
    for row, name in enumerate(names):
        for col, key in enumerate(["card", "top"]):
            cell = mask[row * CARD_PX:(row + 1) * CARD_PX, col * CARD_PX:(col + 1) * CARD_PX]
            ys, xs = np.nonzero(cell)
            box = [max(0, xs.min() - 3), min(CARD_PX, xs.max() + 4), max(0, ys.min() - 3), min(CARD_PX, ys.max() + 4)]
            crops.setdefault(name, {})[key] = [round(float(v) / CARD_PX, 4) for v in box]
    return crops


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    parser = argparse.ArgumentParser()
    parser.add_argument("--src", required=True)
    parser.add_argument("--out", default=os.path.join(os.path.dirname(__file__), "../../project/assets/trees/owner"))
    parser.add_argument("--only", default="")
    args = parser.parse_args(argv)
    out = os.path.abspath(args.out)
    os.makedirs(out, exist_ok=True)
    meta_path = os.path.join(out, "owner_trees.json")
    report = {}
    if os.path.exists(meta_path):
        report = json.load(open(meta_path)).get("species", {})
    names = [n for n in SPECIES if not args.only or n in args.only.split(",")]
    for name in names:
        build(name, args.src, out, report)
    if set(SPECIES) <= set(report) and all(os.path.exists(os.path.join(out, "_card_%s.png" % n)) for n in SPECIES):
        crops = pack_cards(out, list(SPECIES))
        for name in crops:
            for key in crops[name]:
                report[name][key]["crop"] = crops[name][key]
    json.dump({"format": "drenovar-owner-trees-v1", "unitHeight": 1.0, "textureSize": TEXTURE_SIZE,
               "cardPixels": CARD_PX, "worldTilt": WORLD_TILT, "rows": list(SPECIES), "species": report},
              open(meta_path, "w"), indent=1)
    log("wrote", meta_path)


if __name__ == "__main__":
    main()
