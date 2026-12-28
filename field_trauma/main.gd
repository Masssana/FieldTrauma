extends Node

var api
var tracked := {}
var effects := {}
var timer := 0.0

var previous := {}
var hits := {}
var selected := {}
var clock := 0.0

# Relative visual weights only. Never change projectile or game damage.
const PROJECTILES = {
	"heavy_artillery_shell.gd":1.0, "shell.gd":0.65, "mortar_bomb.gd":0.50,
	"grad_rocket.gd":0.90, "tos_rocket.gd":1.0, "rocket.gd":0.62,
	"heli_rocket.gd":0.68, "loft_rocket.gd":0.82, "hull_atgm.gd":0.75,
	"jet_missile.gd":0.9, "scud_missile.gd":1.2, "spike_missile.gd":0.72,
	"air_bomb.gd":0.95, "jdam_bomb.gd":1.0
}
const HEAVY = ["shahed","heavy_artillery_shell.gd","grad_rocket.gd","tos_rocket.gd",
	"scud_missile.gd","air_bomb.gd","jdam_bomb.gd","jet_missile.gd"]

func _observe(node):
	if not node is Node3D or not node.get_script():
		return
	var path = node.get_script().resource_path
	if path=="res://scripts/weapons/fpv_drone.gd":
		if not node.finished.is_connected(_fpv):
			node.finished.connect(_fpv)
		return
	if path=="res://scripts/vehicles/shahed_drone.gd":
		if not node.shot_down.is_connected(_down):
			node.shot_down.connect(_down)
			node.crashed.connect(_crash)
		return
	if not node.has_signal("detonated") or path.get_base_dir()!="res://scripts/weapons" or not PROJECTILES.has(path.get_file()):
		return
	var cb = _detonation.bind(node)
	if not node.is_connected("detonated",cb):
		node.connect("detonated",cb)

func _detonation(where, _normal, projectile):
	if api == null or api.is_online_mp() or projectile.get("net_cosmetic") or projectile.get("smoke"):
		return
	var kind = projectile.get_script().resource_path.get_file()
	var strength = clampf(float(projectile.calibre),0.0,1.5) if kind=="heavy_artillery_shell.gd" and "calibre" in projectile else float(PROJECTILES[kind])
	_blast(kind,where,strength)

var downed_drones := {}

func _down(d):
	downed_drones[d.get_instance_id()] = true

func _crash(d,where):
	if is_instance_valid(d) and not downed_drones.erase(d.get_instance_id()):
		_blast("shahed",where,0.93)

func _fpv(d):
	if is_instance_valid(d) and d.ended_by=="strike" and not d.net_puppet:
		_blast("fpv",d.global_position,0.72)

func _blast(kind,where,strength):
	if api==null or api.is_online_mp():
		return
	var reach = _reach(strength)
	if reach<=0.0:
		return
	var power = minf(1.0,strength)
	api.log_info("detonation "+str([kind,strength,where]))
	var near = 0
	var closest = INF
	for id in previous:
		var u = tracked.get(id)
		if not is_instance_valid(u) or previous[id].dead:
			continue
		var distance = previous[id].pos.distance_to(where)
		closest = minf(closest,distance)
		if distance >= reach:
			continue
		near += 1
		var chance = power*(1.0-smoothstep(0.12,1.0,distance/reach))
		if hits.has(id) and hits[id].until>=clock and hits[id].chance>chance:
			continue
		hits[id] = {"origin":where,"kind":kind,"power":strength,"chance":chance,"until":clock+0.32,"distance":distance}

	api.log_info("coverage "+str([kind,near,closest,reach,api.get_setting("chance_percent",100)]))

func _adjusted_chance(base: float, percent: float) -> float:
	return clampf(base*clampf(percent,0.0,300.0)/100.0,0.0,1.0)

func _decide(id,u,dead):
	if not dead:
		selected.erase(id)
	elif previous.has(id) and not previous[id].dead:
		var hit = hits.get(id)
		if hit and hit.until>=clock:
			var percent = float(api.get_setting("chance_percent",100))
			var chance = _adjusted_chance(hit.chance,percent)
			var draw = rng.randf()
			api.log_info("decision "+str([u.name,hit.distance,chance,draw,percent]))
			if draw < chance:
				selected[id] = hit
		hits.erase(id)
	previous[id] = {"dead":dead,"pos":u.global_position}
	if hits.has(id) and hits[id].until<clock:
		api.log_info("expired "+str([u.name,u.downed,u.dead]))
		hits.erase(id)

func _percent(key, fallback):
	return clampf(float(api.get_setting(key,fallback)),0.0,100.0)

func _radius_scale():
	return clampf(float(api.get_setting("radius_percent",100)),0.0,300.0)/100.0

func _reach(strength):
	return 5.0*strength*_radius_scale()

# Mutually exclusive outcomes. Keep unused probability for a single limb.
func _category(hit, roll):
	if not hit.kind in HEAVY or hit.chance<=0.52:
		return "ordinary"
	var torso = _percent("torso_percent",13) if hit.distance<2.1*_radius_scale() else 0.0
	var head = _percent("head_percent",29)
	var multi = _percent("multi_percent",43)
	var ticket = roll*maxf(100.0,torso+head+multi)
	if ticket<torso: return "torso"
	if ticket<torso+head: return "head"
	if ticket<torso+head+multi: return "multi"
	return "single"

func _slider(key,label,desc,initial,maximum=100,increment=1):
	api.register_setting(key,{"type":"int","label":label,"description":desc,
		"default":initial,"min":0,"max":maximum,"step":increment})

func _mod_init(a):
	api = a
	_slider("chance_percent","Общий шанс (%)","Множитель. 100 — базовый шанс, 0 — выключить новые эффекты.",100,300,10)
	_slider("torso_percent","Разрыв туловища (%)","Только вблизи мощного взрыва. При 100% радиуса — ближе 2,1 м.",13)
	_slider("head_percent","Повреждение головы (%)","Для мощных взрывов. Остаток до 100% — одна конечность.",29)
	_slider("multi_percent","Несколько конечностей (%)","Если сумма трёх шансов выше 100%, они уменьшаются пропорционально.",43)
	_slider("radius_percent","Радиус эффекта (%)","100 — обычный радиус. Влияет только на визуальный эффект, без изменения урона.",100,300,10)
	api.register_setting("absorption_enabled",{"type":"bool","label":"Пропитывание ткани",
		"description":"Отключите для штатной окраски формы. Повреждения и выбранный процент сохраняются.","default":true})
	_slider("absorption_percent","Интенсивность пропитывания (%)","Усиление крови у края повреждения. 0 — только штатная окраска.",70)
	_slider("fray_percent","Потрёпанность ткани (%)","Выраженность обрывков ткани по краю.",65)
	api.log_info("Settings "+str([api.get_setting("chance_percent"),api.get_setting("torso_percent"),api.get_setting("head_percent"),api.get_setting("multi_percent"),api.get_setting("radius_percent")]))
	rng.randomize()
	process_mode = Node.PROCESS_MODE_ALWAYS
	api.on("soldier_spawned", _track)
	get_tree().node_added.connect(_observe)
	var game = api.get_game()
	if game:
		for child in game.get_children():
			if child is Node3D and "dead" in child and "downed" in child and "revive_due" in child:
				_track(child)
	for unit in api.get_soldiers():
		_track(unit)

func _track(unit):
	if is_instance_valid(unit) and unit is Node:
		var key = unit.get_instance_id()
		tracked[key] = unit
		if not previous.has(key) and unit.is_inside_tree():
			previous[key] = {"dead":unit.get("dead")==true,"pos":unit.global_position}

func _absorption():
	if not api.get_setting("absorption_enabled",true):
		return 0.0
	return _percent("absorption_percent",70)*0.01

func _process(delta):
	clock += delta
	timer += delta
	if (timer < 0.07 and hits.is_empty()) or api == null:
		return
	var timer_step = timer
	timer = 0.0
	if api.is_online_mp():
		_clear()
		return
	for unit in api.get_soldiers():
		_track(unit)
	var absorption = _absorption()
	for id in tracked.keys():
		var unit = tracked[id]
		if not is_instance_valid(unit) or not unit.is_inside_tree():
			_restore(id)
			tracked.erase(id)
			previous.erase(id)
			hits.erase(id)
			selected.erase(id)
			continue
		var dead = unit.get("dead") == true
		_decide(id,unit,dead)
		if not selected.has(id) or not dead or unit.being_dragged or unit.being_healed or unit.revive_due or unit.on_stretcher:
			_restore(id)
		elif effects.has(id):
			for e in effects[id]:
				if e.layer and e.strength!=absorption:
					e.strength = absorption
					e.layer.set_shader_parameter("strength",absorption)
				if e.layer and e.elapsed<5.0:
					e.elapsed = minf(5.0,e.elapsed+timer_step)
					e.layer.set_shader_parameter("progress",sqrt(e.elapsed/5.0))
				if is_instance_valid(e.sk):
					var at = _world(e.sk,e.idx)
					var axis = _world(e.sk,e.tip)-at
					e.cap.global_position = at+axis*e.fraction
					if axis.length()>0.001:
						var pose = (e.sk.global_basis*e.sk.get_bone_global_pose(e.idx).basis).orthonormalized()
						e.cap.global_basis = pose*e.rim_basis
		else:
			_apply(id,unit)

func _clear():
	for id in effects.keys():
		_restore(id)
	tracked.clear()
	previous.clear()
	selected.clear()
	downed_drones.clear()
	hits.clear()

func _mod_unload():
	if get_tree() and get_tree().node_added.is_connected(_observe):
		get_tree().node_added.disconnect(_observe)
	_clear()
	api = null

# Visual-only contacts. Never move a unit or add a collider to its world.
func _surface(space,from,to):
	var ray = PhysicsRayQueryParameters3D.create(from,to)
	for attempt in 3:
		var r = space.intersect_ray(ray)
		if r.is_empty() or r.collider is StaticBody3D or r.collider is GridMap:
			return r
		var ignored = ray.exclude
		ignored.append(r.rid)
		ray.exclude = ignored
	return {}

# FloorBody stays flat under shader craters. q_at increases towards the rim.
# Estimate the downhill direction without treating the visual depth as a hole.
func _inward(hit):
	if not is_instance_valid(hit.collider) or hit.collider.name!="FloorBody": return Vector3.ZERO
	var game = api.get_game()
	if not is_instance_valid(game): return Vector3.ZERO
	var arena = game.get_node_or_null("Arena")
	if not arena or not "craters" in arena: return Vector3.ZERO
	var map = arena.craters
	if not is_instance_valid(map) or not map.has_method("q_at") or not map.has_method("radius_at"): return Vector3.ZERO
	var p = hit.position
	var radius = map.radius_at(p)
	if radius<=0.0: return Vector3.ZERO
	var q = map.q_at(p)
	if q>=1.0: return Vector3.ZERO
	var x = Vector3.RIGHT*0.16
	var z = Vector3.BACK*0.16
	var gradient = Vector3(map.q_at(p-x)-map.q_at(p+x),0,map.q_at(p-z)-map.q_at(p+z))
	return (gradient*radius/0.32).limit_length(1.0)*smoothstep(0.0,0.28,q)*(1.0-smoothstep(0.72,1.0,q))

# Only the first cut owns the rig adjustment.
func _contact(e):
	if not is_instance_valid(e.sk) or e.age < e.next_contact:
		return
	e.next_contact = e.age + (0.4 if e.age<6.0 else 1.4)
	var space = e.sk.get_world_3d().direct_space_state
	var pivot = e.sk.find_bone("Spine")
	if pivot < 0:
		return
	var root = _world(e.sk,pivot)
	if root.distance_to(e.last_root)>0.055 or e.age<2.8:
		e.last_root = root
		e.next_contact = e.age + 0.35
		return
	var heights = []
	for name in ["Spine","Neck","LeftUpperLeg","RightUpperLeg"]:
		var idx = e.sk.find_bone(name)
		if idx < 0: continue
		var point = _world(e.sk,idx)
		var floor_hit = _surface(space,point+Vector3.UP*0.42,point-Vector3.UP*0.78)
		if floor_hit.is_empty() or floor_hit.normal.y<0.48: continue
		heights.append(floor_hit.position.y+0.12-point.y)
	if heights.size()>=3 and e.sk.position.is_equal_approx(e.local_rest+e.shift):
		heights.sort()
		var delta_y = heights[heights.size()/2]
		if abs(delta_y)>0.025:
			var parent_basis = e.sk.get_parent_node_3d().global_basis
			var total = clampf((parent_basis*e.shift).y+delta_y,-0.28,0.18)
			var next = parent_basis.inverse()*(Vector3.UP*total)
			var change = parent_basis*(next-e.shift)
			e.shift = next
			e.sk.position = e.local_rest+next
			root += change
			e.last_root = root

func _physics_process(dt):
	if get_tree().paused:
		return
	for group in effects.values():
		if not group.is_empty(): _contact(group[0])
		for e in group:
			if not is_instance_valid(e.limb):
				continue
			_advance(e,minf(dt,0.06))

func _advance(e,dt):
	e.age += dt
	if e.resting and e.age<e.check:
		return
	var obj = e.limb
	var space = obj.get_world_3d().direct_space_state
	var h = e.radius*0.78
	var p = obj.global_position+obj.quaternion*e.center
	if e.resting:
		e.check = e.age+1.25
		var support = _surface(space,p+Vector3.UP*0.08,p-Vector3.UP*(h+0.12))
		if not support.is_empty() and abs((p.y-support.position.y)*support.normal.y-h)<0.07:
			return
		e.resting = false
		e.age = 0.0
		e.next_contact = 0.0
	e.vel.y -= 9.81*dt
	var q = p+e.vel*dt
	var dir = e.vel.normalized()
	var r = _surface(space,p,q+dir*h)
	if not r.is_empty() and r.normal.y<0.52 and e.vel.dot(r.normal)<0:
		q = r.position+r.normal*(h+0.004)
		e.vel = e.vel.bounce(r.normal)*0.34
		e.spin *= 0.5
	var ground = _surface(space,q+Vector3.UP*(h+0.13+abs(e.vel.y)*dt),q-Vector3.UP*(h+0.012))
	if not ground.is_empty() and ground.normal.y>=0.52 and e.vel.dot(ground.normal)<=0:
		var n = ground.normal
		q.y = ground.position.y+h/maxf(n.y,0.55)
		var speed = -e.vel.dot(n)
		var slide = e.vel.slide(n)
		if speed<1.6 and e.age<3.0:
			slide += _inward(ground)*dt*7.0
		var drag = 0.46
		if ground.collider is StaticBody3D and ground.collider.physics_material_override:
			drag = clampf(ground.collider.physics_material_override.friction,0.15,1.0)
		e.vel = slide.move_toward(Vector3.ZERO,dt*9.81*drag)*0.91+n*speed*e.bounce
		e.spin *= 0.55
		if speed<1.6:
			e.vel = e.vel.slide(n)
			var along = obj.quaternion*e.axis
			var tangent = along.slide(n).normalized()
			if tangent.length()>0.5:
				obj.quaternion = (Quaternion(along,tangent)*obj.quaternion).normalized()
			if e.vel.length()<0.22 and (n.y>0.81 or (e.age>3 and n.y>0.62)):
				e.vel = Vector3.ZERO
				e.resting = true
				e.check = e.age+0.6
	elif q.y<e.base-25 or e.age>10:
		obj.visible = false
		e.resting = true
		e.check = INF
		return
	else:
		obj.quaternion = (Quaternion(e.rotation_axis,e.spin*dt)*obj.quaternion).normalized()
	obj.global_position = q-obj.quaternion*e.center

func _restore(id):
	if not effects.has(id):
		return
	for i in range(effects[id].size()-1,-1,-1):
		var e = effects[id][i]
		if i==0 and is_instance_valid(e.sk) and e.sk.position.is_equal_approx(e.local_rest+e.shift):
			e.sk.position = e.local_rest
		if is_instance_valid(e.body) and e.body.mesh == e.replace:
			e.body.mesh = e.original
		if is_instance_valid(e.body) and e.layer and e.body.material_overlay==e.layer:
			e.body.material_overlay = e.previous_layer
		if is_instance_valid(e.parts):
			e.parts.queue_free()
	effects.erase(id)

func _world(sk,idx):
	return sk.global_transform * sk.get_bone_global_pose(idx).origin

var tissue_shader: Shader
func _material(wet):
	if tissue_shader == null:
		tissue_shader = Shader.new()
		tissue_shader.code = """
shader_type spatial;
render_mode cull_disabled;
uniform float moisture;
varying vec3 pos;
float grit(vec3 p){
	p = fract(p*0.1031);
	p += dot(p,p.yzx+33.33);
	return fract((p.x+p.y)*p.z);
}
float grain(vec3 p){
	vec3 f = fract(p);
	vec3 i = floor(p);
	f = f*f*(3.0-2.0*f);
	return mix(mix(mix(grit(i),grit(i+vec3(1,0,0)),f.x),
	mix(grit(i+vec3(0,1,0)),grit(i+vec3(1,1,0)),f.x),f.y),
	mix(mix(grit(i+vec3(0,0,1)),grit(i+vec3(1,0,1)),f.x),
	mix(grit(i+vec3(0,1,1)),grit(i+vec3(1,1,1)),f.x),f.y),f.z);
}
void vertex(){pos=VERTEX;}
void fragment(){
	float veins = grain(pos*vec3(117.0,29.0,145.0));
	float detail = grain(pos*290.0);
	float patches = grain(pos*32.0);
	float h = veins*0.55+detail*0.18+patches*0.27;
	ALBEDO = pow(COLOR.rgb,vec3(2.2))*(0.62+0.78*h);
	ROUGHNESS = clamp(0.83-moisture*0.34-h*0.23-patches*0.13,0.27,0.74);
	vec3 n = FRONT_FACING ? NORMAL : -NORMAL;
	vec3 dx = dFdx(VERTEX), dy = dFdy(VERTEX);
	vec3 grad = cross(dy,n)*dFdx(h)+cross(n,dx)*dFdy(h);
	NORMAL = normalize(n-0.0012*grad/max(abs(dot(dx,cross(dy,n))),0.000001));
}
"""
	var mat = ShaderMaterial.new()
	mat.shader = tissue_shader
	mat.set_shader_parameter("moisture",wet)
	return mat

# Use the spare alpha channel of opaque uniforms for a local absorption mask.
# Original albedo, lighting and game overlays remain in the base pass.
var cloth_shader: Shader
func _cloth(texture_map, strength):
	if cloth_shader == null:
		cloth_shader = Shader.new()
		cloth_shader.code = """
shader_type spatial;
render_mode blend_mix, depth_draw_never;
uniform sampler2D uniform_map : source_color, filter_linear_mipmap, repeat_enable;
uniform float strength;
uniform float progress = 0.0;
void fragment() {
	vec3 weave = texture(uniform_map, UV).rgb;
	float lightness = dot(weave,vec3(0.299,0.587,0.114));
	float mask = 1.0-COLOR.a;
	float mottling = (lightness-0.18)*0.11+0.026*sin(UV.x*721.0)*sin(UV.y*613.0);
	float wet = smoothstep(0.43-0.31*progress,0.94-0.21*progress,mask+mottling);
	float core = smoothstep(0.55,0.95,mask);
	// Reduce white bleed-through on bright cloth while retaining the pattern.
	float pale = smoothstep(0.12,0.62,lightness);
	vec3 dye = mix(vec3(0.158,0.010,0.006),vec3(0.086,0.003,0.002),core);
	ALBEDO = dye*(0.52+0.65*sqrt(lightness));
	ROUGHNESS = mix(0.87,0.53,core*(1.0-0.55*progress));
	float coverage = strength*wet*(0.78+0.22*core)*smoothstep(0.0,0.18,mask);
	ALPHA = 1.0-pow(1.0-clamp(coverage,0.0,1.0),1.0+2.6*pale);
}
"""
	var layer = ShaderMaterial.new()
	layer.shader = cloth_shader
	layer.set_shader_parameter("uniform_map",texture_map)
	layer.set_shader_parameter("strength",strength)
	return layer

# UV splits can leave open arcs between triangles with different vertex IDs.
# Back the rim with a recessed, tapered sleeve fitted to the median girth.
func _backing(st, edges, center, depth, radius, phase):
	var sizes = []
	for pair in edges:
		var offset = pair[0]-center
		sizes.append(Vector2(offset.x,offset.z).length())
	sizes.sort()
	var width = clampf(sizes[sizes.size()/2],radius*0.58,radius*1.12)
	var rings = []
	for k in 3:
		var ring = []
		for i in 20:
			var a = TAU*i/20.0
			var wave = sin(3.0*a+phase)*0.064+cos(7.0*a)*0.032
			var side = Vector3(cos(a),0,sin(a))*width*(1.0+wave)
			ring.append(center+side*[0.43,0.93,0.79][k]-depth*([0.08,0.19,0.64][k]+wave))
		rings.append(ring)
	for i in 20:
		var j = (i+1)%20
		st.set_color(Color("4a100d"))
		for point in [center-depth*0.14,rings[0][i],rings[0][j]]:
			st.add_vertex(point)
		for k in 2:
			st.set_color(Color("400d0a") if k==0 else Color("280b09"))
			var a = rings[k]
			var b = rings[k+1]
			for point in [a[i],a[j],b[i],b[i],a[j],b[j]]:
				st.add_vertex(point)

func _wound(parent, radius, sign_y, seed_value, edges, joint=false):
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var center := Vector3.ZERO
	for pair in edges:
		center += pair[0]+pair[1]
	center /= 2.0*edges.size()
	var depth = Vector3.UP*sign_y*radius
	# Keep the fill near the local rim even if one connected edge is dense.
	center.y = clampf(center.y,-radius*0.28,radius*0.28)
	var fray = _percent("fray_percent",65)*0.01
	var phase = float(seed_value%127)*0.71
	if joint:
		_backing(st,edges,center,depth,radius,phase)
	var threads = 0
	for pair in edges:
		var a = pair[0]
		var b = pair[1]
		var inner := []
		for v in pair:
			var noise = sin(v.x/radius*11.0+seed_value%23)*cos(v.z/radius*9.0)
			inner.append(center.lerp(v,0.73+noise*0.065)+depth*(0.045+noise*0.115))
		var c = inner[0]
		var d = inner[1]
		var mid = center-depth*0.18
		var m = mid.lerp(c,0.48)+depth*0.05*sin(c.x*51.0)
		var n = mid.lerp(d,0.48)+depth*0.05*sin(d.x*51.0)
		for v in [a,b,c,b,d,c,c,d,m,d,n,m,m,n,mid]:
			var edge = v==a or v==b
			var tone = 0.5+0.5*sin((v.x+v.z)*26.0/radius)
			st.set_color(Color("33100e") if edge else Color("480e0b").lerp(Color("902c21"),tone))
			st.add_vertex(v)
		# Fold a narrow, irregular rim inward from the actual garment edge.
		var fold = depth*(0.04+0.065*abs(sin(a.z*58.0)))
		for v in [a,b,a.lerp(c,0.42)+fold,b,b.lerp(d,0.42)+fold,a.lerp(c,0.42)+fold]:
			st.set_color(Color("482a21") if v==a or v==b else Color("240e09"))
			st.add_vertex(v)
		var wear = sin(phase+33.0*a.x/radius+19.0*a.z/radius)
		if threads<18 and wear>1.0-fray and a.distance_to(b)>0.002:
			var root = a.lerp(b,0.42)
			var tip = root.lerp(center,0.12)+depth*fray*(0.08+0.16*wear)
			var strand = (b-a).normalized()*minf(0.004,radius*0.04)
			for v in [root-strand,root+strand,tip]:
				st.set_color(Color("56382b") if v!=tip else Color("987759"))
				st.add_vertex(v)
			threads+=1
		if abs(sin(a.x/radius*47.0))>0.94:
			for v in [c,d,c.lerp(center,0.38)+depth*0.29]:
				st.set_color(Color("581412"))
				st.add_vertex(v)
	st.generate_normals()
	var node := MeshInstance3D.new()
	node.mesh = st.commit()
	node.material_override = _material(0.37)
	parent.add_child(node)

var rng := RandomNumberGenerator.new()
const EXTRA = [
	["LeftWrist"], ["RightWrist"], ["LeftAnkle"], ["RightAnkle"],
	["LeftUpperLeg","RightUpperLeg"], ["LeftLowerLeg","RightLowerLeg"],
	["LeftLowerArm","RightUpperLeg"], ["RightLowerArm","LeftUpperLeg"],
	["Neck"], ["Spine"]
]

func _plan(hit,sk):
	var roll = rng.randf()
	if hit.kind=="fpv":
		return EXTRA[rng.randi_range(0,3)]
	var category = _category(hit,roll)
	if category=="torso": return EXTRA[9]
	if category=="head": return EXTRA[8]
	if category=="multi": return EXTRA[rng.randi_range(4,7)]
	if category=="ordinary" and roll<0.24:
		return EXTRA[rng.randi_range(0,3)]
	var choices = ["LeftLowerLeg","RightLowerLeg","LeftLowerArm","RightLowerArm"]
	if hit.chance>0.54:
		choices.append_array(["LeftUpperLeg","RightUpperLeg","LeftUpperArm","RightUpperArm"])
	var best = choices[0]
	var score = INF
	for bone in choices:
		var b = sk.find_bone(bone)
		if b>=0:
			var distance = _world(sk,b).distance_to(hit.origin)+rng.randf_range(0,0.24)
			if distance<score:
				score = distance
				best = bone
	return [best]

func _folds(parent, radius):
	var st = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for loop in range(3):
		var last = []
		for i in range(25):
			var t = i/24.0
			var angle = TAU*t
			var p = Vector3((loop-1)*0.43+0.29*sin(angle),0.17+sin(PI*t)*(0.58+loop*0.19),0.22*cos(angle)+0.13*sin(angle*2.0))*radius
			var tangent = Vector3(0.58*cos(angle),(0.58+loop*0.19)*cos(PI*t),-0.44*sin(angle)+0.52*cos(angle*2.0)).normalized()
			var normal = tangent.cross(Vector3.FORWARD).normalized()
			var row = []
			for j in 9:
				var a = TAU*j/9
				row.append(p+(normal*cos(a)+tangent.cross(normal)*sin(a))*radius*0.105)
			if i:
				for j in 9:
					var k = (j+1)%9
					for v in [last[j],row[j],row[k],last[j],row[k],last[k]]:
						st.set_color(Color("4a1313").lerp(Color("984e41"),0.48+0.32*sin(v.y*72+v.x*45)))
						st.add_vertex(v)
			last = row
	st.generate_normals()
	var node = MeshInstance3D.new()
	node.mesh = st.commit()
	node.material_override = _material(0.91)
	parent.add_child(node)

func _apply(id,unit):
	var sk = api.find_soldier_skeleton(unit)
	if not sk or not sk.is_visible_in_tree():
		return
	var plan = _plan(selected[id],sk)
	_build(id,unit,sk,plan)

func _build(id,unit,sk,plan):
	effects[id] = []
	for variant in plan:
		_cut(id,unit,sk,variant)
	if effects[id].is_empty():
		api.log_info("unsupported rig or cut "+str([unit.name,plan,sk.get_path()]))

# Bind the cut edge and the cap to the same bone. Otherwise a blended
# pelvis/knee vertex can pull a long spike out of the rim as the pose changes.
func _trim(i, p, axis, radius, verts, weights, bones, stride, bind, to_mesh):
	var height = axis.dot(p)
	var radial = p-axis*height
	if radial.length()>radius*1.95 or abs(height)>radius*1.45: return p
	var limit = radius*(0.12+0.055*sin(radial.x*71.0+radial.z*49.0))
	var fixed = radial.limit_length(radius*1.25)+axis*clampf(height,-limit,limit)
	verts[i] = to_mesh*fixed
	for j in stride:
		weights[i*stride+j] = 1.0 if j==0 else 0.0
		bones[i*stride+j] = bind
	return fixed

func _cut(id,unit,sk,variant):
	var body = sk.find_child("Body",true,false)
	if not body or not body.skin or not body.mesh or body.mesh.get_surface_count()!=1:
		return
	var skin = body.skin
	var hit = selected[id]
	var wrist = variant.ends_with("Wrist")
	var ankle = variant.ends_with("Ankle")
	var torso = variant=="Spine"
	var head = variant=="Neck"
	var bone_name = variant.replace("Wrist","LowerArm").replace("Ankle","LowerLeg")
	var idx = sk.find_bone(bone_name)
	if idx < 0 or sk.get_bone_children(idx).is_empty():
		return
	var tip = sk.get_bone_children(idx)[0]
	var start = _world(sk,idx)
	var axis = _world(sk,tip)-start
	var length = axis.length()
	if length < 0.01:
		return
	axis = axis.normalized()
	var fraction = rng.randf_range(0.25,0.53)
	if wrist or ankle:
		fraction = 0.91
	elif head:
		fraction = 0.48
	elif torso:
		fraction = 0.22
	var cut = start+axis*length*fraction
	if torso:
		axis = -axis
	var a = body.mesh.surface_get_arrays(0)
	var verts = a[Mesh.ARRAY_VERTEX]
	var weights = a[Mesh.ARRAY_WEIGHTS]
	var bones = a[Mesh.ARRAY_BONES]
	if bones == null:
		return
	var stride = int(len(bones)/len(verts))
	var transforms := []
	var use := []
	var distal := []
	var bind = -1
	var joint = variant.ends_with("UpperLeg") or variant.ends_with("UpperArm")
	for i in skin.get_bind_count():
		var bone = sk.find_bone(skin.get_bind_name(i)) if skin.get_bind_name(i)!=&"" else skin.get_bind_bone(i)
		if bone < 0:
			return
		if bone==idx: bind=i
		var ancestor = bone
		while ancestor >= 0 and ancestor != idx:
			ancestor = sk.get_bone_parent(ancestor)
		distal.append(ancestor==idx and bone!=idx)
		use.append(ancestor != idx or bone==idx if torso else ancestor == idx)
		transforms.append(sk.global_transform*sk.get_bone_global_pose(bone)*skin.get_bind_pose(i))
	var local := PackedVector3Array()
	local.resize(len(verts))
	var eligible := PackedByteArray()
	eligible.resize(len(verts))
	for i in len(verts):
		var k = i*stride
		var amount = 0.0
		var beyond = 0.0
		for j in stride:
			if weights[k+j]>0 and use[bones[k+j]]:
				amount += weights[k+j]
				if joint and distal[bones[k+j]]: beyond += weights[k+j]
		if amount < (0.12 if joint else 0.001) and not torso:
			continue
		var v := Vector3.ZERO
		for j in stride:
			if weights[k+j]>0:
				v += (transforms[bones[k+j]]*verts[i])*weights[k+j]
		local[i] = v-cut
		# A folded knee or elbow can put distal bones behind the cut plane.
		var edge = length*0.032*sin(local[i].x*63.0+local[i].z*31.0)
		if joint:
			if beyond>=0.45 or (amount>=0.48 and axis.dot(local[i])>edge):
				eligible[i] = 1
		elif amount>0.005 and axis.dot(local[i])>edge:
			eligible[i] = 1
	var indices = a[Mesh.ARRAY_INDEX]
	if indices == null or indices.is_empty():
		indices = range(len(verts))
	var keep := PackedInt32Array()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var uv = a[Mesh.ARRAY_TEX_UV]
	var original = body.mesh
	var material = body.get_active_material(0)
	var layer = null
	var stains := PackedColorArray()
	var strength = _absorption()
	var texture_map = null
	if material is StandardMaterial3D and material.transparency==BaseMaterial3D.TRANSPARENCY_DISABLED and not material.vertex_color_use_as_albedo:
		texture_map = material.albedo_texture
	elif material is ShaderMaterial and material.shader and material.get_shader_parameter("albedo_tex") is Texture2D and not "COLOR" in material.shader.code:
		texture_map = material.get_shader_parameter("albedo_tex")
	var previous_layer = body.material_overlay
	var available = previous_layer==null or (not effects[id].is_empty() and previous_layer==effects[id].back().layer)
	if texture_map and available:
		layer = _cloth(texture_map,strength)
		if a[Mesh.ARRAY_COLOR]!=null:
			stains = a[Mesh.ARRAY_COLOR].duplicate()
		else:
			stains.resize(len(verts))
			stains.fill(Color.WHITE)
		var paired = not effects[id].is_empty() and effects[id].back().layer!=null
		var reach = clampf(length*0.80,0.14,0.34)
		var phase = float(id%173)*0.37
		for i in len(verts):
			var alpha = stains[i].a if paired else 1.0
			if local[i]!=Vector3.ZERO:
				var pos = verts[i]
				var grain = sin(pos.x*67.0+pos.z*43.0)*cos(pos.y*89.0+phase)
				var radial = local[i].slide(axis).length()
				var d = (abs(axis.dot(local[i]))+0.16*radial)/reach
				alpha = minf(alpha,clampf(d+0.075*grain,0,1))
			stains[i].a = alpha
		a[Mesh.ARRAY_COLOR] = stains
	var boundary := {}
	var count = 0
	var crown = -INF
	if head:
		for v in local:
			crown = maxf(crown,axis.dot(v))
	var detached = 0
	for k in range(0,len(indices),3):
		var x = indices[k]
		var y = indices[k+1]
		var z = indices[k+2]
		if eligible[x]+eligible[y]+eligible[z] >= 2 and local[x]!=Vector3.ZERO and local[y]!=Vector3.ZERO and local[z]!=Vector3.ZERO:
			for pair in [[x,y],[y,z],[z,x]]:
				var key = Vector2i(mini(pair[0],pair[1]),maxi(pair[0],pair[1]))
				if not boundary.erase(key):
					boundary[key] = true
			count += 1
			if head and axis.dot((local[x]+local[y]+local[z])/3.0)<crown*0.62:
				continue
			detached += 1
			for i in [x,y,z]:
				if uv!=null:
					st.set_uv(uv[i])
				if not stains.is_empty(): st.set_color(stains[i])
				st.add_vertex(local[i])
		else:
			keep.append(x)
			keep.append(y)
			keep.append(z)
	if count < 10 or detached==0:
		return
	var radius = length*0.21
	if torso: radius = 0.16
	elif head: radius = 0.075
	elif wrist: radius = 0.044
	elif ankle: radius = 0.061
	var seam := []
	var detached_seam := []
	var rim := {}
	var inv = Quaternion(Vector3.UP,axis).inverse()
	var to_mesh = Transform3D.IDENTITY
	var lock_rim = joint and bind>=0 and abs(transforms[bind].basis.determinant())>1e-12
	if lock_rim:
		to_mesh = transforms[bind].affine_inverse()*Transform3D(Basis.IDENTITY,cut)
	for k in range(0,keep.size(),3):
		var x = keep[k]
		var y = keep[k+1]
		var z = keep[k+2]
		if not (eligible[x] or eligible[y] or eligible[z]):
			continue
		if lock_rim:
			for i in [x,y,z]:
				if eligible[i] and not rim.has(i):
					rim[i] = inv*_trim(i,local[i],axis,radius,verts,weights,bones,stride,bind,to_mesh)
		for pair in [[x,y],[y,z],[z,x]]:
			if boundary.has(Vector2i(mini(pair[0],pair[1]),maxi(pair[0],pair[1]))):
				var u = inv*local[pair[0]]
				var v = inv*local[pair[1]]
				# Exclude remote clothing islands and long bridges from the cap.
				if not torso and not head:
					var bound = maxf(radius*1.95,0.10)
					if maxf(u.length(),v.length())>bound or abs(u.y)>radius or abs(v.y)>radius: continue
					if u.distance_to(v)>radius*1.5: continue
				if u.distance_squared_to(v)<0.00000001: continue
				detached_seam.append([u,v])
				if lock_rim:
					for i in pair:
						if not rim.has(i):
							rim[i] = inv*_trim(i,local[i],axis,radius,verts,weights,bones,stride,bind,to_mesh)
					u = rim[pair[0]]
					v = rim[pair[1]]
				seam.append([u,v])
	if seam.size()<3:
		return
	a[Mesh.ARRAY_VERTEX] = verts
	a[Mesh.ARRAY_WEIGHTS] = weights
	a[Mesh.ARRAY_BONES] = bones
	a[Mesh.ARRAY_INDEX] = keep
	var replace := ArrayMesh.new()
	replace.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,a,[],{},original.surface_get_format(0) & 0x0ffff000)
	if replace.get_surface_count()==0:
		return
	replace.surface_set_material(0,material)
	var parts := Node3D.new()
	add_child(parts)
	parts.global_position = cut
	var limb := MeshInstance3D.new()
	st.generate_normals()
	limb.mesh = st.commit()
	limb.material_override = material
	limb.material_overlay = layer
	parts.add_child(limb)
	var cap := Node3D.new()
	parts.add_child(cap)
	cap.quaternion = Quaternion(Vector3.UP,axis)
	var other := Node3D.new()
	limb.add_child(other)
	other.quaternion = cap.quaternion
	_wound(cap,radius,1,id,seam,joint)
	if not head:
		_wound(other,radius,-1,id+1,detached_seam,joint)
	if torso:
		_folds(cap,radius)
	var side = Vector3(axis.z,0,-axis.x).normalized()
	if side.length()<0.1:
		side = Vector3.RIGHT
	var away = start-hit.origin
	away.y = 0
	var heading = (away.normalized()+side*rng.randf_range(-0.56,0.56)).normalized()
	if heading.length()<0.1:
		heading = side
	var mass_factor = 0.64 if torso else (1.15 if head or wrist or ankle else 1.0)
	var impulse = mass_factor*(0.68+0.62*hit.chance)
	var velocity = heading*rng.randf_range(2.4,3.8)*impulse+Vector3.UP*rng.randf_range(2.5,4.2)*impulse
	if head:
		limb.visible = unit.get("helmet_off")!=true
	var spin_axis = (heading.cross(Vector3.UP)+Vector3.UP*rng.randf_range(-0.55,0.55)).normalized()
	var part = {"center":limb.mesh.get_aabb().get_center(),"head":head,"axis":axis,"age":0.0,"resting":false,"check":0.0,"base":unit.global_position.y,"vel":velocity,"rotation_axis":spin_axis,"spin":rng.randf_range(4.0,9.0)*mass_factor,"bounce":0.31 if head else 0.17,"torso":torso,"limb":limb,"radius":radius,"fraction":fraction,"sk":sk,"idx":idx,"tip":tip,"cap":cap,"body":body,"original":original,"replace":replace,"parts":parts}
	var pose = (sk.global_basis*sk.get_bone_global_pose(idx).basis).orthonormalized()
	part.merge({"rim_basis":pose.inverse()*cap.basis,"strength":strength,"previous_layer":previous_layer,"layer":layer,"elapsed":0.0,"local_rest":sk.position,"shift":Vector3.ZERO,"next_contact":0.65,"last_root":Vector3.INF})
	effects[id].append(part)
	body.mesh = replace
	if layer: body.material_overlay = layer
	api.log_info("split "+str([unit.name,hit.kind,variant,count,fraction]))
