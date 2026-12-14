"""Landmark -> bone maps for the rigs the pipeline fits (MakeHuman 67-bone soldiers, riders)."""
import numpy as np
from fit import Fit

HUMAN = {
    "bone_of": {
        "pelvis": "spine05", "chest": "spine01", "neck": "neck01", "head": "head",
        "hip.L": "upperleg01.L", "knee.L": "lowerleg01.L", "ankle.L": "foot.L", "toe.L": "toe1-1.L",
        "hip.R": "upperleg01.R", "knee.R": "lowerleg01.R", "ankle.R": "foot.R", "toe.R": "toe1-1.R",
        "clav.L": "clavicle.L", "shoulder.L": "upperarm01.L", "elbow.L": "lowerarm01.L", "wrist.L": "wrist.L",
        "clav.R": "clavicle.R", "shoulder.R": "upperarm01.R", "elbow.R": "lowerarm01.R", "wrist.R": "wrist.R",
    },
    "tails": {"head": "headtop", "toe1-1.L": "toetip.L", "toe1-1.R": "toetip.R", "wrist.L": "hand.L", "wrist.R": "hand.R",
              "foot.L": "toe.L", "foot.R": "toe.R"},
}
KNIGHT = {"bone_of": dict(HUMAN["bone_of"]), "tails": dict(HUMAN["tails"])}
KNIGHT["bone_of"].update({
    "horse_root": "HorseRoot", "horse_back": "HorseBack", "withers": "HorseNeck", "horse_head": "HorseHead", "tail_mid": "TailMid",
    "hstifle.L": "HindLStifle", "hhock.L": "HindLHock", "hhoof.L": "HindLHoof",
    "hstifle.R": "HindRStifle", "hhock.R": "HindRHock", "hhoof.R": "HindRHoof",
    "felbow.L": "FrontLUpper", "fknee.L": "FrontLKnee", "fhoof.L": "FrontLHoof",
    "felbow.R": "FrontRUpper", "fknee.R": "FrontRKnee", "fhoof.R": "FrontRHoof"})
# horse leaf bones (head, tail tip, hooves) inherit their parent's alignment: their own bone axes do not
# point along head->nose / hoof->toe, so aligning them to those directions would twist them by ~90 deg
KNIGHT["no_align"] = ("HorseRoot",)
# hooves keep their modelled world orientation in the old rest stance (flat on the ground), whatever the
# alignment of the leg above them
KNIGHT["identity"] = ("FrontLHoof", "FrontRHoof", "HindLHoof", "HindRHoof")
# creatures-v2 quadrupeds (velkor, tenerys, kamneklyk, dragor): same bone naming
QUAD = {"bone_of": {"pelvis": "Pelvis", "spine1": "Spine_01", "spine2": "Spine_02", "chest": "Chest", "neck1": "Neck_01",
                    "neck2": "Neck_02", "head": "Head", "nose": "Nose", "jaw": "Jaw", "ear.L": "Ear_L", "ear.R": "Ear_R",
                    "tail1": "Tail_01", "tail2": "Tail_02", "tail3": "Tail_03", "tail4": "Tail_04", "tail5": "Tail_05",
                    "tusk.L": "Tusk_L", "tusk.R": "Tusk_R", "antler.L": "Antler_L", "antler.R": "Antler_R", "hump": "Hump",
                    "belly": "Belly", "mane1": "Mane_01", "mane2": "Mane_02", "throat": "Throat", "motion": "MotionRoot"},
        "tails": {}, "no_align": ("MotionRoot",),
        "primary": {"Pelvis": "Spine_01", "Spine_01": "Spine_02", "Spine_02": "Chest", "Chest": "Neck_01", "Neck_01": "Neck_02",
                    "Neck_02": "Head", "Head": "Nose"}}
for side in ("L", "R"):
    QUAD["bone_of"].update({f"shoulder.{side}": f"Shoulder_{side}", f"fupper.{side}": f"UpperLeg_Front_{side}",
                            f"flower.{side}": f"LowerLeg_Front_{side}", f"ffoot.{side}": f"Foot_Front_{side}", f"ftoe.{side}": f"Toe_Front_{side}",
                            f"hip.{side}": f"Hip_{side}", f"hupper.{side}": f"UpperLeg_Hind_{side}", f"hlower.{side}": f"LowerLeg_Hind_{side}",
                            f"hfoot.{side}": f"Foot_Hind_{side}", f"htoe.{side}": f"Toe_Hind_{side}"})
# forest_rescue "human_shared" rig (story cast: orc warden)
SHARED = {"bone_of": {"pelvis": "Hips", "spine": "Spine", "chest": "Chest", "upchest": "UpperChest", "neck": "Neck", "head": "Head"},
          "tails": {"Head": "headtop"}}
for side, nm in (("L", "Left"), ("R", "Right")):
    SHARED["bone_of"].update({f"hip.{side}": f"{nm}UpperLeg", f"knee.{side}": f"{nm}LowerLeg", f"ankle.{side}": f"{nm}Foot",
                              f"toe.{side}": f"{nm}Toes", f"clav.{side}": f"{nm}Shoulder", f"shoulder.{side}": f"{nm}UpperArm",
                              f"elbow.{side}": f"{nm}LowerArm", f"wrist.{side}": f"{nm}Hand"})
    SHARED["tails"].update({f"{nm}Toes": f"toetip.{side}", f"{nm}Hand": f"hand.{side}", f"{nm}Foot": f"toe.{side}"})
SPECS = {"human": HUMAN, "knight": KNIGHT, "quad": QUAD, "shared": SHARED}

def make_fit(sk, lm, kind, scale=1.0, ref_world=None):
    spec = SPECS[kind]
    pts = {k: np.asarray(v, float) * scale for k, v in lm["points"].items()}
    frames = {}
    for b, f in lm.get("frames", {}).items():
        if "R" in f:
            frames[b] = {"R": np.asarray(f["R"], float)}
        else:
            frames[b] = {"old": [np.asarray(x, float) for x in f["old"]], "new": [np.asarray(x, float) for x in f["new"]]}
    twists = {b: {"old": np.asarray(t["old"], float), "new": np.asarray(t["new"], float)} for b, t in lm.get("twists", {}).items()}
    if kind in ("human", "knight") and all(k in pts for k in ("hip.L", "hip.R", "shoulder.L", "shoulder.R", "pelvis", "chest")):
        # body yaw: root frame from the hip line, progressive spine twist toward the shoulder line, head toward the face
        h = lambda b: sk.world[sk.index[b]][:3, 3]
        hip_o = h("upperleg01.L") - h("upperleg01.R"); sh_o = h("upperarm01.L") - h("upperarm01.R")
        up_o = h("spine01") - h("spine05")
        hip_n = pts["hip.L"] - pts["hip.R"]; sh_n = pts["shoulder.L"] - pts["shoulder.R"]
        up_n = pts["chest"] - pts["pelvis"]
        if "root" not in frames and "root" in sk.index:
            frames["root"] = {"old": [up_o, hip_o], "new": [up_n, hip_n]}
        def horiz(v): v = np.array(v, float); v[1] = 0; return v / max(np.linalg.norm(v), 1e-9)
        for b, f in (("spine04", 0.25), ("spine03", 0.5), ("spine02", 0.75), ("spine01", 1.0)):
            if b in sk.index and b not in twists:
                vn = horiz(hip_n) * (1 - f) + horiz(sh_n) * f
                twists[b] = {"old": horiz(hip_o) * (1 - f) + horiz(sh_o) * f, "new": vn}
        if "face" in pts and "head" not in twists:
            twists["head"] = {"old": np.array([0, 0, 1.0]), "new": pts["face"] - pts["head"]}
    if kind == "quad":
        h = lambda b: (sk.world if ref_world is None else ref_world)[sk.index[b]][:3, 3]
        for bone, a_, b_ in (("Pelvis", "hip.R", "hip.L"), ("Chest", "shoulder.R", "shoulder.L")):
            if a_ in pts and b_ in pts and bone not in twists:
                ob = {"hip.R": "Hip_R", "hip.L": "Hip_L", "shoulder.R": "Shoulder_R", "shoulder.L": "Shoulder_L"}
                twists[bone] = {"old": h(ob[b_]) - h(ob[a_]), "new": pts[b_] - pts[a_]}
    bone_of = {k: v for k, v in spec["bone_of"].items() if v in sk.index}
    return Fit(sk, pts, bone_of, tails=spec["tails"], frames=frames, twists=twists, no_align=spec.get("no_align", ()),
               primary={k: v for k, v in spec.get("primary", {}).items() if k in sk.index and v in sk.index}, ref_world=ref_world)
