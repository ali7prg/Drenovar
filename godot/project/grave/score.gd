extends RefCounted
## Seekable presentation of the V6 battle report. All times are server seconds.
## No damage, win conditions, targets or loot are calculated by the renderer.
var report := ""
var events: Array = []
var cues: Array = []
var hits: Array = []
var slots: Array = []
var moves: Array = []
var casts: Array = []
var volleys: Array = []
var phases: Array = []
var death := INF
var lose := INF
var duration := 0.0

static func supports(fight: Dictionary) -> bool:
	var rows: Array = fight.get("timeline",[])
	return not rows.is_empty() and rows[0].get("encounter","")=="gravedigger_v1"

static func point(p: Array) -> Vector3:
	return Vector3(p[0],0,p[1])

func setup(b: Dictionary) -> void:
	if str(b.reportId)==report:
		return
	report=str(b.reportId)
	events=b.timeline
	duration=(float(b.endsAt)-float(b.startedAt))*.001
	slots=events[0].slots
	death=INF
	lose=INF
	moves=[]
	casts=[]
	volleys=[]
	hits=[]
	phases=[]
	cues=[]
	for pair in [[.28,"rumble"],[.95,"pebble"],[1.73,"split"],[2.98,"stamp"],[3.62,"stamp"],[4.17,"rise"],[4.48,"roar"],[6.42,"stamp"]]:
		cue(pair[0],pair[1])
	for e: Dictionary in events:
		var t:=float(e.t)
		if e.actor=="squad":
			if e.type=="hit":
				volleys.append(e)
				cue(t,"cut")
			if e.type=="death":
				lose=t
			continue
		match e.type:
			"phase":
				phases.append(e)
			"ability":
				moves.append(e)
				if e.attack=="burrow":
					cue(t,"roar")
					cue(t+.36,"rise")
					cue(t+.7,"rumble")
				else:
					cue(t+.36,"step")
			"telegraph":
				casts.append(e)
				if e.attack=="grave_beneath_roots":
					cue(t,"swell",point(e.zones[0]))
				if e.attack=="funeral_toll":
					cue(t,"weave")
			"hit":
				hits.append(e)
				var p:=point(casts.back().zones[int(e.wave)-1])
				match e.attack:
					"funeral_toll":
						cue(t,"toll%d"%int(e.wave),Vector3(p.x,1.,8.))
					"grave_beneath_roots":
						cue(t,"breach",p)
					_:
						cue(t,"stamp" if e.wave==2 else "pierce",p)
			"death":
				death=t
				cue(t,"death")
				cue(t+1.59,"stamp")
				cue(t+3.03,"pebble",Vector3(2,0,5))
	cues.sort_custom(func(a,b):return a.t<b.t)

func cue(t: float, key: String, p:=Vector3.ZERO) -> void:
	cues.append({"t":t,"key":key,"p":p})

static func prior(rows: Array,t: float) -> Dictionary:
	var lo:=0
	var hi:=rows.size()
	while lo<hi:
		var mid: int=(hi+lo)>>1
		if rows[mid].t<=t:
			lo=mid+1
		else:
			hi=mid
	return {} if lo==0 else rows[lo-1]

func at(t: float) -> Dictionary:
	var ended:=minf(death,lose)
	var frozen:=minf(ended,t)
	var m:=prior(moves,frozen)
	var c:=prior(casts,frozen)
	var ph:=prior(phases,frozen)
	var hit:=prior(hits,t)
	var wound:=prior(volleys,t)
	var s:={"t":t,"phase":str(ph.get("phase","hunt")),"yaw":0.,"step":0.,"pos":Vector3.ZERO,"motion":m,"cast":{},"feet":{},"dead":t-death,"defeat":t-lose,"hit":hit,"wound":wound,"slots":slots,"stagger":0.,"under":0.,"landing":0.,"lean":0.,"charge":0.,"freeze":false,"thud":0.,"roar":0.,"flinch":0.,"state":"Combat Idle","hint":""}
	if s.phase=="last_stand":
		s.last_stand=ph.t
	if not wound.is_empty():
		s.flinch=pulse(t-wound.t,.34)
		if s.flinch>.15:
			s.state="Hit Reaction"
	if not hit.is_empty():
		s.thud=pulse(t-hit.t,.44)
	if t<6.05:
		s.roar=pulse(t-4.12,1.87)
		s.state="Idle" if t<1.72 else ("Threat" if t>=4.12 else "Emerge")
	if not m.is_empty():
		var burrow: bool=m.attack=="burrow"
		var age: float=frozen-m.t
		var u:=smoothstep(0.,m.span,age)
		var from:=point(m.from)
		var to:=point(m.to)
		s.pos=from.lerp(to,u)
		if burrow:
			var since: float=age-m.span-2.8
			if c.get("attack","")=="grave_beneath_roots" and c.t>=m.t:
				since=frozen-c.t-c.telegraphSeconds
			s.roar=pulse(age,.86)
			s.under=smoothstep(.28,1.19,age)-smoothstep(-.34,.025,since)
			s.landing=pulse(since+.17,.48)
			s.stagger=smoothstep(.21,.68,since)-smoothstep(2.23,3.,since)
			s.state="Burrow" if age<1.19 else ("Ultimate 2" if since<-.2 else ("Emerge" if since<.4 else ("Stagger" if since<1.55 else "Recovery")))
		else:
			s.step=sin(u*PI)
			s.pos.z+=float(m.get("bow",.48))*s.step
			if age<m.span:
				s.state="Walk"
		var look: Vector3=point(m.focus)-s.pos
		var desired:=clampf(atan2(look.x,look.z),-.31,.31)
		var idx:=moves.bsearch_custom(m,func(lhs,rhs):return lhs.t<rhs.t)
		var prev:=0.
		if idx>0:
			var old: Dictionary=moves[idx-1]
			var aim:=point(old.focus)-point(old.to)
			prev=clampf(atan2(aim.x,aim.z),-.31,.31)
		s.yaw=lerp_angle(prev,desired,smoothstep(.03,m.span*.93,age))
	if not c.is_empty() and (m.is_empty() or c.t>=m.t) and frozen<c.until and t<ended+.72:
		s.cast=c
		var age: float=frozen-c.t
		var first: float=c.telegraphSeconds
		var last: float=first+(c.waveCount-1)*c.waveStartIntervalSeconds
		s.charge=smoothstep(0.,first*.71,age)*(1.-smoothstep(last,last+.48,age))
		s.freeze=age>first-.31 and age<last+.05
		s.hint=c.attack if age<last+.08 else "recovery"
		if c.attack=="funeral_toll":
			s.state="Ultimate 1" if age<=last else "Recovery"
			for i in 2:
				var p: Vector3=s.pos+Vector3((-1. if i==0 else 1.)*6.65,0.,5.5).rotated(Vector3.UP,s.yaw)
				s.feet[i]={"point":p,"mix":s.charge,"raise_by":s.charge*(2.64+.28*sin(age*2.))}
		elif c.attack!="grave_beneath_roots":
			s.state="Double Pierce" if c.waveCount==2 else ("Attack Left" if c.attack=="pierce_left" else "Attack Right")
			if age>last+.15:
				s.state="Recovery"
			for i in int(c.waveCount):
				var dest:=point(c.zones[i])
				var leg:=0 if dest.x<s.pos.x else 1
				if i>0 and s.feet.has(leg):
					leg=1-leg
				var d: float=age-first-i*c.waveStartIntervalSeconds
				var stick:=.48 if i==1 else .19
				var up:=smoothstep(-1.03,-.38,d)*(1.-smoothstep(-.2,0.,d))
				var out:=smoothstep(stick,stick+.64,d)
				var contact:=smoothstep(-.78,-.045,d)*(1.-out)
				s.feet[leg]={"point":dest,"mix":contact,"raise_by":up*(3.05+i*.58)+sin(out*PI)*.75}
				s.lean+=(1. if leg==0 else -1.)*(up-contact*.65)
	if s.state=="Recovery" and s.cast.get("attack","")!="grave_beneath_roots" and t>s.cast.get("until",INF)-.39:
		s.state="Combat Idle"
	if t>=ended:
		var relax:=1.-smoothstep(0.,.72,t-ended)
		s.charge*=relax
		s.lean*=relax
		for cue_data: Dictionary in s.feet.values():
			cue_data.mix*=relax
			cue_data.raise_by*=relax
		s.hint=""
		s.step=0.
		s.thud=0.
		s.flinch=0.
		s.state="Death" if death<INF else "Idle"
	return s

static func pulse(x: float, duration_s: float) -> float:
	return sin(PI*clampf(x/duration_s,0.,1.))

func member(i: int, s: Dictionary) -> Dictionary:
	var t: float=s.t
	var p:=point(slots[i])
	var walk:=false
	if t<6.0:
		p=Vector3([0.,-1.02,1.02][i],0.,12.5+(1. if i>0 else 0.)).lerp(p,smoothstep(0.,4.6,t))
		walk=t<4.6
	var c: Dictionary=s.cast
	var pose_time := minf(t,minf(death,lose))
	if pose_time<t:
		c=prior(casts,pose_time)
	if not c.is_empty() and pose_time<c.until:
		var goal:=point(c.formation[i])
		var u:=smoothstep(.16,c.telegraphSeconds*.86,pose_time-c.t)*(1.-smoothstep(c.until-.97,c.until,pose_time))
		if p.distance_to(goal)>.1:
			walk=t==pose_time and u>.001 and u<.999
			p=p.lerp(goal,u)
	var h: Dictionary=s.hit
	var entry: Dictionary={"position":p,"guard":true}
	# A later hit on a different cohort must not rewind a fallen soldier.
	var fall: float=lose
	if i in h.get("empty",[]):
		for strike: Dictionary in hits:
			if i in strike.get("empty",[]):
				fall=minf(fall,strike.t)
				break
	if s.defeat>=0. or i in h.get("empty",[]):
		entry.clip=["lf_soldier_death","Death"]
		entry.at=t-fall
	elif i in h.get("affected",[]) and t-h.t<.55:
		entry.clip=["lf_soldier_hit","Hit"]
		entry.at=t-h.t
	elif walk:
		entry.moving=true
		entry.speed=5.4
	elif s.dead<0. and s.under<.1:
		var hit:=prior(volleys,t+.32)
		if not hit.is_empty() and t-hit.t<.63:
			entry.at=t-hit.t+.32
			entry.clip=["lf_soldier_attack","Sword_Drill","Attack"]
			entry.position=p+(s.pos-p).normalized()*.53*pulse(entry.at,.95)
	return entry
