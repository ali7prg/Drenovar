"""Install a re-rigged creatures-v2 species into the game project and update its registry entry.
python3 install_creature.py <out_dir> <project> <species>"""
import json, os, shutil, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np
from gltfio import Gltf
out, prj, sp = sys.argv[1], sys.argv[2], sys.argv[3]
dst = os.path.join(prj, "assets", "creatures-v2", sp)
# runtime glTF + textures + level masks (old per-part masks and textures go)
tdir = os.path.join(dst, f"{sp}_textures")
if os.path.isdir(tdir): shutil.rmtree(tdir)
shutil.copytree(os.path.join(out, f"{sp}_textures"), tdir)
for f in os.listdir(dst):
    if f.endswith("_variant.png") or f.endswith("_variant.png.import"):
        os.remove(os.path.join(dst, f))
for f in (f"{sp}_runtime.gltf", f"{sp}_runtime.bin", f"{sp}_body_lod1_variant.png", f"{sp}_body_lod2_variant.png"):
    shutil.copy(os.path.join(out, f), dst)
# bounds of LOD1 in the bind (= first idle frame) pose
gl = Gltf(os.path.join(dst, f"{sp}_runtime.gltf"))
P = np.concatenate([gl.acc(p["attributes"]["POSITION"]) for n in gl.g["nodes"] if "mesh" in n and "LOD1" in n["name"]
                    for p in gl.g["meshes"][n["mesh"]]["primitives"]])
reg_path = os.path.join(prj, "assets", "creatures-v2", "registry.json")
reg = json.load(open(reg_path))
e = reg["species"][sp]
ds = float(e["display_scale"])
x0, x1 = float(P[:, 0].min()), float(P[:, 0].max())
# half width of the torso (legs splayed in the modelled stance do not widen the battle outline)
torso = P[(P[:, 1] > 0.45 * P[:, 1].max()) & (P[:, 1] < 0.78 * P[:, 1].max())]
hw = float(np.percentile(np.abs(torso[:, 2]), 97))
e["authored_bounds_m"] = {"x": [round(x0, 3), round(x1, 3)], "half_width": round(hw, 3), "top": round(float(P[:, 1].max()), 3)}
e["body"] = [round((x1 - x0) / 2 * ds, 3), round(hw * ds, 3)]
e["groups"] = {"body": "Body"}
e["variant_masks"] = {"body": {"1": f"res://assets/creatures-v2/{sp}/{sp}_body_lod1_variant.png",
                               "2": f"res://assets/creatures-v2/{sp}/{sp}_body_lod2_variant.png"}}
e["source"] = "tripo"   # owner's 3D model, re-rigged by godot/art/tripo (no fur-card meshes; fur is in the model)
# level looks for the new masks: R = glowing parts (runes, glowing fur tips), G = moss / fur / stone plates
LEVELS = {
    "tenerys": {"1": {"emission_strength": 0.85},
                "2": {"emission_strength": 1.05, "tint_g": [0.5, 0.56, 0.66, 0.25], "emit_r": 0.35},
                "3": {"emission_strength": 1.3, "tint_g": [0.56, 0.64, 0.78, 0.35], "emit_r": 0.9}},
    "kamneklyk": {"1": {"emission_strength": 1.0},
                  "2": {"emission_strength": 1.0, "tint_g": [0.36, 0.36, 0.4, 0.55]},
                  "3": {"emission_strength": 1.0, "tint_g": [0.3, 0.3, 0.34, 0.75], "emit_g": 0.12}},
}
if sp in LEVELS:
    e["levels"] = LEVELS[sp]
json.dump(reg, open(reg_path, "w"), indent=1, ensure_ascii=False)
print("INSTALLED", sp, e["authored_bounds_m"], "body", e["body"])
