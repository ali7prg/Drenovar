# ForestWorld API (world layer → gameplay layer)

Owner of implementation: world-layer agent (`src/forest_rescue/world/*`, hooks in `src/landscape.gd`).
Consumer: gameplay agent (`src/forest_rescue/game/*`, hooks in `src/main.gd`).
Only additive changes; record them at the bottom.

Access: in the city scene `stage.forest_world` (Node3D, script `res://src/forest_rescue/world/forest_world.gd`).
It is `null` in the world-map scene.

```gdscript
signal world_ready                                  # chunks/terrain/fog prepared for first frame
signal fog_reveal_finished(revision: int)

func apply_adventure(adv: Dictionary) -> void       # state.adventure (CONTRACT §3) or {} if absent
func is_locked() -> bool                            # true when access.unlocked == false or no adventure
func height_at(x: float, z: float) -> float         # final ground height incl. earthworks/bridge deck
func ground_point(x: float, z: float) -> Vector3
func site_anchor(site_id: String) -> Dictionary     # {center, cage, guardian, artifact, approach,
                                                    #  plate_left, plate_right, landmarks:{symbol:Vector3}, cage_yaw}
func poi_position(target_id: String) -> Vector3     # CONTRACT targetIds incl. lf_home_reception
func route_points(route_id: String) -> PackedVector3Array
func trail_path(from_id: String, to_id: String) -> PackedVector3Array   # v3.3: shortest drawn trail between CONTRACT ids
func arena_entrance_yaw_deg() -> float               # v3.3: atlas entranceYawDeg of the boss arena
func actors_root() -> Node3D                        # parent for adventure actors (fog-aware culling)
func props_root() -> Node3D                         # parent for site props (cages, mechanisms)
func fog_cleared_at(x: float, z: float) -> bool     # terrain visibility, including city patrols
func play_entrance_reveal(duration_ms: int) -> void # hall III unlock corridor (instant if reduced motion)
func set_reduced_motion(on: bool) -> void
func pin_area(id: String, center: Vector3, radius: float) -> void   # keep chunks full-detail
func unpin_area(id: String) -> void
func focus_bounds() -> Rect2                        # camera-allowed XZ rect (city ±56 + forest ±112)
func set_boss_arena_state(state: String) -> void    # locked|available|active|defeated (dressing)
func set_site_post_state(site_id: String, step: int) -> void  # after-rescue dressing (open door, ribbons…)
func perf_snapshot() -> Dictionary                  # {full_chunks, proxy_chunks, instances, tris_est, …}
func focus_on(position: Vector3, zoom := -1.0) -> void      # v2: city-camera fly-to (no new camera mode)
func focus_site(site_id: String, zoom := 42.0) -> void
func focus_entrance(zoom := 46.0) -> void
func set_sight_points(points: Array) -> void          # v2: extra sight circles Vector4(x, z, radius, strength)
func resource_tree_position(id: String) -> Vector3    # rendered (= pick) position of a resource tree
func area_displayed(x: float, z: float, radius: float) -> bool   # v3: any displayed-clear fog cell near (x, z)
func kit_status() -> Dictionary
func layout_info() -> Dictionary                      # {layoutId, layoutVersion, seed, remapStats, apiVersion, flag…}
```

Coordinates: game XZ = atlas XZ (`delivery/data/world-atlas.json`), +Y up, north = -Z.

`perf_snapshot()` (v3) also reports `landmark_tris` (visible landmark/arena triangles at the chosen
LOD), `fog_culled` (instances removed because they stand deeper than 3 m inside fog) and
`fog_cull_ms` (CPU time of the last cull, run only when the fog projection changes).

## Changelog
* v1 (2026-11-18) initial.
* v2 (2026-11-18) additive: focus_on/focus_site/focus_entrance, set_sight_points, kit_status, layout_info.
* v3 (2026-11-19) world layer v2 (kit v2 + layout v2 + fog v2); API additive only:
  - `area_displayed(x, z, radius)`; `perf_snapshot().landmark_tris`; `API_VERSION` 3.
  - Layout `lf_forest_layout_v2` (`data/forest_rescue/world/forest_layout_v2.json`, builder
    `world/tools/build_forest_layout.gd`): every resource id kept; outer trees moved off the old
    spiral to natural spots (≤ 4 m, clearance pushes ≤ 6.5 m keep the stump inside its ±6.7 m
    prepared-site plot); inner (±56) trees jittered ≤ 3.5 m (≤ 4 m on the entrance) off the spiral rows (same side of every
    plot square, ≥ 1.8 m off town roads; if the player's property covers the jittered spot the tree
    is drawn at its original spot). `selectable_trees[].p` and `resource_tree_position()` are the
    rendered positions; the pickable set is decided on the original spot exactly as the legacy forest.
  - Fog v2: `fog_cleared_at()` / projection rules unchanged (server cells only, the camera never
    reveals, hall I–II = whole outer forest fogged, entrance corridor 1200 ms). Visual changes only.
  - Actors under `actors_root()` keep the canopy fade; trees/landmarks under fog now erode/darken
    by fog density (no gameplay effect).
  - Under fog nothing renders but the fog: every canopy instance (trees, impostors, understory)
    standing more than 3 m inside unexplored ground is removed from the GPU buffers when the
    projection changes; landmarks/arena hide unless displayed ground is within their radius + 3 m;
    props/actors keep the `fog_cleared_at()` rule. The pickable resource list is unaffected.
  - Inner (±56) trees on the hall-III entrance (horse spot r 3.9 m, entry trail ±3 m) may move up
    to 4.0 m (other inner trees ≤ 3.5 m). The entry trail ribbon starts at the horse origin.
  - The city river strip gets the world-layer river material (flag ON only; found by its shader,
    landscape.gd unchanged).
  - Fog look v3 (iter10–11, visual only): painted mist texture quilted from art/07 + art/18
    (`assets/forest_rescue/world/lf_fog_painted.png`, tools/build_fog_texture.py), soft cauliflower
    domes, wrap lighting / silver lining / haze at grazing angles, light wisps and a translucent haze
    bank over the revealed edge, drift 0.45 m/s (frozen with reduced motion).
* v3.1 (2026-11-19, integration pass — additive, API_VERSION unchanged):
  - Boss arena v2 LODs: `lf_boss_arena_assembled{,_lod1,_lod2}.glb` are switched as whole files by the
    city zoom (LOD0 ≤ 34, LOD1 ≤ 85, LOD2 beyond; LOD2 also when the arena is far from the camera
    target). The wanted file is loaded on a worker thread and swapped in; the previous instance is
    freed, so only one arena file is resident. Painted kit material (k 0.35) like the landmarks.
    `landmarks.finish_arena_load()` completes a pending swap synchronously (QA stills only).
  - Zero-through-fog for the arena: every arena part (rim pines, rocks, banners inside the arena
    GLB) follows the kit-instance rule (`area_displayed(part centre, part radius)`), and the arena's
    painted materials are registered as fog receivers. `perf_snapshot().landmark_tris` counts only
    the visible arena parts.
  - `clock_source: Callable` (optional property): the gameplay layer sets `client.server_now`, so
    the sight circles follow the presentation clock (fixed-fps movies); real time when unset.
  - Painted shader include (`forest_painted.gdshaderinc`, shared with actors/props): optional
    uniforms `albedo_uv2` (glTF baseColorTexture.texCoord 1), `use_variant_mask` / `variant_mask` /
    `tint_cloth` / `tint_hair` (captive look variation through `<civilian>_variant_mask.png`). Defaults
    leave the kit unchanged.
* v3.2 (2026-11-21, checkpoint-2 P0 — API additive, API_VERSION unchanged):
  - No screen-door dither anywhere: the Bayer canopy fade, the Bayer fog cover and the impostor fade are
    removed. Fog receivers (kit trees, landmarks, impostors, actors/props) now fade parts below the cloud top
    smoothly into the mist colour (`fog_receive().x`), never erode or discard them; leaf cards keep their
    alpha test only (a tree always keeps its whole crown). The alpha-blended fog shell does the covering.
  - Crown cut-away removed: `ForestKit.set_fade_circles` and the `fade_circles` uniforms are gone; actor metas
    `canopy_fade_radius` are replaced by `occluder_height` (m, default 2.0 actors / 2.6 props); the meta
    `no_canopy_fade` still excludes markers/decals.
  - Layout camera clearance (`forest_layout_v2.json`, rebuilt): no crown between the fixed city camera and a
    unit on a trail (±1.6 m), in a glade, the arena or at the horse spot/home reception
    (`Rules.crown_capsule`, measured crown shapes `Rules.CROWN_SHAPE`). Ambient trees that would hide one are
    planted young or not at all (understory instead); resource trees keep their ids and displacement limits
    (≤ 4 m / 6.5 m outer, ≤ 3.5–4 m inner), take a clear slot when one exists, otherwise the young look; the
    rest (`cameraOccluders`, 93 ids) are faded at runtime. Understory also stays out of reserve masks.
  - `occluders` (ForestOccluders, forest_occluders.gd): every 0.2 s the trees whose crown hides a visible
    actor/prop near the camera focus (zoom ≤ 80) are drawn — at most 8, nearest first — by a per-tree copy
    that composites the WHOLE tree over the scene at 0.35 opacity (forest_wind_fade*.gdshader, screen copy,
    `instance uniform tree_opacity`), fading in 0.3 s / out 0.45 s; the canopy/impostor instance is hidden
    meanwhile (`canopy.set_instance_hidden`, INSTANCE_CUSTOM r = 1 kit / b = 0 impostor) and a shadow-only
    copy keeps the shadow. `occluders.last_query` reports targets / candidates / hiding / ms.
  - Fog look (delivery spec WORLD_LAYOUT_AND_FOG_RU §79–95): the soft edge lies entirely on the fog side of
    the explored boundary (2.5 m blend band + ≤ 1 m wind lobes; revealed cells receive no fog), opaque past
    the band (density 0.9 /m, top rises to canopy height within ~10 m, camera-near cap unchanged); the wisp
    sheet and haze bank over revealed ground are removed. Known forest away from the squad and the mare
    (outside the sight circles: reveal radius 10 m, falling off to 14 m) stays visible dimmed by
    `DIM_EXPLORED` 0.09 as a plain darkening (no haze colour, never inside the town). Projection rules are
    unchanged: fog opens only from server cells (squad's confirmed checkpoints, entrance corridor).
  - Gameplay layer (forest_game.gd): while the squad or an escort is under way the client reads `/api/state`
    every 1.2 s of server time, so each committed checkpoint reveal dissolves on its own (~2 s per cell)
    instead of all at once on arrival.
* 1036.13 · The cloud mask suppresses narrow slivers of inaccessible scenery between
  confirmed trails using a two-cell closing. Unseen routes (both server and drawn paths),
  sites and landmarks retain a buffer. This is display-only. The server projection,
  `displayed_bits` and `fog_cleared_at` still govern gameplay. The cloud mask is never saved.
* 1036.12 · Explored cells, including their corners, are clear at all distances from the party.
  The ground and receivers clip the wind, cliff blend and shadows on the unknown side of the frontier.
  A saved journey restores without a fade. New checkpoints dissolve for 0.8 seconds (lead 0.45 seconds).
  Supersedes the previous dimming and wisp overlap described below. The server projection is unchanged.
* build 1035 (2026-12-12, fog like Viking Rise — visual only, API_VERSION unchanged; the owner's reference
  replaces the v3.2 fog look): the fog is a bright cloud deck with one scale hierarchy — a few big soft masses
  (~30–80 m) carrying most of the light and shade, broad soft blue-grey troughs between them, ~16 m puffs
  clumped on their sunlit tops, ~8 m detail only close up (it fades out with the camera's zoom), slow drift +
  churn — that thins over ~12 m at the explored edge (`ForestFog.EDGE_OUT / EDGE_SCALE / WISP_REACH`; an
  explored cell centre next to fog shows at most faint wisps ≤ 0.25, an unexplored one is ≥ 0.37 covered, 12 m
  in ≥ 0.93), wisps spill ≤ 5.5 m over explored ground and cast faint cloud shadows there; on a cliff or a gorge
  wall the coverage is read where the view ray lands on the ground blurred over ~8 m (height map B), so the bank
  spills softly over the edge instead of hanging down the wall. The deck height follows coverage
  (`ForestFog.deck_height`: 0.3–2.2 m mist at the thin edge, `DECK_MAX` 13.5 m above the ground where the cloud
  is opaque, so canopy disappears under it); per-cell tops are baked on the CPU with a camera-near cap and a
  view-slope limit (`VIEW_DROP`) so the shell never folds (one fog fragment per pixel). Canopy instances are
  kept to `FOG_BAND` 11 m inside unexplored ground (was 3 m) by `ForestFog.tree_kept()` (dropped where the cloud
  is ≥ 0.6 opaque unless the deck there is capped below `TREE_TALL`); receivers rebuild the shell surface and
  veil only the parts of a crown above it, grading into the fog colour. The reveal parts the clouds from the
  middle of the opened cells: coverage in an opening never drops below its final value, the deck keeps its
  height until the cloud has thinned, no cloud shadow falls on an opening. Landmarks / props / actors / POIs
  keep their rules. New: `ForestFog.coverage_range(x, z)` (CPU mirror of the shader's coverage),
  `set_target_sdf()` and private shells (`src/fog/edge_clouds.gd`: clouds at the edge of a city drawn without
  the forest layer), the height map's G (true ground) and B (blurred ground) channels, shader `debug_view` (QA:
  `qa_fog_1035.gd`). The painted mist texture `lf_fog_painted.png` is no longer used.
* v3.7 (2026-11-21, winch material path + close-zoom foliage — no gameplay API change, API_VERSION unchanged):
  - Winch (lf_mechanism_winch_sequence, props v2 iter 24) rebuilt on the props v2 material path
    (`forest_rescue/blender/assets/props/v2/pv2mat.py`, `mattex.py`; a module opts in with `MATERIAL_MODE`):
    modelled geometry (25 / 16-tooth gears with hubs and spokes, bolts, forged crank, turned grip, modelled grass
    blades), one seamless painted-style tile per material (wood, iron, rope, stone, brass, ground, grass, void;
    `<id>_<material>_c.jpg` next to the GLB, VRAM compressed), UVs box-mapped in metres (TEXCOORD_0, repeat),
    no alpha, no painting projection. The projection atlases `<id>_c.jpg / _n.png / _lod1_c.jpg / _lod2_c.jpg`
    are gone. Same nodes and clips; new node `pit_void` (dark pit mouth). In `lf_rope_release` the big gear turns
    with the drum and the pinion the other way at 25/16 = 1.5625 (crank 1:1 on the axle).
  - Meta `vertexAO: true` (new, additive): COLOR_0.a = sqrt((F - 0.42) / 0.58), F = baked ambient occlusion x soft
    sun shadow; `ActorRig.apply_look` then builds the painted material with `use_ao` for surfaces that carry
    vertex colours (never wind). Assets without the flag are unchanged.
  - ActorDirector: the winch's big_gear / pinion are sampled with the drum in the stable and live poses;
    `device_spot()` stands the winch screen-left of its key spot (+1 m back) when the site's cage would hide it
    from the city camera; `device_focus()` is the mechanism UI camera target (winch zoom 24); `pit_void` is lifted
    0.29 m onto the terrain; the site name tag hides while a mechanism UI of that site is open.
  - Close-zoom foliage (zoom 24–30: mechanism UI, battles). Identified with `--tint-kinds`: the dark-speckled blobs
    round the glades are the kit brambles and young (small-scale) golden oaks. The speckle is the dark painted
    interior of their leaf-card tiles. The painted include now samples kit leaf cards (`lf_foliage*`, cutout) no
    finer than mip `foliage_min_lod` (`ForestKit.FOLIAGE_MIN_LOD` 1.6), lifts texels darker than `foliage_floor`
    (0.75) x the card's own colour 2.5 mips coarser, and applies a hue-kept luminance floor
    (`foliage_lum_floor`, 0.05 linear). Both lifts fade out over mip 3..4, so zoom 68 / 120 and the impostor bake
    keep the painted contrast. `--no-foliage-min-lod` turns it off (A/B). Impostor atlas re-shipped (the include's
    md5 is part of the signature).
  - QA: `qa_forest_perf.gd` look segments `t_winch_ui` (mechanism UI) and `t_bush_z120`; `--tint-kinds` (with
    `--save-frames`) also saves `<segment>_tint.png` with every forest MultiMesh drawn flat in its kind's colour.

* v3.6 (2026-11-21, phone memory + hot paths — no gameplay API change, API_VERSION unchanged):
  - Every 3D texture under `assets/forest_rescue/**` (187, incl. the shipped impostor atlas) imports VRAM
    Compressed, high quality (BPTC desktop / ASTC 4x4 iOS), mipmaps on, normal maps with the normal-map setting
    (`forest_rescue/tools/forest_textures_vram.py`; `--keep=` keeps a texture lossless).
  - Fog: `fog_reveal_t`, `fog_reveal_curl`, `fog_dim_strength`, `fog_sight_0..7`, `fog_sight_count` are project
    global shader uniforms (project.godot [shader_globals]) set once per change, not per receiver material.
    `ForestFog.set_target()` computes the distance fields on a worker thread for animated (gameplay) updates and
    emits `target_applied`; ForestWorld culls on that signal. ForestCanopy.set_cull() reuses a mixed cell's
    filtered instances while its fog samples are unchanged (`cell_key`, spatial bucketing).
  - Battle: ActorDirector indexes the fight timeline once (`timeline_window`, `timeline_hp`, binary search) instead
    of scanning every event per actor per frame.
  - Kit fallen trunk (P2.7b): runtime albedo override `lf_bark_fallen_v2_c.jpg` (real painted bark / moss on the
    unseen faces, no mirrored camo); the vendor file is unchanged.
  - Local QA server copy: TROOPS = ENG-01/02/03/04/06 (production roster); tests and the local starter moved from
    ENG-09 to ENG-01.

* v3.5 (2026-11-21, layout pass 4 + phone-build readiness — no gameplay API change, API_VERSION unchanged):
  - Impostors ship in the pack: `res://assets/forest_rescue/impostors/forest_impostors.png` (imported lossless with
    mipmaps, same 320 px cells) + `forest_impostors.json` (cells, signature, kit GLB md5s). `ForestImpostors.bake()`
    loads them (threaded) when the signature matches, else the user:// cache, else bakes at runtime (fallback);
    `ForestImpostors.source` = shipped | cache | baked. The signature is export-safe (bake keys, FOLIAGE_LOOK, kit json
    and painted-shader digests; no directory listing / mtimes); the kit GLB md5s are compared in the editor only.
    Re-ship after a look / kit change: any rendering run with `-- --ship-impostors`, then import.
  - Loading: the terrain bake runs on a WorkerThreadPool task (the city keeps drawing frames); the world setup
    yields a frame between its heavy steps (kit, canopy, paths, river, water, quarry, impostors, fog, landmarks).
  - Export safety: ActorRig reads UV2 material names from `res://assets/forest_rescue/uv2_materials.json`
    (`world/tools/build_uv2_manifest.gd`; raw .glb only as an editor fallback); ForestKit lists kit GLBs with
    `ResourceLoader.list_directory` (an exported pack lists `*.glb.import`).
  - Arena assembled LOD0/1/2 GLBs reference shared textures (the kit's lf_foliage_atlas / bark / limestone, the
    banner / fossil-wall extractions) instead of three embedded copies (`forest_rescue/tools/dedupe_glb_textures.py`).
  - Layout pass 4: south pines bigger away from the trails; ambient pines over a trail point with more than 16
    crowns are dropped (`TRAIL_CROWN_LIMIT`, ForestOccluders.MAX_FADED 18). Ground: art/01 meadow grade
    (`forest_ground.gdshader` meadow_grade), camp pads; limestone warmer (ring / quarry); mist wisps off
    (`ForestWater.MIST_ENABLED` false: they read as fog of war). Winch v2 (lf_mechanism_winch_sequence) keeps the v1
    node / clip contract.
  - Entry time-slicing (iPhone): fog noise generated on a worker thread (`ForestFog.prepare_noise_async`), landmark GLBs
    loaded on worker threads and instanced ≤ ~8 ms per frame (`await ForestLandmarks.populate()`), impostor meshes one
    species per frame; `ForestWorld.setup_stage` names the running step (entry probe). ActorDirector warms every adventure
    model + reward FX once per session (`warm_pipelines`, far below the terrain for 3 frames); boss-fight wedge
    tightened to ±0.17 rad inside the entrance gap (the wing soldiers stood behind the entrance rocks).
  - Squad roster (production, 2026-11-21): the squad panel offers only ENG-01/02/03/04/06 (`adventure_panels.gd`
    RECRUIT_ORDER); the soldier model fallback is ENG-01; QA fixtures / e2e armies use ENG-06 for ENG-07, ENG-01 for ENG-09.
  - QA: `qa_forest_captives.gd` (12 sites caged, exit, escort; one still per act), `qa_forest_arena_camera.gd`
    (boss + squad in frame and unoccluded in the hunt / fury / last_stand fight camera: each actor drawn flat magenta with
    and without the depth test, ≥ 60 % of the silhouette visible), `qa_forest_perf.gd --entry`
    (entry frame times) and per-segment frame-time p50/p95/p99/max, texture / video memory and pipeline compilations.

* v3.4 (2026-11-21, layout passes 2–3 — no API change, API_VERSION unchanged):
  - Atlas lake enlarged (CONTRACT v1.4): ellipse centre (97.2, 32.4), 18.5 × 10 m, across the channel south of the
    bridge; the glade 09 → hunter shelter trail runs along its south-west shore (fog reveal by normal play).
  - `forest_layout_v2.json` (same id / version, resource ids and count unchanged): outer resource trees are moved
    into groves of their own zone (median move ≈ 15 m) — big canopy crowns at the art/01 scale (oaks 0.7–1.25,
    pines 0.85–1.2) with young trees tucked behind them, sunny meadows between the groves and along the camera
    side of the trails, the dense dark south pines kept; trees may stand in front of trail walkers (the runtime
    whole-tree fade, `ForestOccluders.MAX_FADED` 18, reveals them), never in front of a glade, the arena or the
    horse spot. Route trunk clearance `Rules.ROUTE_TRUNK_MARGIN` 0.8 m + `ROUTE_CROWN_OVERHANG` 0.2 × crown.
  - Look (forest materials only; the city keeps its sun, ground and buildings): painted light from the screen's
    upper left (`ForestWorld.PAINT_LIGHT_DIR`), region colour grade with luminance-only contrast
    (`GRADE_*` in forest_painted.gdshaderinc / forest_impostor.gdshader), soft crown shadows and warm meadow /
    ochre camp-pad tints in the ground bake (TERRAIN_VERSION 25), impostor cells 320 px, kit rock variants
    `limestone` (quarry, arena ring) and `wet` (waterfall face), bridge tower roofs + banners, fossil ribs and
    skull at the arena wall, camp props ×1.25, the fog shell out to ±480 m.
  - QA hooks: `ForestKit.set_grade_enabled(bool)`, `ForestImpostors.set_grade_enabled(bool)` (city same-state diff).

* v3.3 (2026-11-21, atlas v2 — API additive, API_VERSION unchanged):
  - The world copy of the atlas is v2 (`data/forest_rescue/world/world-atlas.json` = `lost_forest_atlas_v2`,
    art/01 masterplan network; CONTRACT v1.3): 47 routes `lf_trail_<from>__<to>` + `lf_route_bridge`, junctions
    `lf_junction_*`, landmark spots `lf_mark_*`, glade `lf_glade_el`, arena (18, -92) with `entranceYawDeg` 72.9,
    river `features` lake (101, 38) r 11 / pond (15, -70) r 6.5. v1 route ids (`lf_route_entry`, `lf_route_NN_MM`,
    `lf_route_boss`) are gone; `route_points()` takes the v2 ids. The decorative (visual-only) trails are retired:
    every drawn trail is a server way.
  - `trail_path(from_id, to_id)`: the drawn trail (terrain-profile heights) of the shortest walk over the network
    between two CONTRACT ids (`lf_key_NN` / `lf_site_NN:*` → its glade, `lf_boss_ancient_maw` → the arena,
    `lf_home_reception` → the horse origin), never through another site's glade (the server rule); empty when
    unknown. The director's golden preview dots use it (was: consecutive v1 route ids).
  - `arena_entrance_yaw_deg()`: the arena gap's facing (atlas). The arena GLB, the boss framing and the mare's
    wait point follow it (was a 5.4° constant).
  - Atlas regions (`ForestAtlas.region_sector_weights`, REGION_NAMES): golden grove (top / top-left), west mixed
    oaks, arena rock (top-right gorge), east willows, river, south pines, sw quarry, town belt — used by the layout
    builder zones and the ground tint (sunny meadow under the grove, dark mossy floor under the south pines).
  - `forest_layout_v2.json` rebuilt on atlas v2 (same layout id/version; resource ids unchanged): grove oaks at
    1.35–1.8 absolute scale with open meadows, birches round glade 01, the hollow oak beyond the end of its spur,
    reeds/willows round the lake, the pond and the marsh pools, quarry ledges round the mine and glade 05.
  - Water (`ForestWater`, forest_water.gd/.gdshader, forest_waterfall.gdshader): the reedy lake (river level,
    seamless with the restyled river), a perched lily pond with a waterfall from a limestone outcrop next to
    `lf_junction_waterfall` (22.6, -64.7), three marsh pools below glade 07; terrain basins in ForestTerrain
    (`water_bodies`, TERRAIN_VERSION 12). Hidden under unexplored fog like every forest visual.
  - Landmarks at the atlas marks (watchpost, standing stones, quarry mine, hunter shelter), the dead-tree set
    (arena pillars + bones modules around a bare white tree built from kit bark), a camp at every glade (13)
    with per-glade styles (tent / bare frame / fire ring / fire + bench, supplies, lanterns, rope, signposts,
    stone wall, split-rail fences, hide racks, drying frames, lean-tos; mirrored/rotated, no two neighbours alike).
* The ground near a city patrol can be visible while the adventure is locked. `apply_adventure()`
  hides `actors_root()` and `props_root()` until access opens, even for children exempt from fog culling.
  Check `is_locked()` before offering adventure actions on clear terrain.
* Both city forest layers draw resource trees and report their pick positions using the
  `remap` table in `data/field_march/field_forest.json`. A blocked slot hides the tree
  and removes it from the pick list, keeping the positions consistent with server routes.

