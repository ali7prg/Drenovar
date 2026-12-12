"""Kornelom textures from the Tripo albedo (4096, colour only) and the oriented mesh (Blender Cycles bakes).

Per face / per vertex classes are computed in 3D and baked into the UV atlas (Cycles EMIT bake of a corner
colour attribute, 12 px margin):
  leaf   - the pale leaf rims in the crown
  fang   - the orange teeth and crest spikes (smooth, a little glossy)
  eye    - two hollows on the sides of the head, above the maw corners (ember glow)
  throat - the inside of the maw (ember glow, deeper in)
Then, in the atlas:
  cracks - dark crevices of the bark (high-pass of the albedo luminance) on bark only
  variant mask (creature_v2.gdshader): R = bark cracks, G = crown leaves, B = eye hollows + throat
  emissive (level I glow): ember colour in the eyes and the throat
  ORM: AO from the cracks / throat, roughness by class, metallic 0
  BaseColor: albedo, eye hollows darkened
"""
import os
import numpy as np
import bpy
from PIL import Image, ImageFilter

Image.MAX_IMAGE_PIXELS = None
EMBER = np.array([0xE8, 0xA1, 0x3A]) / 255.0


def smoothstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def face_colours(albedo, UV):
    H, W = albedo.shape[:2]

    def samp(uv):
        x = np.clip((uv[:, 0] * W).astype(int), 0, W - 1)
        y = np.clip(((1 - uv[:, 1]) * H).astype(int), 0, H - 1)
        return albedo[y, x]
    return (samp(UV.mean(1)) + samp(UV[:, 0]) + samp(UV[:, 1]) + samp(UV[:, 2])) / 4


def eye_points(V):
    pts = []
    for side in (1, -1):
        m = (np.abs(V[:, 0] + 0.2) < 0.06) & (np.abs(V[:, 1] - 2.34) < 0.06) & (V[:, 2] > -1.3)
        i = np.where(m)[0][np.argmax(V[m, 2] * side)]
        pts.append(V[i])
    return pts


def classes(V, F, UV, albedo):
    col = face_colours(albedo, UV)
    lum = col @ np.array([0.2126, 0.7152, 0.0722])
    mx = col.max(1); mn = col.min(1)
    sat = (mx - mn) / np.maximum(mx, 1e-3)
    C = V[F].mean(1)
    rax = np.hypot(C[:, 0] + 0.5, C[:, 2])
    leaf = (lum > 0.35) & (sat < 0.3) & (C[:, 1] > 1.0) & ((rax > 0.9) | (C[:, 1] > 2.9))
    r, g, b = col.T
    near_maw = (C[:, 0] > -1.3) & (C[:, 1] > 0.5) & (C[:, 1] < 3.3) & (np.abs(C[:, 2] + 0.1) < 1.1)
    fang = (r > 0.42) & (r > g * 1.22) & (g > b * 1.05) & (sat > 0.33) & ~leaf & near_maw
    # throat: the inside of the maw (behind its opening, between the lips)
    N = np.cross(V[F[:, 1]] - V[F[:, 0]], V[F[:, 2]] - V[F[:, 0]])
    N /= np.maximum(np.linalg.norm(N, axis=1, keepdims=True), 1e-12)
    # (that box lies inside the trunk: the only surfaces in it are the walls of the maw cavity)
    throat = ((C[:, 0] < 0.05) & (C[:, 0] > -0.8) & (C[:, 1] > 1.05) & (C[:, 1] < 2.3) & (C[:, 2] > -0.6) &
              (C[:, 2] < 0.4) & ~fang & ~leaf)
    eyes = eye_points(V)
    ev = np.zeros(len(V))
    for e in eyes:
        d = np.linalg.norm(V - e, axis=1)
        ev = np.maximum(ev, 1.0 - smoothstep(0.07, 0.22, d))
    return {"leaf": leaf, "fang": fang, "throat": throat, "eye_v": ev, "eyes": eyes, "lum": lum}


def bake(V, F, UV, cls, size, workdir):
    """Bake (bark, leaf, eye) and (throat, fang, 0) to two float atlases of `size`."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.render.engine = 'CYCLES'
    sc.cycles.device = 'CPU'
    sc.cycles.samples = 1
    me = bpy.data.meshes.new("bake")
    me.vertices.add(len(V)); me.vertices.foreach_set("co", V.reshape(-1))
    me.loops.add(len(F) * 3); me.loops.foreach_set("vertex_index", F.reshape(-1))
    me.polygons.add(len(F)); me.polygons.foreach_set("loop_start", np.arange(0, len(F) * 3, 3))
    me.polygons.foreach_set("loop_total", np.full(len(F), 3))
    uvl = me.uv_layers.new(name="UV"); uvl.data.foreach_set("uv", UV.reshape(-1))
    nf = len(F)
    bark = (~cls["leaf"] & ~cls["fang"] & ~cls["throat"]).astype(float)
    a = np.zeros((nf, 3, 4)); b = np.zeros((nf, 3, 4))
    a[:, :, 0] = bark[:, None]; a[:, :, 1] = cls["leaf"][:, None]; a[:, :, 2] = cls["eye_v"][F]; a[:, :, 3] = 1
    b[:, :, 0] = cls["throat"][:, None]; b[:, :, 1] = cls["fang"][:, None]; b[:, :, 3] = 1
    for nm, arr in (("A", a), ("B", b)):
        ca = me.color_attributes.new(nm, 'FLOAT_COLOR', 'CORNER')
        ca.data.foreach_set("color", arr.reshape(-1).astype(np.float32))
    me.update()
    ob = bpy.data.objects.new("bake", me); sc.collection.objects.link(ob)
    bpy.context.view_layer.objects.active = ob
    ob.select_set(True)
    out = {}
    for nm in ("A", "B"):
        mat = bpy.data.materials.new("m" + nm)
        nt = mat.node_tree
        for n in list(nt.nodes):
            nt.nodes.remove(n)
        attr = nt.nodes.new("ShaderNodeAttribute"); attr.attribute_name = nm
        em = nt.nodes.new("ShaderNodeEmission")
        o = nt.nodes.new("ShaderNodeOutputMaterial")
        nt.links.new(attr.outputs["Color"], em.inputs["Color"])
        nt.links.new(em.outputs[0], o.inputs["Surface"])
        img = bpy.data.images.new("img" + nm, size, size, float_buffer=True)
        img.colorspace_settings.name = "Non-Color"
        tex = nt.nodes.new("ShaderNodeTexImage"); tex.image = img
        nt.nodes.active = tex
        me.materials.clear(); me.materials.append(mat)
        bpy.ops.object.bake(type='EMIT', margin=12, use_clear=True)
        px = np.array(img.pixels[:], np.float32).reshape(size, size, 4)[::-1]
        out[nm] = px
    return out["A"], out["B"]


def build(V, F, UV, albedo_path, outdir, prefix, sizes=(2048, 1024), mask_sizes=(1024, 512)):
    os.makedirs(outdir, exist_ok=True)
    src = Image.open(albedo_path).convert("RGB")
    albedo = np.asarray(src).astype(np.float32) / 255.0
    cls = classes(V, F, UV, albedo)
    S = sizes[0]
    A, B = bake(V, F, UV, cls, S, outdir)
    alb = np.asarray(src.resize((S, S), Image.LANCZOS)).astype(np.float32) / 255.0
    lum = alb @ np.array([0.2126, 0.7152, 0.0722])
    blur = np.asarray(Image.fromarray((lum * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(5))).astype(np.float32) / 255
    hp = blur - lum
    bark, leaf, eye = A[..., 0], A[..., 1], A[..., 2]
    throat, fang = B[..., 0], B[..., 1]
    # Tripo left whole charts of the bark washed out pale grey (unseen when it was generated): refill them with
    # the surrounding bark colour (normalized convolution, coarse to fine), keeping a little of their grain
    from scipy.ndimage import gaussian_filter as _gf, zoom

    def gaussian_filter(img, sg):
        # large kernels on a reduced copy (same result for smooth fills, a fraction of the time)
        k = int(max(1, sg // 4))
        if k == 1:
            return _gf(img, sg)
        small = img[::k, ::k]
        out = zoom(_gf(small, sg / k), k, order=1)
        return out[:img.shape[0], :img.shape[1]]
    mx = alb.max(-1); mn = alb.min(-1)
    sat = (mx - mn) / np.maximum(mx, 1e-3)
    pale = (lum > 0.33) & (sat < 0.25)
    smear = pale & (bark > 0.5)
    valid = ((bark > 0.5) & ~pale).astype(np.float32)
    fill = np.zeros_like(alb); got = np.zeros(lum.shape, np.float32)
    for sg in (6, 16, 40, 100):
        wsum = gaussian_filter(valid, sg)
        acc = np.stack([gaussian_filter(alb[..., c] * valid, sg) for c in range(3)], -1)
        ok = (wsum > 0.05) & (got < 0.5)
        fill[ok] = acc[ok] / wsum[ok, None]
        got[ok] = 1.0
    grain = (lum / np.maximum(gaussian_filter(lum, 3), 1e-3))[..., None]
    alb = np.where(smear[..., None] & (got[..., None] > 0), np.clip(fill * (0.85 + 0.15 * grain), 0, 1), alb)
    lum = alb @ np.array([0.2126, 0.7152, 0.0722])
    blur = np.asarray(Image.fromarray((lum * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(5))).astype(np.float32) / 255
    hp = blur - lum
    crack = smoothstep(0.035, 0.12, hp) * smoothstep(0.42, 0.2, lum) * np.clip(bark, 0, 1)
    crack = np.asarray(Image.fromarray((crack * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(0.8))).astype(np.float32) / 255
    glow_b = np.clip(np.maximum(eye, 0.85 * throat), 0, 1)
    # BaseColor: eye hollows darkened (the glow sits in them)
    base = alb * (1.0 - 0.6 * eye[..., None])
    # emissive (sRGB ember): eyes full, throat a smouldering half
    em = EMBER[None, None, :] * np.clip(eye * 1.0 + throat * 1.0, 0, 1)[..., None]
    rough = 0.93 * bark + 0.86 * leaf + 0.62 * fang + 0.95 * throat
    rough = np.where(bark + leaf + fang + throat > 0.01, rough / np.maximum(bark + leaf + fang + throat, 1e-3), 0.92)
    ao = 1.0 - 0.45 * crack - 0.35 * throat
    orm = np.stack([ao, rough, np.zeros_like(ao)], -1)
    var = np.stack([crack, leaf, glow_b], -1)
    files = {}
    for lod, (ts, ms) in enumerate(zip(sizes, mask_sizes), start=1):
        def save(arr, name, size, fmt, **kw):
            im = Image.fromarray(np.clip(arr * 255 + 0.5, 0, 255).astype(np.uint8))
            if im.size[0] != size:
                im = im.resize((size, size), Image.LANCZOS)
            path = os.path.join(outdir, name)
            im.save(path, fmt, **kw)
            return path
        files[f"lod{lod}"] = {
            "base": save(base, f"{prefix}_LOD{lod}_body_BaseColor.jpg", ts, "JPEG", quality=90, optimize=True, progressive=False),
            "orm": save(orm, f"{prefix}_LOD{lod}_body_ORM.jpg", ts // 2, "JPEG", quality=90, optimize=True, progressive=False),
            "emissive": save(em, f"{prefix}_LOD{lod}_body_Emissive.png", ts // 2, "PNG", optimize=True),
            "variant": save(var, f"{prefix}_body_lod{lod}_variant.png", ms, "PNG", optimize=True),
        }
    stats = {k: int(np.sum(v)) for k, v in cls.items() if isinstance(v, np.ndarray) and v.dtype == bool}
    stats["eyes"] = [np.round(e, 3).tolist() for e in cls["eyes"]]
    return files, stats
