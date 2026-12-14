extends RefCounted
## World destinations use the world map's geometry. The full path is quoted by
## march-preview, so dragging never runs a world path search or sends requests.
const FieldRules = preload("res://src/field_march/field_rules.gd")
const FieldReach = preload("res://src/field_march/field_reach.gd")
const LIMIT := Vector2(140.0, 110.0)
const MIN_HEIGHT := 2.5
const SITE_GAP := 6.0
const SCALE := 0.5
const OCCUPIED := "Это место занято"

var rivers: Array = []
var sites := PackedVector2Array()
var patrols: Array[PackedVector2Array] = []


func configure(data: Dictionary, encounters: Array) -> void:
	rivers = data.get("worldRivers", [])
	sites.clear()
	# Include empty settlement plots. Only occupied ones appear in world.cities.
	for site: Dictionary in data.get("sites", []):
		sites.append(Vector2(float(site.x), float(site.z)))
	patrols.clear()
	for e: Dictionary in encounters:
		var patrol := PackedVector2Array()
		if e.get("patrol") is Array:
			for p: Dictionary in e.patrol:
				patrol.append(Vector2(float(p.x), float(p.z)))
		if patrol.is_empty() and e.get("position") is Dictionary:
			patrol.append(Vector2(float(e.position.x), float(e.position.z)))
		if not patrol.is_empty():
			patrols.append(patrol)


## v6/field.mjs checkPoint. Radius is at city scale, the world uses half scale.
func check(p: Vector2, radius: float, except: String, spots: Array, solids) -> String:
	var x: float = FieldReach.round2(snappedf(p.x, 0.01))
	var z: float = FieldReach.round2(snappedf(p.y, 0.01))
	if absf(x) > LIMIT.x or absf(z) > LIMIT.y or height(x, z, rivers) < MIN_HEIGHT:
		return FieldRules.BLOCKED
	var q := Vector2(x, z)
	for site: Vector2 in sites:
		if site.distance_to(q) <= SITE_GAP:
			return OCCUPIED
	for patrol: PackedVector2Array in patrols:
		if FieldRules.lair_gap(q, patrol) <= SITE_GAP:
			return OCCUPIED
	var keep := (radius + FieldRules.SOLID_GAP) * SCALE
	if solids.clearance(q, keep) < keep:
		return FieldRules.BLOCKED
	for spot: Array in spots:
		var gap := maxf(3.0, (radius + float(spot[2]) + FieldRules.SPACING_GAP) * SCALE)
		if spot[0] != except and (spot[1] as Vector2).distance_to(q) < gap:
			return FieldRules.TAKEN
	return ""


## dist/environment/world-field56.js. The renderer's sampled terrain smooths
## the banks enough to change the land verdict on the edge of a river.
static func _hash32(x: int, z: int) -> float:
	var n := ((x * 374761393) ^ (z * 668265263) ^ 271026) & 0xffffffff
	n = ((n ^ (n >> 13)) * 1274126177) & 0xffffffff
	return float(n ^ (n >> 16)) / 4294967295.0


static func _noise(x: float, z: float) -> float:
	var a := floori(x)
	var b := floori(z)
	var u := smoothstep(0.0, 1.0, x - a)
	var v := smoothstep(0.0, 1.0, z - b)
	return lerpf(lerpf(_hash32(a, b), _hash32(a + 1, b), u),
		lerpf(_hash32(a, b + 1), _hash32(a + 1, b + 1), u), v)


static func height(x: float, z: float, paths: Array) -> float:
	var sx := x + 200.0
	var sz := z + 200.0
	var n := _noise(sx * 0.025, sz * 0.025) * 0.55 + _noise(sx * 0.065, sz * 0.065) * 0.28 \
			+ _noise(sx * 0.16, sz * 0.16) * 0.12 + _noise(sx * 0.42, sz * 0.42) * 0.05
	var north := exp(-pow((z + 91.0 + sin(x * 0.039) * 9.0) / 15.0, 2.0))
	var south := exp(-pow((z - 104.0 + sin(x * 0.033) * 9.0) / 11.0, 2.0))
	var y := 3.7 + n * 7.0 + (north * 24.0 + south * 18.0) * (0.3 + n * 1.05)
	y += exp(-(pow(x - 101.0, 2.0) / 270.0 + pow(z - 32.0, 2.0) / 2400.0)) * 15.0 * (0.5 + n)
	var river := INF
	for path: Array in paths:
		for i in range(1, path.size()):
			var a: Array = path[i - 1]
			var b: Array = path[i]
			var dx := float(b[0]) - float(a[0])
			var dz := float(b[1]) - float(a[1])
			var px := x - float(a[0])
			var pz := z - float(a[1])
			var t := clampf((px * dx + pz * dz) / (dx * dx + dz * dz), 0.0, 1.0)
			river = minf(river, sqrt(pow(px - t * dx, 2.0) + pow(pz - t * dz, 2.0)))
	var lake := sqrt(pow((x - 46.0) * 0.8, 2.0) + pow((z + 40.0) * 1.1, 2.0))
	var coast := x + 121.0 - 10.0 * sin(z * 0.029) - 6.0 * sin(z * 0.091)
	y = lerpf(1.0, y, smoothstep(1.5, 6.7, river))
	y = lerpf(0.6, y, smoothstep(10.0, 17.0, lake))
	return lerpf(-3.8, y, smoothstep(-6.0, 9.0, coast))
