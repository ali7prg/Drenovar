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
var used := [0,0,0,0,0]
var roots: MultiMesh
var face_points:=PackedVector3Array()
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
var film:=ShaderMaterial.new()
var backdrop:=CanvasLayer.new()
var rim:=OmniLight3D.new()

func sync_backdrop() -> void:
	backdrop.visible=is_visible_in_tree()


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
	# A grazing, cool highlight on the shell separates the legs from the soil.
	rim.shadow_enabled=false
	rim.omni_range=12.5
	rim.light_color=Color("#badcff")
	rim.light_energy=0.
	add_child(rim)
	backdrop.layer=-1
	add_child(backdrop)
	var gradient:=ColorRect.new()
	gradient.mouse_filter=Control.MOUSE_FILTER_IGNORE
	gradient.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	film.shader=preload("res://grave/atmosphere.gdshader")
	gradient.material=film
	backdrop.add_child(gradient)
	visibility_changed.connect(sync_backdrop)
	sync_backdrop()
	var matte:=StandardMaterial3D.new()
	matte.vertex_color_use_as_albedo=true
	matte.roughness=.85
	var rock:=SphereMesh.new()
	rock.radial_segments=5
	rock.rings=2
	rock.material=matte
	stones=pool(rock,217)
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
	smoke=pool(dust,94)
	var leaf:=PrismMesh.new()
	leaf.material=matte
	leaves=pool(leaf,119)
	var glow:=QuadMesh.new()
	var radiance:=ShaderMaterial.new()
	radiance.shader=preload("res://grave/halo.gdshader")
	glow.material=radiance
	roots=pool(root_mesh(),19)
	pools=[stones,drops,smoke,leaves,pool(glow,192)]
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

# Build the twisting trunk and its two forks once. Each root has its own
# nonuniform growth, lean and lighting, all sharing one instanced draw.
func root_mesh() -> Mesh:
	var st:=SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for twig in 3:
		var previous:=PackedVector3Array()
		var prev_v:=0.
		var count:=10 if twig==0 else 6
		for j in count+1:
			var u:=float(j)/count
			var h:=u if twig==0 else (.28+.62*u if twig==1 else .59+.38*u)
			var center:=Vector3(.21*sin(h*4.6)+.28*h*h,h,.22*sin(h*3.9)-.33*h*h)
			if twig==1:
				center+=Vector3(-.39*u,.03*u,.13*sin(u*3.7)+.17*u)
			if twig==2:
				center+=Vector3(.29*u,.13*sin(u*2.8),-.07*u)
			var width:=(.185 if twig==0 else .076)*pow(1.01-u,.83)
			var row:=PackedVector3Array()
			for side in 8:
				var a:=TAU*side/7.+1.35*u
				row.append(center+Vector3(cos(a),0,sin(a))*width*(1.+.16*sin(a*3.+u*5.)))
			if j>0:
				for side in 7:
					for index: int in [0,1,2,2,1,3]:
						var edge:=side+index%2
						st.set_uv(Vector2(edge/7.,h if index>=2 else prev_v))
						st.add_vertex(row[edge] if index>=2 else previous[edge])
			previous=row
			prev_v=h
	st.generate_normals()
	st.index()
	var bark:=ShaderMaterial.new()
	bark.shader=preload("res://grave/root.gdshader")
	st.set_material(bark)
	return st.commit()

func halo(pos: Vector3, width: float, height: float, color: Color, opacity: float) -> void:
	if opacity>.002:
		put(4,pos,Vector3(width,height,1.),Color(color,minf(1.,opacity)))

func crown(p: Vector3,r: float,growth: float,fade: float,age: float) -> void:
	for i in 19:
		var angle:=TAU*i/19.+.055*sin(i*3.62)
		var axis:=Vector3(cos(angle),0,sin(angle))
		var wide:=.88+.31*sin(i*3.4)
		var g:=smoothstep(0.,1.,growth*1.41-.36*absf(cos(i*12.57+i*.42)))
		var h:=(1.86+.78*cos(i*2.85)+.58*sin(i*7.52))*g*fade
		if h<.005:
			roots.set_instance_transform(i,Transform3D(Basis.IDENTITY,p-Vector3.UP*8.))
			continue
		var q:=floor_at(p+axis*(r+.19*sin(i*4.76)))
		var lean:=.095+.34*sin(i*5.29)+.16*sin(age*3.4+i)
		var basis:=Basis(Vector3.UP,-angle+PI*.5+lean)*Basis(Vector3.FORWARD,lean*.62)
		var tint:=Color(1.,.26,.018)*(.32+.31*sin(i+age*4.)+.33*g)
		roots.set_instance_transform(i,Transform3D(basis.scaled_local(Vector3(wide*2.*g,h,wide*1.48*g)),q-Vector3.UP*.19))
		roots.set_instance_color(i,tint)
		roots.visible_instance_count=i+1
		halo(q+Vector3.UP*.25,1.58,2.42,GOLD,.48*fade*g)
		if h>.5:
			var u:=fposmod(age*.83+i*.39,1.)
			halo(q+Vector3.UP*(u*(h+1.)) + axis*.24*sin(6.*u+i),.116,.31,CREAM,fade*sin(PI*u))

# A single radial impulse. Shards are ballistic and deterministic so the
# same server time gives the same composition on reconnect and in the replay.
func shock(p: Vector3,age: float,k: float,breach: bool,red:=true) -> void:
	if age<0. or age>1.45:return
	var life:=1.-smoothstep(.05,1.32,age)
	var glow:=exp(-age*6.2)
	var color:=RUBY if red else GOLD
	var u:=1.-pow(1.-clampf(age,0.,1.),3.)
	var radius:=(.45+3.93*u)*k
	var center:=floor_at(p)
	halo(center+Vector3.UP*.52,4.1*k,2.3*k,color,glow*.94)
	halo(center+Vector3.UP*.49,.74*k,4.*k,CREAM,glow)
	if breach:
		ring(p,radius,.26,Color(GOLD,.31*life))
		ring(p,radius*.986,.061,Color(CREAM,.94*life))
		for i in 36:
			var axis:=Vector3.RIGHT.rotated(Vector3.UP,TAU*i/36.)
			var q:=floor_at(p+axis*radius)
			var lift:=.64+.46*sin(i*15.41)
			put(2,q+Vector3.UP*(.38+lift*u),Vector3(3.4,1.75+lift,1.),Color(.55,.36,.17,.54*life),i*.85)
			if i%2==0:halo(q+Vector3.UP*.48,2.2,1.51,color,.46*life)
	# Broken radial streaks, separate from the persistent ground warning.
	for i in (46 if breach else 19):
		var a:=i*2.4
		var v:=Vector3(cos(a),0.,sin(a))
		var seed_n:=.5+.5*sin(i*17.17+9.4)
		var progress:=clampf((age-.072*seed_n)/(.48+.74*seed_n),0.,1.)
		if progress<=0. or progress>=1.:continue
		var mid:=center+v*k*(.16+progress*(1.4+seed_n*2.1))
		var up:=Vector3.UP*k*(.56+1.46*seed_n)
		mid+=up*4.*progress*(1.-progress)
		var tail:=(v+Vector3.UP*(1.-progress*2.)*2.)*.24*k*(1.-progress)
		beam(mid-tail,mid,.017*k*(1.-progress),Color(CREAM,1.-progress),Vector3.BACK)
		halo(mid,.43*k,.36*k,color,1.-progress)

func face_glow(s: Dictionary) -> void:
	if s.under>.12 or s.dead>1.65 or s.t<2.:return
	var amp: float = (1.-smoothstep(0.,1.61,s.dead))*(.12+.48*s.roar+.41*s.charge+.48*s.thud+.18*float(s.phase=="last_stand"))
	for i in face_points.size():
		var lit:=smoothstep(0.,.86,(s.t-2.)*3.3-(i>>1))
		halo(to_local(face_points[i]),1.24,.99,RUBY,amp*lit)
	if face_points.size()>=4:
		var mid:=to_local(face_points[0].lerp(face_points[1],.5))
		halo(mid,4.82,.18,RUBY,amp*s.roar)
		halo(mid,2.76,2.28,RUBY,amp*.25)

func shatter(pos: Vector3,age: float) -> void:
	if age<0. or age>1.45:return
	for i in 18:
		var u:=clampf((age-.017*(i%4))/.94,0.,1.)
		var v:=Vector3.RIGHT.rotated(Vector3.UP,2.4*i)
		var lift:=sin(PI*u)
		var origin:=floor_at(pos+v*(3.68+4.2*u))
		var q:=origin+Vector3.UP*(1.64+sin(i*4.7))*lift*2.1
		var size:=(.44+.32*sin(i*16.1))*lift
		if size>.03:
			put(0,q,Vector3(1.35,1.01,1.12)*size,Color(.148,.095,.052),i+u*5.)
			halo(q-v*.18,size*2.,size*1.8,GOLD,lift*.69)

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
			put(2,p+v*(.69+a*1.93)*k+Vector3.UP*(.59+a*(.42+f)),Vector3.ONE*spread,Color(.42,.32,.22,opacity),theta)

func filament(zone: Array,k: int,t: float,fire: float,w: float) -> void:
	var start:=floor_at(Score.point(zone))
	var end:=floor_at(Vector3(zone[2],0.,zone[3]))
	var age:=t-fire
	var draw:=smoothstep(.0,.46,t)
	var fade:=(1.-smoothstep(.17,1.49,age))*draw
	if fade<.003:return
	var flash:=exp(-absf(age)*10.)
	var charge:=clampf(t/fire,0.,1.)
	var dissolve:=smoothstep(.06,1.38,age)
	var vibration:=exp(-maxf(0.,age)*3.6)*sin(44.*maxf(0.,age))
	var normal:=(end-start).cross(Vector3.UP).normalized()
	# Leave the actual escape lanes visible. Edges stay at the server radius,
	# independent of the strand displacement and the height of the crest.
	var prev:=start
	for n in range(1,13):
		var p:=floor_at(start.lerp(end,n/12.))
		beam(prev,p,w,Color(RUBY,(.115+.19*flash)*fade))
		for dir in [-1.,1.]:
			var off: Vector3=normal*w*dir
			beam(prev+off,p+off,.023,Color(RUBY,.86*fade))
		prev=p
	var last:=PackedVector3Array()
	for strand in 4:last.append(start+Vector3.UP*.11)
	for i in range(1,37):
		var u:=float(i)/36.
		var bow:=sin(u*PI)
		var center:=start.lerp(end,u)
		var sag:=.45*(1.-charge)+.13+1.69*dissolve
		center.y+=maxf(.03,(1.58-sag*bow)*draw)
		center+=normal*(sin(u*PI*3.)*vibration*.48+.052*sin(9.*t+19.*u)*(1.-charge))
		var hot:=exp(-17.*absf(charge-u))*(1.-dissolve)
		var wave:=exp(-11.*absf((1.-age*4.5)-u)) if age>=0. else 0.
		var heat:=maxf(hot,maxf(wave,flash))
		var width:=.032+.044*(1.-charge)+.15*dissolve
		for strand in 4:
			var a:=u*PI*(10.+strand*.59)+1.57*strand+1.6*t
			var pos:=center+(normal*cos(a)+Vector3.UP*sin(a))*width
			pos.y+=dissolve*(.26*sin(a)+.52*strand)*bow
			var alpha:=fade*(.58+.32*sin(27.*u+strand*3.+t*3.))
			var fiber:=WEB.lerp(Color(.95,.135,.26),charge*.74).lerp(CREAM,heat)
			beam(last[strand],pos,(.017+.029*heat)*fade,Color(fiber,alpha),Vector3.UP)
			if strand==0:
				beam(last[0],pos,.075+.18*heat,Color(RUBY,(.31+.22*heat)*fade))
				beam(last[0],pos,.027+.029*heat,Color(Color(1.,.081,.19).lerp(CREAM*1.5,heat),fade),Vector3.RIGHT)
				if i%2==0:
					halo(pos,.72+.85*heat,.79+heat,RUBY,(.15+.61*heat)*fade)
				if hot>.47 or wave>.44:
					halo(pos,.48,.74,CREAM,heat*fade)
				if i%4==0:
					var dew:=pos-Vector3.UP*.084
					put(1,dew,Vector3(.10,.155,.10)*fade,WEB)
					halo(dew,.16,.18,WEB,fade*.49)
				if i%6==0 and age>=0.:
					plume(floor_at(pos),age,.47,5,k+i)
				if dissolve>.0 and i%3==0:
					halo(pos+Vector3.UP*dissolve*(1.5+sin(i)),.12,.26,WEB,fade)
			last[strand]=pos

func grave(p: Vector3,r: float,age: float) -> void:
	var k:=smoothstep(0.,2.28,age)
	var f:=1.-smoothstep(2.87,3.89,age)
	if f<=0.:return
	ring(p,r,.158,Color(GOLD*1.38,.9*f))
	ring(p,r-.28,.41,Color(GOLD,.20*f))
	ring(p,r-.33,.048,Color(CREAM,f),clampf(age/2.8,0.,1.))
	cracks(p,r,k,Color(GOLD,f))
	crown(p,r,k,f,age)
	halo(floor_at(p)+Vector3.UP*.37,9.,5.2,GOLD,k*f*.56)
	for i in 13:
		var v:=Vector3.RIGHT.rotated(Vector3.UP,i*2.4)
		var u:=fposmod(.46*age+i*.77,1.)
		var q:=floor_at(p+v*(.71+u*(r-.71)))
		var glow:=sin(PI*u)*f*k
		halo(q+Vector3.UP*.06,.95,.79,GOLD,glow*.83)
		halo(q+Vector3.UP*(u*.8),.125,.23,CREAM,glow)
	for i in 8:
		if age>.37+.235*i:
			var dest:=floor_at(p+Vector3.RIGHT.rotated(Vector3.UP,TAU*i/8.)*1.65)
			var rim:=.31+.04*sin(7.*age)
			halo(dest+Vector3.UP*.19,1.89,1.15,RUBY,f)
			halo(dest+Vector3.UP*.25,.21,.39,CREAM,f)
			ring(dest,rim,.052,Color(RUBY,f))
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
	var reveal:=smoothstep(1.7,4.52,t)
	var fade:=smoothstep(.2,2.95,dead)
	var emergence:float=s.landing
	rim.position=p+Vector3(-4.7,7.2,-2.)
	rim.light_energy=(1.-s.under)*reveal*(1.24+1.77*s.roar+.55*s.charge-.69*fade)
	film.set_shader_parameter("silence",smoothstep(.07,2.19,t)*(1.-smoothstep(4.1,6.15,t))+.65*s.under)
	film.set_shader_parameter("rise",s.roar)
	film.set_shader_parameter("pulse",s.thud*.68)
	film.set_shader_parameter("fall",fade)
	film.set_shader_parameter("breach",emergence)
	for i in pools.size():used[i]=0
	roots.visible_instance_count=0
	face_glow(s)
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
		shock(Vector3.ZERO,t-4.06,1.84,true,false)
	elif dead<0.:
		plume(p,fposmod(t+1.3,6.4),.74,6,2,true)
	var m: Dictionary=s.motion
	if not m.is_empty() and m.attack=="burrow":
		var age: float=t-m.t
		var a:=Score.point(m.from)
		var b:=Score.point(m.to)
		plume(a,age-.32,2.0,96,8)
		shock(a,age-.6,1.28,false,false)
		if age>.45 and age<2.6:
			ring(a,4.43,.26,Color(.095,.046,.028,.81*(1.-smoothstep(1.4,2.6,age))))
			var j:=a.lerp(b,smoothstep(.76,2.13,age))
			cracks(j,2.5,.96,GOLD)
			plume(j,fposmod(age,.5),1.14,28,1)
			for k in 9:
				var q:=a.lerp(b,smoothstep(.76,2.13,age-.074*k))
				var strength:=1.-k*.105
				halo(floor_at(q)+Vector3.UP*.23,3.9,1.71,GOLD,strength*.49)
				for side in [-1.,1.]:
					var stone:=floor_at(q+Vector3(side*(.45+.168*k),0.,0.))
					var sz:=.19+.115*strength
					put(0,stone+Vector3.UP*strength*absf(sin(age*7.+k)),Vector3(1.5,1.,1.)*sz,Color(.23,.165,.11),age*4.+k)
			light.position=j+Vector3.UP*1.7
			light.light_color=GOLD
			light.light_energy=2.7
	var c: Dictionary=s.cast
	if not c.is_empty() and dead<0.:
		var u: float=t-c.t
		if c.attack=="grave_beneath_roots":
			grave(Score.point(c.zones[0]),c.radius,u)
			light.light_color=GOLD
			light.position=p+Vector3.UP*1.7
			light.light_energy=4.*s.charge+6.*s.thud
		elif c.attack=="funeral_toll":
			for i in 3:filament(c.zones[i],i,u,c.telegraphSeconds+c.waveStartIntervalSeconds*i,c.radius)
		else:
			for i in c.zones.size():
				var age: float=u-c.telegraphSeconds-i*c.waveStartIntervalSeconds
				var pos:=Score.point(c.zones[i])
				var alpha:=1.-smoothstep(.05,.73,age)
				if age<0.:
					var hot:=smoothstep(-.67,0.,age)
					halo(floor_at(pos),3.76,2.11,RUBY,.18+.39*hot)
					halo(floor_at(pos),.46,1.8,RUBY,hot)
					for spoke in 8:
						var axis:=Vector3.RIGHT.rotated(Vector3.UP,TAU*spoke/8.)
						beam(floor_at(pos+axis*(c.radius+.23)),floor_at(pos+axis*(c.radius-.14)),.042,Color(CREAM,.8))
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
			shock(pos,age,force,root,not root)
			if root:
				shatter(pos,age)
			plume(pos,age,force,134 if root else 38,int(e.wave))
			var a:=1.-smoothstep(.06,.83,age)
			if a>0.:
				ring(pos,(.9+age*4.7)*force,.09*force,Color(GOLD if root else RUBY,a))
				cracks(pos,3.4*force,smoothstep(0.,.18,age),Color(GOLD if root else RUBY,a*.76))
				shakes=maxf(shakes,.066*force*a)
			if root:plume(pos,age-.33,2.9,57,11,true)
	# Cued on the confirmed volley, not the soldier clip marker. Short slivers
	# instead of persistent orange reward motes in front of the dying boss.
	if not s.wound.is_empty():
		var cut: float=t-s.wound.t
		if cut>=0. and cut<.31:
			var u:=cut/.31
			var spot:=p+Vector3(1.17*sin(s.wound.t*7.),2.52,4.52).rotated(Vector3.UP,s.yaw)
			halo(spot,2.89,.47,CREAM,.77*(1.-u))
			for i in 13:
				var v:=Vector3(sin(i*9.),.39+cos(i*3.7),sin(i*1.5))
				var loc:=spot+v*(.26+u*1.97)-Vector3.UP*u*u*.8
				beam(loc-v*.26,loc,.036*(1.-u),Color(CREAM,1.-u),Vector3.FORWARD)
	if dead>=0.:
		plume(p,dead-1.59,1.78,79,17)
		for k in 8:
			var at:=dead-.61-.131*k
			var tip:=p+Vector3.RIGHT.rotated(Vector3.UP,TAU*k/8.+.3)*7.
			plume(tip,at,.72,9,k+1)
		for i in 28:
			var u:=clampf((dead-.041*i)*.53,0.,1.)
			var q:=p+Vector3(3.4*cos(i*2.4),3.+u*(1.9+sin(i)),3.1*sin(i*2.4)+u)
			halo(q,.18,.41,RUBY,sin(PI*u)*(1.-u))
		plume(p,dead-1.71,1.3,26,13,true)
		shakes=.094*Score.pulse(dead-1.6,.48)
	for start: float in [.95,score.death+3.03]:
		var a: float=t-start
		if a>=0. and a<1.14:
			var pebble:=floor_at(p+Vector3(1.9+a*1.45,0,4.52+a*2.31))
			put(0,pebble+Vector3.UP*(.09+.38*absf(sin(a*13.))*exp(-a*2.4)),Vector3(.41,.32,.33),Color(.32,.213,.122),a*12.)
	ink.surface_end()
	for i in pools.size():pools[i].visible_instance_count=used[i]
