extends RefCounted
## Build 1035 «широкая река» (server patch river-1035-v1): the settlement's river and ground, the same numbers
## as the server's dist/city/landform.js (riverReach, riverCenter, riverWidth, riverDistance, surfaceHeight,
## landNormal, plantable, riverWetEdge) — the server decides where armies walk, which trees stand and where
## the creatures live, the client draws exactly that river (qa_river_1035.gd checks the two against
## tests/river_1035/server_river.json).
##
## The far bank moves out by reach(z) metres along x over the reach beside the town (z -58..16); the town
## bank, the gorge at the waterfall and the bridge reach keep the v92 river bit for bit. On the far side of
## the upper reach (z -58..-28, full from -55.5) the ground near the water is a low flood plain (0.7 m) rising back to the
## old ground 10..24 m from the water, so the far bank is a low lip there instead of a cliff.

const MapProfile = preload("res://src/map_profile.gd")
const WATER_LEVEL := -1.35
const REACH := 30.0
## The plain and the reach factor of the bank dressing (beaches on the far side of the upper reach).
const PLAIN_Y := 0.7


static func sm(a: float, b: float, x: float) -> float:
	var t := clampf((x - a) / (b - a), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


static func center_92(z: float) -> float:
	var k := (z + 25.0) / 15.0
	return z + 66.0 + 8.0 * sin(z * 0.068) + 3.5 * cos(z * 0.127 + 0.3) + 9.0 * exp(-(k * k))


static func width_92(z: float) -> float:
	return 4.3 + 0.65 * sin(z * 0.093 + 1.4)


## Metres the far bank moved out at z (0 outside the reach z -58..16).
static func reach(z: float) -> float:
	if MapProfile.legacy:
		return 0.0
	return REACH * sm(-58.0, -45.0, z) * (1.0 - sm(-28.0, 16.0, z)) * (1.0 + 0.07 * sin(z * 0.29 + 0.7) + 0.05 * sin(z * 0.67 + 2.1))


static func center(z: float) -> float:
	return center_92(z) + reach(z) / 2.0


static func half_width(z: float) -> float:
	return width_92(z) + reach(z) / 2.0


## The town bank (x of the bank line on the settlement side; the same as v92).
static func town_bank(z: float) -> float:
	return center(z) - half_width(z)


## |x - center(z)| - half_width(z): metres beyond the bank line (< 0 in the channel).
static func distance(x: float, z: float) -> float:
	var c := center_92(z)
	var w := width_92(z)
	var e := reach(z)
	if x <= c or e == 0.0:
		return absf(x - c) - w
	return c - x - w if x <= c + e / 2.0 else x - c - w - e


## v92 river distance (the ground the city tiles were baked with).
static func distance_92(x: float, z: float) -> float:
	return absf(x - center_92(z)) - width_92(z)


## The ground without the river (hills, shelves, knolls): landscape.gd raw_city_height's `land`.
static func land(x: float, z: float) -> float:
	var west := -x + 0.16 * z + 2.6 * sin(z * 0.095)
	var north := -z + 0.13 * x + 2.8 * sin(x * 0.078)
	var shelf := 3.8 * sm(25, 31, west) + 2.1 * sm(43, 49, west) + 4.5 * sm(25, 33, north) + 1.7 * sm(43, 50, north) \
		+ 2.6 * sm(35, 43, z + sin(x * 0.08) * 3.0)
	var ripples := 0.12 * sin(x * 0.17) * cos(z * 0.14) + 0.16 * sin((x + z) * 0.08)
	var y := 0.45 + shelf * sm(31.5, 38, maxf(absf(x), absf(z))) + ripples
	# (double precision like the server's Math.hypot; Vector2 is single precision)
	y += 2.0 * (1.0 - sm(5.5, 15, sqrt((x + 25.0) * (x + 25.0) + (z + 7.0) * (z + 7.0))))
	y += 2.5 * (1.0 - sm(5.5, 15, sqrt((x + 7.0) * (x + 7.0) + (z + 27.0) * (z + 27.0))))
	y += 1.1 * (1.0 - sm(5.5, 15, sqrt((x - 28.0) * (x - 28.0) + z * z)))
	return y


## Weight of the far bank's flood plain at z (0..1).
static func plain_weight(z: float) -> float:
	if MapProfile.legacy:
		return 0.0
	return sm(-58.0, -55.5, z) * (1.0 - sm(-36.0, -28.0, z))


## The ground under the river: `ground` is the land there (landscape.gd's own sum, the same as land()).
static func surface_with_land(x: float, z: float, ground: float) -> float:
	var bed := -2.85 + 0.15 * sin(z * 0.15)
	var d := distance(x, z)
	if x > center(z):
		var f := plain_weight(z)
		if f > 0.0:
			ground = ground - maxf(0.0, ground - PLAIN_Y) * f * (1.0 - sm(10.0, 24.0, d))
	return bed + (ground - bed) * sm(-0.6, 5.2, d)


static func surface(x: float, z: float) -> float:
	return surface_with_land(x, z, land(x, z))


## v92 ground (what the baked city ground tiles carry).
static func surface_92(x: float, z: float) -> float:
	var bed := -2.85 + 0.15 * sin(z * 0.15)
	return bed + (land(x, z) - bed) * sm(-0.6, 5.2, distance_92(x, z))


## y of the server's landNormal (finite differences 0.25 m).
static func normal_y(x: float, z: float) -> float:
	var d := 0.25
	var nx := surface(x - d, z) - surface(x + d, z)
	var nz := surface(x, z - d) - surface(x, z + d)
	var ny := 2.0 * d
	return ny / sqrt(nx * nx + ny * ny + nz * nz)


## The server's plantable(): trees stand, troops walk and lairs lie only here.
static func plantable(x: float, z: float) -> bool:
	return distance(x, z) > 3.7 and normal_y(x, z) > 0.65


## The server's riverWetEdge(z, side): x where the ground meets the water.
static func wet_edge(z: float, side: float) -> float:
	var lo := 0.0
	var hi := half_width(z) + 8.0
	for i in 14:
		var m := (lo + hi) * 0.5
		if surface(center(z) + m * side, z) < WATER_LEVEL:
			lo = m
		else:
			hi = m
	return center(z) + (lo + hi) * 0.5 * side


## Finer wet edge (bisection to ~0.5 mm; for meshes).
static func wet_edge_fine(z: float, side: float) -> float:
	var lo := 0.0
	var hi := half_width(z) + 8.0
	for i in 16:
		var m := (lo + hi) * 0.5
		if surface(center(z) + m * side, z) < WATER_LEVEL:
			lo = m
		else:
			hi = m
	return center(z) + (lo + hi) * 0.5 * side


## Weight (0..1) of the far bank's rise from the flood plain back up to the plateau: the forest ground
## draws it as an earthy bank, not the pale limestone of its other slopes (forest_terrain.gd).
static func bank_rise(x: float, z: float) -> float:
	var f := plain_weight(z)
	if f <= 0.0 or x <= center(z):
		return 0.0
	var d := distance(x, z)
	return f * sm(6.0, 10.0, d) * (1.0 - sm(24.0, 30.0, d))


# Only the widened reach changes. The atlas also contains two authored lake
# shorelines outside it; those are wider than the analytical river in both maps.
static func align_atlas(river: Dictionary) -> void:
	for sample: Dictionary in river.get("samples", []):
		var z := float(sample.z)
		if z <= -58.0 or z >= 16.0 or absf(float(sample.center) - center(z)) < 1.0e-9:
			continue
		sample.center = center(z)
		sample.width = half_width(z)
		sample.wetWest = wet_edge(z, -1.0)
		sample.wetEast = wet_edge(z, 1.0)
