extends Node3D
## Landmarks + boss arena dressing (landmarks v3 / arena modules). Nothing is invented here:
## every visual is a delivered GLB, picked up automatically (re-checked on every city build).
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
##   lf_env_standing_stones  lf_mark_standing_stones (the stone row the mare leads past)
##   lf_env_quarry_mine      lf_mark_quarry_mine (mine mouth at the end of the quarry spur)
##   lf_env_hunter_shelter   lf_mark_hunter_shelter (marsh / lake shore, two trails meet)
##   dead-tree set           lf_mark_dead_tree: arena pillar a/b + bones modules (the bare white
##                           tree itself is built by ForestWorld from kit pieces)
##   camps                   one per glade (12 sites + lf_glade_el), styled per glade (CAMP_STYLES)
##   arena (assembled)       centred on the atlas arena, yaw = atlas entranceYawDeg (gap toward
##                           the arena trail); whole LOD files by zoom (<=34 / <=85 / beyond)

const ForestKit = preload("res://src/forest_rescue/world/forest_kit.gd")
const LANDMARK_DIR := "res://assets/forest_rescue/landmarks/"
const ARENA_DIR := "res://assets/forest_rescue/arena/"
const PROPS_DIR := "res://assets/forest_rescue/props/"
const LIGHT_MIX := 0.35

const MARK_LANDMARKS := [
	{"id": "lf_env_ruined_watchpost", "mark": "lf_mark_ruined_arch", "back": 6.5, "footprint": 5.0},
	{"id": "lf_env_standing_stones", "mark": "lf_mark_standing_stones", "back": 0.0, "footprint": 5.4, "face_node": "lf_junction_stones", "scale": 1.45},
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
const SIGNATURE_LANDMARKS := ["lf_env_bridge27m", "lf_env_quarry_mine", "lf_env_ruined_watchpost", "lf_env_standing_stones",
	"lf_env_hunter_shelter"]
## Yaw (deg) showing the city camera (azimuth 45°) the painted side of a landmark: 45° minus the
## painting camera's azimuth around the model, from the landmarks v3 camera solves
## (forest_rescue/qa/compare/<id>/v3_iter*_camera.json): camp −36.7°, watchpost −1.6°, hunter
## shelter −43.5°, quarry mine −4.6°, standing stones −3.7°. A mirrored camp sees +36.7°.
const PAINTED_YAW := {"lf_env_camp_props": 81.7, "lf_env_ruined_watchpost": 46.6, "lf_env_hunter_shelter": 88.5,
	"lf_env_quarry_mine": 49.6, "lf_env_standing_stones": 48.7}
const PAINTED_YAW_MIRRORED := 8.3
## art/01 camps (masterplan_inventory.json per-cage notes; no two neighbouring glades alike).
## main: camp = lf_env_camp_props (red tarp, fire ring, crates, lantern), frame = the same without
## its tarp (bare drying poles), fire / fire_bench = the fire ring (+ the log bench) cut out of it.
## extras [kind, offset (m, camp frame: +Z toward the glade centre), yaw°]: supplies:<items>
## (lf_props_supplies nodes), lantern, rope, signpost, wall (stone wall), fence (split rails),
## hide_rack, drying_frame, lean_to; an extra that would touch a trail, a gameplay anchor or the
## water is mirrored, else dropped.
const CAMP_STYLES := {
	"lf_site_01": {"main": "camp", "mirror": false, "yaw": 0.0, "extras": [["supplies:crate_open,sacks", Vector2(4.3, 0.4), 20.0], ["lantern", Vector2(-3.9, 1.8), 0.0]]},
	"lf_site_02": {"main": "camp", "mirror": true, "yaw": 18.0, "extras": [["wall", Vector2(-4.4, -0.6), 72.0], ["rope", Vector2(3.9, 1.6), 0.0]]},
	"lf_site_03": {"main": "camp", "mirror": false, "yaw": -22.0, "extras": [["fence", Vector2(4.6, -0.8), 95.0], ["supplies:chest,blankets", Vector2(-4.4, 0.8), -15.0]]},
	"lf_site_04": {"main": "fire_bench", "mirror": false, "yaw": 0.0, "extras": [["fence", Vector2(-3.4, -1.6), 70.0], ["signpost", Vector2(2.8, -1.2), 30.0], ["supplies:crate_closed", Vector2(2.4, 1.4), 10.0]]},
	"lf_site_05": {"main": "camp", "mirror": true, "yaw": 12.0, "extras": [["supplies:crate_closed,crate_open,arrows", Vector2(-4.4, 0.6), 35.0], ["rope", Vector2(4.0, 0.9), 0.0], ["lantern", Vector2(3.6, -1.9), 0.0]]},
	"lf_site_06": {"main": "frame", "mirror": false, "yaw": -30.0, "extras": [["fence", Vector2(-4.5, 0.0), 100.0], ["supplies:sacks,bread", Vector2(4.2, 0.9), -20.0]]},
	"lf_site_07": {"main": "fire", "mirror": false, "yaw": 0.0, "extras": [["hide_rack", Vector2(2.6, -0.8), -25.0], ["rope", Vector2(-2.2, 0.6), 0.0]]},
	"lf_site_08": {"main": "fire_bench", "mirror": true, "yaw": 25.0, "extras": [["hide_rack", Vector2(-1.8, -2.4), 40.0], ["supplies:sacks", Vector2(2.6, 0.6), 0.0]]},
	"lf_site_09": {"main": "fire", "mirror": false, "yaw": 0.0, "extras": [["supplies:crate_closed,blankets", Vector2(-2.6, -0.4), 15.0], ["lantern", Vector2(1.9, -1.4), 0.0]]},
	"lf_site_10": {"main": "frame", "mirror": true, "yaw": 15.0, "extras": [["drying_frame", Vector2(-4.6, 0.4), 80.0], ["supplies:arrows", Vector2(4.1, 1.0), 0.0]]},
	"lf_site_11": {"main": "fire_bench", "mirror": false, "yaw": -12.0, "extras": [["drying_frame", Vector2(2.9, -1.6), -40.0], ["rope", Vector2(-2.6, -1.2), 0.0]]},
	"lf_glade_el": {"main": "fire", "mirror": false, "yaw": 0.0, "extras": [["lean_to", Vector2(0.4, -2.9), 0.0], ["supplies:chest", Vector2(2.7, 0.2), -30.0]]},
	"lf_site_12": {"main": "fire_bench", "mirror": true, "yaw": 8.0, "extras": [["lean_to", Vector2(-0.6, -3.1), 10.0], ["lantern", Vector2(2.3, -0.9), 0.0], ["signpost", Vector2(-3.4, 0.9), -20.0]]},
}
const PIECE_FOOTPRINT := {"camp": 3.4, "frame": 3.4, "fire": 1.3, "fire_bench": 2.1, "supplies": 1.6, "lantern": 0.4,
	"rope": 0.6, "signpost": 0.7, "wall": 1.8, "fence": 2.4, "hide_rack": 1.3, "drying_frame": 1.4, "lean_to": 1.8}
## Fire ring (+ log bench) inside lf_env_camp_props (model space): kept triangles by centroid.
const FIRE_CENTER := Vector2(-0.5, 1.05)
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
var site_states: Dictionary = {}
var items: Array = []             # [{node, lods: [Node3D×3], players: [[AnimationPlayer]×3], center: Vector2, radius, lod}]
var arena_parts: Array = []       # [MeshInstance3D, Mesh LOD0, Mesh LOD1]
var arena_lod := -1
var tris_by_lod := {}             # placement id -> [tris LOD0, LOD1, LOD2]
var dead_tree_spot := Vector2.INF # where ForestWorld plants the bare white tree
var arena_clear_discs: Array = [] # [[Vector2, radius]]: the arena GLB's rim trees/shrubs kept off (waterfall pond)
var _cut_cache: Dictionary = {}   # "fire|bench:lod" -> [[Mesh, Transform3D, material overrides]]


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
		"lean_to":
			return "lf_env_platform"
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
	# iPhone entry: the landmark GLBs load on worker threads (the city keeps drawing), then the instancing is
	# time-sliced (about 8 ms of it per frame). Callers await populate().
	var queue: Array = []
	for placement in placements:
		if not String(placement.id).begins_with("proc_"):
			for path in lod_paths(placement.id, placement.get("dir", "")):
				if not String(path).is_empty() and not queue.has(path) and not ResourceLoader.has_cached(path):
					queue.append(path)
	var wanted := {}
	var held := {}
	var tree := get_tree()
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
		if not pending and queue.is_empty():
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
	var slice := Time.get_ticks_usec()
	for placement in placements:
		if tree != null and Time.get_ticks_usec() - slice > 8000:
			if next_frame.is_valid():
				if not await next_frame.call():
					return false
			else:
				await tree.process_frame
			slice = Time.get_ticks_usec()
		var proc: bool = String(placement.id).begins_with("proc_")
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
		add_child(holder)
		var lods: Array = []
		var players: Array = []
		var tris: Array = []
		for lod in 3:
			var node: Node3D = _proc_piece(String(placement.piece), lod) if proc else null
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
			players.append(node.find_children("*", "AnimationPlayer", true, false))
			tris.append(_count_tris(node))
		if placement.kind == "camp":
			holder.add_child(_fire_glow())
		if placement.kind == "bridge":
			# build 1035: a long timber bridge (src/river/river_bridge.gd) instead of the kit's stone towers;
			# the kit keeps only its ground pieces (abutments)
			for lod_node: Variant in lods:
				if lod_node is Node3D:
					for part: MeshInstance3D in (lod_node as Node3D).find_children("*", "MeshInstance3D", true, false):
						if not String(part.name).contains("_base"):
							part.visible = false
			holder.add_child(load("res://src/river/river_bridge.gd").build(placement.position, _material("wood")))
			holder.add_child(_bridge_dressing())
		tris_by_lod[placement.id] = tris
		items.append({"node": holder, "lods": lods, "players": players, "center": Vector2(placement.position.x, placement.position.z),
			"radius": maxf(4.0, float(placement.footprint)) if placement.kind != "bridge" else 17.0, "lod": -1, "id": placement.id,
			"site": placement.get("site", ""), "tris": tris})
		loaded[placement.id] = paths[0] if not proc else "procedural (kit wood)"
		_set_lod(items[-1], 1)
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


## Per-placement dressing of an instantiated landmark LOD: camp pieces cut out of the camp GLB,
## the supply items picked for this camp, the lean-to (platform tilted onto two posts).
func _dress(node: Node3D, placement: Dictionary, lod: int) -> void:
	var piece: String = placement.get("piece", "")
	if placement.id == CAMP.id and piece in ["camp", "frame"]:
		# pass 2: the camp's own painted ground patch (trampled dirt, gravel, stones) under the tent
		for part in node.find_children("*", "Node3D", true, false):
			if String(part.name).contains("_base"):
				(part as Node3D).visible = true
	if placement.id == CAMP.id and piece in ["frame", "fire", "fire_bench"]:
		for part: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
			if String(part.name).contains("cloth"):
				part.visible = false          # the red tarp (morph cloth node)
			elif piece != "frame" and not String(part.name).contains("_base"):
				part.mesh = _cut_mesh(part.mesh, piece, lod)
	elif placement.id == "lf_props_supplies":
		var wanted: PackedStringArray = String(placement.get("items", "")).split(",", false)
		for part in node.find_children("*", "Node3D", true, false):
			var n := String(part.name)
			if n.begins_with("lf_props_supplies_supply_"):
				var item := n.trim_prefix("lf_props_supplies_supply_").get_slice("_LOD", 0)
				(part as Node3D).visible = wanted.has(item) and n.ends_with("_LOD%d" % lod)
	elif placement.get("piece", "") == "lean_to":
		# platform planks leaning at 62° on a cross pole held by two posts (art/01 lean-to)
		var lean := Transform3D(Basis(Vector3.RIGHT, deg_to_rad(-62.0)), Vector3(0.0, 0.05, -0.5))
		for child in node.get_children():
			if child is Node3D:
				(child as Node3D).transform = lean * (child as Node3D).transform
		var frame := MeshInstance3D.new()
		frame.mesh = _proc_mesh("lean_to_frame")
		node.add_child(frame)


## art/01 glades are lively: the camp fire glows. A flickering camera-facing flame glow over the fire
## ring (lf_env_camp_props socket fire_light) and a soft warm pool of light on the ground, both
## additive (2 quads, one layer) — no light source, the city lighting is unchanged.
static var _glow_material: ShaderMaterial
static var _pool_material: ShaderMaterial


func _fire_glow() -> Node3D:
	var root := Node3D.new()
	root.name = "FireGlow"
	if _glow_material == null:
		_glow_material = ShaderMaterial.new()
		var shader := Shader.new()
		shader.code = """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, shadows_disabled, cull_disabled;
uniform float pool = 0.0;
void vertex() {
	if (pool < 0.5) {
		MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	}
}
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float seed = MODEL_MATRIX[3].x * 0.37 + MODEL_MATRIX[3].z * 0.11;
	float flicker = 0.82 + 0.12 * sin(TIME * 9.0 + seed) + 0.06 * sin(TIME * 23.0 + seed * 3.0);
	if (pool > 0.5) {
		float r = length(p);
		ALBEDO = vec3(1.0, 0.55, 0.18);
		ALPHA = (1.0 - smoothstep(0.0, 1.0, r)) * 0.42 * flicker;
	} else {
		p.y += 0.15;
		float core = exp(-dot(p * vec2(1.6, 1.0), p * vec2(1.6, 1.0)) * 5.0);
		float halo = exp(-dot(p, p) * 1.6) * 0.5;
		ALBEDO = mix(vec3(1.0, 0.45, 0.1), vec3(1.0, 0.85, 0.45), core);
		ALPHA = clamp((core + halo) * flicker, 0.0, 1.0);
	}
}
"""
		_glow_material.shader = shader
		_glow_material.set_shader_parameter("pool", 0.0)
		_pool_material = _glow_material.duplicate()
		_pool_material.set_shader_parameter("pool", 1.0)
	var flame := MeshInstance3D.new()
	var quad := QuadMesh.new()
	# pass 2 (art/01 at zoom 68–120: every camp's fire glows): a bigger flame + halo and pool
	quad.size = Vector2(2.0, 2.4)
	flame.mesh = quad
	flame.material_override = _glow_material
	flame.position = Vector3(FIRE_CENTER.x, 1.05, FIRE_CENTER.y)
	flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(flame)
	var light_pool := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(5.6, 5.6)
	light_pool.mesh = plane
	light_pool.material_override = _pool_material
	light_pool.position = Vector3(FIRE_CENTER.x, 0.08, FIRE_CENTER.y)
	light_pool.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(light_pool)
	return root


## Triangles of a camp mesh whose centroid lies in the fire ring (+ the log bench), below 1.1 m.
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
			if c.y > 1.1:
				continue
			var xz := Vector2(c.x, c.z)
			if xz.distance_to(FIRE_CENTER) <= FIRE_RADIUS or (piece == "fire_bench" and BENCH_RECT.has_point(xz)):
				kept.append_array(PackedInt32Array([index[t], index[t + 1], index[t + 2]]))
		if kept.is_empty():
			continue
		arrays[Mesh.ARRAY_INDEX] = kept
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		out.surface_set_material(out.get_surface_count() - 1, material)
	_cut_cache[key] = out
	return out


## Procedural camp pieces from the delivered landmark wood (lm_wood_c) with the painted kit
## material: split-rail fence, hide rack, drying frame. One node per LOD (same mesh).
func _proc_piece(kind: String, _lod: int) -> Node3D:
	var root := Node3D.new()
	var part := MeshInstance3D.new()
	part.mesh = _proc_mesh(kind)
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	root.add_child(part)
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
		"lean_to_frame":
			_beam(wood, Vector3(-1.15, -0.1, 0.55), Vector3(-1.1, 1.55, 0.5), 0.11, 0.11)
			_beam(wood, Vector3(1.15, -0.1, 0.55), Vector3(1.1, 1.5, 0.5), 0.11, 0.11)
			_beam(wood, Vector3(-1.4, 1.5, 0.5), Vector3(1.4, 1.46, 0.5), 0.1, 0.1)
	wood.generate_tangents()
	var mesh := wood.commit()
	mesh.surface_set_material(0, _material("wood"))
	if has_hide:
		hide.commit(mesh)
		mesh.surface_set_material(1, _material("hide"))
	_proc_meshes[kind] = mesh
	return mesh


static var _proc_materials: Dictionary = {}


## Layout pass 3 (art/01: the bridge's four towers with red banners read at zoom 68): a dark red
## pyramid roof on each tower and the arena's red banner (lf_arena_banner, wind clip) on top.
const BRIDGE_TOWERS := [Vector2(-7.25, -2.95), Vector2(-7.25, 2.95), Vector2(7.25, -2.95), Vector2(7.25, 2.95)]
const BRIDGE_TOWER_TOP := 5.75
const BRIDGE_ROOF := 1.5
const BRIDGE_BANNER_SCALE := 0.8


func _bridge_dressing() -> Node3D:
	var root := Node3D.new()
	root.name = "BridgeDressing"
	var banner_path := ARENA_DIR + "lf_arena_banner.glb"
	var banner_scene: Variant = load(banner_path) if ResourceLoader.exists(banner_path) else null
	# build 1035: the banners fly from the timber bridge's gate posts (src/river/river_bridge.gd); no tower roofs
	for t: Vector2 in load("res://src/river/river_bridge.gd").GATE_POSTS:
		if banner_scene is PackedScene:
			var banner: Node3D = (banner_scene as PackedScene).instantiate()
			ForestKit.paint_scene(banner, LIGHT_MIX)
			banner.position = Vector3(t.x, load("res://src/river/river_bridge.gd").GATE_TOP + 0.55, t.y)
			banner.rotation.y = deg_to_rad(45.0)          # cloth faces the city camera (+X +Z)
			banner.scale = Vector3.ONE * BRIDGE_BANNER_SCALE
			root.add_child(banner)
			for player: AnimationPlayer in banner.find_children("*", "AnimationPlayer", true, false):
				if not player.get_animation_list().is_empty():
					var clip: String = player.get_animation_list()[0]
					player.get_animation(clip).loop_mode = Animation.LOOP_LINEAR
					player.play(clip)
	return root


static var _roof_cache: ArrayMesh


func _roof_mesh(half: float, height: float) -> ArrayMesh:
	if _roof_cache != null:
		return _roof_cache
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var corners := [Vector3(-half, 0, -half), Vector3(half, 0, -half), Vector3(half, 0, half), Vector3(-half, 0, half)]
	var apex := Vector3(0, height, 0)
	for i in 4:
		var a: Vector3 = corners[i]
		var b: Vector3 = corners[(i + 1) % 4]
		var n := (b - a).cross(apex - a).normalized() * -1.0
		# Double-sided shader. A single face per slope with its own grain.
		for v: Vector3 in [a, b, apex]:
			st.set_normal(n)
			st.set_uv(Vector2((v - a).dot((b - a).normalized()) / 2.1, v.y / height))
			st.add_vertex(v)
	st.generate_tangents()
	var mesh := st.commit()
	var base := StandardMaterial3D.new()
	base.resource_name = "lf_proc_bridge_roof"
	base.albedo_texture = load("res://assets/city/surfaces/shakes-albedo.png")
	base.normal_texture = load("res://assets/city/surfaces/shakes-normal.png")
	base.roughness_texture = load("res://assets/city/surfaces/shakes-orm.png")
	base.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	base.ao_texture = base.roughness_texture
	base.albedo_color = Color(0.85, 0.6, 0.48)
	mesh.surface_set_material(0, ForestKit.painted_material(base, false, LIGHT_MIX, false))
	_roof_cache = mesh
	return mesh


static func _material(kind: String) -> Material:
	if _proc_materials.has(kind) and is_instance_valid(_proc_materials[kind]):
		return _proc_materials[kind]
	var base := StandardMaterial3D.new()
	base.resource_name = "lf_proc_" + kind
	if kind == "wood":
		var texture: Variant = load(LANDMARK_DIR + "lm_wood_c.jpg") if ResourceLoader.exists(LANDMARK_DIR + "lm_wood_c.jpg") else null
		base.albedo_texture = texture
		base.normal_texture = load(LANDMARK_DIR + "lm_wood_n.png")
		base.roughness_texture = load(LANDMARK_DIR + "lm_wood_r.png")
		base.albedo_color = Color(0.92, 0.86, 0.78) if texture != null else Color(0.42, 0.3, 0.2)
	else:
		base.albedo_color = Color(0.68, 0.52, 0.35)
	var material := ForestKit.painted_material(base, false, LIGHT_MIX, false)
	_proc_materials[kind] = material
	return material


## A square beam from a to b (cross-section w × h), UV u along the beam.
static func _beam(st: SurfaceTool, a: Vector3, b: Vector3, w: float, h: float) -> void:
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
		var uvs := [Vector2(0, k * 0.25), Vector2(0, (k + 1) * 0.25), Vector2(length, (k + 1) * 0.25), Vector2(length, k * 0.25)]
		for i in [0, 1, 2, 0, 2, 3]:
			st.set_normal(n)
			st.set_uv(uvs[i])
			st.add_vertex(quad[i])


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
## lf_boss_arena_assembled{,_lod1,_lod2}.glb (54.8k / 21.2k / 10.1k tris, ~13-14 MB each with
## embedded kit textures). The file for the zoom (LOD0 <= 34, LOD1 <= 85, LOD2 beyond) is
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


func _populate_arena() -> void:
	arena_root = Node3D.new()
	arena_root.name = "BossArena"
	var center: Vector3 = atlas.arena_center
	arena_root.position = Vector3(center.x, center.y - 0.3, center.z)
	arena_root.rotation.y = deg_to_rad(atlas.arena_yaw_deg)
	add_child(arena_root)
	if not arena_loading.is_empty():
		ResourceLoader.load_threaded_get(arena_loading)   # drain a request of the previous build
	arena_node = null
	arena_shown_lod = -1
	arena_wanted_lod = -1
	arena_loading = ""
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
	if ResourceLoader.load_threaded_request(path, "PackedScene") != OK:
		_swap_arena(load(path), lod)
		return
	arena_loading = path


func _process(_delta: float) -> void:
	_poll_arena()


func _poll_arena(blocking := false) -> void:
	if arena_loading.is_empty():
		return
	var status := ResourceLoader.load_threaded_get_status(arena_loading)
	if blocking or status == ResourceLoader.THREAD_LOAD_LOADED:
		var scene: Variant = ResourceLoader.load_threaded_get(arena_loading)
		var lod := ARENA_FILES.find(arena_loading.get_file())
		arena_loading = ""
		_swap_arena(scene, lod)
	elif status == ResourceLoader.THREAD_LOAD_FAILED or status == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
		push_warning("ForestLandmarks: arena LOD failed to load: " + arena_loading)
		arena_loading = ""
	if arena_loading.is_empty() and arena_wanted_lod >= 0 and arena_wanted_lod != arena_shown_lod:
		_request_arena_lod(arena_wanted_lod)


## QA/capture: finish a pending arena load now (a still never shows the previous LOD).
func finish_arena_load() -> void:
	_poll_arena(true)


func _swap_arena(scene: Variant, lod: int) -> void:
	if not scene is PackedScene or arena_root == null:
		return
	var node: Node3D = (scene as PackedScene).instantiate()
	node.name = "LOD%d" % lod
	ForestKit.paint_scene(node, LIGHT_MIX)
	_shape_arena(node)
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
		var box: AABB = part.global_transform * part.get_aabb()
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


## Pass 2 (art/01, art/08 from the city camera): the cliff ring, the fossil wall (ribs + skull) and
## the banners stand taller (×1.35 / ×1.55 / ×1.3 in height, the wall also 1.25× wider) so they read
## at zoom 68–120 instead of a sand pit, and the painted floor patch is clipped to the ring (its
## path tongues beyond 21 m would hang over the river gorge at the new spot) except the entrance.
const ARENA_LIFT := {"rock_": Vector3(1.0, 1.35, 1.0), "fossil_wall": Vector3(1.3, 1.6, 1.3)}
## the banners are skinned (cloth rig): their rig node is scaled about its foot instead
const ARENA_BANNER_LIFT := Vector3(1.35, 1.6, 1.35)
const ARENA_FLOOR_KEEP := 21.0
## Layout pass 2 (art/08 from the city camera): the cliff ring in pale grey-tan limestone (the kit
## moss rock's golden moss washed out), the fossil wall's pale ribs and skull lifted off the
## darker rock (albedo contrast), the entrance floor tongue kept to the trail's width.
const ARENA_LIMESTONE := 0.82
const ARENA_FOSSIL_LIMESTONE := 1.0
const ARENA_FOSSIL_CONTRAST := 1.0
const ARENA_FOSSIL_GAIN := 1.0
const ARENA_ENTRANCE_HALF := 3.0        # m: half width of the floor tongue beyond the ring
const ARENA_ENTRANCE_REACH := 24.0      # m: its length from the arena centre


func _shape_arena(node: Node3D) -> void:
	for rig: Node3D in node.find_children("banner_*_rig*", "Node3D", true, false):
		# Leave the entrance and the three warning lanes legible from the city camera.
		rig.position.x *= 2.7
		rig.scale = rig.scale * ARENA_BANNER_LIFT * .80
	for part: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
		var pname := String(part.name)
		var parent_name := String(part.get_parent().name) if part.get_parent() != null else ""
		for prefix in ARENA_LIFT:
			if pname.begins_with(prefix) or parent_name.begins_with(prefix):
				var holder: Node3D = part if pname.begins_with(prefix) else part.get_parent()
				var box: AABB = holder.transform * part.get_aabb() if holder == part else holder.transform * (part.transform * part.get_aabb())
				var pivot := Vector3(box.get_center().x, box.position.y, box.get_center().z)
				var k: Vector3 = ARENA_LIFT[prefix]
				holder.transform = Transform3D(Basis.from_scale(k), pivot - pivot * k) * holder.transform
				break
		if pname.begins_with("floor") and part.mesh != null:
			part.mesh = _clip_floor(part.mesh, part.transform)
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
		if (rock or fossil) and part.mesh != null:
			for surface in part.mesh.get_surface_count():
				var material := part.get_active_material(surface)
				if not material is ShaderMaterial:
					continue
				var params := {"limestone_base_y": atlas.arena_center.y if atlas != null else -100.0,
					"limestone": ARENA_LIMESTONE if rock else ARENA_FOSSIL_LIMESTONE}
				if not rock:
					params.albedo_contrast = ARENA_FOSSIL_CONTRAST
					params.albedo_gain = ARENA_FOSSIL_GAIN
				part.set_surface_override_material(surface, ForestKit.shaded_copy(material, params))


static var _bones_mesh: ArrayMesh
const BONE_COLOR := Color(0.93, 0.88, 0.75)


## Pass 4 (art/01, art/08): a skeleton lying along the cliff top of the fossil wall — a knobbly spine,
## curved ivory ribs arching up and over the cliff edge (they read as arches from the city camera) and the
## big skull with open jaws at the right end. Wall-local frame with a uniform 1.3 scale (the wall's 1.6
## height lift is undone by the node's own y scale): face +Z, top y ≈ 6.88, x −6.6..6.8.
const FOSSIL_TOP := 6.88


func _fossil_bones_mesh() -> ArrayMesh:
	if _bones_mesh != null:
		return _bones_mesh
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var spine_y := func(x: float) -> float: return FOSSIL_TOP + 0.3 + 0.22 * sin(x * 0.5)
	# spine + vertebrae
	var spine: Array = []
	var sr: Array = []
	var x := -6.0
	while x <= 4.7:
		spine.append(Vector3(x, spine_y.call(x), -0.9))
		sr.append(0.26)
		x += 0.5
	_tube(st, spine, sr, 8)
	x = -5.8
	while x <= 4.6:
		_ellipsoid(st, Vector3(x, spine_y.call(x) + 0.12, -0.9), Vector3(0.22, 0.3, 0.34), 5, 8)
		x += 0.55
	# ribs arching over the cliff edge
	for i in 9:
		var xi := -5.2 + i * 1.05
		var bulge := sin(PI * (i + 0.5) / 9.0)
		var half := 1.25 + 0.6 * bulge
		var rise := 1.4 + 1.0 * bulge
		var pts: Array = []
		var radii: Array = []
		for k in 15:
			var t := float(k) / 14.0
			var phi := PI * t
			# the rib sweeps back along the spine as it arches over (reads as a curved rib, not a bar)
			pts.append(Vector3(xi - 1.5 * sin(phi * 0.5) - 0.3 * t, spine_y.call(xi) + rise * sin(phi) - 0.45 * t,
				-0.9 + half * (1.0 - cos(phi))))
			radii.append(lerpf(0.25, 0.1, t))
		_tube(st, pts, radii, 7)
	# skull with open jaws at the right end
	_ellipsoid(st, Vector3(5.6, FOSSIL_TOP + 0.75, -0.3), Vector3(1.3, 0.95, 1.05), 9, 14)
	_ellipsoid(st, Vector3(7.0, FOSSIL_TOP + 0.5, 0.15), Vector3(1.4, 0.55, 0.7), 7, 12)
	_ellipsoid(st, Vector3(6.9, FOSSIL_TOP - 0.05, 0.45), Vector3(1.3, 0.22, 0.55), 5, 10)
	_ellipsoid(st, Vector3(5.2, FOSSIL_TOP + 1.45, -0.5), Vector3(0.8, 0.35, 0.6), 5, 8)      # brow ridge
	for k in 8:
		var tx := 6.2 + k * 0.24
		_ellipsoid(st, Vector3(tx, FOSSIL_TOP + 0.12, 0.62), Vector3(0.07, 0.2, 0.07), 3, 5)
		_ellipsoid(st, Vector3(tx + 0.1, FOSSIL_TOP + 0.24, 0.55), Vector3(0.06, 0.16, 0.06), 3, 5)
	var mesh := st.commit()
	# dark eye socket + nostril (separate surface, dark)
	var st2 := SurfaceTool.new()
	st2.begin(Mesh.PRIMITIVE_TRIANGLES)
	_ellipsoid(st2, Vector3(5.95, FOSSIL_TOP + 1.0, 0.62), Vector3(0.4, 0.33, 0.32), 5, 8)
	_ellipsoid(st2, Vector3(7.95, FOSSIL_TOP + 0.62, 0.55), Vector3(0.16, 0.12, 0.14), 4, 6)
	_ellipsoid(st2, Vector3(7.2, FOSSIL_TOP + 0.22, 0.62), Vector3(0.9, 0.08, 0.12), 4, 8)       # mouth gap
	st2.commit(mesh)
	var bone := StandardMaterial3D.new()
	bone.resource_name = "lf_proc_fossil_bone"
	bone.albedo_color = BONE_COLOR
	mesh.surface_set_material(0, ForestKit.painted_material(bone, false, LIGHT_MIX, false))
	var dark := StandardMaterial3D.new()
	dark.resource_name = "lf_proc_fossil_socket"
	dark.albedo_color = Color(0.16, 0.13, 0.11)
	mesh.surface_set_material(1, ForestKit.painted_material(dark, false, LIGHT_MIX, false))
	_bones_mesh = mesh
	return mesh


static func _tube(st: SurfaceTool, pts: Array, radii: Array, sides: int) -> void:
	var rings: Array = []
	for i in pts.size():
		var a: Vector3 = pts[maxi(i - 1, 0)]
		var b: Vector3 = pts[mini(i + 1, pts.size() - 1)]
		var t := (b - a).normalized()
		var n := t.cross(Vector3.UP)
		if n.length() < 0.01:
			n = t.cross(Vector3.RIGHT)
		n = n.normalized()
		var bn := t.cross(n).normalized()
		var ring: Array = []
		for k in sides:
			var ang := TAU * k / sides
			ring.append([pts[i] + (n * cos(ang) + bn * sin(ang)) * float(radii[i]), (n * cos(ang) + bn * sin(ang))])
		rings.append(ring)
	for i in pts.size() - 1:
		for k in sides:
			var k2 := (k + 1) % sides
			for v in [rings[i][k], rings[i + 1][k], rings[i + 1][k2], rings[i][k], rings[i + 1][k2], rings[i][k2]]:
				st.set_normal(v[1])
				st.add_vertex(v[0])


static func _ellipsoid(st: SurfaceTool, c: Vector3, r: Vector3, rings: int, segs: int) -> void:
	var grid: Array = []
	for i in rings + 1:
		var phi := PI * float(i) / rings
		var row: Array = []
		for j in segs + 1:
			var th := TAU * float(j) / segs
			var n := Vector3(sin(phi) * cos(th), cos(phi), sin(phi) * sin(th))
			row.append([c + Vector3(n.x * r.x, n.y * r.y, n.z * r.z), Vector3(n.x / r.x, n.y / r.y, n.z / r.z).normalized()])
		grid.append(row)
	for i in rings:
		for j in segs:
			for v in [grid[i][j], grid[i + 1][j], grid[i + 1][j + 1], grid[i][j], grid[i + 1][j + 1], grid[i][j + 1]]:
				st.set_normal(v[1])
				st.add_vertex(v[0])


func _clip_floor(mesh: Mesh, xf: Transform3D) -> Mesh:
	var out := ArrayMesh.new()
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array(range(verts.size()))
		var kept := PackedInt32Array()
		for t in range(0, index.size(), 3):
			var c := xf * ((verts[index[t]] + verts[index[t + 1]] + verts[index[t + 2]]) / 3.0)
			# local +Z: the gap toward the trail — a tongue of the trail's width, not a slab
			var entrance := c.z > 0.0 and absf(c.x) < ARENA_ENTRANCE_HALF and c.z < ARENA_ENTRANCE_REACH
			if Vector2(c.x, c.z).length() <= ARENA_FLOOR_KEEP or entrance:
				kept.append_array(PackedInt32Array([index[t], index[t + 1], index[t + 2]]))
		if kept.is_empty():
			continue
		arrays[Mesh.ARRAY_INDEX] = kept
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		out.surface_set_material(out.get_surface_count() - 1, mesh.surface_get_material(s))
	return out


func _cull_arena() -> void:
	if not arena_visible_fn.is_valid():
		return
	for entry in arena_cull:
		var part: MeshInstance3D = entry[0]
		if is_instance_valid(part):
			part.visible = not bool(entry[3]) and bool(arena_visible_fn.call(entry[1].x, entry[1].y, float(entry[2])))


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
