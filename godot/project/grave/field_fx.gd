extends Node3D
## A single dynamic mesh for all warning strips, fibres and fissures.
## Stones, leaves, dew and dust use pooled instancing, with no per-impact nodes.
const RUBY := Color(1.,.018,.075)
const CREAM := Color(1.,.79,.59)
const GOLD := Color(1.,.43,.042)
const WEB := Color(.69,.85,.98)
const Score = preload("res://grave/score.gd")
var ink:=ImmediateMesh.new()
var light:=OmniLight3D.new()
var stones: MultiMesh
var drops: MultiMesh
var smoke: MultiMesh
var leaves: MultiMesh
var used := [0,0,0,0]
var pools: Array[MultiMesh]
var bank: Dictionary={}
var voices: Array[AudioStreamPlayer3D]=[]
var next_voice:=0
var clock:=-1.0
var report:=""
var surface: StandardMaterial3D
var shakes:=0.0
var terrain: Callable
var ground_cache: Dictionary={}
var enabled_sound:=true

func pool(mesh: Mesh,n: int) -> MultiMesh:
	var m:=MultiMesh.new()
	m.transform_format=MultiMesh.TRANSFORM_3D
	m.use_colors=true
	m.mesh=mesh
	m.instance_count=n
	m.visible_instance_count=0
	var node:=MultiMeshInstance3D.new()
	node.multimesh=m
	node.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.custom_aabb=AABB(Vector3(-22,-10,-22),Vector3(44,34,48))
	add_child(node)
	return m

func _ready() -> void:
	set_meta("no_canopy_fade",true)
	set_meta("fog_exempt",true)
	var node:=MeshInstance3D.new()
	surface=StandardMaterial3D.new()
	surface.vertex_color_use_as_albedo=true
	surface.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
	surface.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
	surface.cull_mode=BaseMaterial3D.CULL_DISABLED
	node.mesh=ink
	node.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.custom_aabb=AABB(Vector3(-24,-5,-24),Vector3(48,26,48))
	add_child(node)
	light.shadow_enabled=false
	light.omni_range=9.8
	add_child(light)
	var matte:=StandardMaterial3D.new()
	matte.vertex_color_use_as_albedo=true
	matte.roughness=.85
	var rock:=SphereMesh.new()
	rock.radial_segments=5
	rock.rings=2
	rock.material=matte
	stones=pool(rock,176)
	var dew:=SphereMesh.new()
	dew.rings=3
	dew.radial_segments=7
	var silver:=matte.duplicate() as StandardMaterial3D
	silver.metallic=.57
	silver.roughness=.12
	dew.material=silver
	drops=pool(dew,96)
	var dust:=QuadMesh.new()
	var fog:=ShaderMaterial.new()
	fog.shader=preload("res://grave/mist.gdshader")
	dust.material=fog
	smoke=pool(dust,54)
	var leaf:=PrismMesh.new()
	leaf.material=matte
	leaves=pool(leaf,119)
	pools=[stones,drops,smoke,leaves]
	for stem in ["step","rumble","pebble","split","stamp","cut","pierce","breach","rise","death","roar","toll1","toll2","toll3","swell","weave"]:
		bank[stem]=load("res://grave/audio/"+stem+".ogg")
	for k in 7:
		var speaker:=AudioStreamPlayer3D.new()
		speaker.bus=&"SFX"
		speaker.unit_size=95.
		speaker.max_distance=260.
		speaker.attenuation_filter_cutoff_hz=15500
		add_child(speaker)
		voices.append(speaker)

func put(kind: int,p: Vector3,size: Vector3,tint: Color,rot:=0.) -> void:
	var i: int=used[kind]
	var mesh:=pools[kind]
	if i>=mesh.instance_count:
		return
	used[kind]=i+1
	var basis:=Basis(Vector3(.51,.71,.46).normalized(),rot).scaled_local(size)
	mesh.set_instance_transform(i,Transform3D(basis,p))
	mesh.set_instance_color(i,tint)

func beam(a: Vector3,b: Vector3,r: float,c: Color,up:=Vector3.UP) -> void:
	var side:=(b-a).cross(up).normalized()*r
	ink.surface_set_color(c)
	ink.surface_add_vertex(a+side)
	ink.surface_add_vertex(a-side)
	ink.surface_add_vertex(b+side)
	ink.surface_add_vertex(a-side)
	ink.surface_add_vertex(b-side)
	ink.surface_add_vertex(b+side)

func floor_at(p: Vector3) -> Vector3:
	var k:=Vector2i(roundi(p.x*4.),roundi(p.z*4.))
	if not ground_cache.has(k):
		var world:=to_global(Vector3(k.x*.25,0,k.y*.25))
		var wp: Vector3=terrain.call(world.x,world.z)
		ground_cache[k]=wp.y-global_position.y
	p.y=ground_cache[k]+.087
	return p

func ring(q: Vector3,r: float,w: float,c: Color,portion:=1.) -> void:
	var a:=floor_at(q+Vector3.RIGHT*r)
	for i in 48:
		var ang:=TAU*(i+1)/48.*portion
		var b:=floor_at(q+Vector3(cos(ang),0,sin(ang))*r)
		beam(a,b,w,c)
		a=b

func cracks(p: Vector3,r: float,k: float,c: Color) -> void:
	for i in 10:
		var v:=Vector3.RIGHT.rotated(Vector3.UP,i*2.4)
		var point:=floor_at(p+v*.3)
		for j in 4:
			var b:=floor_at(p+v.rotated(Vector3.UP,.14*sin(17.*j+i))*r*(j+1)*.25*k)
			beam(point,b,.088*(1.-j*.17),Color(.109,.052,.028,.92*c.a))
			beam(point+Vector3.UP*.015,b+Vector3.UP*.015,.033*(1.-j*.15),c)
			point=b

func plume(p: Vector3,t: float,k: float,n: int,seed_n: int,high:=false) -> void:
	if t<0. or t>2.32:
		return
	for i in n:
		var theta:=i*2.4+seed_n
		var v:=Vector3(cos(theta),0.,sin(theta))
		var f:=.5+.5*sin(31.4*seed_n+i*12.17)
		var a:=maxf(0.,t-.14*f)
		var b:=p+v*(.22+(.64+f*.77)*a*3.35)*k
		var y:=(3.7+4.95*f)*sqrt(k)*a-8.4*a*a+(4.75 if high else 0.)
		if y>0.:
			var sz:=(.09+f*.24)*sqrt(k)
			put(0,b+Vector3.UP*y,Vector3(1.,.7,1.23)*sz,Color(.29,.202,.121).lerp(Color(.055,.041,.034),f),theta+a*8.)
		if i%2==0 and a<1.49:
			var h:=sin(PI*a/1.49)
			put(3,b+Vector3.UP*(.15+(1.1+f)*h),Vector3(.195,.032,.115)*h,Color(.16+.27*f,.18+.12*f,.05),theta+a*9.)
		if i%4==0 and a<1.87:
			var spread:=(1.72+1.91*a)*sqrt(k)
			var opacity:=.51*(1.-smoothstep(.08,1.85,a))
			put(2,p+v*(.69+a*1.93)*k+Vector3.UP*(.59+a*(.42+f)),Vector3.ONE*spread,Color(.45,.32,.2,opacity))

func filament(zone: Array,k: int,t: float,fire: float,w: float) -> void:
	var start:=floor_at(Score.point(zone))
	var end:=floor_at(Vector3(zone[2],0.,zone[3]))
	var age:=t-fire
	var fade:=1.-smoothstep(.24,1.48,age)
	if fade<.01:return
	var glow:=exp(-absf(age)*7.)
	var charging:=clampf(t/fire,0.,1.)
	var tint:=WEB.lerp(RUBY,.18+.34*charging)
	beam(start,end,w,Color(RUBY,.145*fade))
	for dir in [-1.,1.]:
		var off: Vector3=Vector3.RIGHT*w*dir
		beam(start+off,end+off,.033,Color(RUBY,.78*fade))
	var vibration:=exp(-maxf(0.,age)*4.)*sin(48.*maxf(0.,age))
	for strand in 3:
		var prior:=start+Vector3.UP*1.39
		for i in range(1,25):
			var u:=float(i)/24.
			var pos:=start.lerp(end,u)
			pos.y+=1.39-sin(PI*u)*(.52*(1.-charging)+.11+1.38*(1.-fade))
			pos.x+=.07*cos(u*PI*12.+2.09*strand)+sin(u*PI*3.)*vibration*.39
			pos.y+=.063*sin(u*PI*12.+2.09*strand)+.07*sin(t*14.+u*22.)*(1.-charging)
			var hot:=exp(-19.*absf(charging-u))
			var colour:=tint.lerp(CREAM,maxf(hot,glow))
			beam(prior,pos,.048+.06*glow+.062*hot,Color(colour*1.85,fade),Vector3.UP)
			if strand==0:
				beam(prior,pos,.152+.29*glow,Color(RUBY,(.28+.26*hot)*fade),Vector3.UP)
			if strand==0:
				if i%3==0:put(1,pos,Vector3(.117,.175,.117)*fade,WEB,0.)
				if hot>.2 or glow>.25:
					put(1,pos,Vector3.ONE*(.13+.23*hot)*fade,CREAM)
				if i%4==0 and age>=0.:
					plume(pos-Vector3.UP*1.3,age,.6,5,k+i)
			prior=pos

func grave(p: Vector3,r: float,age: float) -> void:
	var k:=smoothstep(0.,2.28,age)
	var f:=1.-smoothstep(2.87,3.89,age)
	if f<=0.:return
	ring(p,r,.158,Color(GOLD*1.38,.9*f))
	ring(p,r-.28,.41,Color(GOLD,.20*f))
	ring(p,r-.33,.048,Color(CREAM,f),clampf(age/2.8,0.,1.))
	cracks(p,r,k,Color(GOLD,f))
	for i in 24:
		var a:=i*TAU/24.
		var v:=Vector3(cos(a),0.,sin(a))
		var base:=floor_at(p+v*r)
		var h:=(.85+.39*sin(i*7.))*(.25+1.7*k)*f
		for j in 5:
			var u:=(j+1)*.2
			var b:=p+v.rotated(Vector3.UP,u*.26)*(r-.57*u*u+.24*sin(u*PI))
			b.y=floor_at(b).y+h*u
			var thick := .275*(1.-u*.78)
			var bark:=Color(.21+.08*sin(i),.103,.044,f)
			beam(base,b,thick,bark,Vector3.BACK)
			beam(base,b,thick*.94,bark,Vector3.RIGHT)
			beam(base+v*thick*.45,b+v*thick*.45,.04*(1.-u*.65),Color(GOLD,.84*f),Vector3.BACK)
			if j==2 and i%2==0:
				var fork: Vector3 = b+Vector3.UP*.65*k*f-v*.68
				beam(base,fork,.087,bark,Vector3.BACK)
				beam(base,fork,.079,bark,Vector3.RIGHT)
			base=b
	for i in 8:
		if age>.37+.235*i:
			var dest:=floor_at(p+Vector3.RIGHT.rotated(Vector3.UP,TAU*i/8.)*1.65)
			var rim:=.31+.04*sin(7.*age)
			ring(dest,rim,.073,Color(RUBY,f))
			put(1,dest+Vector3.UP*.08,Vector3(.41,.28,.36)*f,RUBY)

func play_cues(score: RefCounted, s: Dictionary) -> void:
	var t: float=s.t
	if report!=score.report or t<clock-.18:
		report=score.report
		clock=t-.065
		for voice in voices:voice.stop()
	if t<=clock:return
	for e: Dictionary in score.cues:
		if e.t>t:break
		if e.t<=clock or t-e.t>.48 or not enabled_sound:continue
		var v:=voices[next_voice]
		next_voice=(next_voice+1)%voices.size()
		v.position=e.p+Vector3.UP
		v.stream=bank[e.key]
		v.volume_db=-8.0 if e.key in ["step","cut","rumble"] else -2.8
		v.play(minf(.07,t-e.t))
	clock=t

func draw(score: RefCounted,s: Dictionary) -> void:
	var t: float=s.t
	var p: Vector3=s.pos
	var dead: float=s.dead
	play_cues(score,s)
	for i in 4:used[i]=0
	ink.clear_surfaces()
	ink.surface_begin(Mesh.PRIMITIVE_TRIANGLES,surface)
	# The hidden baseline keeps this surface valid even when every effect is at rest.
	beam(Vector3.DOWN*6.,Vector3.DOWN*6.+Vector3.RIGHT*.01,.001,Color.TRANSPARENT)
	light.position=p+Vector3(0,3.,3.)
	light.light_color=RUBY
	light.light_energy=s.roar*2.6+s.charge*1.7+s.thud*2.4+float(s.flinch)*.92
	shakes=.085*Score.pulse(t-4.33,.38)
	if t<6.:
		plume(Vector3(-1.,0,-1.2),t-.83,.69,15,12,true)
		if t>1.72: cracks(Vector3.ZERO,8.,smoothstep(1.72,4.,t),Color(.51,.18,.07,1.-smoothstep(4.1,5.65,t)))
		plume(Vector3(-5.87,0,7.38),t-2.98,1.14,33,1)
		plume(Vector3(5.87,0,7.38),t-3.62,1.22,33,2)
		plume(Vector3.ZERO,t-4.03,2.2,87,4,true)
	elif dead<0.:
		plume(p,fposmod(t+1.3,6.4),.74,6,2,true)
	var m: Dictionary=s.motion
	if not m.is_empty() and m.attack=="burrow":
		var age: float=t-m.t
		var a:=Score.point(m.from)
		var b:=Score.point(m.to)
		plume(a,age-.32,2.0,96,8)
		if age<2.6:
			ring(a,4.43,.26,Color(.095,.046,.028,.81*(1.-smoothstep(1.4,2.6,age))))
			var j:=a.lerp(b,smoothstep(.76,2.13,age))
			cracks(j,2.5,.96,GOLD)
			plume(j,fposmod(age,.5),1.14,28,1)
			light.position=j+Vector3.UP*1.7
			light.light_color=GOLD
			light.light_energy=2.7
	var c: Dictionary=s.cast
	if not c.is_empty():
		var u: float=t-c.t
		if c.attack=="grave_beneath_roots":
			grave(Score.point(c.zones[0]),c.radius,u)
			light.light_color=GOLD
			light.position=p+Vector3.UP*1.7
			light.light_energy=4.*s.charge+6.*s.thud
		elif c.attack=="funeral_toll":
			for i in 3:filament(c.zones[i],i,u,2.+.45*i,c.radius)
		else:
			for i in c.zones.size():
				var age: float=u-c.telegraphSeconds-i*c.waveStartIntervalSeconds
				var pos:=Score.point(c.zones[i])
				var alpha:=1.-smoothstep(.05,.73,age)
				if alpha>.0:
					ring(pos,c.radius,.052,Color(RUBY,alpha))
					ring(pos,c.radius-.18,.037,Color(CREAM,alpha),clampf((age+1.46)/1.46,0.,1.))
					ring(pos,.26,.087,Color(RUBY,alpha))
	for e: Dictionary in score.hits:
		var age: float=t-e.t
		if age<0.:break
		if age>2.1 or dead>0.:continue
		var cast: Dictionary=Score.prior(score.casts,e.t)
		var pos:=Score.point(cast.zones[int(e.wave)-1])
		var root: bool=e.attack=="grave_beneath_roots"
		if e.attack!="funeral_toll":
			var force:=2.44 if root else (1.39 if int(e.wave)==2 else .9)
			plume(pos,age,force,134 if root else 38,int(e.wave))
			var a:=1.-smoothstep(.06,.83,age)
			if a>0.:
				ring(pos,(.9+age*4.7)*force,.09*force,Color(GOLD if root else RUBY,a))
				cracks(pos,3.4*force,smoothstep(0.,.18,age),Color(GOLD if root else RUBY,a*.76))
				shakes=maxf(shakes,.066*force*a)
			if root:plume(pos,age-.33,2.9,57,11,true)
	if dead>=0.:
		plume(p,dead-1.59,1.78,79,17)
		plume(p,dead-1.71,1.3,26,13,true)
		shakes=.094*Score.pulse(dead-1.6,.48)
	for start: float in [.95,score.death+3.03]:
		var a: float=t-start
		if a>=0. and a<1.14:
			var pebble:=floor_at(p+Vector3(1.9+a*1.45,0,4.52+a*2.31))
			put(0,pebble+Vector3.UP*(.09+.38*absf(sin(a*13.))*exp(-a*2.4)),Vector3(.41,.32,.33),Color(.32,.213,.122),a*12.)
	ink.surface_end()
	for i in 4:pools[i].visible_instance_count=used[i]
