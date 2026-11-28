"""Finish stage of lf_orc_warden: `human_shared` armature (hv2_rig.bone_specs - identical names /
hierarchy / roll conventions to the v2 humans), skin weights, glow split, LOD1/LOD2, the 10 orc clips
(orc_clips, solved by hv2_anim with hv2_finish cloth secondaries), GLB + meta export, .blend master,
posed QA stills and clip videos with contact sheets."""
import json
import math
import os
import shutil
import subprocess
import tempfile

import bmesh
import bpy
import numpy as np
from mathutils import Matrix

import hv2_anim as HA
import hv2_clips as HC
import hv2_finish as HF
import hv2_rig as HR
import orc_build as OB
import orc_clips as OC
import orc_geo as G
import orc_qa as OQ
import spec_lf_orc_warden as SP
from frlib import core, paths

log = OB.log
ID = SP.ID


def extract(src, keep_faces, name):
    o = src.copy()
    o.data = src.data.copy()
    core.link(o)
    bm = bmesh.new()
    bm.from_mesh(o.data)
    bm.faces.ensure_lookup_table()
    bmesh.ops.delete(bm, geom=[f for f, k in zip(bm.faces, keep_faces) if not k], context="FACES")
    bm.to_mesh(o.data)
    bm.free()
    o.name = name
    o.data.name = name
    return o


def split_glow(lo0):
    gi = SP.MATERIALS.index("glow")
    mi = np.array([p.material_index for p in lo0.data.polygons])
    glow = extract(lo0, mi == gi, f"{ID}_glow_LOD0")
    body = extract(lo0, mi != gi, f"{ID}_LOD0")
    old_me = lo0.data
    bpy.data.objects.remove(lo0, do_unlink=True)
    bpy.data.meshes.remove(old_me)
    body.name = f"{ID}_LOD0"
    body.data.name = f"{ID}_LOD0"
    return body, glow


def copy_obj(src, name):
    names, M = HR.read_groups(src)
    o = src.copy()
    o.data = src.data.copy()
    core.link(o)
    o.name = name
    o.data.name = name
    log("copy", src.name, "->", name, "groups", len(names), "verts", len(o.data.vertices))
    if names:
        HR.assign_groups(o, names, M)
    return o


def remap_groups(o, keep):
    names, M = HR.read_groups(o)
    n2, M2 = HR.remap(names, M, set(keep))
    HR.assign_groups(o, n2, M2)


def world_slip(sk, M_list, contacts, times, yaw_fn):
    """Planted-foot drift (mm) in the yawed world frame (turn clips)."""
    res = {}
    for S in ("Left", "Right"):
        seg, worst = [], 0.0
        for M, c, t in zip(M_list, contacts, times):
            if c.get(S, (False,))[0]:
                Rz = HA.rot(HA.Z, math.radians(yaw_fn(t)))
                seg.append((Rz @ M[f"{S}Foot"][:3, 3])[:2])
            elif seg:
                a = np.array(seg)
                worst = max(worst, float(np.linalg.norm(a - a[0], axis=1).max()))
                seg = []
        if seg:
            a = np.array(seg)
            worst = max(worst, float(np.linalg.norm(a - a[0], axis=1).max()))
        res[S] = round(worst * 1000.0, 2)
    return res


def bake_clips(arm, cx, ginfo):
    sk = cx.sk
    clips = OC.build_clips(cx)
    meta = {}
    for name, sec, loop, params, contacts, extra in clips:
        times = HC.frames_for(sec)
        HA.OVERREACH[0] = 0.0
        HC._FKW.clear()
        poses = [OC.make_pose(cx, p) for p in params]
        Ms = [HA.solve(sk, P)[1] for P in poses]
        sec_rots = HF.secondary(sk, params, Ms, loop, ginfo)
        frames_basis, final_M, ikk = [], [], []
        for P, extra_r in zip(poses, sec_rots):
            for bn, Rr in extra_r.items():
                P.rot[bn] = Rr @ P.rot.get(bn, np.eye(3))
            bb, MM = HA.solve(sk, P)
            fixed = False
            for bn, axis, sgn in (("SkirtFront1", HA.X, -1), ("SkirtBack1", HA.X, 1), ("SkirtLeft", HA.X, 1),
                                  ("SkirtRight", HA.X, 1), ("Cloak1", HA.X, 1)):
                head = MM[bn][:3, 3]
                tail = head + MM[bn][:3, 1] * sk.length[bn]
                if tail[2] < 0.03:
                    L = sk.length[bn]
                    need = math.acos(np.clip((head[2] - 0.03) / max(L, 1e-6), -1, 1))
                    cur = math.acos(np.clip(-(MM[bn][:3, 1])[2], -1, 1))
                    P.rot[bn] = HA.rot(axis, sgn * (max(0.0, need - cur) + 0.05)) @ P.rot.get(bn, np.eye(3))
                    fixed = True
            if fixed:
                bb, MM = HA.solve(sk, P)
            frames_basis.append(bb)
            final_M.append(MM)
            ikk.append({f"IK_Foot_{s}": MM[f"{S}Foot"][:3, 3] - sk.head(f"{S}Foot") for S, s in (("Left", "L"), ("Right", "R"))}
                       | {f"IK_Hand_{s}": MM[f"{S}Hand"][:3, 3] - sk.head(f"{S}Hand") for S, s in (("Left", "L"), ("Right", "R"))})
        worst = {}
        for i, (P, MM) in enumerate(zip(poses, final_M)):
            for S_, A_ in P.arm.items():
                if A_.get("wrist") is None:
                    continue
                L_ = sk.length[f"{S_}UpperArm"] + sk.length[f"{S_}LowerArm"]
                ex = float(np.linalg.norm(np.asarray(A_["wrist"]) - MM[f"{S_}UpperArm"][:3, 3]) - L_)
                if ex > worst.get(S_, (-9, 0))[0]:
                    worst[S_] = (ex, i)
        if any(v[0] > 0.01 for v in worst.values()):
            log(f"  arm overreach {name}: " + ", ".join(f"{k} {v[0]:.3f} m at frame {v[1]}" for k, v in worst.items()))
        if loop:
            frames_basis[-1] = frames_basis[0]
            final_M[-1] = final_M[0]
            ikk[-1] = ikk[0]
        HF.write_action(arm, name, frames_basis, times, loop, ikk)
        speed = float(extra.get("groundSpeed_mps", 0.0))
        m = {"seconds": round(float(sec), 4), "loop": bool(loop), "rootTranslation": "in_place"}
        if speed > 0:
            m["groundSpeed_mps"] = speed
            m["strideLength_m"] = float(extra.get("strideLength_m", speed * sec))
        for k in ("rootYawDeg", "yawCurve"):
            if k in extra:
                m[k] = extra[k]
        m["markers"] = dict(extra.get("markers", {}))
        if "rootYawDeg" in extra:
            yaw = float(extra["rootYawDeg"])
            slip = world_slip(sk, final_M, contacts, times, lambda t: yaw * float(HA.smooth(t / sec)))
        else:
            if speed <= 0:
                contacts = []
                for i in range(len(params)):
                    c = {}
                    for s_, S_ in (("l", "Left"), ("r", "Right")):
                        a0 = np.array([params[max(i - 1, 0)][f"{s_}_f{k}"] for k in "xyz"])
                        a1 = np.array([params[min(i + 1, len(params) - 1)][f"{s_}_f{k}"] for k in "xyz"])
                        still = np.linalg.norm(a1 - a0) * HA.FPS / 2 < 0.03 and params[i][f"{s_}_fz"] < 0.01
                        c[S_] = (bool(still), None, "flat")
                    contacts.append(c)
            slip = HF.foot_slip(sk, cx, final_M, contacts, times, speed)
        m["footSlip_mm"] = slip
        m["ikOverreach_m"] = round(max(HA.OVERREACH[0], 0.0), 4)
        if loop:
            q0 = np.concatenate([frames_basis[0][n][1] for n in sorted(frames_basis[0])])
            q1 = np.concatenate([frames_basis[-1][n][1] for n in sorted(frames_basis[-1])])
            m["loopSeamMaxQuatDiff"] = float(np.abs(q0 - q1).max())
        meta[name] = m
        log(f"clip {name}: {sec}s loop={loop} slip(mm)={slip} overreach={m['ikOverreach_m']}")
    return meta, clips


def finish(lo0, info, jpg, ITER, video=True):
    J, T, ginfo = info["J"], info["T"], info["ginfo"]
    lo0.data.validate()          # joining + body decimation can leave back-to-back duplicate faces: drop them first
    lo0, glow0 = split_glow(lo0)
    # the strand cards stay out of the LOD decimation: LOD0 and LOD1 get them back whole, LOD2 keeps the shells
    ci = SP.MATERIALS.index("hair_cards")
    mi = np.array([p.material_index for p in lo0.data.polygons])
    cards0 = extract(lo0, mi == ci, f"{ID}_cards_LOD0")
    body0 = extract(lo0, mi != ci, f"{ID}_body_tmp")
    old_me = lo0.data
    bpy.data.objects.remove(lo0, do_unlink=True)
    bpy.data.meshes.remove(old_me)
    lo0 = body0
    lo0.name = lo0.data.name = f"{ID}_LOD0"
    log("glow LOD0 verts", len(glow0.data.vertices), "groups", len(glow0.vertex_groups))
    specs = HR.bone_specs(J, info["hand_bones"], T, ginfo)
    arm = HR.build_armature(f"{ID}_rig", specs)
    deform = [b["name"] for b in specs if b["deform"]]
    log("bones", len(arm.data.bones), "deform", len(deform))
    mats = OB.export_materials(jpg)
    for o in (lo0, glow0, cards0):
        OB.assign(o, mats)
        remap_groups(o, deform)
        HF.parent_to(o, arm)
    b0 = SP.BUDGET
    g_tris = core.tri_count(glow0)
    c_tris = core.tri_count(cards0)
    lod1 = HF.lod_copy(lo0, int(b0[1] * 0.97) - g_tris - c_tris, HR.LOD1_KEEP, f"{ID}_LOD1")
    lod2 = HF.lod_copy(lo0, int(b0[2] * 0.96) - g_tris, HR.LOD2_KEEP, f"{ID}_LOD2")
    for o in (lod1, lod2):
        o.data.validate()            # decimation can leave back-to-back duplicate faces; drop them before counting
    cards1 = copy_obj(cards0, f"{ID}_cards_LOD1")
    remap_groups(cards1, HR.LOD1_KEEP)
    HF.parent_to(cards1, arm)
    lo0 = core.join([lo0, cards0], name=f"{ID}_LOD0")
    lod1 = core.join([lod1, cards1], name=f"{ID}_LOD1")
    glow1 = copy_obj(glow0, f"{ID}_glow_LOD1")
    glow2 = copy_obj(glow0, f"{ID}_glow_LOD2")
    remap_groups(glow1, HR.LOD1_KEEP)
    remap_groups(glow2, HR.LOD2_KEEP)
    for o in (lod1, lod2, glow1, glow2):
        HF.parent_to(o, arm)
    lods = {0: [lo0, glow0], 1: [lod1, glow1], 2: [lod2, glow2]}
    tris = {f"LOD{k}": sum(core.tri_count(o) for o in v) for k, v in lods.items()}
    log("tris", tris)
    # ---- clips
    sk = HA.Skel(arm)
    cx = HC.Ctx(sk, {}, J, T, "soldier", None)
    cx.hands = OC.Hands(sk, info)
    clip_meta, clips = bake_clips(arm, cx, ginfo)
    arm.animation_data.action = None
    for pb in arm.pose.bones:
        pb.matrix_basis = Matrix.Identity(4)
    # ---- export
    out_glb = paths.runtime(SP.GROUP, f"{ID}.glb")
    objs = [arm] + lods[0] + lods[1] + lods[2]
    core.export_glb(out_glb, objs, extra=dict(export_force_sampling=True, export_optimize_animation_size=False,
                                              export_image_format="AUTO", export_def_bones=True,
                                              export_animation_mode="ACTIONS", export_bake_animation=False))
    log("GLB", out_glb, os.path.getsize(out_glb) // 1024, "KB")
    meta = write_meta(arm, lods, tris, deform, mats, clip_meta, info, sk)
    try:
        lm = posed_landmarks(arm, lods[0][0], info)
        lp = os.path.join(paths.QA, "compare", ID, "godot", "paint_landmarks.json")
        os.makedirs(os.path.dirname(lp), exist_ok=True)
        json.dump(lm, open(lp, "w"), indent=1)
        log("painting landmarks", lp)
    except Exception as e:          # QA aid only
        log("painting landmarks failed:", e)
    blend = paths.source(SP.GROUP, f"{ID}.blend")
    core.save_blend(blend)
    log("saved", blend)
    qa_posed(arm, lods, info, ITER, jpg)
    if video:
        clip_videos()
    return meta


def used_bones(objs):
    out = set()
    for o in objs:
        out |= set(HF.used_bones(o))
    return sorted(out)


def gl(v):
    """Blender (x, y, z) -> glTF (x, z, -y)."""
    return [round(float(v[0]), 4), round(float(v[2]), 4), round(float(-v[1]), 4)]


def write_meta(arm, lods, tris, deform, mats, clip_meta, info, sk):
    mins, maxs = core.bounds(lods[0])
    horn = np.asarray(info["horn_top"], float)
    horn_local = np.linalg.inv(sk.R["Hips"]) @ np.append(horn, 1.0)
    runes = {}
    for S, s in (("Left", "l"), ("Right", "r")):
        c = np.asarray(info["runes"][S], float)
        runes[s] = (c, np.linalg.inv(sk.R[f"{S}LowerArm"]) @ np.append(c, 1.0))
    meta = {
        "id": ID,
        "generation": "v2 pipeline, authored one-to-one after the owner's painting "
                      "(forest_rescue/qa/references/story/lf_orc_warden_reference.png): SDF body + lamellar / cloak / "
                      "hair / horn meshes, hand-painted procedural atlas (orc_tex), shared human_shared rig",
        "rig": "human_shared",
        "tris": tris,
        "budget": {"LOD0": SP.BUDGET[0], "LOD1": SP.BUDGET[1], "LOD2": SP.BUDGET[2]},
        "bones": {"deform": len(deform), "total": len(arm.data.bones),
                  "weightedByLOD": {f"LOD{k}": len(used_bones(v)) for k, v in lods.items()},
                  "maxInfluences": 4, "names": deform},
        "nodes": {f"LOD{k}": v[0].name for k, v in lods.items()} | {f"glow_LOD{k}": v[1].name for k, v in lods.items()},
        "materials": [m.name for m in mats],
        "glowMaterials": [f"{ID}_glow"],
        "glow": {"material": f"{ID}_glow", "color": list(SP.GLOW["color"]), "emissionStrength": SP.GLOW["strength"],
                 "meshes": "lf_orc_warden_glow_LOD0/1/2: small rune inlays on the back of both bracers (LowerArm); "
                           "faint at rest, the intro pulses them with set_glow() during lf_orc_drain"},
        "paintedLightMix": SP.PAINTED_LIGHT_MIX,
        "shading": "albedo * mix(1, lambert(sun), paintedLightMix): the atlas carries the painted light",
        "textures": {f"{ID}_color.jpg": SP.TEX},
        "bounds_m": {"min": [round(float(x), 3) for x in mins], "max": [round(float(x), 3) for x in maxs]},
        "clips": clip_meta,
        "sockets": {"hand_r": gl(sk.head("PropR")), "hand_l": gl(sk.head("PropL")),
                    "head": [abs(x) if abs(x) < 1e-9 else x for x in gl(sk.head("Head"))],
                    "head_top": [0.0, round(float(info["J"]["HeadTop"][2]), 3), 0.0], "horn_mouth": gl(horn),
                    "rune_l": gl(runes["l"][0]), "rune_r": gl(runes["r"][0])},
        "socketBones": {"hand_r": {"bone": "PropR", "offset": [0, 0, 0]},
                        "hand_l": {"bone": "PropL", "offset": [0, 0, 0]},
                        "head": {"bone": "Head", "offset": [0, 0, 0]},
                        "horn_mouth": {"bone": "Hips", "offset": [round(float(x), 4) for x in horn_local[:3]]},
                        "rune_l": {"bone": "LeftLowerArm", "offset": [round(float(x), 4) for x in runes["l"][1][:3]]},
                        "rune_r": {"bone": "RightLowerArm", "offset": [round(float(x), 4) for x in runes["r"][1][:3]]}},
        "variants": {},
        "coordinateConvention": {"up": "+Y", "forward": "+Z", "unit": "metre",
                                 "note": "Blender -Y forward exported to glTF +Z; feet on y=0, root at the origin; "
                                         "bounds_m in Blender axes (as the v2 humans)"},
        "notes": "Vargash, the orc warden of the birch-clearing cage, modelled after the owner's painting (also his "
                 "dialogue portrait). Idle / talk / look / turns keep his right hand on the drinking horn at the right "
                 "hip. Same skeleton as lf_squad_captain: human clips play on him, but their Hips translation keys are "
                 "the human hip height (0.89 m vs 1.06 m), so retarget positions or use the orc clips. Turn clips: yaw "
                 "the node by rootYawDeg along smoothstep(t/seconds). Surface lf_orc_warden_hair_cards (LOD0/LOD1) is "
                 "alpha-tested strand cards (alphaMode MASK 0.5, double-sided: pelt edge / ruff, wet hair strands, "
                 "goatee) - the painted override keeps the cutout (ForestKit CUTOUT_SHADER).",
    }
    core.write_json(paths.runtime(SP.GROUP, f"{ID}.meta.json"), meta)
    return meta


# --------------------------------------------------------------------------- QA

def set_frame(arm, clip, frame):
    act = bpy.data.actions.get(clip)
    arm.animation_data.action = act
    if act is not None and act.slots:
        arm.animation_data.action_slot = act.slots[0]
    bpy.context.scene.frame_set(int(frame))


# landmarks for the painting-camera fit (orc_godot_qa proof): rest-space anchors on LOD0 and their pixel in the
# owner's painting (1122 x 1402); the anchors are posed with lf_orc_idle frame 0 before the fit
PAINT_LM = [("piece_mean:buckle", (663.0, 866.0)), ("piece_mean:belt_ring", (625.0, 942.0)),
            ("piece_mean:horn_band", (402.0, 1062.0)), ("piece_min_z:horn", (613.0, 1319.0)),
            ("piece_mean:hand_Right", (455.0, 954.0)), ("piece_mean:hand_Left", (987.0, 1234.0)),
            ("head:-0.040,-0.111,-0.005", (617.0, 155.0)), ("head:0.040,-0.111,-0.005", (692.0, 182.0)),
            ("head:0.000,-0.179,-0.050", (655.0, 195.0)), ("head:0.000,-0.172,-0.099", (655.0, 237.0)),
            ("piece_max_z:tusk_r", (622.0, 200.0)), ("piece_max_z:tusk_l", (705.0, 227.0)),
            ("head:0.000,-0.122,0.018", (655.0, 145.0)), ("head:0.000,-0.170,-0.140", (660.0, 280.0)),
            ("head:-0.216,0.122,0.118", (452.0, 120.0))]


def posed_landmarks(arm, lo0, info):
    """Rest anchors -> nearest LOD0 vertices -> their positions in lf_orc_idle frame 0 (Blender world)."""
    me = lo0.data
    V = np.array([v.co[:] for v in me.vertices])
    pid = np.zeros(len(me.polygons), np.int32)
    me.attributes["pid"].data.foreach_get("value", pid)
    names = info["pieces"]
    out = []
    for key, px in PAINT_LM:
        kind, arg = key.split(":")
        if kind == "head":
            target = G.H(tuple(float(t) for t in arg.split(",")))
        else:
            k = names.index(arg)
            vids = sorted({vi for f in np.nonzero(pid == k)[0] for vi in me.polygons[f].vertices})
            P = V[vids]
            target = (P.mean(0) if kind == "piece_mean" else
                      (P[np.argmin(P[:, 2])] if kind == "piece_min_z" else P[np.argmax(P[:, 2])]))
        out.append((int(np.argmin(np.linalg.norm(V - target, axis=1))), px))
    set_frame(arm, "lf_orc_idle", 0)
    dg = bpy.context.evaluated_depsgraph_get()
    ev = lo0.evaluated_get(dg)
    em = ev.to_mesh()
    Pv = np.array([(lo0.matrix_world @ em.vertices[i].co)[:] for i, _ in out])
    ev.to_mesh_clear()
    return [dict(world=[float(c) for c in p], px=list(px)) for p, (_, px) in zip(Pv, out)]


def qa_posed(arm, lods, info, ITER, jpg):
    master = jpg.replace("_color.jpg", "_color_master.png")
    qm = OB.qa_materials(master)
    saved = {}
    for k, objs in lods.items():
        for o in objs:
            saved[o.name] = list(o.data.materials)
            OB.assign(o, qm)
            o.hide_render = k != 0

    def q(n):
        return OQ.qa_path(f"iter{ITER:02d}_{n}.png")
    set_frame(arm, "lf_orc_idle", 0)
    OQ.turnaround(q("turnaround_idle"), f"{ID} iter{ITER:02d} idle pose (frame 0), painted look")
    tiles, labels = [], []
    import hv2_blender as HBL
    HBL.qa_scene(samples=8)
    for k in (0, 1, 2):
        for kk, objs in lods.items():
            for o in objs:
                o.hide_render = kk != k
        for yaw in (0, 40):
            a = math.radians(yaw)
            tiles.append(OQ.tile((math.sin(a) * 8.0, -math.cos(a) * 8.0, 1.75), (0, 0, 1.15), 2.7, (480, 900)))
            labels.append(f"LOD{k} {sum(core.tri_count(o) for o in lods[k])} tris, yaw {yaw}")
    for kk, objs in lods.items():
        for o in objs:
            o.hide_render = kk != 0
    OQ.sheet(tiles, labels, q("lods"), f"{ID} iter{ITER:02d} LOD0 / LOD1 / LOD2 (idle frame 0)")
    hc = np.asarray(info["horn_top"], float) + np.array([0.0, 0.0, -0.10])
    OQ.detail(q("horn_hand"), f"{ID} iter{ITER:02d} right hand on the drinking horn (idle)", center=tuple(hc),
              ortho=0.75, up=0.25, views=((0, "front"), (-40, "3/4 right"), (40, "3/4 left")))
    for clip, fr, lab in (("lf_orc_drain", 57, "drain_peak"), ("lf_orc_roar", 26, "roar"),
                          ("lf_orc_order_point", 45, "point"), ("lf_orc_order_point_left", 45, "point_left"),
                          ("lf_orc_walk", 9, "walk")):
        set_frame(arm, clip, fr)
        OQ.turnaround(q(f"pose_{lab}"), f"{ID} iter{ITER:02d} {clip} frame {fr}",
                      views=((0, "front"), (45, "3/4 left"), (-45, "3/4 right"), (90, "side")), samples=8,
                      ortho=3.3, res=(700, 1040), zc=1.2)
    set_frame(arm, "lf_orc_idle", 0)
    OQ.game_view(q("game_cam_blender"), f"{ID} game camera direction (yaw 45, pitch 38), idle")
    arm.animation_data.action = None
    for k, objs in lods.items():
        for o in objs:
            for i, m in enumerate(saved[o.name]):
                o.data.materials[i] = m
            o.hide_render = k != 0


def clip_videos():
    """Clip MP4s + contact sheets from the saved .blend in a fresh Blender process (render_orc_clips.py)."""
    import sys
    env = dict(os.environ)
    env["PYTHONPATH"] = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))) + os.pathsep + \
        env.get("PYTHONPATH", "")
    script = os.path.join(os.path.dirname(os.path.abspath(__file__)), "render_orc_clips.py")
    r = subprocess.run([sys.executable, "-u", script], env=env, capture_output=True, text=True)
    for line in r.stdout.splitlines():
        if line.startswith("VIDEO") or "Error" in line:
            log(line)
    if r.returncode:
        log("clip videos failed", r.stderr[-800:])
