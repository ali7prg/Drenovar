"""Bakes the fight clips of one or more species into their runtime glTF (numpy only).

  python3 -I build.py <godot/project> <species>[,<species>...] [--clips=a,b] [--out=<dir>] [--write]

Reads <project>/assets/creatures-v2/<sp>/<sp>_runtime.gltf + clip_manifest.json; the clips only depend on the
skeleton, the meshes, the manifest and the idle (frame 0, never replaced), so a rerun gives the same result.
--out writes <dir>/<sp>/<sp>_runtime.gltf/.bin (for previews), --write replaces the installed files (then run
../reimport.sh). Prints, per clip, the channel count and the IK error of the planted paws.
"""
import importlib
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from core import Body, write  # noqa: E402

STRIKER = {"attack_claw": "Toe_Front_R", "attack_slam": "Arm_L_03"}
# Track budget. Godot gives every clip of a model the union of the tracks of all its clips, so a bone track that
# no shipped clip keyed would be evaluated in every clip (the idle and the walk too). The fight clips may key the
# tracks of the clips they leave alone plus those the shipped fight clips (HEAD 79e319d) keyed on their own:
EXTRA_TRACKS = {"kamneklyk": [("Hip_L", "rotation"), ("Hip_R", "rotation"), ("Jaw", "rotation")],
                "velkor": [("Jaw", "rotation"), ("Neck_02", "rotation"), ("Nose", "rotation")]}


def budget(body, sp, authored):
    g = body.rig.gl.g
    tracks = set(EXTRA_TRACKS.get(sp, []))
    for a in g["animations"]:
        if a["name"].split("__", 1)[-1] not in authored:
            tracks |= {(g["nodes"][ch["target"]["node"]]["name"], ch["target"]["path"]) for ch in a["channels"]}
    return tracks


def reach(body, name, clip):
    """How far forward (+X, model metres) the striking part (head; the claw's paw; the oak's fist) stands at the
    clip's contact compared with its first frame: what the clip itself carries toward the target. The presenter's
    rigid lunge (landscape.strike_lunge) is reduced by it, so planted paws do not skate."""
    row = body.man["clips"][name]
    if any(abs(v) > 0.05 for v in row.get("motion", {}).get("forward_m", [])):
        return None
    ev = {e["event"]: e["frame"] for e in row.get("events", [])}
    if "contact" not in ev:
        return None
    bone = body.ix[STRIKER.get(name, "Head")]
    W = [body.sk.fk(clip["T"][f], clip["R"][f])[bone][:3, 3] for f in range(clip["frames"] + 1)]
    c = ev["contact"]
    best = max(W[f][0] - W[0][0] for f in range(max(0, c - 1), min(clip["frames"], c + 1) + 1))
    return round(max(0.0, float(best)), 2)


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    opts = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in sys.argv[1:] if a.startswith("--"))
    prj = args[0]
    only = set(opts["clips"].split(",")) if "clips" in opts else None
    for sp in args[1].split(","):
        d = os.path.join(prj, "assets", "creatures-v2", sp)
        gltf = os.path.join(d, sp + "_runtime.gltf")
        body = Body(gltf, os.path.join(d, "clip_manifest.json"))
        mod = importlib.import_module({"kornelom": "tree"}.get(sp, sp))
        body.set_budget(budget(body, sp, set(mod.CLIPS)))
        clips = mod.clips(body, only)
        for name, c in clips.items():
            assert c["frames"] == body.man["clips"][name]["frames"], (name, c["frames"])
            err = " ".join("%s%s %.3f" % (k[0][0], k[1], v) for k, v in sorted(c.get("ik_err", {}).items()))
            print("%s %-20s frames %d  ik_err %s" % (sp, name, c["frames"], err))
            if "ikframes" in opts:
                for k, v in c.get("ik_frames", {}).items():
                    print("     %s%s %s" % (k[0][0], k[1], v))
        if "write" in opts:
            out = gltf
        else:
            od = os.path.join(opts.get("out", "/tmp/fightclips"), sp)
            os.makedirs(od, exist_ok=True)
            out = os.path.join(od, sp + "_runtime.gltf")
            tex = os.path.join(od, sp + "_textures")
            if not os.path.exists(tex):
                os.symlink(os.path.abspath(os.path.join(d, sp + "_textures")), tex)
        counts = write(body, clips, out)
        man = json.load(open(os.path.join(d, "clip_manifest.json")))
        for name, c in clips.items():
            r = reach(body, name, c) if name.startswith("attack_") else None
            if r is not None:
                man["clips"][name]["reach_m"] = r
                print("   %s reach_m %.2f" % (name, r))
        with open(os.path.join(os.path.dirname(out), "clip_manifest.json"), "w") as f:
            f.write(json.dumps(man, indent=1, ensure_ascii=False))
        print(sp, "->", out, counts, "bin", os.path.getsize(out[:-5] + ".bin"))


if __name__ == "__main__":
    main()
