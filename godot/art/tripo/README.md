# DRENOVAR — the owner's 3D models on the game rigs (godot/art/tripo)

The owner's models (`DRENOVAR_01_Warriors.zip`, `DRENOVAR_02_Creatures.zip`: static Tripo meshes, one
4K colour texture each, no skeleton, no clips) are fitted onto the skeletons the game already
animates, so every clip, gait table, combat library and server timing keeps working.

| Model | Game asset | Rig / clips |
|---|---|---|
| Spearman, Swordsman, Archer, Crossbowman | `assets/army/troops06/ENG-01/02/03/04-lod1/2.gltf` | 67-bone MakeHuman soldier, troops06 clips |
| Mounted_Knight | `assets/army/troops06/ENG-06-lod1/2.gltf` | 91 bones (rider + horse), horse gaits |
| Fantasy_Wolf | `assets/creatures-v2/tenerys/` (Тенерис) | creatures-v2 quadruped, 14 clips |
| Armored_Boar | `assets/creatures-v2/kamneklyk/` (Камнеклык) | 12 clips |
| Forest_Spirit | `assets/creatures-v2/velkor/` (Лесной Велькор) | 12 clips |
| Orc_Warrior | `assets/forest_rescue/humans/lf_orc_warden.glb` (Vargash, story intro) | `human_shared`, 10 story clips |
| Monster_Tree | `assets/creatures-v2/kornelom/` (Древний Корнелом, new) | own rig and clips: `kornelom/README.md` |

## Pipeline

1. `prep.py` — FBX → work frame (glTF axes, feet on y = 0), `mesh.npz` + `albedo.png`.
2. `landmarks/<model>.json` — joint landmarks placed on the mesh (`view.py` renders the mesh with a
   metric grid and the fitted skeleton; `landmarks.py snap` centres limb joints in their cross-section).
3. `units/<id>.json` + `rerig.py` — the whole build of one game asset:
   * skeleton fit (`fit.py`, `rigspec.py`): every joint placed on the new body, bone alignment from
     landmarks, weapon frames from shape matching with the old weapon;
   * meshes: weapons split off as rigid parts on the hand bone, quadric decimation to the LOD budgets
     with UV seams kept, detail normal map from the albedo;
   * weights: soldiers — the old model's own weights posed into the new stance, pruned to skeleton
     neighbours, faces spanning far-apart bones torn, fused hands rigid on the wrist, rivets glued to
     their surface; creatures and the orc — bone heat on a voxel proxy, pruned, with rigid jaw /
     ears / tusks / antlers;
   * clips: soldiers keep the old local rotations; creatures and the orc are retargeted as deltas from
     the modelled stance (`retarget: delta`), so a clip's first idle frame shows the model as modelled;
   * per-frame fixes baked into the clips: the crossbowman's left hand solved onto the stock, the
     horse legs solved by IK so hooves stay planted (`leg_ik`), the archer's string and nocked arrow
     (`bowstring`), lying clips lifted so nothing goes into the ground (`ground_clips`) and the legs of a
     falling animal turned from the modelled spread to lie along the ground (`unsplay`).
4. `install_units.sh` / `install_creature.py` — copy into the project (creatures: registry bounds,
   battle outline, level masks); `reimport.sh` — Godot keeps a glTF import while the `.gltf` text is
   unchanged even when its `.bin` changed, so the cached scenes are dropped before importing.

After `install_units.sh` (build 1028, numpy only, both edit the installed model's `.bin` in place — run
`reimport.sh` afterwards, then `combat_v010/tools/build_troop_animations_troops06.gd`):

* `legweights.py --write <ENG-01-lod1.gltf> <ENG-01-lod2.gltf>` — the weight transfer leaves the lower half of
  the spearman's right shin on the thigh's twist bone and some boot vertices on the toe (a hook over the heel
  in Idle and Walk); the lower leg keeps the thigh only in the knee's blend. Without `--write` it reports.
* `offhand.py <ENG-04-lod1.gltf> <ENG-04-lod2.gltf> --side L --holder wrist.R --from Attack:0.2333 --stance Idle
  --ends Crossbow_Reload,Hit --write` — the off-hand lock of `rerig.py` follows the old model, whose Idle
  carried the crossbow in one hand at the hip (the grip is out of the other arm's reach there); the stance
  becomes the two-handed ready pose of the Attack clip, and Attack / Reload / Hit start and end in it.

Checks while building: `preview.py` (numpy skinning filmstrips of any clip, `PV_WEIGHTS=1` colours by
bone), `stretchcheck.py` (vertices torn away from their bone), `weaponcheck.py`, `hoofcheck.py`,
`deathlow.py`.

```bash
python3 -m venv /opt/tools/bpyenv && /opt/tools/bpyenv/bin/pip install bpy==5.2.5 numpy scipy pillow
PY="/opt/tools/bpyenv/bin/python -I"
$PY prep.py -- Spearman.fbx work/Spearman            # Mounted_Knight: add 0 (it is already turned)
$PY rerig.py -- units/ENG-01.json work out/ENG-01    # units/*.json read the original rigs from .orig/
./install_units.sh out ../../project ENG-01          # creatures: python3 install_creature.py out/velkor ../../project velkor
../../project/../art/tripo/reimport.sh ../../project "ENG-01-lod*.gltf"
# then in godot/project: combat_v010/tools/build_troop_animations_troops06.gd, qa_troops06, qa_warriors,
# qa_gait, qa_hoof_contact, qa_creatures_v2, qa_creatures_v2_lifecycle; portraits: tools/bake_unit_portraits.gd
# + ../art/ui/units/finish_portraits.py, ../art/creatures-v2/tools/media.gd --what=portraits + media.py
```

`.orig/` (git-ignored) holds the pre-Tripo rigs the configs read: `git show <commit before 8e10bb52>:<path>`.
