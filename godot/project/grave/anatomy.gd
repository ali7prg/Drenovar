extends RefCounted
# The GLB faces +X. Side is geometric, never derived from Tripo's limb labels.
const EYES = preload("res://grave/ocelli.gdshader")
const CHAINS = [[11,12,13,14],[26,27,28,29],[8,9,10],[23,24,25],[5,6,7],[34,35,36,37],[15,16,17,18],[30,31,32,33]]
const TIPS = [Vector3(.45,0,-.359),Vector3(.45,0,.359),Vector3(.144,0,-.446),Vector3(.144,0,.445),Vector3(-.213,0,-.510),Vector3(-.213,0,.510),Vector3(-.430,0,-.355),Vector3(-.430,0,.355)]
const METRES = 16.4
var sk: Skeleton3D
var rest: Array[Transform3D] = []
var anchors: Array[Vector3] = []
var legs: Array = []
var eyes: ShaderMaterial
var last_t := -100.0
var prev_angle := 0.0
var state := "Idle"
var foot_error := 0.0
var eye_centers := PackedVector3Array()
# Original ocelli pairs in source space, ordered from the bottom pair.
const SOCKETS = [Vector3(4.523,4.018,.237),Vector3(4.306,4.145,.660),
	Vector3(4.252,4.413,.320),Vector3(3.802,4.606,.784)]

func bind(model: Node3D) -> void:
	sk = model.find_children("*","Skeleton3D",true,false)[0]
	for i in sk.get_bone_count():
		rest.append(sk.get_bone_global_rest(i))
	assert(sk.find_bone("Shale")==52 and sk.find_bone("Pine")==53)
	for mesh: MeshInstance3D in model.find_children("*","MeshInstance3D",true,false):
		mesh.extra_cull_margin = 0.4
		if "Ocelli" in mesh.name:
			var raw: StandardMaterial3D = mesh.get_active_material(0)
			eyes = ShaderMaterial.new()
			eyes.shader = EYES
			eyes.set_shader_parameter("garnet",raw.albedo_texture)
			eyes.set_shader_parameter("glow",raw.emission_texture)
			mesh.set_surface_override_material(0,eyes)
		elif "Armour" in mesh.name:
			mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for i in 8:
		var chain: Array = CHAINS[i]
		var lengths := PackedFloat32Array()
		var joints := PackedVector3Array()
		for b: int in chain:
			joints.append(rest[b].origin)
		joints.append(TIPS[i])
		for k in chain.size():
			lengths.append(joints[k].distance_to(joints[k+1]))
		var axis := (joints[-1]-joints[0]).normalized()
		var knee := joints[1]-joints[0]
		var pole := (knee-axis*knee.dot(axis)).normalized()
		legs.append({"pole":pole,"rest":joints,"lengths":lengths,"planted":Vector3.INF,"start":Vector3.INF,"goal":Vector3.INF,"since":-5.0})
		anchors.append(Vector3.ZERO)

# Each leg has a high knee and a curved, rigid scythe. Solving the distal
# joints independently can flip the claw up into the air on raised strikes.
# Solve a two-link triangle at the knee, then rotate the entire scythe.
func solve(i: int, target: Vector3, folded: float) -> void:
	var leg: Dictionary = legs[i]
	var chain: Array = CHAINS[i]
	var joints: PackedVector3Array = leg.rest
	var base := joints[0]
	var ray := target - base
	var distance := maxf(ray.length(), .0001)
	var axis := ray / distance
	var upper: float = leg.lengths[0]
	var lower := joints[1].distance_to(joints[-1])
	var reach := clampf(distance, absf(upper-lower)+.0001, upper+lower-.0001)
	var along := (upper*upper - lower*lower + reach*reach) / (2.0*reach)
	var height := sqrt(maxf(0., upper*upper-along*along))
	var pole: Vector3 = leg.pole
	var normal := (pole-axis*pole.dot(axis)).normalized()
	var knee := base + axis*along + normal*height
	var tip := base + axis*reach
	# Small terrain/stance residuals go into the rigid section, never into
	# an inverted ankle. A step is requested before a foot is out of range.
	if absf(distance-reach)<.036:
		tip = target
	var thigh := Basis(Quaternion((joints[1]-base).normalized(),(knee-base).normalized()))
	var shin := Basis(Quaternion((joints[-1]-joints[1]).normalized(),(tip-knee).normalized()))
	for j in chain.size():
		var idx: int = chain[j]
		var at := base if j==0 else knee + shin*(joints[j]-joints[1])
		var bury := Vector3.DOWN * (.095 if j==0 else .21) * folded
		sk.set_bone_global_pose(idx,Transform3D((thigh if j==0 else shin)*rest[idx].basis,at+bury))
	anchors[i] = sk.global_transform * tip
	foot_error = maxf(foot_error,tip.distance_to(target)*METRES)

func turn_bone(i: int, axis: Vector3, angle: float) -> void:
	var local := sk.get_bone_rest(i).basis
	var parent := sk.get_bone_parent(i)
	var local_axis := rest[parent].basis.inverse()*axis
	sk.set_bone_pose_rotation(i,(Basis(local_axis.normalized(),angle)*local).get_rotation_quaternion())

func pose(actor: Node3D, s: Dictionary, ground: Callable) -> void:
	var t: float = s.t
	var dead: float = s.dead
	var collapse := smoothstep(.05,1.92,dead)
	var alive := 1.0-collapse
	var intro := 1.0-smoothstep(3.96,4.79,t)
	var lift := sin(PI*smoothstep(3.9,5.25,t))
	var under: float = s.under
	var landing: float = s.landing
	var stagger: float = s.stagger
	var weight: float = s.step
	var tremor: float = s.flinch
	var charge: float = s.charge
	var thud: float = s.thud
	var roaring: float = s.roar
	var urgency := 1.19 if s.phase=="last_stand" else 1.0
	var reset := absf(t-last_t)>.32 or t<last_t
	var heading: float = s.yaw
	var twist := 0.0 if reset else clampf(angle_difference(prev_angle,heading),-.13,.13)
	prev_angle = heading if reset else lerp_angle(prev_angle,heading,1.0-exp(-maxf(t-last_t,0.0)*5.0))
	last_t = t
	var breath := (.074*sin(t*1.82)+.032*sin(t*3.07)+.017*sin(t*4.8))*alive
	# Keep continuous footfall phase across the 35% transition.
	var stride: float = t*1.12 + maxf(0.,t-float(s.get("last_stand",t)))*.2128
	var gait := TAU*stride
	var survey := sin(t*.87)*pow(maxf(0.,cos(t*.53)),4.) * (1.-charge) * (1.-weight)*alive
	var pitch := -.035*intro + .12*roaring - .13*stagger - .075*thud + .06*tremor - .13*collapse
	var bank := .031*weight*sin(gait)+.054*float(s.lean)+.034*collapse
	var shake := sin(10.4*maxf(0.0,dead-1.1))*exp(-2.2*maxf(0.0,dead-1.1))
	var heave := breath+.14*weight*absf(sin(gait))-.34*charge+.062*survey-.60*stagger-.4*thud-.18*float(s.lean)*float(s.lean)+.86*landing+lift*.48
	# Animated displacement never moves the authoritative arena origin.
	var part: Node3D = actor.model
	part.scale = Vector3.ONE*METRES
	part.rotation = Vector3(bank, -PI*.5, pitch)
	part.position = Vector3(.13*weight*sin(gait),heave-(5.38-2.56*smoothstep(1.72,2.56,t))*intro-12.75*under-1.19*collapse+.14*shake,0.0)
	turn_bone(1,Vector3.UP,twist*1.35+.041*sin(t*.91)*alive+.07*survey)
	turn_bone(38,Vector3.FORWARD,.065*roaring-.024*sin(t*1.82)*alive)
	var jaw := (.08+.06*sin(t*3.9)+.12*pow(maxf(0.0,sin(t*2.2)),9)+.46*roaring+.23*charge)*alive
	if dead>=0.:
		jaw += .26*collapse+.055*sin(dead*16.)*sin(PI*collapse)
	for idx: int in [2,4,43,45,49,50]:
		turn_bone(idx,Vector3.UP,(1.0 if idx in [2,43,49] else -1.0)*jaw*(.68 if idx>4 else 1.0))
	turn_bone(52,Vector3.FORWARD,pitch*.32+.016*sin(t*1.82-.52)*alive+.03*shake)
	var lag := sin(8.1*maxf(t-4.1,0.0))*exp(-1.45*maxf(t-4.1,0.0))
	var pine := .20*(smoothstep(.15,2.1,t)-smoothstep(3.65,4.58,t))+.24*lag+.105*landing+.11*thud
	pine += (.024*sin(t*2.48-.7)+.042*weight*sin(gait-1.1))*alive
	pine += .135*sin(maxf(dead-1.56,0.0)*7.0)*exp(-1.44*maxf(dead-1.56,0.0))
	turn_bone(53,Vector3.FORWARD,pine+.04*survey-.09*collapse)
	# Keep the original roots and rocks anchored. Only the crown responds.
	sk.set_bone_pose_scale(53,Vector3(1.48,1.48,1.48))
	var gain := (.88+.18*sin(t*2.9)+1.9*charge+2.5*roaring+2.8*thud+float(s.phase=="last_stand")*.88)*(1.0-.78*stagger)
	eyes.set_shader_parameter("gain",gain*(1.0-smoothstep(0.,1.6,dead)))
	eyes.set_shader_parameter("pairs",minf(clampf((t-2.0)*3.3,0.0,4.0),4.0*(1.0-smoothstep(.15,1.9,dead))))
	state = s.state
	if weight>.25 and absf(twist)>.038 and dead<0.:
		state = "Turn Left" if twist>0 else "Turn Right"
	var face := sk.global_transform * sk.get_bone_global_pose(1)*rest[1].affine_inverse()
	eye_centers.clear()
	for center: Vector3 in SOCKETS:
		for side in [-1.,1.]:
			eye_centers.append(face*(Vector3(center.x+.138,center.y+.085,center.z*side)/METRES))
	var inv := sk.global_transform.affine_inverse()
	foot_error = 0.0
	for i in 8:
		var leg: Dictionary = legs[i]
		var neutral: Vector3 = actor.global_transform*(Basis(Vector3.UP,-PI*.5)*TIPS[i]*METRES)
		var level: Vector3 = ground.call(neutral.x,neutral.z)
		neutral.y = level.y+.016
		var group := (i+(i>>1))%2
		var phase := fposmod(stride+.5*group,1.)
		if reset or leg.planted==Vector3.INF or under>.45:
			leg.planted=neutral
			leg.goal=neutral
			leg.since=t-2.
		var u: float = clampf((t-leg.since)*2.75*urgency,0.,1.)
		# Commit a landing before scheduling the next stride. When running
		# backwards after an eruption the old stance can already be out of reach.
		if u>=1.0 and leg.goal!=Vector3.INF:
			leg.planted=leg.goal
		var travel: float = leg.planted.distance_to(neutral)
		var idle_step: bool = int(floor(t*.53))%8==i and fposmod(t*.53,1.)<.075 and not s.freeze
		if u>=1.0 and (phase<.44 or travel>1.85) and (travel>.25 or idle_step) and t>5.5 and dead<0.0 and under<.1 and not s.freeze:
			leg.start=leg.planted
			var reach := clampf(travel*.46,.14,.63) if i<4 else clampf(travel*.35,.09,.5)
			leg.goal=neutral+(neutral-leg.planted).limit_length(reach)*weight
			leg.goal.y=ground.call(leg.goal.x,leg.goal.z).y+.016
			leg.since=t
			u=0.
		var foot: Vector3 = leg.planted
		if u<1.0:
			foot=leg.start.lerp(leg.goal,smoothstep(0.,1.,u))+Vector3.UP*(.24+.48*weight)*sin(u*PI)
		if i<2:
			var hand := 1-i
			var at := 2.36+.64*hand
			if t<4.15:
				foot.y+=2.65*sin(PI*smoothstep(at,at+.62,t))
			foot.y += .15*stagger*sin(PI*stagger)
			if s.feet.has(hand):
				var cue: Dictionary = s.feet[hand]
				foot=foot.lerp(cue.point,cue.mix)
				foot.y+=cue.raise_by
		var limb_fall := smoothstep(.04+i*.135,.96+i*.14,dead)
		foot=foot.lerp(neutral,limb_fall)+(neutral-actor.global_position).normalized()*(.78+.46*sin(i*4.3))*limb_fall
		foot.y+=.28*sin(PI*limb_fall)
		var local := inv*foot
		# Fold the distal joints during concealment, extend the two hands first.
		var folded := maxf(under, intro*(1.-smoothstep(2.36+(1-i)*.64,2.92+(1-i)*.64,t)) if i<2 else intro)
		if folded>0.:
			local=local.lerp(TIPS[i]*.72+Vector3.UP*.055,folded)
		solve(i,local,folded)
