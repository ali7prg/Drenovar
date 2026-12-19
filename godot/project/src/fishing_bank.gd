extends RefCounted
## A low spot beneath the original ALT-07 deck. The town surface is 8 cm
## above grade and its lanes normally hide the 1 cm water plane. Reserve a
## small opening in the colour mask sent to the GPU. Neither the footprint
## nor the alpha channel used by walkers in TownPlan is changed.
const TownPlan = preload("res://src/town_plan.gd")
# Local centre and radii within the water box shared by levels I through V.
const BASIN := Vector4(3.38, 0.40, 2.48, 3.96)
const STEP := 2.0 * TownPlan.HALF / TownPlan.SIZE

static func paint(plan: TownPlan) -> Image:
	var display: Image = null
	for lot: Dictionary in plan.lots:
		if lot.get("type") != "ALT-07" or int(lot.level) > 5:
			continue
		if not display:
			display = plan.mask.duplicate()
			# An opaque alpha outside all ponds, including holes in the yard.
			display.convert(Image.FORMAT_RGB8)
			display.convert(Image.FORMAT_RGBA8)
		var at: Vector2 = lot.at + Vector2(BASIN.x, BASIN.y) + Vector2.ONE * TownPlan.HALF
		var axes := Vector2(BASIN.z, BASIN.w)
		var lo := Vector2i(((at - axes * 1.3) / STEP).floor()).max(Vector2i.ZERO)
		var hi := Vector2i(((at + axes * 1.3) / STEP).ceil()).min(Vector2i.ONE * TownPlan.SIZE)
		for y in range(lo.y, hi.y):
			for x in range(lo.x, hi.x):
				var local := Vector2(x + 0.5, y + 0.5) * STEP - at
				var rim := ((local / axes).length() - 1.0) * 1.8 + 0.5
				var pixel := display.get_pixel(x, y)
				pixel.a = clampf(rim, 0.0, pixel.a)
				display.set_pixel(x, y, pixel)
	return display if display else plan.mask
