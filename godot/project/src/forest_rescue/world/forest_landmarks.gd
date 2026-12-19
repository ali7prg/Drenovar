extends Node3D
## Landmarks and arena. Source GLBs carry the main forms. Shared meshes add the
## silhouette of the fossil, timber fittings and the campfires inside the same fog and LOD groups.
##
## Landmark GLBs: <id>.glb = LOD0 (+ <id>_cloth_LOD0 morph clip lf_banner_wind, + <id>_base
## painted ground patch), <id>_LOD1.glb / <id>_LOD2.glb (same origin). In the world the `_base`
## nodes are OFF (the terrain/paths provide the ground), cloth clips loop, every surface uses the
## painted kit material with k = 0.35 (meta paintedLightMix), LODs switch by the city zoom.
##
## Atlas v2 (art/01 masterplan, masterplan_inventory.json): every delivered landmark stands at
## its atlas mark (lf_mark_*), set back from the trail end that leads there (the mark node stays
## walkable) and facing it; validated against trails, glades, arena, bridge, core and the wet
## river channel (spiral search ≤ 24 m if blocked):
##   lf_env_bridge27m        (90.482, 0, 20) exactly, yaw 0 (long axis X, deck top local 1.1)
##   lf_env_ruined_watchpost lf_mark_ruined_arch (grove west, where three trails meet)
##   lf_env_standing_stones  lf_mark_standing_stones (stone circle above the north trail)
##   lf_env_quarry_mine      lf_mark_quarry_mine (mine mouth at the end of the quarry spur)
##   lf_env_hunter_shelter   lf_mark_hunter_shelter (marsh / lake shore, two trails meet)
##   dead-tree set           lf_mark_dead_tree: arena pillar a/b + bones modules (the bare white
##                           tree itself is built by ForestWorld from kit pieces)
##   camps                   one per glade (12 sites + lf_glade_el), styled per glade (CAMP_STYLES)
##   arena (assembled)       centred on the atlas arena, yaw = atlas entranceYawDeg (gap toward
##                           the arena trail); whole LOD files by zoom (<=34 / <=130 / beyond)

const ForestKit = preload("res://src/forest_rescue/world/forest_kit.gd")
const OwnerTrees = preload("res://src/trees/owner_trees.gd")
const Rules = preload("res://src/forest_rescue/world/forest_layout_rules.gd")
const Quarry = preload("res://src/forest_rescue/world/forest_quarry.gd")
const LANDMARK_DIR := "res://assets/forest_rescue/landmarks/"
const ARENA_DIR := "res://assets/forest_rescue/arena/"
const STANDARD := ARENA_DIR + "lf_arena_banner.glb"
const PROPS_DIR := "res://assets/forest_rescue/props/"
const LIGHT_MIX := 0.35

const MARK_LANDMARKS := [
	{"id": "lf_env_ruined_watchpost", "mark": "lf_mark_ruined_arch", "back": 6.5, "footprint": 5.0},
	{"id": "lf_env_standing_stones", "mark": "lf_mark_standing_stones", "back": 0.0, "footprint": 8.35, "face_node": "lf_junction_stones", "scale": 2.35},
	{"id": "lf_env_quarry_mine", "mark": "lf_mark_quarry_mine", "back": 8.5, "footprint": 9.5, "scale": 1.95},
	{"id": "lf_env_hunter_shelter", "mark": "lf_mark_hunter_shelter", "back": 5.2, "footprint": 4.6},
]
## Dead-tree set around lf_mark_dead_tree (offsets in the frame facing the trail end: +Z toward it).
const DEAD_TREE_BACK := 3.0
const DEAD_TREE_SET := [
	# pass 4: the dark carved arena totems are gone (art/01 S-G shows pale stones, ForestWorld DEAD_TREE_STONES)
	{"id": "lf_arena_bones", "offset": Vector2(1.6, 2.4), "yaw": 64.0, "scale": 1.6, "footprint": 2.2},
]
const CAMP := {"id": "lf_env_camp_props", "footprint": 3.4, "distance": 10.2}
## Layout pass 3 (art/01 at zoom 68: every camp a focal point): tents, fences, crates, the fire and the
## camp extras drawn 1.25× (cages and people keep their scale).
const CAMP_SCALE := 1.25
## pass 3: the art/01 signature landmarks keep LOD0 to zoom 72 and LOD1 to the overview zoom
const MASONRY := {"lf_env_ruined_watchpost": "Trilithon", "lf_env_standing_stones": "StoneCircle"}
const SIGNATURE_LANDMARKS := ["lf_env_bridge27m", "lf_env_quarry_mine", "lf_env_ruined_watchpost", "lf_env_standing_stones",
	"lf_env_hunter_shelter"]
## Yaw (deg) showing the city camera (azimuth 45°) the painted side of a landmark: 45° minus the
## painting camera's azimuth around the model, from the landmarks v3 camera solves
## (forest_rescue/qa/compare/<id>/v3_iter*_camera.json): camp −36.7°, watchpost −1.6°, hunter
## shelter −43.5°, quarry mine −4.6°, standing stones −3.7°. A mirrored camp sees +36.7°.
const PAINTED_YAW := {"lf_env_camp_props": 81.7, "lf_env_ruined_watchpost": 46.6, "lf_env_hunter_shelter": 88.5,
	"lf_env_quarry_mine": Quarry.ADIT_YAW_DEG, "lf_env_standing_stones": 48.7}
const PAINTED_YAW_MIRRORED := 8.3
## art/01 camps (masterplan_inventory.json per-cage notes; no two neighbouring glades alike).
## A full camp uses the original stakes, ropes and supplies. A frame has a darker flax cover.
## The smaller fire / fire_bench camps have a separately placed flysheet on the cleared side.
## Optional radius keeps the busiest clearings open for plates, clues and routes.
## extras [kind, offset (m, camp frame: +Z toward the glade centre), yaw°]: supplies:<items>
## (lf_props_supplies nodes), lantern, rope, signpost, wall (stone wall), fence (split rails),
## hide_rack, drying_frame, fly; an extra that would touch a trail, a gameplay anchor or the
## water is mirrored, else dropped.
const CAMP_STYLES := {
	"lf_site_01": {"radius": 10.8, "main": "camp", "mirror": false, "yaw": -23.0, "extras": [["supplies:crate_open,sacks", Vector2(4.3, 0.4), 20.0], ["lantern", Vector2(-3.9, 1.8), 0.0]]},
	"lf_site_02": {"main": "camp", "mirror": true, "yaw": 18.0, "extras": [["wall", Vector2(-4.4, -0.6), 72.0], ["rope", Vector2(3.9, 1.6), 0.0]]},
	"lf_site_03": {"main": "camp", "mirror": false, "yaw": -22.0, "extras": [["fence", Vector2(4.6, -0.8), 95.0], ["supplies:chest,blankets", Vector2(-4.4, 0.8), -15.0]]},
	"lf_site_04": {"radius": 8.4, "main": "fire_bench", "mirror": false, "yaw": 17.0, "extras": [["fence", Vector2(-3.4, -1.6), 70.0], ["signpost", Vector2(-2.5, 1.1), 30.0], ["supplies:crate_closed", Vector2(2.4, 1.4), 10.0], ["fly", Vector2(1.5, 3.9), -17.0]]},
	"lf_site_05": {"radius": 9.8, "main": "camp", "mirror": true, "yaw": 30.0, "extras": [["supplies:crate_closed,crate_open,arrows", Vector2(-4.4, 0.6), 35.0], ["rope", Vector2(4.0, 0.9), 0.0], ["lantern", Vector2(3.6, -1.9), 0.0]]},
	"lf_site_06": {"radius": 10.0, "main": "frame", "mirror": false, "yaw": -30.0, "extras": [["fence", Vector2(-3.5, 1.8), 100.0], ["supplies:sacks,bread", Vector2(1.9, 2.3), 20.0]]},
	"lf_site_07": {"main": "fire", "mirror": false, "yaw": 0.0, "extras": [["hide_rack", Vector2(2.6, -0.8), -25.0], ["rope", Vector2(-1.6, 1.8), 0.0], ["fly", Vector2(2.6, 1.7), 2.0]]},
	"lf_site_08": {"main": "fire_bench", "mirror": true, "yaw": 25.0, "extras": [["hide_rack", Vector2(-2.8, -2.0), 40.0], ["supplies:sacks", Vector2(2.6, 0.6), 0.0], ["fly", Vector2(-4.6, -2.8), -8.0]]},
	"lf_site_09": {"radius": 8.3, "main": "fire", "mirror": false, "yaw": 24.0, "extras": [["supplies:crate_closed,blankets", Vector2(-1.0, 3.5), 15.0], ["lantern", Vector2(1.9, -1.4), 0.0], ["fly", Vector2(-0.1, -3.4), -14.0]]},
	"lf_site_10": {"main": "frame", "mirror": true, "yaw": 15.0, "extras": [["drying_frame", Vector2(-4.6, 0.4), 80.0], ["supplies:arrows", Vector2(4.1, 1.0), 0.0]]},
	"lf_site_11": {"main": "fire_bench", "mirror": false, "yaw": -12.0, "extras": [["drying_frame", Vector2(2.9, -1.6), -40.0], ["rope", Vector2(-2.6, -1.2), 0.0], ["fly", Vector2(2.3, -4.4), 14.0]]},
	"lf_glade_el": {"main": "fire", "mirror": false, "yaw": 0.0, "extras": [["fly", Vector2(0.4, -2.9), 0.0], ["supplies:chest", Vector2(2.7, 0.2), -30.0]]},
	"lf_site_12": {"main": "fire_bench", "mirror": true, "yaw": 8.0, "extras": [["fly", Vector2(2.7, 1.4), 10.0], ["lantern", Vector2(2.3, -0.9), 0.0], ["signpost", Vector2(-3.4, 0.9), -20.0]]},
}
const PIECE_FOOTPRINT := {"camp": 3.4, "frame": 3.4, "fire": 1.3, "fire_bench": 2.1, "supplies": 1.6, "lantern": 0.4,
	"rope": 0.6, "signpost": 0.7, "wall": 1.8, "fence": 2.4, "hide_rack": 1.3, "drying_frame": 1.4, "fly": 2.2}
## Fire ring (+ log bench) inside lf_env_camp_props (model space): kept triangles by centroid.
const FIRE_CENTER := Vector2(-0.5, 1.05)
# Covers the 0.95 m downhill corner at Fern Ledge plus embedment after scaling.
const FLY_POST_DEPTH := 0.98
const FIRE_RADIUS := 1.05
const BENCH_RECT := Rect2(-2.8, 0.75, 1.4, 0.9)

## Keep the city responsive while loading the forest. With unlimited simultaneous GLBs the
## Godot 4.6.3 worker pool can stall at populate() on both Forward+ and Mobile (four CPU
## cores). Keep the existing threaded queue and desktop limit for every account profile.
static var max_parallel_loads := 1

var atlas: RefCounted
var placements: Array = []        # [{id, position: Vector3, yaw, footprint, kind, pad, ...}]
var missing: Dictionary = {}
var loaded: Dictionary = {}
var arena_state := "locked"
var arena_root: Node3D
var standard_scene: PackedScene
var site_states: Dictionary = {}
var items: Array = []             # [{node, lods: [Node3D×3], players: [[AnimationPlayer]×3], center: Vector2, radius, lod}]
var arena_parts: Array = []       # [MeshInstance3D, Mesh LOD0, Mesh LOD1]
var arena_lod := -1
var tris_by_lod := {}             # placement id -> [tris LOD0, LOD1, LOD2]
var dead_tree_spot := Vector2.INF # where ForestWorld plants the bare white tree
var arena_clear_discs: Array = [] # [[Vector2, radius]]: the arena GLB's rim trees/shrubs kept off (waterfall pond)
var _cut_cache: Dictionary = {}   # "piece:lod:source" -> trimmed camp mesh
var _adit: ArrayMesh              # rails follow this terrain bake; all three LODs share one set


## Computes all placements (static, deterministic). height_fn: Callable(x, z) -> float.
func plan(forest_atlas: RefCounted, masks: RefCounted, height_fn: Callable) -> void:
	atlas = forest_atlas
	placements.clear()
	placements.append({"id": "lf_env_bridge27m", "position": Vector3(atlas.BRIDGE_CENTER.x, 0.0, atlas.BRIDGE_CENTER.z),
		"yaw": 0.0, "footprint": 0.0, "kind": "bridge", "pad": false})
	for spec in MARK_LANDMARKS:
		var mark: Vector2 = _node_xz(spec.mark)
		if mark == Vector2.INF:
			continue
		var away := _away_from_trails(spec.mark, mark)
		var preferred: Vector2 = mark + away * float(spec.back)
		var face: Vector2 = _node_xz(spec.face_node) if spec.has("face_node") else mark
		var spot := find_spot(preferred, float(spec.footprint), masks)
		var dir: Vector2 = face - spot
		if dir.length() < 0.5:
			dir = -away
		# P2.7: landmarks show the city camera their painted side (PAINTED_YAW: 45° − the solved
		# painting camera's azimuth around the model); the spot itself stays beside the trail end
		var yaw: float = deg_to_rad(PAINTED_YAW[spec.id]) if PAINTED_YAW.has(spec.id) else atan2(dir.x, dir.y)
		placements.append({"id": spec.id, "position": Vector3(spot.x, 0.0, spot.y), "yaw": yaw,
			"footprint": spec.footprint, "kind": "landmark", "pad": true, "mark": spec.mark, "scale": float(spec.get("scale", 1.0))})
	# Dead-tree set: the tree stands DEAD_TREE_BACK beyond the end of the trail from glade 07.
	var dead: Vector2 = _node_xz("lf_mark_dead_tree")
	if dead != Vector2.INF:
		var away := _away_from_trails("lf_mark_dead_tree", dead)
		dead_tree_spot = dead + away * DEAD_TREE_BACK
		var basis_z := -away
		var basis_x := Vector2(basis_z.y, -basis_z.x)
		for spec in DEAD_TREE_SET:
			var p: Vector2 = dead_tree_spot + basis_x * spec.offset.x + basis_z * spec.offset.y
			if not valid_spot(p, float(spec.footprint), masks, true):
				p = find_spot(p, float(spec.footprint), masks)
				if p.distance_to(dead_tree_spot) > 7.0:
					continue
			placements.append({"id": spec.id, "position": Vector3(p.x, 0.0, p.y), "yaw": atan2(basis_z.x, basis_z.y) + deg_to_rad(spec.yaw),
				"footprint": spec.footprint, "kind": "landmark", "pad": false, "dir": ARENA_DIR, "scale": float(spec.scale)})
	# art/01: every glade has a camp next to its cage (+ the E-L glade without a cage), styled per
	# glade. The main piece stands at the clearing edge, as far as possible from the gameplay
	# anchors (cage, guardian, artifact, escort approach) and the trails (camera-far side preferred).
	var glades: Array = []
	for site in atlas.sites:
		glades.append(site)
	for glade in atlas.extra_glades:
		glades.append({"id": glade.id, "center": glade.center, "radius": glade.radius, "cage": Vector2.ZERO,
			"guardian": Vector2.ZERO, "artifact": Vector2.ZERO, "approach": Vector2.ZERO, "anchorless": true})
	for site in glades:
		var style: Dictionary = CAMP_STYLES.get(site.id, {"main": "camp", "mirror": false, "yaw": 0.0, "extras": []})
		var main_kind: String = style.main
		var main_fp: float = PIECE_FOOTPRINT[main_kind]
		var center := Vector2(site.center.x, site.center.z)
		var anchors: Array = [] if site.get("anchorless", false) else [site.cage, site.guardian, site.artifact, site.approach]
		var best := Vector2.INF
		var best_score := -INF
		var rings: Array = [2.5, 3.5, 4.5] if anchors.is_empty() else ([4.6, 5.6, 6.6] if main_fp < 2.5 else [6.2, 7.4, 8.8])
		if style.has("radius"):
			rings.push_front(style.radius)
		for ring in rings:
			for k in 36:
				var angle := TAU * k / 36.0
				var p: Vector2 = center + Vector2(cos(angle), sin(angle)) * float(ring)
				if not camp_spot_ok(p, main_fp, site):
					continue
				var clearance := 6.0
				for anchor: Vector2 in anchors:
					clearance = minf(clearance, p.distance_to(center + anchor))
				var hit: Dictionary = atlas.nearest_route(p.x, p.y, false)
				var trail: float = minf(hit.get("distance", 12.0), 12.0)
				var score: float = minf(clearance, 6.0) * 1.6 + trail - float(ring) * 0.4
				score += 1.5 * Vector2(cos(angle), sin(angle)).dot(Vector2(-0.7071, -0.7071))
				if clearance < main_fp + 0.4:
					score -= 50.0
				if score > best_score:
					best_score = score
					best = p
			if ring == style.get("radius", 0.0) and best_score >= 0.0:
				break
		if best == Vector2.INF:
			continue
		var mirror: bool = style.get("mirror", false)
		# P2.7: the camp's painted side faces the city camera (± the style's variation)
		var yaw := deg_to_rad((PAINTED_YAW_MIRRORED if mirror else float(PAINTED_YAW[CAMP.id])) + float(style.get("yaw", 0.0)))
		placements.append({"id": CAMP.id, "position": Vector3(best.x, 0.0, best.y), "yaw": yaw, "footprint": main_fp,
			"kind": "camp", "site": site.id, "pad": main_fp >= 3.0, "piece": main_kind, "mirror": mirror, "scale": CAMP_SCALE})
		var fz := Vector2(sin(yaw), cos(yaw))          # camp frame +Z (model +Z) in world xz
		var fx := Vector2(fz.y, -fz.x)                 # camp frame +X
		for extra in style.get("extras", []):
			var kind: String = String(extra[0]).get_slice(":", 0)
			var fp: float = PIECE_FOOTPRINT.get(kind, 1.0)
			var offset: Vector2 = extra[1]
			if mirror:
				offset.x = -offset.x
			var placed := false
			for attempt in 6:
				# as authored, mirrored, then pulled in / pushed out along the offset
				var o := offset if attempt % 2 == 0 else Vector2(-offset.x, offset.y)
				o *= [1.0, 1.0, 0.8, 0.8, 1.2, 1.2][attempt]
				var p: Vector2 = best + fx * o.x + fz * o.y
				if not _extra_ok(p, fp, site, anchors):
					continue
				var extra_yaw := yaw + deg_to_rad(float(extra[2])) * (-1.0 if mirror != (attempt % 2 == 1) else 1.0)
				placements.append({"id": _piece_asset(kind), "position": Vector3(p.x, 0.0, p.y), "yaw": extra_yaw,
					"footprint": fp, "kind": "camp_piece", "site": site.id, "pad": false, "piece": kind, "scale": CAMP_SCALE,
					"items": String(extra[0]).get_slice(":", 1) if String(extra[0]).contains(":") else ""})
				placed = true
				break
			if not placed:
				print("ForestLandmarks: camp extra %s dropped at %s (%s)" % [extra[0], site.id,
					_extra_reason(best + fx * offset.x + fz * offset.y, fp, site, anchors)])
	for placement in placements:
		var p: Vector3 = placement.position
		if placement.kind != "bridge":
			placement.position.y = height_fn.call(p.x, p.z)


static func _piece_asset(kind: String) -> String:
	match kind:
		"supplies":
			return "lf_props_supplies"
		"lantern":
			return "lf_env_lantern"
		"rope":
			return "lf_env_rope_coil"
		"signpost":
			return "lf_env_signpost"
		"wall":
			return "lf_env_stone_wall"
	return "proc_" + kind


func _node_xz(id: String) -> Vector2:
	var node: Variant = atlas.landmark_by_id.get(id)
	if node is Dictionary:
		return Vector2(float(node.center.x), float(node.center.z))
	if atlas.site_by_id.has(id):
		var site: Dictionary = atlas.site_by_id[id]
		return Vector2(site.center.x, site.center.z)
	return Vector2.INF


## Unit direction pointing away from the trails that end at a node (mean of their arrival
## directions, measured ~6 m out along each trail).
func _away_from_trails(node_id: String, at: Vector2) -> Vector2:
	var sum := Vector2.ZERO
	for route in atlas.routes:
		var pts: PackedVector3Array = route.server_points
		if pts.size() < 2 or not (route.from == node_id or route.to == node_id):
			continue
		var start := 0 if route.from == node_id else pts.size() - 1
		var step := 1 if start == 0 else -1
		var i := start
		while i + step >= 0 and i + step < pts.size() and Vector2(pts[i].x, pts[i].z).distance_to(at) < 6.0:
			i += step
		var dir := Vector2(pts[i].x, pts[i].z) - at
		if dir.length() > 0.1:
			sum += dir.normalized()
	if sum.length() < 0.05:
		return Vector2(-0.7071, -0.7071)        # camera-far side
	return -sum.normalized()


func valid_spot(p: Vector2, footprint: float, masks: RefCounted, camp := false) -> bool:
	if maxf(absf(p.x), absf(p.y)) < 56.0 + footprint or maxf(absf(p.x), absf(p.y)) > 110.0 - footprint * 0.5:
		return false
	if atlas.river_bank_distance(p.x, p.y) < footprint + 2.0:
		return false
	var hit: Dictionary = atlas.nearest_route(p.x, p.y, false)
	if not hit.is_empty() and hit.distance < footprint + 1.8:
		return false
	for site in atlas.sites:
		var limit: float = site.radius + (0.8 if camp else 2.0) + footprint
		if p.distance_to(Vector2(site.center.x, site.center.z)) < limit:
			return false
	for glade in atlas.extra_glades:
		if p.distance_to(Vector2(glade.center.x, glade.center.z)) < glade.radius + 1.0 + footprint:
			return false
	if p.distance_to(Vector2(atlas.arena_center.x, atlas.arena_center.z)) < atlas.ARENA_CLEAR_RADIUS + footprint + 2.0:
		return false
	if atlas.bridge_deck_rect().grow(footprint + 4.0).has_point(p):
		return false
	for placement in placements:
		if placement.kind != "bridge" and Vector2(placement.position.x, placement.position.z).distance_to(p) < float(placement.footprint) + footprint + 1.0:
			return false
	return true


## Camp spot test: inside or at the edge of its own clearing, off trails, other glades, river.
func camp_spot_ok(p: Vector2, footprint: float, own_site: Dictionary) -> bool:
	if maxf(absf(p.x), absf(p.y)) < 56.0 + footprint or maxf(absf(p.x), absf(p.y)) > 110.0 - footprint * 0.5:
		return false
	if atlas.river_bank_distance(p.x, p.y) < footprint + 1.5:
		return false
	var hit: Dictionary = atlas.nearest_route(p.x, p.y)
	if not hit.is_empty() and hit.distance < footprint + 1.6:
		return false
	for site in atlas.sites:
		if site.id != own_site.id and p.distance_to(Vector2(site.center.x, site.center.z)) < site.radius + footprint + 1.0:
			return false
	for placement in placements:
		if placement.kind != "bridge" and Vector2(placement.position.x, placement.position.z).distance_to(p) < float(placement.footprint) + footprint + 1.0:
			return false
	return true


## Camp extra test: off the walking band of every trail, ≥ 1.8 m (+ footprint) from the glade's
## gameplay anchors, near its own clearing, dry, and not on another placement.
func _extra_ok(p: Vector2, footprint: float, site: Dictionary, anchors: Array) -> bool:
	return _extra_reason(p, footprint, site, anchors).is_empty()


func _extra_reason(p: Vector2, footprint: float, site: Dictionary, anchors: Array) -> String:
	var center := Vector2(site.center.x, site.center.z)
	if p.distance_to(center) > float(site.radius) + 6.0 or maxf(absf(p.x), absf(p.y)) < 56.5 + footprint:
		return "far"
	if atlas.river_bank_distance(p.x, p.y) < footprint + 1.2:
		return "river"
	var hit: Dictionary = atlas.nearest_route(p.x, p.y)
	if not hit.is_empty() and hit.distance < footprint + 1.3:
		return "trail %.1f" % hit.distance
	for anchor: Vector2 in anchors:
		if p.distance_to(center + anchor) < footprint * 0.6 + 1.6:
			return "anchor"
	for placement in placements:
		if placement.kind == "bridge":
			continue
		# pieces of the same camp may stand close (footprints are conservative radii)
		var same: bool = placement.get("site", "") == site.id
		var limit: float = (float(placement.footprint) + footprint) * (0.55 if same else 1.0) + (0.0 if same else 0.3)
		if Vector2(placement.position.x, placement.position.z).distance_to(p) < limit:
			return "overlap " + String(placement.get("piece", placement.id))
	return ""


func find_spot(preferred: Vector2, footprint: float, masks: RefCounted) -> Vector2:
	if valid_spot(preferred, footprint, masks):
		return preferred
	var radius := 1.0
	while radius <= 24.0:
		for k in 24:
			var angle := TAU * k / 24.0
			var p := preferred + Vector2(cos(angle), sin(angle)) * radius
			if valid_spot(p, footprint, masks):
				return p
		radius += 1.0
	return preferred


## Centre of the SW quarry pit (art/01 SW-E): between the mine portal and glade 05 (shared with
## the layout builder). Vector2.INF when the mine has no placement.
func quarry_center() -> Vector2:
	for placement in placements:
		if placement.id == "lf_env_quarry_mine":
			var site: Dictionary = atlas.site_by_id.get("lf_site_05", {})
			if site.is_empty():
				return Vector2(placement.position.x, placement.position.z)
			return Vector2(placement.position.x, placement.position.z).lerp(Vector2(site.center.x, site.center.z), 0.45)
	return Vector2.INF


## Flatten pads for terrain baking: [[Vector2 center, radius, height]].
func pads() -> Array:
	var result: Array = []
	for placement in placements:
		if placement.get("pad", false):
			result.append([Vector2(placement.position.x, placement.position.z), float(placement.footprint), placement.position.y])
	return result


## Spots the forest layout keeps free of trunks: [[Vector2 center, radius]].
func clearances() -> Array:
	var result: Array = []
	for placement in placements:
		if placement.kind != "bridge":
			result.append([Vector2(placement.position.x, placement.position.z), float(placement.footprint) + (1.5 if placement.kind != "camp_piece" else 0.8)])
	if dead_tree_spot != Vector2.INF:
		result.append([dead_tree_spot, 3.0])
	return result


## Instantiates every delivered asset; logs missing ones. Safe to call again (picks up new files).
## False only when the owning forest cancelled setup. Standalone callers
## can still populate without a frame callback.
func populate(next_frame := Callable()) -> bool:
	for child in get_children():
		child.free()
	items.clear()
	arena_parts.clear()
	arena_lod = -1
	missing.clear()
	loaded.clear()
	_cut_cache.clear()
	_adit = null
	# iPhone entry: the landmark GLBs load on worker threads (the city keeps drawing), then the instancing is
	# time-sliced (about 8 ms of it per frame). Callers await populate().
	var queue: Array = []
	if ResourceLoader.exists(STANDARD) and not ResourceLoader.has_cached(STANDARD):
		queue.append(STANDARD)
	for placement in placements:
		if not MASONRY.has(placement.id) and not String(placement.id).begins_with("proc_"):
			for path in lod_paths(placement.id, placement.get("dir", "")):
				if not String(path).is_empty() and not queue.has(path) and not ResourceLoader.has_cached(path):
					queue.append(path)
	var wanted := {}
	var held := {}
	var tree := get_tree()
	# The first arena swap used to build both meshes in the same frame
	# that commits the ground and vegetation. Use the landmark loading
	# frames instead. Later LOD swaps share these immutable meshes.
	var has_arena := not _arena_path(0).is_empty()
	while tree != null:
		# Keep at most max_parallel_loads requests in flight (0: request everything at once).
		var in_flight := wanted.size() - held.size()
		while not queue.is_empty() and (max_parallel_loads <= 0 or in_flight < max_parallel_loads):
			var next: String = queue.pop_front()
			if ResourceLoader.load_threaded_request(next) == OK:
				wanted[next] = true
				in_flight += 1
		var pending := false
		for path in wanted:
			if not held.has(path):
				var status := ResourceLoader.load_threaded_get_status(path)
				if status == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
					pending = true
				else:
					held[path] = ResourceLoader.load_threaded_get(path) if status == ResourceLoader.THREAD_LOAD_LOADED else null
		if has_arena and _bones_mesh == null:
			_fossil_bones_mesh()
		elif has_arena and not _proc_meshes.has("FossilFoot"):
			_masonry("FossilFoot")
		elif not pending and queue.is_empty():
			break
		if next_frame.is_valid():
			if not await next_frame.call():
				# Match every accepted request before the scene is destroyed.
				for path in wanted:
					if not held.has(path):
						ResourceLoader.load_threaded_get(path)
				return false
		else:
			await tree.process_frame
	standard_scene = held.get(STANDARD)
	if standard_scene == null and ResourceLoader.has_cached(STANDARD):
		standard_scene = load(STANDARD)
	var slice := Time.get_ticks_usec()
	for placement in placements:
		if tree != null and Time.get_ticks_usec() - slice > 8000:
			if next_frame.is_valid():
				if not await next_frame.call():
					return false
			else:
				await tree.process_frame
			slice = Time.get_ticks_usec()
		var proc: bool = MASONRY.has(placement.id) or String(placement.id).begins_with("proc_")
		var paths := [] if proc else lod_paths(placement.id, placement.get("dir", ""))
		if not proc and paths[0].is_empty():
			missing[placement.id] = "not delivered (expected %s%s.glb)" % [placement.get("dir", LANDMARK_DIR), placement.id]
			continue
		var holder := Node3D.new()
		holder.name = "%s_%s" % [placement.id, placement.get("site", str(placements.find(placement)))]
		holder.position = placement.position
		holder.rotation.y = placement.yaw
		var scale: float = placement.get("scale", 1.0)
		holder.scale = Vector3(-scale if placement.get("mirror", false) else scale, scale, scale)
		# The initial placement precedes the terrain bake. After grading, seat
		# campfires on the final surface at the ring itself, including mirrors.
		var world := get_parent()
		if placement.kind in ["camp", "camp_piece"] and world != null and world.has_method("height_at"):
			var foot := holder.position
			if placement.kind == "camp":
				foot = holder.transform * Vector3(FIRE_CENTER.x, 0, FIRE_CENTER.y)
			holder.position.y = float(world.call("height_at", foot.x, foot.z))
		add_child(holder)
		var lods: Array = []
		var players: Array = []
		var tris: Array = []
		for lod in 3:
			var node: Node3D = _proc_piece(MASONRY.get(placement.id, placement.get("piece", ""))) if proc else null
			if not proc:
				var path: String = ""
				for level in range(lod, -1, -1):
					if not paths[level].is_empty():
						path = paths[level]
						break
				var scene: Variant = load(path)
				if not scene is PackedScene:
					missing[placement.id] = "found but not imported yet: " + path
					lods.append(null)
					players.append([])
					tris.append(0)
					continue
				node = scene.instantiate()
				_prepare(node)
				_dress(node, placement, lod)
			node.name = "LOD%d" % lod
			holder.add_child(node)
			lods.append(node)
			players.append([] if placement.kind == "camp" else node.find_children("*", "AnimationPlayer", true, false))
			tris.append(_count_tris(node))
		if placement.kind == "camp":
			var fire := _fire_glow()
			holder.add_child(fire)
			var fire_tris := _count_tris(fire)
			for level in 3:
				tris[level] += fire_tris
		if placement.kind == "bridge":
			# build 1035: a long timber bridge (src/river/river_bridge.gd) instead of the kit's stone towers;
			# the kit keeps only its ground pieces (abutments)
			for lod_node: Variant in lods:
				if lod_node is Node3D:
					for part: MeshInstance3D in (lod_node as Node3D).find_children("*", "MeshInstance3D", true, false):
						if not String(part.name).contains("_base"):
							part.visible = false
			holder.add_child(load("res://src/river/river_bridge.gd").build(placement.position, _material("bridge_oak")))
		tris_by_lod[placement.id] = tris
		items.append({"node": holder, "lods": lods, "players": players, "center": Vector2(placement.position.x, placement.position.z),
			"radius": maxf(4.0, float(placement.footprint)) if placement.kind != "bridge" else 17.0, "lod": -1, "id": placement.id,
			"site": placement.get("site", ""), "tris": tris})
		loaded[placement.id] = paths[0] if not proc else "procedural " + String(MASONRY.get(placement.id, placement.id))
		_set_lod(items[-1], 1)
	_watch_cage_roofs()
	_populate_arena()
	return true


## [LOD0, LOD1, LOD2] files of a landmark id ("" when missing). dir: asset folder override
## (arena modules, props); props files carry their LODs inside one GLB.
func lod_paths(id: String, dir := "") -> Array:
	var result := []
	var folder: String = dir if not dir.is_empty() else (PROPS_DIR if id.begins_with("lf_props_") else LANDMARK_DIR)
	for suffix in ["", "_LOD1", "_LOD2"]:
		var path: String = folder + id + suffix + ".glb"
		result.append(path if ResourceLoader.exists(path) else "")
	return result


## The campsite keeps the delivered timberwork and supplies. Its four upper
## knots support a continuous linen cover. The mine keeps the original portal.
func _dress(node: Node3D, placement: Dictionary, lod: int) -> void:
	var piece: String = placement.get("piece", "")
	if placement.id == "lf_env_quarry_mine":
		# Only the visual shell moves. Keep the surveyed mine pad, trail,
		# discovery radius and forest clearances on the original anchor.
		var offset := Quarry.ADIT_OFFSET / float(placement.scale)
		node.position = Vector3(offset.x, 0.0, offset.y)
		for part: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
			if part.visible and part.mesh != null:
				_mine_shell(part, placement.position.y)
		var timber := MeshInstance3D.new()
		timber.name = "PortalAndCart"
		if _adit == null:
			var world := get_parent()
			var sample := Callable(world,"height_at") if world != null and world.has_method("height_at") else Callable()
			_adit = _mine_fittings(_track_levels(placement, sample))
		timber.mesh = _adit
		node.add_child(timber)
		for side: float in [-1.0, 1.0]:
			node.add_child(_flame(Vector3(1.19 * side, 1.56, 1.23), Vector2(2.12, 1.96)))
		var spill := _flame(Vector3(0, 0.24, 0.68), Vector2(4.36, 4.80))
		spill.material_override = _lamp_material
		spill.rotation.x = -PI * 0.5
		node.add_child(spill)
	elif placement.id == CAMP.id:
		var full := piece in ["camp", "frame"]
		for part: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
			if String(part.name).contains("cloth"):
				part.visible = false
			elif String(part.name).contains("_base"):
				continue  # the terrain provides the actual trampled ground, without a GLB card
			elif not full and part.mesh != null:
				part.mesh = _cut_mesh(part.mesh, piece, lod)
				# The cut discards entire cloth and rope surfaces. Old override indices
				# would otherwise bind a cloth swatch to the embers and metal to the logs.
				for i in part.mesh.get_surface_count():
					part.set_surface_override_material(i, part.mesh.surface_get_material(i))
		if lod == 2:
			# LOD2 retains the pot and chain but drops all three support legs.
			var tripod := MeshInstance3D.new()
			tripod.name = "Tripod"
			tripod.mesh = _proc_mesh("tripod")
			node.add_child(tripod)
		if full:
			var cover := MeshInstance3D.new()
			cover.name = "Canopy"
			cover.mesh = _canopy("linen" if piece == "camp" else "flax")
			node.add_child(cover)
	elif placement.id == "lf_props_supplies":
		var wanted: PackedStringArray = String(placement.get("items", "")).split(",", false)
		for part in node.find_children("*", "Node3D", true, false):
			var n := String(part.name)
			if n.begins_with("lf_props_supplies_supply_"):
				var item := n.trim_prefix("lf_props_supplies_supply_").get_slice("_LOD", 0)
				(part as Node3D).visible = wanted.has(item) and n.ends_with("_LOD%d" % lod)


## Only an existing actor owns a cage roof. A discovered site may stream in
## later than the landscape. Let the rig show, fade and remove its roof with
## the prisoners, without creating a destination or querying campaign data.
func _watch_cage_roofs() -> void:
	var world := get_parent()
	if world == null or not world.has_method("props_root"):
		return
	var props: Node3D = world.call("props_root")
	if props == null:
		return
	_material("strap")  # Register the fog receiver with the other camp materials.
	if not props.child_entered_tree.is_connected(_watch_prop):
		props.child_entered_tree.connect(_watch_prop)
	for child in props.get_children():
		_watch_prop(child)


func _watch_prop(child: Node) -> void:
	if not String(child.name).begins_with("cage_lf_site_") or not child.has_signal("ready_to_show"):
		return
	if child.has_method("is_ready") and child.call("is_ready"):
		_cap_cage(child)
	elif not child.is_connected("ready_to_show", _cap_cage):
		child.connect("ready_to_show", _cap_cage, CONNECT_ONE_SHOT)


func _cap_cage(rig: Node3D) -> void:
	if not rig.has_method("part"):
		return
	var spec: Dictionary = rig.get("meta")
	var roof: Node3D = rig.call("part", spec.get("roofNode", "roof"))
	if roof == null or roof.has_node("CapRails"):
		return
	var kind := String(rig.get("asset_path")).get_file().get_basename()
	if kind not in ["lf_cage_wood", "lf_cage_iron", "lf_cage_root"]:
		return
	var rails := MeshInstance3D.new()
	rails.name = "CapRails"
	rails.mesh = _cap_rails(kind, roof.position.y)
	var fade := float(rig.get_meta("roof_fade", 0.0))
	rails.transparency = fade * 0.92
	if fade > 0.5:
		rails.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	roof.add_child(rails)


## One surface for the four corner posts and an open grille. Neither the
## latch nor the animated door gets a child or a change to its transform.
static func _cap_rails(kind: String, height: float) -> ArrayMesh:
	if _proc_meshes.has(kind):
		return _proc_meshes[kind]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var x := 1.91 if kind == "lf_cage_iron" else 1.78
	var z := 1.63 if kind == "lf_cage_wood" else 1.52
	var y := 0.21 if kind == "lf_cage_root" else 0.09
	for side: float in [-1.0, 1.0]:
		_beam(st,Vector3(-x-0.19,y,z*side),Vector3(x+0.19,y,z*side),0.23,0.24)
		_beam(st,Vector3(x*side,y,-z-0.19),Vector3(x*side,y,z+0.19),0.23,0.24)
		for end: float in [-1.0,1.0]:
			var top := Vector3(x*side,y,z*end)
			_beam(st, top + Vector3.DOWN * (height + y - 0.04), top + Vector3.UP * 0.27, 0.19, 0.19)
			_beam(st, top + Vector3.DOWN * 0.18, top + Vector3.UP * 0.16, 0.31, 0.31)
	for i in 9:
		var at_x := x * (i - 4.0) / 5.0
		_beam(st, Vector3(at_x,y,-z),Vector3(at_x,y,z),0.13,0.14)
	for i in 2:
		var at_z := z * (i - 0.5)
		_beam(st, Vector3(-x,y+0.11,at_z),Vector3(x,y+0.11,at_z),0.1,0.11)
	st.generate_tangents()
	st.index()
	var cap := st.commit()
	cap.surface_set_material(0, _material("strap"))
	_proc_meshes[kind] = cap
	return cap


## Two small additive surfaces share a stable phase per hearth. The edges reach zero
## before the quad boundary. The normal fog receiver suppresses light at the frontier.
static var _glow_material: ShaderMaterial
static var _pool_material: ShaderMaterial
static var _lamp_material: ShaderMaterial


static func _flame(at: Vector3, size: Vector2) -> MeshInstance3D:
	if _glow_material == null:
		_glow_material = ShaderMaterial.new()
		var shader := Shader.new()
		shader.code = """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, shadows_disabled, cull_disabled;
#include "res://src/forest_rescue/world/forest_fog_receiver.gdshaderinc"
uniform float pool = 0.0;
void vertex() {
	if (pool < 0.5) {
		MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	}
}
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	vec3 center = MODEL_MATRIX[3].xyz;
	vec3 fog = fog_receive(center, TIME);
	float clear = clamp(1.0 - max(fog.x, fog.y) - fog.z, 0.0, 1.0);
	float t = TIME * 7.6 + center.x * 0.37 + center.z * 0.11;
	float pulse = 0.88 + 0.08 * sin(t) + 0.04 * sin(2.3 * t);
	float r = length(p);
	if (pool > 1.5) {
		ALBEDO = vec3(1.0, 0.33, 0.075);
		ALPHA = 0.46 * (1.0 - smoothstep(0.0, 1.0, r)) * pulse * clear;
	} else if (pool > 0.5) {
		float coal = sin(53.0 * p.x + 11.0 * p.y) * sin(37.0 * p.y - 16.0 * p.x);
		float sparks = smoothstep(0.19, 0.76, coal) * (1.0 - smoothstep(0.17, 0.28, r));
		ALBEDO = vec3(1.0, 0.29, 0.045);
		ALPHA = (0.31 * (1.0 - smoothstep(0.0, 1.0, r)) + sparks) * pulse * clear;
	} else {
		float h = clamp(0.72 - p.y, 0.0, 1.46);
		float x = p.x + sin(5.1 * h - t) * 0.061 * h;
		float body = 1.0 - smoothstep(0.62, 1.0, abs(x) * 3.1 + h * 0.68 / pulse);
		float side = 1.0 - smoothstep(0.69, 1.0, abs(abs(x) - 0.21) * 6.3 + h * (1.22 + 0.21 * sin(t + x * 12.0)));
		float flame = max(body, side) * smoothstep(0.0, 0.19, h);
		float halo = 0.35 * exp(-3.6 * dot(p, p));
		float sparks = smoothstep(0.90, 1.0, sin(64.0*x + sin(t*2.0)) * cos(h*90.0 - t*10.0));
		flame += sparks * smoothstep(0.75, 1.3, h) * (1.0 - smoothstep(0.12,0.38,abs(x)));
		ALBEDO = mix(vec3(1.19, 0.21, 0.019), vec3(2.3, 1.42, 0.32), body);
		ALPHA = (flame + halo) * (1.0 - smoothstep(0.80, 1.0, r)) * clear;
	}
}
"""
		_glow_material.shader = shader
		_glow_material.set_shader_parameter("pool", 0.0)
		_pool_material = _glow_material.duplicate()
		_pool_material.set_shader_parameter("pool", 1.0)
		_lamp_material = _glow_material.duplicate()
		_lamp_material.set_shader_parameter("pool", 2.0)
		ForestKit.fog_receivers.append_array([_glow_material, _pool_material, _lamp_material])
	var flame := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = size
	flame.mesh = quad
	flame.material_override = _glow_material
	flame.position = at
	flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return flame


func _fire_glow() -> Node3D:
	var root := Node3D.new()
	root.name = "FireGlow"
	root.add_child(_flame(Vector3(FIRE_CENTER.x, 1.19, FIRE_CENTER.y), Vector2(3.46, 3.72)))
	var light_pool := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(4.10, 4.10)
	light_pool.mesh = plane
	light_pool.material_override = _pool_material
	light_pool.position = Vector3(FIRE_CENTER.x, 0.24, FIRE_CENTER.y)
	light_pool.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(light_pool)
	# Recessed coals, sooted inner bevel and eleven chipped blocks. The
	# buried outer skirt meets the ground on the sloping clearings too.
	if not _proc_meshes.has("hearth"):
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for i in 11:
			var height := 0.43 + 0.04 * sin(i * 4.6)
			var a := TAU * i / 11.0
			var b := TAU * (i + 1) / 11.0
			var d0 := Vector3(sin(a + 0.015), 0.0, cos(a + 0.015))
			var d1 := Vector3(sin(b - 0.015), 0.0, cos(b - 0.015))
			var contour := [Vector2(1.11,-0.36),Vector2(1.14,height-0.13),
				Vector2(1.05,height),Vector2(0.80,height+0.03),Vector2(0.70,0.23),Vector2(0.68,0.03)]
			var left: Array[Vector3] = []
			var right: Array[Vector3] = []
			for p: Vector2 in contour:
				left.append(d0 * p.x + Vector3.UP * p.y)
				right.append(d1 * p.x + Vector3.UP * (p.y + 0.04 * cos(i * 1.7)))
			for j in 5:
				var ao: float = [0.71,1.0,0.91,0.53,0.25][j]
				_facet(st,left[j],left[j+1],right[j+1],ao)
				_facet(st,left[j],right[j+1],right[j],ao)
			for j in range(1,5):
				_facet(st,left[0],left[j+1],left[j],0.41)
				_facet(st,right[0],right[j],right[j+1],0.41)
			_facet(st,Vector3.UP*0.14,Vector3(sin(b)*0.78,0.15,cos(b)*0.78),
				Vector3(sin(a)*0.78,0.15,cos(a)*0.78),0.19)
		st.generate_tangents()
		st.index()
		var hearth := st.commit()
		hearth.surface_set_material(0, _material("hearth"))
		_proc_meshes.hearth = hearth
	var bed := MeshInstance3D.new()
	bed.name = "Hearth"
	bed.mesh = _proc_meshes.hearth
	bed.position = Vector3(FIRE_CENTER.x, 0.0, FIRE_CENTER.y)
	root.add_child(bed)
	return root


## Keep the pot and tripod inside the ring. Support legs reach 1.56 m.
func _cut_mesh(mesh: Mesh, piece: String, lod: int) -> Mesh:
	if mesh == null:
		return mesh
	var key := "%s:%d:%d" % [piece, lod, mesh.get_instance_id()]
	if _cut_cache.has(key):
		return _cut_cache[key]
	var out := ArrayMesh.new()
	for s in mesh.get_surface_count():
		var material := mesh.surface_get_material(s)
		var mname := String(material.resource_name).to_lower() if material != null else ""
		if mname.contains("rope") or mname.contains("cloth"):
			continue
		var arrays := mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array(range(verts.size()))
		var kept := PackedInt32Array()
		for t in range(0, index.size(), 3):
			var c := (verts[index[t]] + verts[index[t + 1]] + verts[index[t + 2]]) / 3.0
			var xz := Vector2(c.x, c.z)
			var fire := xz.distance_to(FIRE_CENTER) <= FIRE_RADIUS and c.y < 1.6
			if fire or (piece == "fire_bench" and c.y < 1.1 and BENCH_RECT.has_point(xz)):
				kept.append_array(PackedInt32Array([index[t], index[t + 1], index[t + 2]]))
		if kept.is_empty():
			continue
		arrays[Mesh.ARRAY_INDEX] = kept
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		out.surface_set_material(out.get_surface_count() - 1, ForestKit.painted_material(material,
			arrays[Mesh.ARRAY_COLOR] != null, LIGHT_MIX, false, false))
	_cut_cache[key] = out
	return out


## The broken watchpost loses its lintel at LOD2. Build both stone silhouettes
## once and reuse their meshes, without loading six overlapping GLBs.
func _proc_piece(kind: String) -> Node3D:
	var root := Node3D.new()
	var part := MeshInstance3D.new()
	part.name = kind
	part.mesh = _masonry(kind) if kind in MASONRY.values() else _proc_mesh(kind)
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	root.add_child(part)
	if kind == "StoneCircle":
		var pavement := MeshInstance3D.new()
		pavement.name = "CirclePavement"
		pavement.mesh = _masonry("CirclePavement")
		root.add_child(pavement)
	return root


static var _proc_meshes: Dictionary = {}


func _proc_mesh(kind: String) -> Mesh:
	if _proc_meshes.has(kind) and is_instance_valid(_proc_meshes[kind]):
		return _proc_meshes[kind]
	var wood := SurfaceTool.new()
	wood.begin(Mesh.PRIMITIVE_TRIANGLES)
	var hide := SurfaceTool.new()
	hide.begin(Mesh.PRIMITIVE_TRIANGLES)
	var has_hide := false
	match kind:
		"tripod":
			var fire := Vector3(FIRE_CENTER.x, 0, FIRE_CENTER.y)
			for i in 3:
				var a := TAU * i / 3.0
				_beam(wood, fire + Vector3(sin(a) * 0.54, -0.01, cos(a) * 0.54),
					fire + Vector3.UP * 1.54, 0.064, 0.064)
		"fence":
			for i in 4:
				var x := -2.1 + i * 1.4
				_beam(wood, Vector3(x, -0.15, 0.03 * (i % 2)), Vector3(x + 0.03, 1.02 + 0.06 * sin(i * 2.3), 0.0), 0.12, 0.12)
			_beam(wood, Vector3(-2.25, 0.46, 0.06), Vector3(2.25, 0.41, 0.06), 0.08, 0.1)
			_beam(wood, Vector3(-2.25, 0.83, 0.06), Vector3(2.25, 0.88, 0.06), 0.08, 0.1)
		"hide_rack":
			_beam(wood, Vector3(-0.85, -0.1, 0.0), Vector3(-0.8, 1.95, 0.0), 0.1, 0.1)
			_beam(wood, Vector3(0.85, -0.1, 0.0), Vector3(0.8, 1.9, 0.0), 0.1, 0.1)
			_beam(wood, Vector3(-1.0, 1.82, 0.0), Vector3(1.0, 1.78, 0.0), 0.08, 0.08)
			_beam(wood, Vector3(-0.85, 0.42, 0.0), Vector3(0.85, 0.42, 0.0), 0.07, 0.07)
			_hide_quad(hide, Vector3(-0.7, 0.5, 0.04), Vector3(0.7, 1.74, 0.04))
			has_hide = true
		"drying_frame":
			for x in [-1.1, 1.1]:
				_beam(wood, Vector3(x, -0.1, -0.65), Vector3(x, 1.75, 0.0), 0.09, 0.09)
				_beam(wood, Vector3(x, -0.1, 0.65), Vector3(x, 1.75, 0.0), 0.09, 0.09)
			_beam(wood, Vector3(-1.35, 1.72, 0.0), Vector3(1.35, 1.72, 0.0), 0.08, 0.08)
			_beam(wood, Vector3(-1.2, 0.95, 0.33), Vector3(1.2, 0.95, 0.33), 0.06, 0.06)
			for i in 4:
				var x := -0.75 + i * 0.5
				_hide_quad(hide, Vector3(x - 0.13, 1.05 + 0.08 * (i % 2), 0.02), Vector3(x + 0.13, 1.68, 0.02))
			has_hide = true
		"fly":
			_flysheet(wood, hide)
			has_hide = true
	wood.generate_tangents()
	wood.index()
	var mesh := wood.commit()
	mesh.surface_set_material(0, _material("wood"))
	if has_hide:
		if kind == "fly":
			hide.generate_tangents()
			hide.index()
		hide.commit(mesh)
		mesh.surface_set_material(1, _material("linen" if kind == "fly" else "hide"))
	_proc_meshes[kind] = mesh
	return mesh


static func _canopy(linen: String) -> ArrayMesh:
	if not _proc_meshes.has(linen):
		var cloth := SurfaceTool.new()
		var wood := SurfaceTool.new()
		cloth.begin(Mesh.PRIMITIVE_TRIANGLES)
		wood.begin(Mesh.PRIMITIVE_TRIANGLES)
		_flysheet(wood, cloth, true)
		cloth.generate_tangents()
		cloth.index()
		wood.generate_tangents()
		wood.index()
		var canopy := cloth.commit()
		wood.commit(canopy)
		canopy.surface_set_material(0, _material(linen))
		canopy.surface_set_material(1, _material("wood"))
		_proc_meshes[linen] = canopy
	return _proc_meshes[linen]


## The ridge poles bear the seam, the outer stakes pull up the corners.
## The raised middle of the front edge leaves the hearth open to the sky.
static func _flysheet(wood: SurfaceTool, cloth: SurfaceTool, full := false) -> void:
	const COLS := 8
	const ROWS := 6
	const RIDGE := ROWS >> 1
	var grid: Array[Vector3] = []
	for row in ROWS + 1:
		var z := 2.0 * row / ROWS - 1.0
		for col in COLS + 1:
			var x := 2.0 * col / COLS - 1.0
			var fold := 0.073 * sin(x*9.55+z*2.8) * (0.4+0.6*absf(z))
			var high := 3.63 - 0.56 * (1.0 - x*x) - 0.91 * absf(z)
			high += 0.32 * (1.0 - x*x) * z + 0.38 * x*x * z*z + fold
			var p := Vector3(x*(1.67-0.29*z*z),high,z*(1.29-0.35*x*x))
			if full:
				p.x = lerpf(lerpf(-1.23,-2.35,(z+1.0)*0.5),2.34,(x+1.0)*0.5)
				p.z = 1.54*z - 0.65*(1.0-x*x)*maxf(0.0,z)
				p.y = high - 0.22 + 0.15*z
			grid.append(p)
			if (col == 0 or col == COLS) and (row == 0 or row == ROWS or row == RIDGE):
				var foot := Vector3(x*1.42,-FLY_POST_DEPTH,z)
				if full:
					# The shipped timber posts already support the four corners.
					foot = Vector3(p.x*0.9,1.67 if row!=RIDGE else -FLY_POST_DEPTH,p.z*0.8)
					if row != RIDGE:
						foot.x = 2.02 if x > 0 else (-2.02 if z > 0 else -0.85)
				_beam(wood,foot,p+Vector3.UP*0.28,0.142,0.142)
				_beam(wood,p+Vector3.DOWN*0.12,p+Vector3.UP*0.08,0.20,0.20)
			if row == RIDGE and col > 0 and col % 2 == 0:
				_beam(wood,grid[grid.size()-3]+Vector3.DOWN*0.049,p+Vector3.DOWN*0.049,0.075,0.087)
	for row in ROWS:
		for col in COLS:
			var a := row * (COLS+1) + col
			var b := a + COLS + 1
			for i: int in [a,a+1,b+1,a,b+1,b]:
				var u := i % (COLS + 1)
				var v := floori(float(i) / (COLS + 1))
				var dx := grid[i + int(u<COLS)] - grid[i - int(u>0)]
				var dz := grid[i + (COLS+1)*int(v<ROWS)] - grid[i - (COLS+1)*int(v>0)]
				cloth.set_normal(dz.cross(dx).normalized())
				cloth.set_uv(Vector2(float(u)/COLS, float(v)/ROWS))
				cloth.set_color(Color(1,1,1,1.0 - 0.15 * sin(u*2.36)*sin(u*2.36)))
				cloth.add_vertex(grid[i])
	# The back and short side panels hang from the exact edge vertices.
	# The front pieces are gathered at the corners, clear of the fire.
	for i in COLS:
		_drop_cloth(cloth,grid[i+1],grid[i],0.92,0.92)
		var a := ROWS*(COLS+1) + i
		if i in [0,COLS-1]:
			_drop_cloth(cloth,grid[a],grid[a+1],0.66 if i == 0 else 0.08,0.66 if i > 0 else 0.08)
		else:
			_drop_cloth(cloth,grid[a],grid[a+1],0.08,0.08)
	for i in ROWS:
		var a := i*(COLS+1)
		var b := a + COLS + 1
		var h0 := lerpf(0.92,0.33,smoothstep(0.35,1.0,float(i)/ROWS))
		var h1 := lerpf(0.92,0.33,smoothstep(0.35,1.0,float(i+1)/ROWS))
		_drop_cloth(cloth,grid[a],grid[b],h0,h1)
		_drop_cloth(cloth,grid[b+COLS],grid[a+COLS],h1,h0)
	_stowage(wood,full)


static func _drop_cloth(st: SurfaceTool, a: Vector3, b: Vector3, left: float, right: float) -> void:
	var c := Vector3(a.x*(1.0-0.08*left),a.y*(1.0-left),a.z*(1.0-0.06*left))
	var d := Vector3(b.x*(1.0-0.08*right),b.y*(1.0-right),b.z*(1.0-0.06*right))
	var m := a.lerp(c,0.48)
	var n := b.lerp(d,0.48)
	m.x += 0.043*sin(a.z*8.3)
	n.x += 0.043*sin(b.z*8.3)
	m.z += 0.064*cos(a.x*7.2)
	n.z += 0.064*cos(b.x*7.2)
	_facet(st,a,b,n,0.69)
	_facet(st,a,n,m,0.66)
	_facet(st,m,n,d,0.52)
	_facet(st,m,d,c,0.50)


## A lidded supply chest and a coopered water tub under the windbreak.
## The open walking side remains free. Both reuse the pole surface.
static func _stowage(st: SurfaceTool, full: bool) -> void:
	var x := 1.32 if full else 0.54
	var rear := -0.47
	_beam(st,Vector3(x-0.52,0.36,rear),Vector3(x+0.52,0.36,rear),0.69,0.91)
	_beam(st,Vector3(x-0.55,0.86,rear),Vector3(x+0.55,0.86,rear),0.75,0.11)
	for side: float in [-1.0,1.0]:
		var end := Vector3(x+side*0.39,0.84,rear+0.36)
		_beam(st,end-Vector3.UP*0.82,end+Vector3.UP*0.06,0.061,0.073)
	var origin := Vector3(x-1.21 if not full else 1.58,0.0,0.58 if full else 0.19)
	for j in 8:
		var a := Vector3(sin(j*PI/4.0),0,cos(j*PI/4.0))
		var b := Vector3(sin((j+1)*PI/4.0),0,cos((j+1)*PI/4.0))
		var foot := origin + a*0.27 - Vector3.UP*0.09
		var far := origin + b*0.27 - Vector3.UP*0.09
		var top := origin + a*0.33 + Vector3.UP*0.72
		var end := origin + b*0.33 + Vector3.UP*0.72
		_facet(st,foot,top,end,0.79)
		_facet(st,foot,end,far,0.79)
		_facet(st,end,top,origin + Vector3.UP*0.49,0.43)
		_beam(st,top-Vector3.UP*0.06,end-Vector3.UP*0.06,0.061,0.064)


## Tile by the dominant face axis, including side walls and narrow returns.
static func _facet(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, ao: float) -> void:
	var n := (c-a).cross(b-a).normalized()
	for v: Vector3 in [a,b,c]:
		var uv := Vector2(v.x,v.z)
		if absf(n.y) < 0.62:
			uv = Vector2(v.x if absf(n.z) > absf(n.x) else v.z, v.y)
		st.set_normal(n)
		st.set_color(Color(1,1,1,ao))
		st.set_uv(uv*0.63)
		st.add_vertex(v)


static var _proc_materials: Dictionary = {}


static func _material(kind: String) -> Material:
	if _proc_materials.has(kind) and is_instance_valid(_proc_materials[kind]):
		return _proc_materials[kind]
	var base := StandardMaterial3D.new()
	base.resource_name = "lf_proc_" + kind
	if kind in ["bone","socket","limestone","paving"]:
		const LIME := "res://assets/city/surfaces/lime"
		base.albedo_texture = load(LIME + "-albedo.png")
		base.normal_texture = load(LIME + "-normal.png")
		base.normal_scale = 1.24 if kind == "limestone" else 0.62
		base.roughness_texture = load(LIME + "-orm.png")
		base.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
		base.ao_texture = base.roughness_texture
		base.albedo_color = {"limestone": Color(0.64, 0.621, 0.575), "bone": Color(0.92, 0.84, 0.68),
			"paving": Color(0.739, 0.622, 0.495),
			"socket": Color(0.52, 0.40, 0.29)}[kind]
	elif kind == "crag" or kind == "hearth":
		const CLIFF := "res://assets/city/premium/surfaces07/stone"
		base.albedo_texture = load(CLIFF + "-albedo.jpg")
		base.normal_texture = load(CLIFF + "-normal.png")
		base.normal_scale = 1.34
		base.roughness_texture = load(CLIFF + "-roughness.png")
		base.albedo_color = Color(0.71, 0.71, 0.67) if kind == "crag" else Color(1.03,0.97,0.85)
	elif kind == "coal":
		base.albedo_color = Color(0.40,0.38,0.35)
	elif kind == "linen" or kind == "flax":
		const LINEN := "res://assets/city/surfaces/linen"
		base.albedo_texture = load(LINEN + "-albedo.png")
		base.normal_texture = load(LINEN + "-normal.png")
		base.normal_scale = 0.55
		base.roughness_texture = load(LINEN + "-orm.png")
		base.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
		base.ao_texture = base.roughness_texture
		base.albedo_color = Color(0.90, 0.78, 0.62) if kind == "linen" else Color(0.80, 0.68, 0.51)
	elif kind in ["wood", "bridge_oak", "strap"]:
		const OAK := "res://assets/city/premium/surfaces07/oak"
		base.albedo_texture = load(OAK + "-albedo.jpg")
		base.normal_texture = load(OAK + "-normal.png")
		base.normal_scale = 0.6
		base.roughness_texture = load(OAK + "-roughness.png")
		base.albedo_color = Color(0.70,0.66,0.61) if kind == "strap" else Color(1.05, 1.0, 0.93)
	else:
		base.albedo_color = Color(0.68, 0.52, 0.35)
	var material := ForestKit.painted_material(base, kind in ["coal", "bridge_oak", "limestone", "paving", "bone", "socket", "crag", "hearth", "flax", "linen"], LIGHT_MIX, false, false)
	if kind in ["hearth","linen","flax","coal"] and material is ShaderMaterial:
		material = ForestKit.shaded_copy(material,{"ao_floor":0.035 if kind == "coal" else 0.14})
	_proc_materials[kind] = material
	return material


## The lintel rests on both jambs. Broken stone at the arena wall braces
## the skeleton. The ten standing stones stay inside their graded pad.
static func _masonry(kind: String) -> Mesh:
	if _proc_meshes.has(kind):
		return _proc_meshes[kind]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	if kind == "Trilithon":
		# The lintel spans the jambs. Individual capstones are shouldered
		# into the top course and have a shallow overhang on both sides.
		for side: float in [-1.0,1.0]:
			for i in 4:
				var h := 1.61 if i > 0 else 2.12
				var y := 1.60*i - (0.50 if i == 0 else 0.0)
				var w := 2.39 if i == 0 else 2.17 + 0.14 * cos(i*2.1)
				var depth := 2.84 if i == 0 else 2.59 + 0.13*sin(i)
				_stone(st,Vector3(3.44*side,y,0),Vector3(w,h,depth),i-4.1*side,0.032*side,false)
			_stone(st,Vector3(3.43*side,5.93,0),Vector3(2.53,0.67,2.85),1.28*side,0.0,false)
			for i in 3:
				var foot := Vector3((2.79+0.46*i)*side,-0.08,1.53+0.21*sin(i*3.1+side))
				_crag(st,foot,Vector3(0.65,0.44+0.22*cos(i+side),0.67),i+side)
		_stone(st,Vector3(0,6.51,0.0),Vector3(9.01,0.60,2.51),5.93,0.0,false)
		for i in 3:
			_stone(st,Vector3((i-1)*3.14,6.99,0),Vector3(3.12,1.74,2.84),18.2+i,0.015*(i-1),false)
	elif kind == "CirclePavement":
		# A worn meeting stone inside the ring, partial courses of flagstone,
		# and fallen fragments tucked into the ten individual sockets.
		_stone(st,Vector3(-0.31,-0.13,-0.16),Vector3(1.58,0.29,1.30),2.7,0.0,false)
		for i in 7:
			var a := TAU*i/7.0
			var offset := Vector3(sin(a),0,cos(a))
			_stone(st,offset*1.36-Vector3.UP*0.18,Vector3(1.11,0.258+0.03*cos(i),0.86),i+2.66,a,false)
		for i in 15:
			var angle := TAU*i/15.0 + 0.12*sin(i*0.87)
			var p := Vector3(sin(angle),0,cos(angle))*(2.40+0.44*sin(i*2.91))
			_crag(st,p-Vector3.UP*0.075,Vector3(0.53,0.34+0.16*sin(i),0.42),i*2.06)
	elif kind == "ArenaFlagstones":
		_flagstones(st)
	elif kind == "FossilFoot":
		# Tilted slabs rise behind the ribs. Loose rubble follows the spine
		# and the heel of the lower jaw, leaving the front teeth clear.
		for i in 8:
			var x := -8.96 + 2.58 * i
			var h: float = [5.42, 6.83, 8.13, 9.29, 8.97, 7.43, 8.14, 5.28][i]
			_crag(st, Vector3(x,-0.14,-0.94), Vector3(4.9, h, 5.84), i * 1.68, true)
		# Two stepped spurs connect the fossil face to the outer ring.
		for side: float in [-1.0,1.0]:
			for i in 4:
				var x := side*(9.37+0.92*i)
				var h := 9.02-0.87*i+1.04*cos(i*1.75+side)
				_crag(st,Vector3(x,-0.37,0.85+i*1.68),Vector3(4.30,h,4.80),1.66*i+side, true)
		for i in 9:
			var x := -8.54 + i * 2.09
			var h := 4.55 + 2.16 * cos(i * 2.29)
			_crag(st, Vector3(x,-0.29,1.03), Vector3(3.21, h, 2.36), 1.3 * i + 4.0, true)
		for i in 15:
			var x := -8.5 + i * 1.21
			var h := 1.18 + 0.4 * sin(i * 2.4) + 1.48 * smoothstep(2.2, 6.45, x)
			_crag(st, Vector3(x,-0.3,2.43 + 0.3 * sin(i)), Vector3(2.27, h, 2.52), i + 1.75, true)
	else:
		for i in 10:
			var a := TAU * (float(i) + 0.5) / 10.0 + 0.043 * sin(i * 4.4)
			var height := 1.94 + 0.22*sin(i*2.8) - 0.17*cos(a)
			var foot := Vector3(sin(a),0.0,cos(a))*(2.81+0.053*sin(i*4.18))
			var width := 1.12+0.116*sin(i*1.78)
			_stone(st,foot-Vector3.UP*0.17,Vector3(width,height,0.96+0.10*cos(i)),i*7.3,a+0.114*sin(i),true)
	st.generate_tangents()
	st.index()
	var mesh := st.commit()
	if kind == "FossilFoot":
		mesh.surface_set_material(0, Quarry.bedrock({"forest_outcrop": true, "limestone": 0.16,
			"albedo_color": Color(0.91, 0.91, 0.91), "albedo_gain": 0.80, "albedo_contrast": 1.07}))
	else:
		var finish := "crag" if kind == "CirclePavement" else "limestone"
		mesh.surface_set_material(0, _material("paving" if kind == "ArenaFlagstones" else finish))
	_proc_meshes[kind] = mesh
	return mesh


## Broken courses in the arena. Broad slabs in the centre give way to
## shorter stones and exposed sand along the perimeter. Only the upper
## bevel needs triangles; the underside is below the sand bed.
static func _flagstones(st: SurfaceTool) -> void:
	for row in range(-3,4):
		var z := 2.65 * row
		var reach := sqrt(86.0 - z*z)
		var count := 3 if abs(row) == 3 else (4 if abs(row) == 2 else 5)
		var left := -reach
		for i in count:
			var phase := row * 7.37 + i * 3.08
			var right := lerpf(-reach,reach,float(i+1)/count)
			if i < count-1:
				right += 0.89*sin(phase*1.51)+0.48*cos(row*2.77)
			var width := right-left
			var origin := Vector3((right+left)*0.5,0.331+0.006*sin(phase),z)
			var full := Vector3(width*0.50-0.034,0.0,1.297)
			var chip := 0.18+0.24*(1.0+cos(phase))
			var edge := [Vector2(-1,-0.84), Vector2(-0.80,-1), Vector2(1.0-chip,-1),Vector2(1,-0.73),
				Vector2(1,0.76),Vector2(0.81,1),Vector2(-0.80,1),Vector2(-1,1.0-0.75*chip)]
			var top: Array[Vector3] = []
			var toe: Array[Vector3] = []
			for k in 8:
				var e: Vector2 = edge[k]
				var q := Vector3(e.x,0,e.y)*full
				# Let loose sand cover the irregular outside corners.
				var weather := 8.02 + 1.21 * cos(2.96*phase + k*0.61)
				if (origin+q).length() > weather:
					q.y -= 0.071
				toe.append(origin+q-Vector3.UP*0.081)
				top.append(origin+q*(0.927+0.034*cos(phase+k*2.1)))
			var shade := 0.85+0.14*cos(phase*1.81)
			for k in 8:
				var j := (k+1)%8
				_facet(st,toe[k],toe[j],top[j],shade*0.50)
				_facet(st,toe[k],top[j],top[k],shade*0.50)
				_facet(st,origin,top[k],top[j],shade)
			left = right


## A short run of vertebrae and broken ribs exposed at the front of the
## arena, outside the six-metre walk-in strip. Separate culling from the
## rear wall keeps each skeleton tied to its own explored patch.
static func _buried_ribs() -> Mesh:
	if _proc_meshes.has("BuriedRibs"):
		return _proc_meshes.BuriedRibs
	var bone := SurfaceTool.new()
	bone.begin(Mesh.PRIMITIVE_TRIANGLES)
	var spine := []
	var sizes := []
	for i in 10:
		spine.append(Vector3(-7.22+0.272*i,0.47+0.056*sin(i),9.78+0.384*i))
		sizes.append(0.17+0.16*(i%2))
	_tube(bone,spine,sizes,7)
	for i in 4:
		var origin: Vector3 = spine[1+2*i]
		var curve := []
		var widths := []
		for j in 8:
			var angle := PI*j/7.0
			var length := 1.95+0.53*sin(i*1.60)
			var p := Vector3(1.0-cos(angle),length*sin(angle),0.17*angle)
			curve.append(origin + p.rotated(Vector3.UP,0.74)-Vector3.UP*(0.089+0.085*i))
			widths.append(0.174+0.053*cos(angle)+0.022*sin(i*2.35+angle))
		_tube(bone,curve,widths,6)
	bone.generate_tangents()
	bone.index()
	var mesh := bone.commit()
	mesh.surface_set_material(0,_material("bone"))
	_proc_meshes.BuriedRibs = mesh
	return mesh


## Exposed natural rock. The fracture leans from a broad root to a split
## shoulder, with an irregular cross-section at each change of slope.
static func _crag(st: SurfaceTool, at: Vector3, size: Vector3, phase: float, natural := false) -> void:
	const SIDES := 8
	var last: Array[Vector3] = []
	var crown := at + Vector3.UP * size.y
	for level in 4:
		var row: Array[Vector3] = []
		for i in SIDES:
			var angle := TAU * i / SIDES + 0.16 * sin(phase + i * 3.2)
			var r := 0.5 + 0.069 * sin(i * 1.84 - phase) + 0.05 * cos(level * 2.24 + phase + i)
			var t: float = [0.0,0.36,0.71,0.93][level]
			var y := t * (1.0 + 0.1 * sin(phase + angle) + 0.075 * cos(i * 1.71 + phase + level))
			var breadth: float = [0.94,1.03,0.85,0.53][level]
			var p := Vector3(r * cos(angle) * breadth, y, r * sin(angle) * breadth)
			p += Vector3(0.19 * sin(phase) * t, 0.0, -0.14 * t)
			row.append(at + p * size)
		for i in SIDES:
			var j := (i + 1) % SIDES
			if level > 0:
				# Unwrap each fracture at the scale of one cliff step. A
				# single projection up the whole wall would smear the cracks.
				var patch := Quarry.stone_patch(phase + 1.61 * i + 0.58 * level) if natural else Rect2()
				_stone_face(st, last[i], last[j], row[i], phase, at.y, patch)
				_stone_face(st, row[i], last[j], row[j], phase, at.y, patch, 1)
			if level == 3:
				var tip := crown + Vector3(size.x * 0.19 * sin(phase), 0.0, size.z * -0.14)
				var cap := Quarry.stone_patch(phase + i * 0.59, sin(phase) > 0.25) if natural else Rect2()
				_stone_face(st, row[i], row[j], tip, phase, at.y, cap, 2)
		last = row


## A chipped octagonal cross-section. On uncut standing stones the crown leans
## and slopes. Blocks in a built lintel retain level bedding planes.
static func _stone(st: SurfaceTool, at: Vector3, size: Vector3, phase: float, yaw: float, rough: bool) -> void:
	var bevel := minf(minf(size.x, size.z) * (0.23 if rough else 0.129), size.y * 0.32)
	var ring := [Vector2(-1,-0.67), Vector2(-0.73,-1), Vector2(0.68,-1), Vector2(1,-0.72),
		Vector2(1,0.68), Vector2(0.73,1), Vector2(-0.69,1), Vector2(-1,0.63)]
	var rows: Array[Vector3] = []
	for h in 4:
		for i in 8:
			var q: Vector2 = ring[i]
			var noise := sin(3.7 * i + phase + h * 2.56)
			var k := (0.71 if h == 3 and rough else (0.84 if h == 0 or h == 3 else 1.0)) + noise * (0.093 if rough else 0.038)
			var y: float = [0.0, bevel, size.y - bevel * (1.0 + 0.55 * noise), size.y][h]
			var p := Vector3(q.x * size.x * k * 0.5, y, q.y * size.z * k * 0.5)
			if rough:
				p.x += sin(phase)*0.085*y
				p.z += 0.046*cos(phase)*y
				p.y += (q.x * sin(phase) + q.y * cos(phase)) * 0.15 * y / size.y
			rows.append(at + p.rotated(Vector3.UP, yaw))
	for i in 8:
		var j := (i + 1) % 8
		for h in 3:
			var a := h * 8 + i
			var b := h * 8 + j
			_stone_face(st, rows[a], rows[b], rows[b+8], phase, at.y)
			_stone_face(st, rows[a], rows[b+8], rows[a+8], phase, at.y)
		if i > 0 and i < 7:
			_stone_face(st, rows[24], rows[24+i], rows[24+j], phase, at.y)
			_stone_face(st, rows[0], rows[j], rows[i], phase, at.y)


static func _stone_face(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, phase: float, foot: float,
		patch := Rect2(), face := 0) -> void:
	const CORNERS := [
		[Vector2(0, 1), Vector2(1, 1), Vector2(0, 0)],
		[Vector2(0, 0), Vector2(1, 1), Vector2(1, 0)],
		[Vector2(0, 1), Vector2(1, 1), Vector2(0.5, 0)]
	]
	var n := (c-a).cross(b-a).normalized()
	var vertex := 0
	for p: Vector3 in [a, b, c]:
		var uv := Vector2(p.x, p.z)
		if absf(n.y) < 0.65:
			uv = Vector2(p.x if absf(n.z) > absf(n.x) else p.z, p.y)
		st.set_normal(n)
		st.set_color(Color(1, 1, 1, (0.80 + 0.15 * sin(phase)) * lerpf(0.38, 1.0, smoothstep(0.0, 0.52, p.y-foot))))
		if patch.size != Vector2.ZERO:
			st.set_uv(patch.position + patch.size * CORNERS[face][vertex])
		else:
			st.set_uv(uv * 0.43 + Vector2(phase * 1.8, phase))
		st.add_vertex(p)
		vertex += 1


## The original ore heap and the level tracks cross the curving haulage
## line. Keep the cut stone of the delivered portal and trim only the
## detached equipment in front of the arch. A single material remains.
static func _mine_shell(part: MeshInstance3D, level: float) -> void:
	for i in part.mesh.get_surface_count():
		var mat := part.get_active_material(i)
		if not mat is ShaderMaterial or not String(mat.resource_name).contains("stone"):
			continue
		var arrays := part.mesh.surface_get_arrays(i)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var ix: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array(range(verts.size()))
		var kept := PackedInt32Array()
		for j in range(0, ix.size(), 3):
			var z := (verts[ix[j]].z + verts[ix[j+1]].z + verts[ix[j+2]].z) / 3.0
			if z <= 0.62:
				kept.append(ix[j])
				kept.append(ix[j + 1])
				kept.append(ix[j + 2])
		if kept.is_empty():
			continue
		arrays[Mesh.ARRAY_INDEX] = kept
		var shell := ArrayMesh.new()
		shell.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		part.mesh = shell
		part.set_surface_override_material(0, ForestKit.shaded_copy(mat,
			{"limestone": 0.65, "limestone_base_y": level, "albedo_contrast": 0.9}))
		return


## Cubic bend in the mine's local frame. Track starts inside the gallery,
## turns south across the cutting and ends on the lower shelf.
const RAIL_COUNT := 23
const GAUGE_HALF := 0.613


static func _track(t: float) -> Vector3:
	return Vector3(0,0,-0.4).bezier_interpolate(Vector3(0,0,4.25),Vector3(3.5,0,4.53),Vector3(10.62,0,5.67),t)


static func _across(t: float) -> Vector3:
	return Vector3.UP.cross(_track(t+0.001) - _track(t-0.001)).normalized()


## Sample both rails after terrain grading. A sleeper can rest on a low
## trestle at the break of slope. Limit vertical changes in both directions
## to avoid a kink in the rails at the top or bottom of the cutting.
## Store (left ground, graded centre, right ground) at every station.
static func _track_levels(placement: Dictionary, height_fn: Callable) -> PackedVector3Array:
	var grade := PackedVector3Array()
	var yaw: float = placement.yaw
	var size: float = placement.scale
	var offset := Vector3(Quarry.ADIT_OFFSET.x, 0.0, Quarry.ADIT_OFFSET.y)
	for i in RAIL_COUNT + 1:
		var t := float(i) / RAIL_COUNT
		var levels := Vector3.ZERO
		if height_fn.is_valid():
			levels.y = -INF
			for k: float in [-0.78, -GAUGE_HALF, 0.0, GAUGE_HALF, 0.78]:
				var q := offset + (_track(t) + _across(t)*k)*size
				var p: Vector3 = placement.position + q.rotated(Vector3.UP, yaw)
				var h := (float(height_fn.call(p.x,p.z)) - p.y) / size
				levels.y = maxf(levels.y, h)
				if k == -GAUGE_HALF:
					levels.x = h
				if k == GAUGE_HALF:
					levels.z = h
		grade.append(levels)
	for step: int in [1,-1]:
		for i in range(1,RAIL_COUNT+1):
			var index := i if step > 0 else RAIL_COUNT-i
			var delta := _track(float(index)/RAIL_COUNT) - _track(float(index-step)/RAIL_COUNT)
			var levels := grade[index]
			levels.y = maxf(levels.y, grade[index-step].y - delta.length()*0.29)
			grade[index] = levels
	return grade


static func _mine_fittings(grade: PackedVector3Array) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var iron := SurfaceTool.new()
	iron.begin(Mesh.PRIMITIVE_TRIANGLES)
	var blocks := SurfaceTool.new()
	blocks.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Recess the dark interior behind a double set of oak pit props.
	_beam(iron,Vector3(-1.51,1.22,0.03),Vector3(1.51,1.22,0.03),0.12,2.62,0.045)
	for side: float in [-1.0,1.0]:
		var x := 1.44*side
		_beam(st,Vector3(x,-0.19,0.73),Vector3(x,2.66,0.73),0.36,0.38)
		_beam(st,Vector3(x,1.48,0.97),Vector3(0.56*side,2.41,0.97),0.23,0.22)
		_beam(st,Vector3(1.89*side,2.41,1.35),Vector3(0.0,3.21,1.35),0.26,0.24)
		_beam(st,Vector3(0.81*side,2.55,1.32),Vector3(0.81*side,2.83,1.32),0.19,0.18)
		_beam(st,Vector3(x,0.08,0.24),Vector3(x,2.65,0.24),0.28,0.28)
		_beam(st,Vector3(x,0.72,0.84),Vector3(1.19*side,1.24,1.15),0.13,0.14)
		_beam(iron,Vector3(1.19*side,1.11,1.15),Vector3(1.19*side,1.31,1.15),0.27,0.24)
		_beam(iron,Vector3(1.19*side,1.82,1.15),Vector3(1.19*side,1.92,1.15),0.37,0.36)
		for edge: float in [-1.0,1.0]:
			var hook := Vector3(1.19*side+edge*0.14,1.28,1.14)
			_beam(iron,hook,hook+Vector3.UP*0.58,0.044,0.044)
		for y: float in [0.27,2.29]:
			_beam(iron,Vector3(x,y-0.075,0.73),Vector3(x,y+0.075,0.73),0.4,0.43)
		for i in 3:
			_stone(blocks,Vector3(2.08*side,0.94*i-0.1,0.39),Vector3(1.0,0.96,1.26),i+side,0.03*side,false)
	_beam(st,Vector3(-1.89,2.48,1.17),Vector3(1.89,2.48,1.17),0.55,0.29)
	for i in 5:
		_stone(blocks,Vector3(1.04*(i-2),2.72,0.37),Vector3(1.05,0.56+0.11*cos(i*2.1),1.45),i+2.3,0.0,false)
	var prev := Vector3.ZERO
	var prev_side := Vector3.RIGHT
	for i in RAIL_COUNT + 1:
		var fraction := float(i)/RAIL_COUNT
		var rail := _track(fraction) + Vector3.UP*(grade[i].y+0.174)
		var across := _across(fraction)
		var tie := rail - Vector3.UP*0.122
		var half := 0.883 + 0.041*sin(2.23*i)
		_beam(st,tie-across*half,tie+across*half,0.21,0.153)
		for k: float in [-1.0,1.0]:
			var q := rail + across*(GAUGE_HALF*k)
			if i > 0:
				var p := prev + prev_side*(GAUGE_HALF*k)
				var cap := (q-p).normalized()*0.019
				_beam(iron,p-cap,q+cap,0.127,0.119)
			var ground := grade[i].x if k < 0.0 else grade[i].z
			var relief := grade[i].y - ground
			var foot := q - Vector3.UP*(relief + 0.32)
			if i == RAIL_COUNT:
				_beam(st,foot,q+Vector3.UP*0.62,0.18,0.18)
			elif relief > 0.03:
				_beam(st,foot,q-Vector3.UP*0.12,0.17,0.17)
		if i == RAIL_COUNT:
			_beam(st,tie-across*0.98+Vector3.UP*0.64,tie+across*0.98+Vector3.UP*0.64,0.24,0.22)
		prev = rail
		prev_side = across
	const CART_INDEX := 11
	var t := float(CART_INDEX)/RAIL_COUNT
	var origin := _track(t) + Vector3.UP*(grade[CART_INDEX].y+0.225)
	var x := _across(t)
	_ore_cart(st,iron,blocks,Transform3D(Basis(x,Vector3.UP,x.cross(Vector3.UP)),origin))
	st.generate_tangents()
	st.index()
	var mesh := st.commit()
	mesh.surface_set_material(0, _material("wood"))
	iron.index()
	iron.commit(mesh)
	mesh.surface_set_material(1, _material("coal"))
	blocks.generate_tangents()
	blocks.index()
	blocks.commit(mesh)
	mesh.surface_set_material(2, _material("hearth"))
	return mesh


## A loaded narrow-gauge wagon. Its boards flare out from the two axles.
static func _ore_cart(wood: SurfaceTool, iron: SurfaceTool, rock: SurfaceTool, xf: Transform3D) -> void:
	var x := xf.basis.x
	var z := xf.basis.z
	_beam(wood,xf*Vector3(0,0.46,-0.993),xf*Vector3(0,0.46,0.993),1.56,0.19)
	for sign_x: float in [-1.0,1.0]:
		for j in 3:
			var y := 0.664 + 0.21*j
			var side := 0.764+0.057*j
			var end := 1.003+0.062*j
			_beam(wood,xf*Vector3(side*sign_x,y,-end),xf*Vector3(side*sign_x,y,end),0.103,0.195)
			_beam(wood,xf*Vector3(-side,y,end*sign_x),xf*Vector3(side,y,end*sign_x),0.105,0.195)
		var axle := xf*Vector3(0,0.247,sign_x*0.652)
		_beam(iron,axle-x*0.804,axle+x*0.804,0.145,0.145)
		_beam(iron,xf*Vector3(0.957*sign_x,1.21,-1.23),xf*Vector3(0.957*sign_x,1.21,1.23),0.116,0.10)
		_beam(iron,xf*Vector3(-0.98,1.21,1.176*sign_x),xf*Vector3(0.98,1.21,1.176*sign_x),0.116,0.10)
		for sign_z: float in [-1.0,1.0]:
			_beam(iron,xf*Vector3(0.80*sign_x,0.446,0.893*sign_z),xf*Vector3(0.95*sign_x,1.24,1.018*sign_z),0.11,0.12)
			var hub := axle+x*(sign_z*GAUGE_HALF)
			var rim := x*0.099
			for i in 10:
				var a := TAU*i/10.0
				var b := TAU*(i+1)/10.0
				var p := hub + (Vector3.UP*cos(a)+z*sin(a))*0.255
				var q := hub + (Vector3.UP*cos(b)+z*sin(b))*0.255
				_facet(iron,hub+rim,q+rim,p+rim,0.83)
				_facet(iron,hub-rim,p-rim,q-rim,0.83)
				_facet(iron,p-rim,p+rim,q+rim,1.0)
				_facet(iron,p-rim,q+rim,q-rim,1.0)
	for j in 6:
		var point := xf*Vector3(0.66*((j%2)-0.5),0.68,0.66*(floorf(j/2.0)-1.0))
		_crag(rock,point,Vector3(0.80,0.82+0.19*cos(1.76*j),0.89),j*2.21)


## A square beam from a to b (cross-section w × h), UV v along the beam.
static func _beam(st: SurfaceTool, a: Vector3, b: Vector3, w: float, h: float, ao := 1.0) -> void:
	var axis := (b - a).normalized()
	var side := axis.cross(Vector3.UP)
	if side.length() < 0.01:
		side = axis.cross(Vector3.RIGHT)
	side = side.normalized() * w * 0.5
	var up := side.cross(axis).normalized() * h * 0.5
	var length := a.distance_to(b)
	var corners := [side + up, -side + up, -side - up, side - up]
	for k in 4:
		var c0: Vector3 = corners[k]
		var c1: Vector3 = corners[(k + 1) % 4]
		var n := ((c0 + c1) * 0.5).normalized()
		var quad := [a + c0, a + c1, b + c1, b + c0]
		var width := c0.distance_to(c1)
		var uvs := [Vector2.ZERO, Vector2(width, 0), Vector2(width, length), Vector2(0, length)]
		for i in [0, 1, 2, 0, 2, 3]:
			st.set_normal(n)
			st.set_color(Color(1,1,1,ao))
			st.set_uv(uvs[i] * 0.55)
			st.add_vertex(quad[i])
	for end in [a, b]:
		var indices := [0, 1, 2, 0, 2, 3] if end == b else [0, 2, 1, 0, 3, 2]
		for i in indices:
			var v: Vector3 = corners[i]
			st.set_normal(axis if end == b else -axis)
			st.set_color(Color(1,1,1,ao))
			st.set_uv(Vector2(v.dot(side.normalized()), v.dot(up.normalized())))
			st.add_vertex(end + v)


## A slightly sagging hide (3 × 3 grid) between two corners in the local XY plane.
static func _hide_quad(st: SurfaceTool, lo: Vector3, hi: Vector3) -> void:
	var n := 3
	for j in n:
		for i in n:
			var q := []
			for c in [[i, j], [i + 1, j], [i + 1, j + 1], [i, j + 1]]:
				var u := float(c[0]) / n
				var v := float(c[1]) / n
				var sag := 0.05 * sin(u * PI) * sin(v * PI)
				q.append(Vector3(lerpf(lo.x, hi.x, u) + 0.03 * sin(v * 5.0), lerpf(lo.y, hi.y, v), lo.z + sag))
			for k in [0, 1, 2, 0, 2, 3]:
				st.set_normal(Vector3(0, 0, 1))
				st.set_uv(Vector2(float([i, i + 1, i + 1, i][k]) / n, float([j, j, j + 1, j + 1][k]) / n))
				st.add_vertex(q[k])


func _prepare(node: Node3D) -> void:
	for part in node.find_children("*", "Node3D", true, false):
		if String(part.name).contains("_base"):
			(part as Node3D).visible = false
	ForestKit.paint_scene(node, LIGHT_MIX)
	for part: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
		part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if String(part.name).contains("_base") else GeometryInstance3D.SHADOW_CASTING_SETTING_ON


static func _visible_tris(node: Node) -> int:
	if node == null or not is_instance_valid(node):
		return 0
	var total := 0
	for part: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
		if part.mesh != null and part.is_visible_in_tree():
			total += ForestKit.mesh_triangles(part.mesh)
	return total


static func _count_tris(node: Node) -> int:
	var total := 0
	for part: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
		if part.mesh == null or not part.visible:
			continue
		total += ForestKit.mesh_triangles(part.mesh)
	return total


func _set_lod(item: Dictionary, lod: int) -> void:
	if item.lod == lod:
		return
	item.lod = lod
	for i in 3:
		var node: Node3D = item.lods[i]
		if node == null:
			continue
		var on := i == lod
		node.visible = on
		for player: AnimationPlayer in item.players[i]:
			if on and not player.get_animation_list().is_empty():
				var clip: String = player.get_animation_list()[0]
				player.get_animation(clip).loop_mode = Animation.LOOP_LINEAR
				if not player.is_playing():
					player.play(clip)
					player.seek(fposmod(item.center.x * 0.37 + item.center.y * 0.11, 4.5), true)
			elif not on and player.is_playing():
				player.stop()


## LOD by the city zoom and the distance to the camera focus; hidden while under opaque fog.
## visible_fn: Callable(x, z, radius) -> bool (fog-aware). Returns visible triangle estimate.
func update_view(target: Vector3, zoom: float, visible_fn: Callable) -> int:
	var tris := 0
	for item in items:
		var shown: bool = visible_fn.call(item.center.x, item.center.y, item.radius) if visible_fn.is_valid() else true
		item.node.visible = shown
		if not shown:
			continue
		var d: float = item.center.distance_to(Vector2(target.x, target.z))
		var lod := 2
		var signature: bool = item.id in SIGNATURE_LANDMARKS
		if zoom <= (72.0 if signature else 50.0) and d <= (44.0 if signature else 30.0):
			lod = 0
		elif zoom <= (135.0 if signature else 96.0) and d <= (120.0 if signature else 64.0):
			lod = 1
		_set_lod(item, lod)
		if d <= zoom * 1.25 + item.radius:      # roughly inside the ortho view
			tris += int(item.tris[lod])
	if arena_root != null:
		var center := Vector2(arena_root.position.x, arena_root.position.z)
		var shown: bool = visible_fn.call(center.x, center.y, 20.0) if visible_fn.is_valid() else true
		arena_root.visible = shown
		if shown:
			var d := center.distance_to(Vector2(target.x, target.z))
			var lod := 0 if zoom <= ARENA_LOD_ZOOM[0] else (1 if zoom <= ARENA_LOD_ZOOM[1] else 2)
			if d > zoom * 1.25 + 40.0:
				lod = 2
			_set_arena_lod(lod)
			arena_visible_fn = visible_fn
			_cull_arena()
			if d <= zoom * 1.25 + 24.0:
				tris += _visible_tris(arena_node)
	return tris


## Arena v2 (art/08 rebuild): three whole files with the same node names,
## lf_boss_arena_assembled{,_lod1,_lod2}.glb (54.8k / 21.2k / 10.1k source triangles).
## The file for the zoom (LOD0 <= 34, LOD1 <= 130, LOD2 beyond) is
## loaded on a worker thread and swapped in; the previous instance is freed, so only one
## arena file stays resident. Painted kit material like the landmarks.
const ARENA_FILES := ["lf_boss_arena_assembled.glb", "lf_boss_arena_assembled_lod1.glb", "lf_boss_arena_assembled_lod2.glb"]
const ARENA_LOD_ZOOM := [34.0, 130.0]   # pass 2: the full file's cliffs/fossil wall/banners up to overview zoom
var arena_node: Node3D
var arena_cull: Array = []        # [[MeshInstance3D, Vector2 xz centre, radius]] of the shown file
var arena_visible_fn := Callable()
var arena_shown_lod := -1
var arena_wanted_lod := -1
var arena_loading := ""
var arena_tris := 0
var _arena_bed: Mesh   # shared by all three assembled files for this terrain bake


## Finish each accepted request once, while the scene and its materials
## still exist. Waiting for a GLB in PREDELETE can block the loader on a
## material lock during recursive node deletion. A detached scene also
## needs to release its request even when it is going to be reused.
func _release_arena_request() -> void:
	var pending := arena_loading
	arena_loading = ""
	arena_wanted_lod = -1
	if not pending.is_empty() and ResourceLoader.load_threaded_get_status(pending) != ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
		ResourceLoader.load_threaded_get(pending)


func _exit_tree() -> void:
	_release_arena_request()


func _populate_arena() -> void:
	_arena_bed = null
	arena_root = Node3D.new()
	arena_root.name = "BossArena"
	var center: Vector3 = atlas.arena_center
	arena_root.position = Vector3(center.x, center.y - 0.3, center.z)
	arena_root.rotation.y = deg_to_rad(atlas.arena_yaw_deg)
	add_child(arena_root)
	_release_arena_request()
	arena_node = null
	arena_shown_lod = -1
	if _arena_path(0).is_empty():
		missing["lf_boss_arena"] = "arena not delivered (expected %s%s)" % [ARENA_DIR, ARENA_FILES[0]]
		return
	loaded["lf_boss_arena"] = _arena_path(0)
	_request_arena_lod(1)


func _arena_path(lod: int) -> String:
	for level in range(lod, -1, -1):
		var path: String = ARENA_DIR + ARENA_FILES[level]
		if ResourceLoader.exists(path):
			return path
	return ""


func _request_arena_lod(lod: int) -> void:
	arena_wanted_lod = lod
	var path := _arena_path(lod)
	if path.is_empty() or (lod == arena_shown_lod and arena_node != null):
		return
	if arena_loading == path:
		return
	if not arena_loading.is_empty():
		# A different file is still on its way: let it land, the poll re-requests the wanted one.
		return
	if not is_inside_tree() or ResourceLoader.load_threaded_request(path, "PackedScene") != OK:
		_swap_arena(load(path), lod)
		return
	arena_loading = path


func _process(_delta: float) -> void:
	_poll_arena()


func _poll_arena(blocking := false) -> void:
	if arena_loading.is_empty():
		return
	var status := ResourceLoader.load_threaded_get_status(arena_loading)
	if status == ResourceLoader.THREAD_LOAD_LOADED or (blocking and status == ResourceLoader.THREAD_LOAD_IN_PROGRESS):
		var scene: Variant = ResourceLoader.load_threaded_get(arena_loading)
		var lod := ARENA_FILES.find(arena_loading.get_file())
		arena_loading = ""
		_swap_arena(scene, lod)
	elif status == ResourceLoader.THREAD_LOAD_FAILED or status == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
		push_warning("ForestLandmarks: arena LOD failed to load: " + arena_loading)
		_release_arena_request()
	if arena_loading.is_empty() and arena_wanted_lod >= 0 and arena_wanted_lod != arena_shown_lod:
		_request_arena_lod(arena_wanted_lod)


## QA/capture: finish a pending arena load now (a still never shows the previous LOD).
func finish_arena_load() -> void:
	_poll_arena(true)
	# The first request can be for the previous zoom. The poll then
	# starts the current one. Bound the waits even on a missing asset.
	if not arena_loading.is_empty():
		_poll_arena(true)


func _swap_arena(scene: Variant, lod: int) -> void:
	if not scene is PackedScene or arena_root == null:
		return
	var node: Node3D = (scene as PackedScene).instantiate()
	node.name = "LOD%d" % lod
	ForestKit.paint_scene(node, LIGHT_MIX)
	_shape_arena(node, lod)
	arena_root.add_child(node)
	for player: AnimationPlayer in node.find_children("*", "AnimationPlayer", true, false):
		if not player.get_animation_list().is_empty():
			var clip: String = player.get_animation_list()[0]
			player.get_animation(clip).loop_mode = Animation.LOOP_LINEAR
			player.play(clip)
	if arena_node != null and is_instance_valid(arena_node):
		arena_node.free()
	arena_node = node
	arena_shown_lod = lod
	arena_lod = lod
	arena_tris = _count_tris(node)
	# Zero-through-fog: the arena file carries kit trees / rocks on its rim; each part follows
	# the same rule as the kit instances (nothing renders deeper inside unexplored ground than
	# the 3 m blend band, here + the part's own radius), and its painted materials join the fog
	# receivers so the band erodes like the forest around it.
	arena_cull.clear()
	for part: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
		if part.mesh == null:
			continue
		# A skinned banner's source vertices are in bind space, already offset
		# by 14.6 m. Its custom box is expressed at the foot of the pole.
		var box: AABB = part.global_transform * (part.custom_aabb if part.custom_aabb.has_volume() else part.get_aabb())
		var c := box.get_center()
		# atlas v2: the rim trees / shrubs of the arena file that would stand in the waterfall
		# pond (or in front of the fall) stay hidden
		var cleared := false
		var pname := String(part.name)
		if pname.begins_with("tree_") or pname.begins_with("shrub_") or pname.begins_with("tuft_") \
				or (part.get_parent() != null and (String(part.get_parent().name).begins_with("tree_") or String(part.get_parent().name).begins_with("shrub_"))):
			for disc in arena_clear_discs:
				if Vector2(c.x, c.z).distance_to(disc[0]) < float(disc[1]):
					cleared = true
		if cleared:
			part.visible = false
		arena_cull.append([part, Vector2(c.x, c.z), maxf(box.size.x, box.size.z) * 0.5, cleared])
	var world := get_parent()
	if world != null and world.has_method("_register_fog_receivers"):
		world.call("_register_fog_receivers")
	_cull_arena()
	apply_arena_state(arena_state)


## All four standards stand against the rock rim. The entrance and the
## three warning lanes remain open. Coordinates are arena-local XZ in metres.
const ARENA_STANDARD_FEET := [Vector2(-12.3, -8.6), Vector2(8.85, 12.25), Vector2(-15.0, -0.45), Vector2(14.8, 2.5)]
const ARENA_LIFT := {"rock_": Vector3(1.074, 1.54, 1.074), "fossil_wall": Vector3(1.3, 1.6, 1.3)}
## Pale limestone around the ring, a darker face behind the ribs and a
## narrow fan of sand toward the trail.
const ARENA_LIMESTONE := 0.29
const ARENA_FOSSIL_LIMESTONE := 0.55
const ARENA_ENTRANCE_HALF := 3.0        # m: half width of the clear walk-in strip


func _standards(node: Node3D) -> void:
	var rigs := node.find_children("banner_*_rig*", "Node3D", true, false)
	# Two local-space copies of the shipped rig complement the two assembled
	# ones. The same wind clip plays, with no texture or rig load on a zoom.
	if standard_scene != null:
		for i in 2:
			var banner: Node3D = standard_scene.instantiate()
			banner.name = "Standard%d" % i
			ForestKit.paint_scene(banner, LIGHT_MIX)
			node.add_child(banner)
			rigs.append(banner)
	for i in mini(rigs.size(), ARENA_STANDARD_FEET.size()):
		var rig: Node3D = rigs[i]
		var foot: Vector2 = ARENA_STANDARD_FEET[i]
		rig.position = Vector3(foot.x, 0.55, foot.y)
		rig.rotation.y = deg_to_rad(-29.0 + (14.0 if i % 2 == 0 else -14.0))
		rig.scale = Vector3(2.16, 1.65, 1.6)
		for part: MeshInstance3D in rig.find_children("*", "MeshInstance3D", true, false):
			var cloth := part.get_active_material(0)
			if cloth is ShaderMaterial:
				part.set_surface_override_material(0, ForestKit.shaded_copy(cloth, {"albedo_color": Color(1.0, 0.64, 0.55)}))
			part.custom_aabb = AABB(Vector3(-0.25, -0.4, -0.8), Vector3(1.84, 5.5, 1.6))


## Brush rooted in the seams of the cliff. Perches are below the lowest
## of the three LOD surfaces. All of them follow the water and fog cuts.
const RIM_PLANTS := [
	Vector3(-16.4,0.28,-6.7), Vector3(-15.43,5.18,-9.27), Vector3(-9.27,5.58,-15.43),
	Vector3(-5.9,0.16,-14.2), Vector3(-0.94,6.65,-17.98), Vector3(3.43,11.19,-17.67),
	Vector3(11.33,7.63,-13.99), Vector3(12.6,0.23,-8.8), Vector3(16.57,6.51,-7.03),
	Vector3(16.0,0.14,5.8), Vector3(15.10,4.93,9.80), Vector3(8.73,3.02,15.74),
	Vector3(-10.9,0.18,12.3), Vector3(-16.31,2.12,7.61), Vector3(-17.98,5.75,-0.94)
]


func _rim_plants(node: Node3D, lod: int) -> void:
	if not ResourceLoader.exists(ForestKit.KIT_DIR + "lf_env_bramble.glb"):
		return
	var kit := ForestKit.new({}, null)
	var variants: Array = kit.understory_asset("bramble", "lf_env_bramble").variants
	for i in RIM_PLANTS.size():
		var shrub := MeshInstance3D.new()
		shrub.name = "shrub_rim_" + str(i)
		shrub.mesh = variants[i % variants.size()].lods[lod]
		shrub.position = RIM_PLANTS[i]
		shrub.rotation.y = i * 2.72
		for j in shrub.mesh.get_surface_count():
			var mat := shrub.get_active_material(j)
			if mat is ShaderMaterial and String(mat.resource_name).begins_with("lf_foliage"):
				shrub.set_surface_override_material(j, ForestKit.shaded_copy(mat,
					{"hue_shift": 56.0, "albedo_sat": 0.81, "albedo_gain": 1.12, "alpha_cut": 0.34}))
		var k := 1.84 + 0.33 * sin(i * 2.11)
		shrub.scale = Vector3(k, k * 0.88, k)
		node.add_child(shrub)


func _shape_arena(node: Node3D, lod: int) -> void:
	_standards(node)
	_rim_plants(node, lod)
	var world := get_parent()
	var height_fn := Callable(world, "height_at") if world != null and world.has_method("height_at") else Callable()
	var spruce: Mesh
	var crown: Material
	if world != null and world.has_method("owner_material") and OwnerTrees.available():
		# Decorative pines in the GLB use three surfaces of blue leaf cards.
		# Share the live forest's one-surface evergreen and its fog receiver.
		var lods := OwnerTrees.lods(OwnerTrees.EVERGREEN)
		if not lods.is_empty():
			# The arena LOD follows the main camera. Reserve the coarsest
			# geometry for the valley, where individual needles are subpixel.
			var profile := 1 if RenderingServer.get_current_rendering_method() == "mobile" else 0
			spruce = lods[mini(3, lod * 2 + profile)]
			crown = world.call("owner_material", Rules.OWNER_EVERGREEN)
	for part: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
		var pname := String(part.name)
		if pname.begins_with("tree_") and spruce != null and crown != null:
			var ground := _arena_ground(part.position, height_fn)
			if ground < -1.5:
				# The assembled scene predates the river gorge. A few of its
				# ornamental trees hang over open water, well below the rim.
				part.mesh = null
				continue
			part.position.y = ground - 0.055
			part.scale *= Vector3(8.8, 11.55, 8.8)
			part.mesh = spruce
			part.set_surface_override_material(0, crown)
			continue
		var parent_name := String(part.get_parent().name) if part.get_parent() != null else ""
		for prefix in ARENA_LIFT:
			if pname.begins_with(prefix) or parent_name.begins_with(prefix):
				var holder: Node3D = part if pname.begins_with(prefix) else part.get_parent()
				var box: AABB = holder.transform * part.get_aabb() if holder == part else holder.transform * (part.transform * part.get_aabb())
				var pivot := Vector3(box.get_center().x, box.position.y, box.get_center().z)
				var k: Vector3 = ARENA_LIFT[prefix]
				if prefix == "rock_":
					# Preserve the tall rear escarpment, stepping down towards the
					# player. The four inside stones become low worn outcrops.
					var depth := pivot.z * 0.884 - pivot.x * 0.468
					k.y *= 1.0 - 0.68 * smoothstep(5.0, 16.0, depth)
					if Vector2(pivot.x, pivot.z).length() < 14.8:
						k = Vector3(1.0,0.41,1.0)
				holder.transform = Transform3D(Basis.from_scale(k), pivot - pivot * k) * holder.transform
				break
		if pname.begins_with("floor") and part.mesh != null:
			var soil := part.get_active_material(0)
			if _arena_bed == null:
				_arena_bed = _sand_bed(height_fn)
			part.mesh = _arena_bed
			part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			if soil is ShaderMaterial:
				part.set_surface_override_material(0, ForestKit.shaded_copy(soil,
					{"albedo_gain": 0.93, "albedo_sat": 0.87, "albedo_contrast": 0.85, "use_ao": true}))
			continue
		var rock := pname.begins_with("rock_") or parent_name.begins_with("rock_")
		var fossil := pname.begins_with("fossil_wall") or parent_name.begins_with("fossil_wall")
		if pname.begins_with("fossil_wall") and part.get_parent() != null:
			# pass 3 (art/08): pale rib arches and the skull in front of the wall (procedural bone)
			var bones := MeshInstance3D.new()
			bones.name = "FossilBones"
			bones.mesh = _fossil_bones_mesh()
			# undo the wall's extra height lift: uniform 1.3 scale for the bones (round ribs, not stretched)
			bones.transform = part.transform * Transform3D(Basis.from_scale(Vector3(1.0, ARENA_LIFT.fossil_wall.x / ARENA_LIFT.fossil_wall.y, 1.0)), Vector3.ZERO)
			part.get_parent().add_child(bones)
			var foot := MeshInstance3D.new()
			foot.name = "FossilFoot"
			foot.mesh = _masonry(foot.name)
			foot.transform = bones.transform
			part.get_parent().add_child(foot)
		if (rock or fossil) and part.mesh != null:
			for surface in part.mesh.get_surface_count():
				var material := part.get_active_material(surface)
				if not material is ShaderMaterial:
					continue
				var params := {"limestone_base_y": atlas.arena_center.y if atlas != null else -100.0,
					"limestone": ARENA_LIMESTONE if rock else ARENA_FOSSIL_LIMESTONE,
					"forest_outcrop":true, "albedo_gain":0.74, "albedo_contrast":1.09}
				part.set_surface_override_material(surface, ForestKit.shaded_copy(material, params))
	var paving := MeshInstance3D.new()
	paving.name = "ArenaFlagstones"
	paving.mesh = _masonry(paving.name)
	paving.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(paving)
	var ribs := MeshInstance3D.new()
	ribs.name = "BuriedRibs"
	ribs.mesh = _buried_ribs()
	node.add_child(ribs)
	# Two rails keep a 12 m gap in the outer fence. The rib pile stays
	# to the left of the six-metre entrance tongue inside the fence.
	for side: float in [-1.0, 1.0]:
		var stakes := MeshInstance3D.new()
		stakes.name = "RimStakesLeft" if side < 0.0 else "RimStakesRight"
		stakes.mesh = _rim_stakes()
		stakes.scale.x = side
		node.add_child(stakes)


static func _rim_stakes() -> Mesh:
	if _proc_meshes.has("RimStakes"):
		return _proc_meshes.RimStakes
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var previous := Vector3.ZERO
	for i in 17:
		var a := 0.41 + i * 0.041
		var bottom := Vector3(sin(a), 0, cos(a)) * 15.61
		var top := bottom + Vector3(0.14 * sin(i * 3.4), 2.05 + 0.41 * sin(i * 2.4), 0.09)
		_beam(st, bottom, top, 0.23, 0.24)
		if i % 4 == 0:
			if i > 0:
				_beam(st, previous + Vector3.UP * 0.93, bottom + Vector3.UP * 0.93, 0.16, 0.14)
			previous = bottom
	st.generate_tangents()
	st.index()
	var mesh := st.commit()
	mesh.surface_set_material(0, _material("wood"))
	_proc_meshes.RimStakes = mesh
	return mesh


static var _bones_mesh: ArrayMesh


## The rib roots follow an uneven buried spine. Separate jaws project out
## of the rock, leaving the space between the tooth rows actually open.
static func _fossil_bones_mesh() -> ArrayMesh:
	if _bones_mesh != null:
		return _bones_mesh
	var bone := SurfaceTool.new()
	var hollow := SurfaceTool.new()
	bone.begin(Mesh.PRIMITIVE_TRIANGLES)
	hollow.begin(Mesh.PRIMITIVE_TRIANGLES)
	var spine: Array[Vector3] = []
	var sizes: Array[float] = []
	for i in 24:
		var x := -8.05 + i * 0.42
		spine.append(Vector3(x, 0.89 + 0.22 * sin(x * 0.95), 2.96 - 2.2 * smoothstep(-1.25, 0.62, x)))
		sizes.append(0.26 + 0.16 * (i % 2))
	_tube(bone, spine, sizes, 8)
	for i in 5:
		var root := spine[2 + i * 4]
		var length: float = [4.76, 6.93, 7.55, 6.46, 4.88][i]
		var points := []
		var radii := []
		for j in 15:
			var t := float(j) / 14.0
			var curl := t * PI * (0.76 + 0.06 * sin(i * 2.13))
			var lean := (1.18 + 0.46 * sin(i)) * t * t - (1.04 + 0.12 * i) * sin(PI * t)
			var reach := 1.65 * sin(curl) - 1.86 * t * t + 0.17 * sin(i)
			points.append(root + Vector3(lean, length * sin(t * 1.44), reach))
			var joint := 0.17 * exp(-pow((t - 0.09) * 17.0, 2.0))
			radii.append(0.047 + (0.31 + 0.037 * cos(i + 11.0*t) + joint) * (1.0 - pow(t, 2.2)))
		_tube(bone, points, radii, 9)
	var tilt := Basis(Vector3.UP, 0.33) * Basis(Vector3.RIGHT, -0.40) * Basis(Vector3.BACK, 0.06)
	var skull := Transform3D(tilt.scaled(Vector3.ONE * 1.13), Vector3(4.17, 4.13, 3.71))
	# The naris, tapered antorbital opening and orbit differ in silhouette,
	# height and depth. Their plates share the edges above the upper jaw.
	_socket(bone, hollow, skull, Vector2(-2.98, 0.46), Vector2(0.39, 0.16), [
		Vector2(-2.30, 1.09), Vector2(-2.30, 0.01), Vector2(-3.12, -0.04),
		Vector2(-3.91, -0.18), Vector2(-3.78, 0.45), Vector2(-3.22, 0.86)])
	_socket(bone, hollow, skull, Vector2(-1.21, 0.69), Vector2(0.66, 0.41), [
		Vector2(-0.15, 1.84), Vector2(-0.15, -0.33), Vector2(-1.29, -0.16),
		Vector2(-2.30, 0.01), Vector2(-2.30, 1.09), Vector2(-1.24, 1.27)])
	_socket(bone, hollow, skull, Vector2(0.79, 0.90), Vector2(0.62, 0.68), [
		Vector2(1.95, 1.9), Vector2(2.36, 1.15), Vector2(2.57, 0.18), Vector2(2.19, -0.74),
		Vector2(1.23, -0.79), Vector2(0.57, -0.28), Vector2(-0.15, -0.33), Vector2(-0.15, 1.84),
		Vector2(0.52, 2.16), Vector2(1.42, 2.09)])
	# High nuchal crest, low nasal bridge, jaw hinges and paired dentaries.
	# The two dentaries meet at the chin. The cheek sweeps back under the eye.
	_tube(bone, [skull * Vector3(-3.69,0.52,0), skull * Vector3(-2.61,0.83,0),
		skull * Vector3(-1.3,1.07,0), skull * Vector3(0.38,1.52,0),
		skull * Vector3(1.41,1.55,0), skull * Vector3(2.38,1.11,0),
		skull * Vector3(2.74,0.55,0)], [0.1,0.31,0.38,0.72,0.85,0.64,0.18], 10)
	for sign_z: float in [-1.0, 1.0]:
		var z := sign_z * 0.75
		_tube(bone, [skull * Vector3(-0.33,1.58,z), skull * Vector3(0.52,2.07,z*1.12),
			skull * Vector3(1.25,2.09,z), skull * Vector3(2.14,1.61,z),
			skull * Vector3(2.66,0.74,z*0.77)], [0.22,0.30,0.26,0.44,0.21], 9)
		_tube(bone, [skull * Vector3(1.43,1.63,z*0.84), skull * Vector3(2.3,2.11,z),
			skull * Vector3(2.92,2.4,z*1.12), skull * Vector3(3.43,2.92,z*1.22)],
			[0.54,0.40,0.22,0.018], 8)
		_tube(bone, [skull * Vector3(-3.72,0.02,z*0.34), skull * Vector3(-2.60,0.13,z*0.65),
			skull * Vector3(-1.13,0.02,z), skull * Vector3(0.03,-0.15,z*1.17),
			skull * Vector3(0.8,-0.26,z*1.22), skull * Vector3(1.82,-0.5,z),
			skull * Vector3(2.36,-0.06,z*0.92)], [0.18,0.20,0.24,0.21,0.22,0.46,0.40], 8)
		_tube(bone, [skull * Vector3(1.93,-0.41,z), skull * Vector3(1.37,-1.05,z*1.05),
			skull * Vector3(0.70,-1.78,z), skull * Vector3(-0.42,-2.19,z*0.87),
			skull * Vector3(-1.61,-2.38,z*0.69), skull * Vector3(-2.71,-2.37,z*0.41),
			skull * Vector3(-3.42,-2.10,0)], [0.47,0.52,0.38,0.27,0.31,0.25,0.18], 9)
		for k in 10:
			var x := -3.52 + 0.392 * k
			var size := 0.49 + 0.16 * sin(k*2.4) + 0.28 * (1.0 if k in [1,4,8] else 0.0)
			var roof := 0.03 - 0.36 * smoothstep(-2.95,0.06,x)
			var tooth_z := z * (0.38 + 0.71 * smoothstep(-4.1,-0.55,x))
			_tube(bone, [skull * Vector3(x,roof+0.07,tooth_z), skull * Vector3(x,roof-size*0.47,tooth_z),
				skull * Vector3(x+0.16,roof-size,tooth_z*0.92)], [0.175,0.117,0.012], 6)
			var jaw := -2.38 + 0.25 * pow((k-4.0)/5.0,2.0)
			_tube(bone, [skull * Vector3(x+0.21,jaw+0.06,tooth_z*0.70),
				skull * Vector3(x+0.22,jaw+size*0.74,tooth_z*0.76),
				skull * Vector3(x+0.26,jaw+size,tooth_z*0.77)], [0.13,0.077,0.012], 6)
	bone.generate_tangents()
	bone.index()
	hollow.generate_tangents()
	hollow.index()
	_bones_mesh = bone.commit()
	hollow.commit(_bones_mesh)
	_bones_mesh.surface_set_material(0, _material("bone"))
	_bones_mesh.surface_set_material(1, _material("socket"))
	return _bones_mesh


## Build a rounded cheekbone around each opening. Intermediate points keep the
## orbit elliptical even where the surrounding plate has a long straight edge.
static func _socket(bone: SurfaceTool, hollow: SurfaceTool, xf: Transform3D, center: Vector2, radius: Vector2, contour: Array) -> void:
	var loops: Array = []
	for i in contour.size():
		for step in 3:
			var edge: Vector2 = contour[i].lerp(contour[(i + 1) % contour.size()], step / 3.0)
			var axis := ((edge - center) / radius).normalized()
			var z := 0.31 + 0.33 * smoothstep(-3.75,0.50,edge.x)
			var rim := center + radius * axis
			if center.x < -2.0:
				rim.y += axis.x * 0.08
			elif center.x < 0.0:
				rim.y += axis.x * 0.15
				rim.y -= absf(axis.y) * maxf(-axis.x, 0.0) * 0.31
			else:
				rim.x -= axis.y * 0.18
				rim.x -= axis.x * maxf(-axis.y, 0.0) * 0.23
			var outer := edge.lerp(rim, 0.52)
			var deep := center.lerp(rim, 0.68)
			var crest := 0.30 + 0.26 * smoothstep(-2.6,0.50,center.x) + 0.09 * axis.y
			loops.append([Vector3(edge.x,edge.y,-z), Vector3(edge.x,edge.y,z),
				Vector3(outer.x,outer.y,z + crest * 0.84), Vector3(rim.x,rim.y,z + crest),
				Vector3(deep.x,deep.y,z + crest * 0.29), Vector3(deep.x,deep.y,z * 0.2)])
	for i in loops.size():
		var a: Array = loops[i]
		var b: Array = loops[(i + 1) % loops.size()]
		for j in 5:
			var surface := hollow if j == 4 else bone
			_bone_triangle(surface, xf, a[j], b[j], b[j+1], [0.69,0.91,1.0,0.71,0.55][j])
			_bone_triangle(surface, xf, a[j], b[j+1], a[j+1], [0.69,0.91,1.0,0.71,0.55][j])
		_bone_triangle(hollow, xf, a[5], b[5], Vector3(center.x, center.y, -0.08), 0.44)


static func _bone_triangle(st: SurfaceTool, xf: Transform3D, a: Vector3, b: Vector3, c: Vector3, occlusion: float) -> void:
	var n := (c - a).cross(b - a).normalized()
	for p: Vector3 in [a, b, c]:
		st.set_normal((xf.basis * n).normalized())
		st.set_color(Color(1, 1, 1, occlusion))
		st.set_uv(Vector2(p.x + p.z * 0.37, p.y + p.z * 0.3) * 0.37)
		st.add_vertex(xf * p)


## Project the previous ring's axis onto the next tangent plane. A fresh cross
## with UP at every station would flip the texture and normals at vertical ribs.
static func _tube(st: SurfaceTool, pts: Array, radii: Array, sides: int) -> void:
	var normal := Vector3.RIGHT
	var previous: Array = []
	var arc := 0.0
	for i in pts.size():
		var a: Vector3 = pts[maxi(i - 1, 0)]
		var b: Vector3 = pts[mini(i + 1, pts.size() - 1)]
		var t := (b - a).normalized()
		normal = normal.slide(t)
		if normal.length_squared() < 0.001:
			normal = Vector3.UP.slide(t)
		normal = normal.normalized()
		var binormal := t.cross(normal)
		var ring: Array = []
		if i > 0:
			arc += pts[i].distance_to(pts[i - 1])
		for k in sides + 1:
			var angle := TAU * k / sides
			var n := normal * cos(angle) + binormal * sin(angle)
			var relief := 1.0 + 0.067 * sin(3.0 * angle + arc * 2.4) + 0.061 * cos(2.0 * angle)
			ring.append([pts[i] + n * float(radii[i]) * relief, n, Vector2(float(k) / sides, arc * 0.53)])
		if i > 0:
			for k in sides:
				for v in [previous[k], ring[k], ring[k+1], previous[k], ring[k+1], previous[k+1]]:
					st.set_normal(v[1])
					st.set_color(Color(1, 1, 1, 0.79 + 0.18 * maxf(0.0, v[1].y)))
					st.set_uv(v[2])
					st.add_vertex(v[0])
		previous = ring


func _arena_ground(local: Vector3, height_fn: Callable) -> float:
	if not height_fn.is_valid():
		return 0.30
	var p := arena_root.transform * local
	return float(height_fn.call(p.x, p.z)) - arena_root.position.y


## The imported floor ends in a rectangular apron 34 cm above the trail.
## Keep its planar UVs and walkable centre. Two outer rows sink the sand
## into the actual terrain, narrowing to the trail between the rocks.
func _sand_bed(height_fn: Callable) -> Mesh:
	const SECTORS := 56
	const RINGS := 5
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_normal(Vector3.UP)
	st.set_uv(Vector2(0.5, 0.5))
	st.set_color(Color.WHITE)
	st.add_vertex(Vector3(0, 0.28, 0))
	for i in SECTORS:
		# Concentrate rays at the entrance (+Z) where the rim is visible.
		var a := TAU * i / SECTORS
		a -= 0.84 * sin(a)
		var ray := Vector3(sin(a), 0, cos(a))
		var trail := 0.0
		if ray.z > 0.0:
			trail = 1.0 - smoothstep(0.6, ARENA_ENTRANCE_HALF + 1.1, absf(ray.x) * 18.0)
		var radius := 17.84 + 3.31 * trail + 0.34 * sin(a * 23.0) + 0.23 * cos(a * 52.0) + 0.14 * sin(a * 117.0)
		for k in RINGS:
			var distance: float = [9.48, 13.0, 15.55, radius - 0.82, radius + 0.65][k]
			var p := ray * distance
			p.y = 0.28 if k == 0 else 0.321
			if k >= 2:
				p.y = _arena_ground(p, height_fn) + [0.033, 0.021, -0.13][k - 2]
			st.set_uv(Vector2(p.x, p.z) * 0.02 + Vector2(0.5, 0.5))
			st.set_color(Color(1, 1, 1, [1.0, 1.0, 0.97, 0.61, 0.40][k]))
			st.add_vertex(p)
	for i in SECTORS:
		var left := 1 + i * RINGS
		var right := 1 + ((i + 1) % SECTORS) * RINGS
		st.add_index(0)
		st.add_index(right)
		st.add_index(left)
		for k in RINGS - 1:
			for index in [left, right, left + 1, left + 1, right, right + 1]:
				st.add_index(index + k)
	st.generate_tangents()
	return st.commit()


func _cull_arena() -> void:
	# A fully revealed view can drop the callback without switching LOD.
	# Restore its hidden pieces, keeping the waterfall exclusion permanent.
	var masked := arena_visible_fn.is_valid()
	for entry in arena_cull:
		var part: MeshInstance3D = entry[0]
		if is_instance_valid(part):
			part.visible = not bool(entry[3]) and (not masked or bool(arena_visible_fn.call(entry[1].x, entry[1].y, float(entry[2]))))


func _set_arena_lod(lod: int) -> void:
	_request_arena_lod(lod)


## Visual dressing only. Nodes named state_<locked|available|active|defeated> (any depth) are
## shown for their state; everything else is untouched.
func apply_arena_state(state: String) -> void:
	arena_state = state
	if arena_root == null:
		return
	for node in arena_root.find_children("state_*", "Node3D", true, false):
		(node as Node3D).visible = String(node.name).trim_prefix("state_").begins_with(state)


func apply_site_state(site_id: String, step: int) -> void:
	site_states[site_id] = step
	for node in find_children("*_" + site_id, "Node3D", false, false):
		for part in node.find_children("post_*", "Node3D", true, false):
			(part as Node3D).visible = step >= 5
