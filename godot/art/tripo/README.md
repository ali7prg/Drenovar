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

Build 1029, the recruitment stage (owner's screenshots of the training window; numpy only, run on the
installed models after the 1028 tools, then `reimport.sh`, then the portrait bake below):

* `straighten.py --width 0.056 --write <ENG-02-lod1.gltf> <ENG-02-lod2.gltf>` — the swordsman's leaf-shaped,
  lopsided blade read as a bent sabre: a new straight blade (diamond section, even taper) on the grip's own
  axis, the hilt as modelled, UVs in a steel triangle of the old blade.
* `bowfix.py --write <ENG-03-lod1.gltf> <ENG-03-lod2.gltf>` — three tip-to-tip sliver faces in the Tripo bow
  (the sculpt's string) stayed a second, straight string whenever the rigged one is drawn.
* `lance.py --write <ENG-06-lod1.gltf> <ENG-06-lod2.gltf>` — the knight's 0.98 m pole with an 18 cm hole under
  the hand becomes a 2.13 m lance: butt down 0.4 m, pennant and head up 0.75 m, a plain round shaft between.
* `showcase.py --write <ENG-01..04-lod1.gltf> <ENG-06-lod1.gltf>` — the `Recruit_Showcase` clip the stage
  (`UnitStage.showcase_clip`) and the card bake play: for the foot soldiers the combat stance each model was
  sculpted in (the bind pose: upright, feet flat, weapons in hand), breathing, the archer at full draw with
  the string on the arrow's nock, the archer and the crossbowman turned on the plinth (55 / 30 deg) so the
  first view shows the weapon; for the knight his own clip with the left arm turned so the shield hangs face
  out (it lay flat like a tray). LOD1 only: the field (LOD2) never plays it.
  The combat libraries need no rebuild (no clip they read changes). A rebuild after `showcase.py` is still
  harmless but no longer byte-stable: the clip keys every joint, so Godot's importer keeps the rest-pose
  tracks it used to drop as immutable in every clip (9-10 constant tracks more per clip, up to 0.4 deg of
  re-sampling difference).

Build 1030, holes on the recruitment stage (owner's video and screenshots: the backdrop showed through the
spearman's tabard, the sleeves, the shields and the knight's lower back; run on the installed LOD1 models after
the 1029 tools, then `reimport.sh` with the texture policy, then the portrait bake):

* `showcase.py --write <ENG-06-lod1.gltf>` (before `holes.py`: it cuts what it appended last time off the
  `.bin`) — the knight stands in his sculpt like the foot soldiers (upright in the saddle, the lance upright in
  the right hand, the shield on the left arm cross out, the horse square): his rig's own showcase clip, with
  the lance raised and the left arm turned in 1029, opened the tears round his arms and waist («руки
  прозрачные»). Its clip is replaced (`replace`), the swivel is gone.
* `holes.py --write <ENG-01..04-lod1.gltf> <ENG-06-lod1.gltf>` — every hole the rig build cut into the Tripo
  shells (torn faces, weapons split off the arm, decimation slits) gets a patch: triangles over the rim's own
  vertices, textured with the cloth round the hole carried on into it (the surroundings laid flat at the model's
  texel density, shift-map inpainting), in a StageFill mesh with its own atlas `<id>_stagefill_albedo.jpg`.
  Openings (sleeves, hems, the neck: a bone runs through them), flap outlines and loops over 1.2 m stay open.
  The game shows StageFill only on the stage and in the card bake (`WarriorVisual.prepare` hides it); the stage
  also draws the troops' cloth two-sided, so what is left of a slit shows cloth, not the backdrop. Needs
  `opencv-contrib-python-headless` and Pillow besides numpy; reruns on a model that has StageFill refuse. The
  geometry reproduces byte for byte; the inpainted atlas may differ in a few dozen pixels between runs.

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

## Build 1032: the knight's horse on its hooves (`horsepitch.py`)

The field horse of ENG-06 stood with its front hooves 2.6-3.1 cm in the ground in every clip (the sculpt's
front soles reach lower under their joints than the hind ones). `horsepitch.py` pitches the whole rig
(horse and rider, nothing deforms) about the hind contact line by the least angle that brings every planted
hoof onto the floor, per clip (the clips without a root rotation track share the rest pose's angle), and
lifts it by the remainder: HorseRoot's rest rotation and its rotation/translation keys only. Result: all
four hooves +0.2…+1.0 cm in Idle, Walk, Trot, Run, Attack, Hit, Mounted_Drill (pitch 1.1°, lift 2-3 cm);
Recruit_Showcase and Death are left as they were. LOD2 takes LOD1's angles so a LOD switch does not move it.

```bash
python3 -I horsepitch.py ../../project/assets/army/troops06/ENG-06-lod1.gltf --write --params-out units/ENG-06-horsepitch.json
python3 -I horsepitch.py ../../project/assets/army/troops06/ENG-06-lod2.gltf --write --params-in units/ENG-06-horsepitch.json
# then drop .godot/imported/ENG-06-lod*, --import, combat_v010/tools/build_troop_animations_troops06.gd
# (keep only ENG-06.res and its manifest entry: the other libraries are unchanged)
```

## Build 1035: the beasts' fight clips (`fight/`)

The attacks, hits, deaths and roars of the four hunted creatures (tenerys, kamneklyk, velkor, kornelom) are
authored directly on the installed runtime skeleton: the creatures-v2 source rigs (Blender 5.3, full sculpt) and
the owner's Tripo FBX are not in the repository, so the retarget route above cannot rebuild them. `fight/` is
numpy only and reproducible: a clip depends on the skeleton, the meshes, the manifest and the idle's frame 0
(the base pose, never replaced). Poses are virtual rotations in the creature frame (+X nose, +Y up, +Z right),
legs are solved by IK with planted paw joints (near the end of the reach the heel rises about the planted toe; the
tilt each paw needs is eased over neighbouring frames, at most 9 deg/frame, and a planted paw whose pads would sink
is raised a few millimetres on its spot), joints of a paw in the air are eased to <= 27 deg/frame, steps into a strike
keep pace with the body (`body_step`), the charges gallop and then bound back along the manifest's return curve
with every stance hoof held on its world spot (`Gallop`, `Retreat`), tails get damped follow-through, a clearance
pass keeps swinging paws, tails, heads and the trunk over the floor, and `death.py` lays the
body on its side (planted legs released one by one, each limp leg brought along an IK path to a lying pose,
then smoothed, despiked to <= 22 deg/frame over the whole fall and settle, and lifted where anything still goes
under). `tree.py` does the same
for the walking oak (limbs, roots, a topple about its base).

Clip names, frame counts, fps, loop flags, event frames and the root motion (`motion.forward_m`) stay as the
manifest has them; the meshes, skin and the first accessors and buffer views stay byte-identical (only the
animation tail of the `.bin` is rewritten, unchanged clips are copied). Track budget: Godot gives every clip of
a model the union of the tracks of all its clips, so the authored clips key only the bones the shipped clips
keyed (`build.py` `budget()` / `EXTRA_TRACKS`); a bone outside it hands its rotation down to its children
(`Body.set_budget`), and `write()` refuses a channel outside it. `build.py` adds `reach_m` to the manifest
rows of in-place attacks: how far forward the clip itself carries the head (claw: the paw; slam: the fist) at the
contact; `landscape.strike_lunge()` (city, world) and `actor_director.guardian_strike_reach()` (forest) take it off
the rigid lunge, and the in-place strikes step far enough into the blow that almost nothing is slid rigidly.

```bash
cd godot/art/tripo
python3 -I fight/build.py ../../project tenerys,kamneklyk,velkor,kornelom --out=/tmp/fight   # preview build
python3 -I fight/build.py ../../project tenerys,kamneklyk,velkor,kornelom --write            # install
GODOT=gd bash reimport.sh ../../project "tenerys_runtime.gltf" "kamneklyk_runtime.gltf" "velkor_runtime.gltf" "kornelom_runtime.gltf"
python3 -I fight/measure.py ../../project/assets/creatures-v2/tenerys/tenerys_runtime.gltf ../../project/assets/creatures-v2/tenerys/clip_manifest.json death
python3 -I fight/popcheck.py ../../project/assets/creatures-v2/tenerys/tenerys_runtime.gltf attack_bite death
python3 -I fight/strip.py -- out.png 300 side,game "<gltf>|<manifest>|attack_bite|0,6,10,16|after"   # needs bpy
# then in godot/project: qa_creatures_v2, qa_creatures_v2_lifecycle, qa_anim_1028_field --fixed-fps 30, qa_hunt,
# qa_world_hunt, qa_combat_v010, qa_battle_fx, qa_combat_presentation, qa_combat_audio, forest qa_anim_1028
```

`--write` reads the installed files it replaces, so a rerun on an installed build gives the same bytes (the
clips it does not author are copied from what is installed).
