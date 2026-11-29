"""Build the Kornelom (Древний Корнелом) runtime asset for the Godot client.

blender-python -I build.py -- <Monster_Tree work dir: mesh.npz + albedo.png> <out dir> [--publish <godot/project>]

  out/kornelom_runtime.gltf/.bin + out/kornelom_textures/  LOD1 + LOD2 on one skeleton, all clips
  out/clip_manifest.json, out/kornelom_body_lod{1,2}_variant.png, out/report.json
--publish copies them to <godot/project>/assets/creatures-v2/kornelom/ (registry.json is edited by hand).
"""
import bpy  # noqa: F401  (Blender python: decimation and texture bakes)
import json
import math
import os
import shutil
import sys
import numpy as np
from scipy.spatial import cKDTree

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.dirname(HERE))
import kcommon
import rigdef as R
import rig
import kskel
import clips
import textures
import skinning                      # godot/art/tripo/skinning.py (decimation with UV-seam protection)
from gltfio import Writer

SID, ID = kcommon.SPECIES, kcommon.ID
LOD_TRIS = {1: 26000, 2: 7000}
FPS = kcommon.FPS


# ------------------------------------------------------------------ meshes
def gltf_mesh(V, F, UV, Wfull_of_vertex):
    """(V, F, per-corner UV) -> glTF vertex arrays (split at UV seams), smooth normals shared across seams."""
    corner_v = F.reshape(-1)
    corner_uv = UV.reshape(-1, 2)
    key = np.round(corner_uv * 65536).astype(np.int64)
    k = corner_v.astype(np.int64) * (1 << 34) + key[:, 0] * (1 << 17) + key[:, 1]
    uniq, first, inv = np.unique(k, return_index=True, return_inverse=True)
    vid = corner_v[first]
    P = V[vid]
    T = corner_uv[first].copy()
    T[:, 1] = 1.0 - T[:, 1]
    idx = inv.reshape(-1, 3)
    # smooth normals per original vertex (area weighted)
    fn = np.cross(V[F[:, 1]] - V[F[:, 0]], V[F[:, 2]] - V[F[:, 0]])
    vn = np.zeros_like(V)
    for c in range(3):
        np.add.at(vn, F[:, c], fn)
    ln = np.linalg.norm(vn, axis=1, keepdims=True)
    vn = np.where(ln > 1e-12, vn / np.maximum(ln, 1e-12), np.array([0.0, 1.0, 0.0]))   # degenerate corners: up
    N = vn[vid]
    J, Wt = kskel.limit4(Wfull_of_vertex[vid])
    J = np.where(Wt > 0, J, 0)          # unused influence slots point at joint 0 (glTF validator)
    return P, N, T, idx, J, Wt


def transfer(Vsrc, Wsrc, Vdst):
    """Weights of the nearest full-resolution vertex (decimation keeps vertices on the surface)."""
    _, j = cKDTree(Vsrc).query(Vdst, k=1)
    return Wsrc[j]


# ------------------------------------------------------------------ clips
def ground_fix(name, poses, Vchk, J, Wt):
    """Death: lift the body so that nothing goes below y = 0 once the fall has begun (the rest pose keeps its root
    tips 0.10 m in the soil). Returns per-frame lift and min y before/after."""
    raw = []
    for f, pose in enumerate(poses):
        y = kskel.skin(Vchk, J, Wt, pose)[:, 1].min()
        t = f / FPS
        allow = kcommon.FLOOR_SINK * (1.0 - clips.smooth((t - 0.75) / 0.6))
        raw.append(max(0.0, -y - allow))
    raw = np.array(raw)
    lift = raw.copy()
    for _ in range(3):  # widen, then smooth, then never below what is needed
        lift = np.maximum(lift, np.maximum(np.r_[lift[1:], lift[-1]], np.r_[lift[0], lift[:-1]]))
    ker = np.array([1, 4, 6, 4, 1], float) / 16
    for _ in range(2):
        lift = np.convolve(np.r_[lift[:2][::-1], lift, lift[-2:][::-1]], ker, mode="valid")
    lift = np.maximum(lift, raw) + np.where(raw > 0, 0.005, 0.0)
    for f, pose in enumerate(poses):
        pose["t"][R.INDEX["MotionRoot"]][1] += lift[f]
    return lift


def subtree(i):
    out = {i}
    for j in range(kskel.NB):
        k = j
        while k >= 0:
            if k == i:
                out.add(j)
                break
            k = R.PARENT[k]
    return out


def contact(poses, Vchk, J, Wt, bones, first=0, release=0.9, clearance=0.0):
    """Limbs meeting the ground bend away from it instead of passing through (a branch flexes, a root folds):
    per frame, for each listed bone (parents first), the smallest rotation that lifts its part of the mesh above
    y = clearance, about the axis that turns its lowest point straight up. Corrections relax slowly afterwards
    (release per frame), so a limb settles instead of snapping back. Returns the largest bend per bone (deg)."""
    from kcommon import q_axis, q_mul
    dom = J[np.arange(len(J)), Wt.argmax(1)]
    # vertices right at a pivot cannot be lifted by turning that bone (the whole-body lift takes them)
    sets = {b: np.where(np.isin(dom, list(subtree(R.INDEX[b]))) &
                        (np.linalg.norm(Vchk - R.HEAD[R.INDEX[b]], axis=1) > 0.35))[0] for b in bones}
    prev = {b: (0.0, np.array([1.0, 0, 0])) for b in bones}
    worst = {b: 0.0 for b in bones}
    for f in range(first, len(poses)):
        pose = poses[f]
        for b in bones:
            i = R.INDEX[b]
            idx = sets[b]
            if len(idx) == 0:
                continue
            Vi, Ji, Wi = Vchk[idx], J[idx], Wt[idx]
            par = R.PARENT[i]

            def low(theta, axis):
                q0 = pose["q"][i].copy()
                Rw, _ = kskel.fk(pose)
                la = Rw[par].T @ axis
                pose["q"][i] = q_mul(q_axis(la, theta), q0) if theta else q0
                y = kskel.skin(Vi, Ji, Wi, pose)
                pose["q"][i] = q0
                return y
            Y = low(0.0, np.array([1.0, 0, 0]))
            th_prev, ax_prev = prev[b]
            need = Y[:, 1].min() < clearance
            if not need and th_prev * release < 0.5:
                prev[b] = (0.0, ax_prev)
                continue
            if need:
                Rw, Pw = kskel.fk(pose)
                v = Y[np.argmin(Y[:, 1])] - Pw[i]
                ax = np.cross(v, (0.0, 1.0, 0.0))
                ax = ax / max(np.linalg.norm(ax), 1e-9)
                if th_prev > 0.5:
                    ax = ax_prev if np.dot(ax, ax_prev) > 0.3 else ax
                lo, hi = 0.0, 75.0
                for _ in range(9):
                    mid = 0.5 * (lo + hi)
                    if low(mid, ax)[:, 1].min() >= clearance:
                        hi = mid
                    else:
                        lo = mid
                th = max(hi, th_prev * release)
            else:
                ax = ax_prev
                th = th_prev * release
            Rw, _ = kskel.fk(pose)
            pose["q"][i] = q_mul(q_axis(Rw[par].T @ ax, th), pose["q"][i])
            prev[b] = (th, ax)
            worst[b] = max(worst[b], th)
    return worst


def check(poses, Vchk, J, Wt):
    ys = [kskel.skin(Vchk, J, Wt, p)[:, 1].min() for p in poses]
    return float(min(ys)), float(ys[-1])


# ------------------------------------------------------------------ manifest
def manifest(frames_of, events, extra):
    clips_m = {}
    for name, (fn, frames, loop) in clips.CLIPS.items():
        row = {"name": f"{SID}__{name}", "frames": frames, "fps": float(FPS), "length_s": frames / FPS, "loop": loop,
               "events": events.get(name, [])}
        row.update(extra.get(name, {}))
        clips_m[name] = row
    return {
        "species": SID, "clip_count": len(clips_m), "naming": "<species>__<name>", "fps": FPS,
        "semantic_states": {"Idle": "idle", "Walk": "walk", "Run": "run", "Alert": "alert", "Attack": "attack_slam",
                            "Hit": "hit", "Death": "death", "Roar": "roar"},
        "server_events": {"creature_attack": "attack_slam", "shockwave": "attack_roots"},
        "clips": clips_m,
    }


def attack_meta(frames, windup_end, impact, recovery):
    n = float(frames)
    return {"windows": {"windup": [0, windup_end], "active": [windup_end, recovery], "recovery": [recovery, frames],
                        "impact": impact},
            "contact_s": round(impact / FPS, 4),
            "normalized": {"windup": [0, round(windup_end / n, 3)], "active": [round(windup_end / n, 3), round(recovery / n, 3)],
                           "recovery": [round(recovery / n, 3), 1.0], "impact": round(impact / n, 3)}}


def gait_events(name, frames):
    ev = []
    for grp, off in ((clips.GROUP_A, 0.0), (clips.GROUP_B, 0.5)):
        for leg in grp:
            f = int(round(((off + clips.STAGGER[leg]) % 1.0) * frames)) % frames
            ev.append({"event": "footstep", "frame": f, "time": f / FPS, "foot": "root_" + leg.lower()})
    return sorted(ev, key=lambda e: e["frame"])


# ------------------------------------------------------------------ glTF
def write_gltf(path, lods, anims, tex_names):
    w = Writer()
    g = {"asset": {"version": "2.0", "generator": "DRENOVAR tripo/kornelom"}, "scene": 0,
         "extensionsUsed": ["KHR_materials_emissive_strength"]}
    nodes = [{"name": "CreatureRoot", "children": [1]}]
    jn = {}
    for i, nm in enumerate(R.NAMES):
        jn[nm] = len(nodes)
        nodes.append({"name": nm, "translation": [float(x) for x in kskel.REST_T[i]]})
    for i, nm in enumerate(R.NAMES):
        p = R.PARENT[i]
        if p >= 0:
            nodes[jn[R.NAMES[p]]].setdefault("children", []).append(jn[nm])
    sockets = [("socket_head", "Head", (-0.5, 3.0, -0.05)), ("socket_mouth", "Head", (0.15, 1.75, -0.1)),
               ("socket_chest", "Trunk", (0.0, 1.4, 0.0)), ("socket_hand_l", "Arm_L_03", tuple(R.TAIL[R.INDEX["Arm_L_03"]])),
               ("socket_hand_r", "Arm_R_03", tuple(R.TAIL[R.INDEX["Arm_R_03"]])),
               ("socket_slam_center", "MotionRoot", (1.6, 0.0, -1.5)), ("socket_roots_center", "MotionRoot", (0.0, 0.0, 0.0))]
    for sn, bone, pos in sockets:
        b = R.INDEX[bone]
        nodes[jn[bone]].setdefault("children", []).append(len(nodes))
        nodes.append({"name": sn, "translation": [float(x) for x in np.asarray(pos) - R.HEAD[b]], "extras": {"socket": True}})
    # textures
    images, textures_, materials = [], [], []
    for lod in (1, 2):
        ti = {}
        for kind in ("base", "orm", "emissive"):
            images.append({"uri": f"{SID}_textures/" + os.path.basename(tex_names[f"lod{lod}"][kind]),
                           "name": os.path.splitext(os.path.basename(tex_names[f"lod{lod}"][kind]))[0]})
            textures_.append({"source": len(images) - 1, "sampler": 0})
            ti[kind] = len(textures_) - 1
        materials.append({"name": f"M_Kornelom_Body_LOD{lod}",
                          "pbrMetallicRoughness": {"baseColorFactor": [1, 1, 1, 1], "metallicFactor": 1.0, "roughnessFactor": 1.0,
                                                   "baseColorTexture": {"index": ti["base"]},
                                                   "metallicRoughnessTexture": {"index": ti["orm"]}},
                          "occlusionTexture": {"index": ti["orm"], "strength": 1.0},
                          "emissiveTexture": {"index": ti["emissive"]}, "emissiveFactor": [1.0, 1.0, 1.0],
                          "extensions": {"KHR_materials_emissive_strength": {"emissiveStrength": 1.0}},
                          "extras": {"species": SID, "group": "body", "lod": lod, "level": 1, "variant_mask": "body_variant.png",
                                     "material_version": "creatures-v2"}})
    meshes = []
    mesh_nodes = []
    for lod in (1, 2):
        P, N, T, idx, J, Wt = lods[lod]
        ia = w.add(idx.reshape(-1).astype(np.uint16 if len(P) < 65535 else np.uint32), "SCALAR", target=34963)
        attrs = {"POSITION": w.add(P.astype(np.float32), "VEC3", 34962, minmax=True),
                 "NORMAL": w.add(N.astype(np.float32), "VEC3", 34962),
                 "TEXCOORD_0": w.add(T.astype(np.float32), "VEC2", 34962),
                 "JOINTS_0": w.add(J.astype(np.uint8), "VEC4", 34962),
                 "WEIGHTS_0": w.add(Wt.astype(np.float32), "VEC4", 34962)}
        meshes.append({"name": f"{ID}_Body_LOD{lod}", "primitives": [{"attributes": attrs, "indices": ia, "material": lod - 1}]})
        mesh_nodes.append(len(nodes))
        nodes.append({"name": f"{ID}_Body_LOD{lod}", "mesh": lod - 1, "skin": 0, "extras": {"lod": lod, "min_level": 1}})
    ibm = np.zeros((kskel.NB, 4, 4), np.float32)
    for i in range(kskel.NB):
        M = np.eye(4); M[:3, 3] = -R.HEAD[i]
        ibm[i] = M.T  # column-major
    skin = {"name": "CreatureSkin", "joints": [jn[n] for n in R.NAMES], "skeleton": jn["MotionRoot"],
            "inverseBindMatrices": w.add(ibm.reshape(-1, 16), "MAT4")}
    animations = []
    for name, (poses, _) in anims.items():
        n = len(poses)
        tin = w.add((np.arange(n) / FPS).astype(np.float32), "SCALAR", minmax=True)
        ch, sm = [], []
        Q = np.array([p["q"] for p in poses])            # (n, NB, 4)
        Tt = np.array([p["t"] for p in poses])           # (n, NB, 3)
        for i, nm in enumerate(R.NAMES):
            q = Q[:, i].copy()
            for f in range(1, n):
                if np.dot(q[f], q[f - 1]) < 0:
                    q[f] = -q[f]
            if nm != "MotionRoot" and np.allclose(q, q[0], atol=1e-7) and np.allclose(q[0], [0, 0, 0, 1], atol=1e-7):
                pass  # untouched by this clip: still keyed (Godot drops immutable tracks on import)
            sm.append({"input": tin, "output": w.add(q.astype(np.float32), "VEC4"), "interpolation": "LINEAR"})
            ch.append({"sampler": len(sm) - 1, "target": {"node": jn[nm], "path": "rotation"}})
            if nm in ("MotionRoot", "Base"):
                tv = kskel.REST_T[i][None, :] + Tt[:, i]
                sm.append({"input": tin, "output": w.add(tv.astype(np.float32), "VEC3"), "interpolation": "LINEAR"})
                ch.append({"sampler": len(sm) - 1, "target": {"node": jn[nm], "path": "translation"}})
        animations.append({"name": f"{SID}__{name}", "channels": ch, "samplers": sm})
    g["nodes"] = nodes
    g["scenes"] = [{"nodes": [0] + mesh_nodes,
                    "extras": {"lods": [1, 2], "runtime": "godot", "species": SID, "level": 1, "units": "m", "up": "+Y",
                               "forward": "+X", "pipeline": "godot/art/tripo/kornelom"}}]
    g["meshes"] = meshes
    g["skins"] = [skin]
    g["images"] = images
    g["samplers"] = [{"magFilter": 9729, "minFilter": 9987, "wrapS": 33071, "wrapT": 33071}]
    g["textures"] = textures_
    g["materials"] = materials
    g["animations"] = animations
    g["accessors"] = w.accessors
    g["bufferViews"] = w.views
    binname = os.path.splitext(os.path.basename(path))[0] + ".bin"
    g["buffers"] = [{"byteLength": len(w.bin), "uri": binname}]
    with open(os.path.join(os.path.dirname(path), binname), "wb") as f:
        f.write(bytes(w.bin))
    with open(path, "w") as f:
        json.dump(g, f, separators=(",", ":"))


# ------------------------------------------------------------------ main
def main():
    args = sys.argv[sys.argv.index("--") + 1:]
    src, out = args[0], args[1]
    publish = args[args.index("--publish") + 1] if "--publish" in args else None
    os.makedirs(out, exist_ok=True)
    V, F, UV, scale = kcommon.load_world(os.path.join(src, "mesh.npz"))
    report = {"tripo_scale": scale, "source_tris": int(len(F))}
    # textures first (the bake resets the Blender scene)
    tdir = os.path.join(out, f"{SID}_textures")
    if os.path.isdir(tdir):
        shutil.rmtree(tdir)
    tex, tstats = textures.build(V, F, UV, os.path.join(src, "albedo.png"), tdir, SID)
    report["texture_classes"] = tstats
    for lod in (1, 2):  # the variant masks live next to the glTF (registry paths)
        shutil.move(tex[f"lod{lod}"]["variant"], os.path.join(out, os.path.basename(tex[f"lod{lod}"]["variant"])))
    W = rig.build(V, F, verbose=False)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    lods = {}
    meshes_rest = {}
    for lod, tris in LOD_TRIS.items():
        Vd, Fd, UVd = skinning.decimate(V, F, UV, tris, name=f"lod{lod}")
        Wd = transfer(V, W, Vd)
        lods[lod] = gltf_mesh(Vd, Fd, UVd, Wd)
        meshes_rest[lod] = (Vd, Fd)
        report[f"lod{lod}"] = {"tris": int(len(Fd)), "verts": int(len(lods[lod][0]))}
    P2, _, _, _, J2, W2 = lods[2]
    P1, _, _, _, J1, W1 = lods[1]
    anims, events, extra = {}, {}, {}
    for name, (fn, frames, loop) in clips.CLIPS.items():
        poses, yaw = clips.sample(name)
        if name == "death":
            bones = ["Root_R_01", "Root_R_02", "Root_FR_01", "Root_FR_02", "Root_BR_01", "Root_BR_02", "Root_B_01", "Root_B_02",
                     "Jaw", "Arm_R_01", "Arm_R_02", "Arm_R_03", "Crown_B_01", "Crown_B_02", "Crown_B_03", "Crown_Hang",
                     "Crown_L_01", "Crown_L_02", "Crown_L_03", "Crown_L_04", "Arm_L_01", "Arm_L_02", "Arm_L_03"]
            report["death_bends"] = {k: round(v, 1) for k, v in contact(poses, P1, J1, W1, bones, first=30, release=0.97).items() if v > 0}
            lift = ground_fix(name, poses, P1, J1, W1)
            report["death_lift_max"] = float(lift.max())
        if name == "attack_slam":
            report["slam_bends"] = {k: round(v, 1) for k, v in contact(poses, P1, J1, W1, ["Arm_L_01", "Arm_L_02", "Arm_L_03"],
                                                                         release=0.9, clearance=0.02).items() if v > 0}
        mn, last = check(poses, P1, J1, W1)
        report.setdefault("min_y", {})[name] = {"min": round(mn, 3), "last_frame": round(last, 3)}
        anims[name] = (poses, yaw)
        if yaw[0] is not None:
            extra[name] = {"motion": {"yaw_deg": float(yaw[-1]), "yaw": [math.radians(y) for y in yaw]}}
    events["walk"] = gait_events("walk", clips.CLIPS["walk"][1])
    events["run"] = gait_events("run", clips.CLIPS["run"][1])
    extra["walk"] = {"speed_mps": clips.SPEED["walk"]}
    extra["run"] = {"speed_mps": clips.SPEED["run"]}
    events["roar"] = [{"event": "sound", "frame": 16, "time": 16 / FPS}, {"event": "glow_flare", "frame": 22}]
    events["attack_slam"] = [{"event": "windup", "frame": 0}, {"event": "whoosh", "frame": 27}, {"event": "contact", "frame": 31},
                             {"event": "dust", "frame": 31}, {"event": "recovery", "frame": 38}]
    extra["attack_slam"] = attack_meta(60, 26, 31, 38)
    events["attack_roots"] = [{"event": "windup", "frame": 0}, {"event": "roots_tear", "frame": 18}, {"event": "contact", "frame": 42},
                              {"event": "shockwave", "frame": 42}, {"event": "dust", "frame": 42}, {"event": "roots_erupt", "frame": 45},
                              {"event": "recovery", "frame": 50}]
    extra["attack_roots"] = attack_meta(84, 38, 42, 50)
    events["hit"] = [{"event": "hit", "frame": 2}]
    events["death"] = [{"event": "creak", "frame": 4}, {"event": "crack", "frame": 22}, {"event": "collapse", "frame": 30},
                       {"event": "roots_tear", "frame": 36}, {"event": "ground_contact", "frame": 64}, {"event": "dust", "frame": 64},
                       {"event": "glow_fade", "frame": 70}, {"event": "dead", "frame": 120}]
    events["alert"] = [{"event": "creak", "frame": 6}]
    gl = os.path.join(out, f"{SID}_runtime.gltf")
    write_gltf(gl, lods, anims, tex)
    man = manifest(None, events, extra)
    with open(os.path.join(out, "clip_manifest.json"), "w") as f:
        json.dump(man, f, ensure_ascii=False, indent=1)
    # bounds (rest, LOD1) for the registry
    report["bounds"] = {"min": np.round(P1.min(0), 3).tolist(), "max": np.round(P1.max(0), 3).tolist()}
    report["bones"] = R.NAMES
    with open(os.path.join(out, "report.json"), "w") as f:
        json.dump(report, f, indent=1)
    print("BUILD", json.dumps(report)[:2000])
    if publish:
        dst = os.path.join(publish, "assets", "creatures-v2", SID)
        os.makedirs(dst, exist_ok=True)
        for fn in (f"{SID}_runtime.gltf", f"{SID}_runtime.bin", "clip_manifest.json",
                   f"{SID}_body_lod1_variant.png", f"{SID}_body_lod2_variant.png"):
            shutil.copyfile(os.path.join(out, fn), os.path.join(dst, fn))
        tdst = os.path.join(dst, f"{SID}_textures")
        os.makedirs(tdst, exist_ok=True)
        keep = set(os.listdir(tdir))
        for old in os.listdir(tdst):
            if old not in keep and not (old.endswith(".import") and old[:-7] in keep):
                os.remove(os.path.join(tdst, old))
        for fn in keep:
            shutil.copyfile(os.path.join(tdir, fn), os.path.join(tdst, fn))
        print("PUBLISHED", dst)


if __name__ == "__main__":
    main()
