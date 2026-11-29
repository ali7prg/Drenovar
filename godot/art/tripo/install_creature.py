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
hw = float(np.percentile(np.abs(P[:, 2]), 99.5))
e["authored_bounds_m"] = {"x": [round(x0, 3), round(x1, 3)], "half_width": round(hw, 3), "top": round(float(P[:, 1].max()), 3)}
e["body"] = [round((x1 - x0) / 2 * ds, 3), round(hw * ds, 3)]
e["groups"] = {"body": "Body"}
e["variant_masks"] = {"body": {"1": f"res://assets/creatures-v2/{sp}/{sp}_body_lod1_variant.png",
                               "2": f"res://assets/creatures-v2/{sp}/{sp}_body_lod2_variant.png"}}
json.dump(reg, open(reg_path, "w"), indent=1, ensure_ascii=False)
print("INSTALLED", sp, e["authored_bounds_m"], "body", e["body"])
