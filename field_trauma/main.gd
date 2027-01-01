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
	# Crews and reinforcements can enter the scene before the API roster.
	if "dead" in node and "downed" in node and "revive_due" in node and "being_dragged" in node:
		_track(node)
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

func _shell_core(hit):
	return hit.kind=="shell.gd" and hit.distance<1.35*_radius_scale()

# Mutually exclusive outcomes. Keep unused probability for a single limb.
func _category(hit, roll):
	if not _shell_core(hit) and (not hit.kind in HEAVY or hit.chance<=0.52):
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
	_slider("fray_percent","Потрёпанность ткани (%)","Выраженность обрывков ткани по краю.",65)
	_slider("fabric_percent","Кровь на ткани (%)","Интенсивность на новых телах и отделённых частях. 0 отключает также повреждения жилета и бока.",85)
	_slider("vest_percent","Жилет и бок (%)","Шанс дополнительного повреждения при близком взрыве, если туловище осталось целым.",55)
	_slider("tear_percent","Надрывы рукавов и воротника (%)","Шанс дополнительного разрыва на погибшем бойце. Требуется кровь на ткани.",50)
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

func _process(delta):
	clock += delta
	timer += delta
	if (timer < 0.07 and hits.is_empty()) or api == null:
		return
	timer = 0.0
	if api.is_online_mp():
		_clear()
		return
	for unit in api.get_soldiers():
		_track(unit)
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
			_sync_mesh(id,unit)
			for e in effects[id]:
				if e.head and unit.get("helmet_off")==true and is_instance_valid(e.limb):
					e.limb.visible = false
				if is_instance_valid(e.sk):
					var at = _world(e.sk,e.idx)
					var axis = _world(e.sk,e.tip)-at
					e.cap.global_position = at+axis*e.fraction
					if axis.length()>0.001:
						var pose = (e.sk.global_basis*e.sk.get_bone_global_pose(e.idx).basis).orthonormalized()
						e.cap.global_basis = pose*e.rim_basis
			_update_fabric(effects[id])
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
		var floor_hit = _surface(space,point+Vector3.UP*0.42,point-Vector3.UP*0.95)
		if floor_hit.is_empty() or floor_hit.normal.y<0.48: continue
		heights.append(floor_hit.position.y+0.12-point.y)
	if heights.size()>=3 and e.sk.position.is_equal_approx(e.local_rest+e.shift):
		heights.sort()
		var delta_y = heights[heights.size()/2]
		# Only descend farther on consistent support, never through a ledge.
		var lower = minf(-0.28,(e.sk.get_parent_node_3d().global_basis*e.shift).y)
		if heights.back() < -0.025 and heights.back()-heights.front()<0.18:
			lower = -0.48
			delta_y = maxf(delta_y,heights.back())
		if abs(delta_y)>0.025:
			var parent_basis = e.sk.get_parent_node_3d().global_basis
			var total = clampf((parent_basis*e.shift).y+delta_y,lower,0.18)
			total = move_toward((parent_basis*e.shift).y,total,0.085)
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

# A short contact smear, owned and cleaned up with the detached part.
func _smear(e, ground, slide):
	if e.head or e.torso or e.marks>=3 or slide.length()<0.35: return
	var p = ground.position
	if e.marks>0 and p.distance_to(e.last_mark)<0.11: return
	var n = ground.normal
	var dir = slide.normalized()
	var side = n.cross(dir)
	var width = clampf(e.radius*0.47,0.018,0.05)/(1.0+e.marks*0.35)
	var span = minf(0.13,slide.length()*0.033+width)
	var st = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 12:
		st.set_color(Color(0.23,0.028,0.018,0.7))
		st.add_vertex(Vector3.ZERO)
		st.set_color(Color(0.24,0.035,0.022,0.0))
		for j in [i,i+1]:
			var a = TAU*j/12.0
			st.add_vertex(dir*span*cos(a)+side*width*sin(a)*(1.0+0.16*sin(a*5.0)))
	st.generate_normals()
	var mark = MeshInstance3D.new()
	mark.mesh = st.commit()
	var mat = StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mark.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mark.material_override = mat
	e.parts.add_child(mark)
	mark.global_position = p+n*0.005
	e.last_mark = p
	e.marks+=1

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
		e.air_start = e.age
		e.next_contact = e.age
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
		_smear(e,ground,slide)
		if speed<1.6 and e.age<3.0:
			slide += _inward(ground)*dt*7.0
		var drag = 0.46
		if ground.collider is StaticBody3D and ground.collider.physics_material_override:
			drag = clampf(ground.collider.physics_material_override.friction,0.15,1.0)
		# Friction acts along the surface. Scale rolling losses by elapsed
		# time so the same slide settles similarly at 30 and 60 physics Hz.
		var damping = exp(-dt*(2.2+1.35*drag))
		e.vel = slide.move_toward(Vector3.ZERO,dt*9.81*drag*n.y)*damping+n*speed*e.bounce
		e.spin *= exp(-dt*18.0)
		if speed<1.6:
			e.vel = e.vel.slide(n)
			var along = obj.quaternion*e.axis
			var tangent = along.slide(n).normalized()
			if tangent.length()<0.5:
				tangent = (obj.quaternion*e.rotation_axis).slide(n).normalized()
			if tangent.length()<0.5:
				tangent = n.cross(Vector3.RIGHT if absf(n.x)<0.9 else Vector3.FORWARD).normalized()
			var aligned = absf(along.dot(n))<0.04
			if not aligned and tangent.length()>0.5:
				var goal = (Quaternion(along,tangent)*obj.quaternion).normalized()
				obj.quaternion = obj.quaternion.slerp(goal,1.0-exp(-dt*18.0)).normalized()
			if aligned and e.vel.length()<0.22 and (n.y>0.81 or (e.age>3 and n.y>0.62)):
				e.vel = Vector3.ZERO
				e.resting = true
				e.check = e.age+0.6
	elif q.y<e.base-25 or e.age-e.get("air_start",0.0)>10:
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
		if e.has("fabric") and is_instance_valid(e.body) and e.body.material_overlay==e.fabric:
			e.body.material_overlay=e.previous_overlay
		if is_instance_valid(e.body) and e.body.mesh == e.replace:
			e.body.mesh = e.original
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
	float ridge = grain(pos*vec3(240.0,46.0,210.0)+vec3(patches*3.0));
	float h = veins*0.38+detail*0.14+patches*0.29+ridge*0.19;
	float fiber = smoothstep(0.65,0.87,ridge)*smoothstep(0.42,0.72,veins);
	float cavity = smoothstep(0.26,0.65,h);
	ALBEDO = pow(COLOR.rgb,vec3(2.2))*mix(vec3(0.34,0.24,0.30),vec3(1.48,1.18,1.02),cavity);
	ALBEDO = mix(ALBEDO,vec3(0.46,0.19,0.105),fiber*0.46*moisture);
	ROUGHNESS = clamp(0.94-moisture*0.42-cavity*0.38-detail*0.14,0.24,0.8);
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
	var segments = []
	for pair in edges:
		var steps = clampi(ceili(pair[0].distance_to(pair[1])/maxf(0.012,radius*0.28)),1,10)
		for j in steps:
			segments.append([pair[0].lerp(pair[1],float(j)/steps),pair[0].lerp(pair[1],float(j+1)/steps)])
	for pair in segments:
		var a = pair[0]
		var b = pair[1]
		var inner := []
		for v in pair:
			var noise = sin(v.x/radius*11.0+seed_value%23)*cos(v.z/radius*9.0)
			inner.append(center.lerp(v,0.78+noise*0.079)+depth*(0.015+noise*0.079))
		var c = inner[0]
		var d = inner[1]
		var mid = center-depth*0.15+Vector3(sin(phase),0,cos(phase))*radius*0.12
		var m = mid.lerp(c,0.48)+depth*0.058*sin(c.x*51.0)
		var n = mid.lerp(d,0.48)+depth*0.058*sin(d.x*51.0)
		var u = mid.lerp(m,0.41)+depth*0.055*sin(m.z*112.0+phase)
		var w = mid.lerp(n,0.41)+depth*0.055*sin(n.z*112.0+phase)
		for v in [a,b,c,b,d,c,c,d,m,d,n,m,m,n,u,n,w,u,u,w,mid]:
			var edge = v==a or v==b
			var tone = 0.18 if v==mid or v==u or v==w else 0.46+0.22*sin((v.x+v.z)*8.0/radius)+0.13*cos(v.z*17.0/radius)
			st.set_color(Color("33100e") if edge else Color("480e0b").lerp(Color("902c21"),tone))
			st.add_vertex(v)
		# Fold a narrow, irregular rim inward from the actual garment edge.
		var fold = depth*(0.032+0.085*abs(sin(a.z*58.0+phase)))
		var fold_b = depth*(0.032+0.085*abs(sin(b.z*58.0+phase)))
		for v in [a,b,a.lerp(c,0.42)+fold,b,b.lerp(d,0.42)+fold_b,a.lerp(c,0.42)+fold]:
			st.set_color(Color("482a21") if v==a or v==b else Color("240e09"))
			st.add_vertex(v)
		var wear = sin(phase+33.0*a.x/radius+19.0*a.z/radius)
		if threads<18 and wear>1.0-fray and a.distance_to(b)>0.002:
			var root = a.lerp(b,0.42)
			var tip = root.lerp(center,0.12)+depth*fray*(0.035+0.065*wear)
			var strand = (b-a).normalized()*minf(a.distance_to(b)*0.36,radius*0.045)
			tip = root+(tip-root).limit_length(strand.length()*2.2)
			var end = tip+strand*0.85
			for v in [root-strand,root+strand,tip,root+strand,end,tip]:
				st.set_color(Color("56382b") if v!=tip else Color("987759"))
				st.add_vertex(v)
			threads+=1
	# Give adjacent fill triangles a continuous normal field at shared positions.
	st.generate_normals()
	var data = st.commit_to_arrays()
	var normals = data[Mesh.ARRAY_NORMAL]
	var points = data[Mesh.ARRAY_VERTEX]
	for i in points.size():
		var radial = (points[i]-center).slide(Vector3.UP)/radius
		var normal = (Vector3.UP*sign_y+radial*0.55).normalized()
		if normals[i].dot(normal)<0.0: normal = -normal
		normals[i] = normals[i].lerp(normal,0.82).normalized()
	data[Mesh.ARRAY_NORMAL] = normals
	var node := MeshInstance3D.new()
	node.mesh = ArrayMesh.new()
	node.mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,data)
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
	if _shell_core(hit) and category in ["torso","multi","head"]:
		var side = "Left" if rng.randf()<0.5 else "Right"
		var opposite = "Right" if side=="Left" else "Left"
		var cuts = []
		if category=="multi" or _percent("multi_percent",43)>rng.randf()*100.0:
			cuts.append(side+"UpperArm")
			cuts.append(opposite+"LowerArm")
			# Keep both leg caps on the original rig or detach the lower body as one.
			if category!="torso":
				cuts.append(opposite+"UpperLeg")
				if category=="multi": cuts.append(side+"LowerLeg")
		if category=="head": cuts.append("Neck")
		if category=="torso": cuts.append("Spine")
		return cuts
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
	var hit=selected[id]
	if not hit.has("plan"):
		hit.plan=_plan(hit,sk)
		hit.cut_state=rng.state
	var plan=hit.plan
	_build(id,unit,sk,plan)

# Defilade can swap the skin after death. Blood-only copies often
# retain the cut topology. Never cut them a second time.
func _sync_mesh(id,unit):
	var group=effects[id]
	if group.is_empty(): return
	var first=group[0]
	var last=group.back()
	if not is_instance_valid(first.body) or not is_instance_valid(first.sk): return
	var current=first.body.mesh
	if current==last.replace or not current or current.get_surface_count()!=1: return
	if current is ArrayMesh and current.surface_get_array_len(0)==last.replace.surface_get_array_len(0) and current.surface_get_array_index_len(0)==last.replace.surface_get_array_index_len(0):
		last.replace=current
		return
	var hit=selected[id]
	if not hit.has("cut_state") or hit.get("repairs",0)>=2: return
	hit.repairs=hit.get("repairs",0)+1
	# Rebuild the new body's seam only. Keep the original flying parts,
	# their contact marks and the same random choices.
	var saved=rng.state
	rng.state=hit.cut_state
	var previous_layer=first.body.material_overlay
	if first.has("fabric") and previous_layer==first.fabric:
		first.body.material_overlay=first.previous_overlay
	_build(id,unit,first.sk,hit.plan)
	rng.state=saved
	var rebuilt=effects[id]
	if rebuilt.size()!=group.size():
		_restore(id)
		effects[id]=group
		first.body.material_overlay=previous_layer
		return
	for i in group.size():
		var old=group[i]
		var fresh=rebuilt[i]
		fresh.cap.reparent(old.parts,true)
		old.cap.queue_free()
		fresh.parts.queue_free()
		for key in ["cap","original","replace","rim_basis","idx","tip","fraction"]:
			old[key]=fresh[key]
	for key in ["fabric","previous_overlay","rig","tear","head_mask"]:
		if rebuilt[0].has(key): first[key]=rebuilt[0][key]
		else: first.erase(key)
	for key in ["last_frame","last_anchors","last_tear","last_guard"]:
		first.erase(key)
	effects[id]=group
	api.log_info("Restored cuts after skin change: "+str(unit.name))

func _alternate_section(variant):
	if variant.ends_with("UpperLeg") or variant.ends_with("UpperArm"):
		return variant.replace("Upper","Lower")
	if variant.ends_with("LowerArm"): return variant.replace("LowerArm","Wrist")
	if variant.ends_with("LowerLeg"): return variant.replace("LowerLeg","Ankle")
	if variant.ends_with("Wrist"): return variant.replace("Wrist","LowerArm")
	if variant.ends_with("Ankle"): return variant.replace("Ankle","LowerLeg")
	return ""

func _build(id,unit,sk,plan):
	effects[id] = []
	for variant in plan:
		var before=effects[id].size()
		var state=rng.state
		_cut(id,unit,sk,variant)
		if effects[id].size()==before:
			# A folded joint may have no usable seam. Try one neighbouring
			# section on that limb only, never a different injury category.
			var fallback=_alternate_section(variant)
			if fallback!="" and not fallback in plan:
				rng.state=state
				_cut(id,unit,sk,fallback)
	if not effects[id].is_empty():
		_attach_fabric(id,effects[id])
	else:
		api.log_info("unsupported rig or cut "+str([unit.name,plan,sk.get_path()]))

# Bind the cut edge and the cap to the same bone. Otherwise a blended
# pelvis/knee vertex can pull a long spike out of the rim as the pose changes.
func _trim(i, p, axis, radius, verts, weights, bones, stride, bind, to_mesh):
	var height = axis.dot(p)
	var radial = p-axis*height
	if radial.length()>radius*1.95 or abs(height)>radius*1.45: return p
	var limit = radius*(0.12+0.055*sin(radial.x*71.0+radial.z*49.0))
	var fixed = radial.limit_length(radius*1.20)+axis*clampf(height,-limit,limit)
	verts[i] = to_mesh*fixed
	for j in stride:
		weights[i*stride+j] = 1.0 if j==0 else 0.0
		bones[i*stride+j] = bind
	return fixed

# A shared edge gets the same intersection on both sides. Interpolate the
# original vertex streams, including optional custom channels used by Defilade.
func _intersection(ctx, i, j):
	var key = Vector2i(mini(i,j),maxi(i,j))
	if ctx.cache.has(key): return ctx.cache[key]
	var da = ctx.distance[i]
	var db = ctx.distance[j]
	var t = clampf(da/(da-db),0.002,0.998) if abs(da-db)>0.00001 else 0.5
	var p = ctx.local[i].lerp(ctx.local[j],t)
	# Equipment and fabric can occupy different shells. Keep distant
	# intersections out of the soft rim on both halves of a cut.
	if ctx.limit>0.0:
		p = p.limit_length(ctx.limit)
	var index = ctx.local.size()
	ctx.cache[key] = index
	ctx.local.append(p)
	var a = ctx.arrays
	a[Mesh.ARRAY_VERTEX].append(ctx.inverse*p)
	for slot in [Mesh.ARRAY_NORMAL,Mesh.ARRAY_COLOR,Mesh.ARRAY_TEX_UV,Mesh.ARRAY_TEX_UV2]:
		var data = a[slot]
		if data!=null:
			var value = data[i].lerp(data[j],t)
			data.append(value.normalized() if slot==Mesh.ARRAY_NORMAL else value)
	for slot in [Mesh.ARRAY_TANGENT,Mesh.ARRAY_CUSTOM0,Mesh.ARRAY_CUSTOM1,Mesh.ARRAY_CUSTOM2,Mesh.ARRAY_CUSTOM3]:
		var data = a[slot]
		if data==null: continue
		var width = int(data.size()/index)
		for k in width:
			var x = data[i*width+k]
			var y = data[j*width+k]
			data.append(lerpf(x,y,t) if data is PackedFloat32Array and (slot!=Mesh.ARRAY_TANGENT or k<3) else (x if t<0.5 else y))
	for k in ctx.stride:
		a[Mesh.ARRAY_BONES].append(ctx.bind_index)
		a[Mesh.ARRAY_WEIGHTS].append(1.0 if k==0 else 0.0)
	return index

func _clip_face(ctx, tri, keep, st, seam):
	var inside = []
	var outside = []
	var cross_uv = []
	var cross_points = []
	for n in 3:
		var i = tri[n]
		var j = tri[(n+1)%3]
		if ctx.side[i]: outside.append(i)
		else: inside.append(i)
		if ctx.side[i]!=ctx.side[j]:
			var at = _intersection(ctx,i,j)
			inside.append(at)
			outside.append(at)
			cross_points.append(ctx.rotation*ctx.local[at])
			if ctx.arrays[Mesh.ARRAY_TEX_UV]!=null:
				cross_uv.append(ctx.arrays[Mesh.ARRAY_TEX_UV][at])
	if cross_points[0].distance_squared_to(cross_points[1])>0.0000001:
		seam.append(cross_points)
		if cross_uv.size()==2: ctx.fabric.append([cross_points,cross_uv])
	for n in range(1,inside.size()-1):
		keep.append(inside[0])
		keep.append(inside[n])
		keep.append(inside[n+1])
	if st==null: return
	var uv = ctx.arrays[Mesh.ARRAY_TEX_UV]
	for n in range(1,outside.size()-1):
		for i in [outside[0],outside[n],outside[n+1]]:
			if uv!=null: st.set_uv(uv[i])
			st.add_vertex(ctx.local[i])

# Fold short strips sampled along the real UV seam. No new skin weights.
func _cloth(parent, fabric, material, radius, phase, direction):
	var fray = _percent("fray_percent",65)*0.01
	if fray<=0 or not material: return
	var st = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var count = 0
	for entry in fabric:
		var a = entry[0][0]
		var b = entry[0][1]
		var width = a.distance_to(b)
		if width<0.004 or width>radius*0.9: continue
		var wave = sin(phase+atan2(a.z,a.x)*5.0+cos(a.z*58.0))
		if wave < -0.78: continue
		var grain = sin(a.x*161.0+a.z*143.0+phase)
		var size = minf(width*2.3,radius*0.47)*fray*(0.84+0.38*grain)
		var fold = (Vector3.UP*direction-a.slide(Vector3.UP).normalized()*0.12)*size
		var middle = a.lerp(b,0.5)+fold*(0.49+0.25*wave)
		var points = [a,b,a.lerp(b,0.09)+fold,b.lerp(a,0.10)+fold*(0.61-0.30*grain),middle]
		var u = entry[1][0]
		var v = entry[1][1]
		var offset = (v-u).orthogonal()*minf(size/width,0.45)
		var coords = [u,v,u+offset,v+offset,u.lerp(v,0.5)+offset*0.65]
		for i in [0,1,4,0,4,2,4,1,3,4,1,0,2,4,0,3,1,4]:
			st.set_uv(coords[i])
			st.add_vertex(points[i])
		count+=1
		if count>=64: break
	if count==0: return
	st.generate_normals()
	st.generate_tangents()
	var strip = MeshInstance3D.new()
	strip.mesh = st.commit()
	strip.material_override = material
	parent.add_child(strip)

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
	if head and sk.find_bone("Head")>=0: tip=sk.find_bone("Head")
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
		fraction = [0.29,0.51,0.44,0.38,0.6,0.32][id%6]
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
		distal.append(ancestor!=idx if torso else ancestor==idx and bone!=idx)
		use.append(ancestor != idx or bone==idx if torso else ancestor == idx)
		transforms.append(sk.global_transform*sk.get_bone_global_pose(bone)*skin.get_bind_pose(i))
	var local := PackedVector3Array()
	local.resize(len(verts))
	var distances := PackedFloat32Array()
	distances.resize(len(verts))
	var phase = float((id+idx*31)%997)*0.13
	var amplitude = 0.014 if head else minf(0.012,length*0.038)
	var eligible := PackedByteArray()
	eligible.resize(len(verts))
	for i in len(verts):
		var k = i*stride
		var amount = 0.0
		var beyond = 0.0
		for j in stride:
			if weights[k+j]>0 and use[bones[k+j]]:
				amount += weights[k+j]
				if (joint or head or torso) and distal[bones[k+j]]: beyond += weights[k+j]
		if amount < (0.12 if joint else 0.001) and not torso:
			continue
		var v := Vector3.ZERO
		for j in stride:
			if weights[k+j]>0:
				v += (transforms[bones[k+j]]*verts[i])*weights[k+j]
		local[i] = v-cut
		# A folded knee or elbow can put distal bones behind the cut plane.
		var p = local[i]
		var wave = sin(p.x*53.0+p.z*31.0+phase)
		var edge = amplitude*(0.68*wave+0.32*sin(p.y*69.0-p.z*47.0-phase))
		distances[i] = axis.dot(local[i])-edge
		if head:
			if beyond>=0.42 or (amount>=0.32 and distances[i]>0): eligible[i]=1
		elif torso:
			# Keep shoulders and sleeves on the torso even in a folded pose.
			if beyond>=0.55 or (amount>=0.45 and distances[i]>0):
				eligible[i] = 1
		elif joint:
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
	var seam := []
	var inv = Quaternion(Vector3.UP,axis).inverse()
	var can_clip = bind>=0 and abs(transforms[bind].basis.determinant())>1e-12
	var ctx = {}
	if can_clip:
		ctx = {"fabric":[],"limit":length*0.252 if joint else 0.0,"cache":{},"local":local,"distance":distances,"arrays":a,"rotation":inv,"side":eligible,"stride":stride,"bind_index":bind,
			"inverse":transforms[bind].affine_inverse()*Transform3D(Basis.IDENTITY,cut)}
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
		var total = eligible[x]+eligible[y]+eligible[z]
		var valid = local[x]!=Vector3.ZERO and local[y]!=Vector3.ZERO and local[z]!=Vector3.ZERO
		if can_clip and valid and total>0 and total<3:
			var near = true
			for i in [x,y,z]:
				if (distances[i]>0)!=(eligible[i]==1) or local[i].length()>(0.245 if torso else maxf(0.14,length*0.48)):
					near = false
					break
			if near:
				_clip_face(ctx,[x,y,z],keep,null if head else st,seam)
				count+=1
				if not head: detached+=1
				continue
		if total>=2 and valid:
			for pair in [[x,y],[y,z],[z,x]]:
				var key = Vector2i(mini(pair[0],pair[1]),maxi(pair[0],pair[1]))
				if not boundary.erase(key):
					boundary[key] = true
			count += 1
			if head and (unit.get("helmet_off")==true or minf(axis.dot(local[x]),minf(axis.dot(local[y]),axis.dot(local[z])))<crown*0.72):
				continue
			detached += 1
			for i in [x,y,z]:
				if uv!=null:
					st.set_uv(uv[i])
				st.add_vertex(local[i])
		else:
			keep.append(x)
			keep.append(y)
			keep.append(z)
	if count < 10 or (not head and detached==0):
		return
	var radius = length*0.21
	if torso: radius = 0.16
	elif head: radius = 0.075
	elif wrist: radius = 0.044
	elif ankle: radius = 0.061
	var detached_seam = seam.duplicate()
	var rim := {}
	var to_mesh = Transform3D.IDENTITY
	var lock_rim = (joint or torso) and bind>=0 and abs(transforms[bind].basis.determinant())>1e-12
	if lock_rim:
		to_mesh = transforms[bind].affine_inverse()*Transform3D(Basis.IDENTITY,cut)
	for k in range(0,keep.size(),3):
		var x = keep[k]
		var y = keep[k+1]
		var z = keep[k+2]
		if maxi(x,maxi(y,z))>=eligible.size(): continue
		if not (eligible[x] or eligible[y] or eligible[z]):
			continue
		if lock_rim:
			for i in [x,y,z]:
				if eligible[i] and not rim.has(i) and (not torso or local[i].length()<0.235):
					rim[i] = inv*_trim(i,local[i],axis,radius,verts,weights,bones,stride,bind,to_mesh)
		for pair in [[x,y],[y,z],[z,x]]:
			if boundary.has(Vector2i(mini(pair[0],pair[1]),maxi(pair[0],pair[1]))):
				var u = inv*local[pair[0]]
				var v = inv*local[pair[1]]
				# Exclude remote clothing islands and long bridges from the cap.
				if torso:
					if maxf(abs(u.y),abs(v.y))>radius*0.38: continue
					if maxf(u.length(),v.length())>radius*1.48 or u.distance_to(v)>radius: continue
				else:
					var bound = maxf(radius*1.95,0.10)
					if maxf(u.length(),v.length())>bound or maxf(abs(u.y),abs(v.y))>radius*0.48: continue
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
		if not head: return
		# Separate head and collar meshes may not share any triangle edges.
		seam.clear()
		for i in 16:
			var u = TAU*i/16
			var v = TAU*(i+1)/16
			seam.append([Vector3(cos(u),0,sin(u))*radius,Vector3(cos(v),0,sin(v))*radius])
	# Retained belt triangles can still reference the pelvis. Bind their
	# remaining vertices to the spine in the current pose before it moves.
	if torso and lock_rim:
		var visited=PackedByteArray()
		visited.resize(eligible.size())
		for i in keep:
			if i>=visited.size() or visited[i]: continue
			visited[i]=1
			for j in stride:
				var k=i*stride+j
				if weights[k]<=0 or not distal[bones[k]]: continue
				verts[i]=to_mesh*local[i]
				for slot in stride:
					bones[i*stride+slot]=bind
					weights[i*stride+slot]=1.0 if slot==0 else 0.0
				break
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
	if detached>0:
		st.generate_normals()
		if uv!=null: st.generate_tangents()
		limb.mesh = st.commit()
	else:
		# A missing helmet must not cancel the neck cut.
		limb.mesh = PointMesh.new()
	limb.material_override = material
	parts.add_child(limb)
	var cap := Node3D.new()
	parts.add_child(cap)
	cap.quaternion = Quaternion(Vector3.UP,axis)
	var other := Node3D.new()
	limb.add_child(other)
	other.quaternion = cap.quaternion
	_wound(cap,radius,1,id,seam,joint or torso)
	if not head:
		_wound(other,radius,-1,id+1,detached_seam,joint or torso)
	if can_clip:
		_cloth(cap,ctx.fabric,material,radius,phase,1.0)
		if not head: _cloth(other,ctx.fabric,material,radius,phase,-1.0)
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
		limb.visible = detached>0 and unit.get("helmet_off")!=true
	var spin_axis = (heading.cross(Vector3.UP)+Vector3.UP*rng.randf_range(-0.55,0.55)).normalized()
	var part = {"center":limb.mesh.get_aabb().get_center(),"head":head,"axis":axis,"age":0.0,"resting":false,"check":0.0,"base":unit.global_position.y,"vel":velocity,"rotation_axis":spin_axis,"spin":rng.randf_range(4.0,9.0)*mass_factor,"bounce":0.31 if head else 0.17,"torso":torso,"limb":limb,"radius":radius,"fraction":fraction,"sk":sk,"idx":idx,"tip":tip,"cap":cap,"body":body,"original":original,"replace":replace,"parts":parts}
	var pose = (sk.global_basis*sk.get_bone_global_pose(idx).basis).orthonormalized()
	part.merge({"rim_basis":pose.inverse()*cap.basis,"marks":0,"last_mark":Vector3.ZERO,"local_rest":sk.position,"shift":Vector3.ZERO,"next_contact":0.65,"last_root":Vector3.INF})
	effects[id].append(part)
	body.mesh = replace
	api.log_info("split "+str([unit.name,hit.kind,variant,count,fraction]))


# One shared shader, one set of anchors per casualty. The existing game
# material remains responsible for the uniform, markings and vanilla effects.
var fabric_shader: Shader

func _fabric_material(texture,seed_value):
	if not fabric_shader:
		fabric_shader=Shader.new()
		fabric_shader.code="""shader_type spatial;
render_mode cull_disabled,depth_draw_never;
uniform sampler2D uniform_map : source_color,filter_linear_mipmap_anisotropic;
uniform vec3 anchor[4];
uniform int count;
uniform vec4 spans;
uniform float opacity;
uniform bool loose;
uniform bool wound;
uniform bool side_hit;
uniform mat4 chest;
uniform vec3 offset;
varying vec3 origin;
uniform float seed;
uniform vec2 size_xy;
uniform float rotation;
uniform bool metallic_hit;
// The body atlas also contains helmet UVs. Keep this pass off the head.
uniform vec4 head_guard;
uniform vec3 head_axis;
// A bone-local tear. 1 = sleeve, 2 = collar, 0 = disabled.
uniform int tear_site;
uniform mat4 tear_frame;
uniform vec2 tear_size;
uniform float tear_angle;
uniform int style;
varying vec3 wp;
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

vec2 plane(vec3 p){
	float c=cos(rotation),s=sin(rotation);
	return mat2(vec2(c,s),vec2(-s,c))*(side_hit?p.zy:p.xy)/size_xy;
}
void vertex(){
	wp=(MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
	origin=MODEL_MATRIX[3].xyz;
}
void fragment(){
	if(!loose && head_guard.w>0.){
		vec3 q=wp-head_guard.xyz;
		float height=dot(q,head_axis);
		if(height>0. && length(q-head_axis*height)<head_guard.w && height<.34) discard;
	}
	vec3 p=wp-(loose?origin:anchor[0]);
	float span=spans.x;
	for(int i=1;i<4;i++){
		if(i<count && distance(wp,anchor[i])*span<length(p)*spans[i]){
			p=wp-anchor[i]; span=spans[i];
		}
	}
	float limb_d=length(p)/span;
	vec3 local=(chest*vec4(wp,1.)).xyz;
	vec3 delta=local-offset;
	float face=side_hit?smoothstep(.04,.11,local.x*sign(offset.x)):smoothstep(.04,.11,local.z);
	float torso_d=length(side_hit?delta*vec3(.65,1.,1.):delta*vec3(1.,1.,.55))/.18+1.-face;
	bool on_vest=wound && torso_d<limb_d;
	float d=on_vest?torso_d:limb_d;
	vec3 rip=vec3(0.);
	bool on_rip=false;
	if(tear_site!=0){
		rip=(tear_frame*vec4(wp,1.)).xyz;
		float rd=length(rip*vec3(.88,1.,1.3))/(tear_site==2?.112:.105);
		on_rip=rd<d;
		if(on_rip) d=rd;
	}
	if(d>1.92) discard;
	if(on_rip) {
		p=rip;
		on_vest=false;
	} else if(on_vest) p=delta;
	vec3 base=texture(uniform_map,UV).rgb;
	vec3 t=p+vec3(seed,0.,0.);
	float macro=grain(t*22.);
	float mid=grain(t*74.);
	float small=grain(t*230.);
	float grit1=grain(t*590.);
	float rag=(macro-.5)*.51+(mid-.5)*.32+(small-.5)*.19+(grit1-.5)*.1;

	float cut=0.,lip=0.,dent=0.;
	if(on_vest){
		vec2 q=plane(p);
		q.y+=.23*sin(q.x*4.+seed)+.16*sin(q.x*9.);
		float thread=grain(t*vec3(127.,340.,48.));
		float r=length(q)+rag*1.42+.26*(thread-.5);
		if(style%3==1) r=min(r,length(vec2(q.x*1.25+.3,q.y*2.7+2.6))+rag);
		if(style%3==2) r=min(r,length(vec2(q.x*1.35-.3,3.*q.y+q.x*1.8-2.7))+rag);
		if(style>=12){
			vec2 b=p.xy;
			r=10.;
			for(int j=0;j<5;j++){
				if(j>style%4+1) break;
				float f=float(j);
				vec2 shift=vec2(sin(f*9.+seed),cos(f*17.+seed))*.055;
				vec2 u=b-shift;
				if(style>17) {u.x+=.6*u.y;u.x*=.46;u.y*=1.33;}
				r=min(r,length(u)/(.011+.012*fract(seed+f*.79))+rag*1.35);
			}
		}
		cut=(1.-smoothstep(.67,.81,r))*face;
		lip=(1.-smoothstep(.012,.19,abs(r-.82)))*face;
		dent=(1.-smoothstep(.15,1.5,r))*face;
	}
	// The central slit tapers into short forks. Keep the frayed thread
	// highlight on the fabric side of the edge, out of the opening.
	float yarn=0.;
	if(on_rip){
		float c=cos(tear_angle),s=sin(tear_angle);
		vec2 q=mat2(vec2(c,s),vec2(-s,c))*p.xy/tear_size;
		q.y+=.24*sin(4.*q.x+seed)+.16*sin(9.*q.x)+.8*rag;
		float r=abs(q.y)+pow(abs(q.x),1.65)+rag*.95;
		float fork=abs(q.y*2.35-2.8*q.x+.6)+abs(q.x+.19)*1.6;
		r=min(r,fork+rag);
		float mask=1.-smoothstep(.055,.095,abs(rip.z));
		cut=(1.-smoothstep(.61,.79,r))*mask;
		lip=(1.-smoothstep(.018,.26,abs(r-.88)))*mask;
		dent=(1.-smoothstep(.32,1.45,r))*mask;
		yarn=lip*smoothstep(.49,.8,grain(t*vec3(130.,540.,170.)));
	}
	if(on_vest && !side_hit){
		vec2 strip=plane(p);
		float line=abs(strip.y+.16*sin(strip.x*8.)+rag);
		float split=(1.-smoothstep(.07,.21,line))*smoothstep(.42,.68,abs(strip.x))*(1.-smoothstep(.94,1.46,abs(strip.x)))*face;
		cut=max(cut,split);
		yarn=lip*smoothstep(.51,.81,grain(t*vec3(480.,95.,210.)));
	}
	float weave=grain(t*vec3(84.,480.,170.));
	float run=grain(t*vec3(164.,19.,154.));
	float bleed=d+rag*1.46-(.07+max(0.,run-.55)*1.25)*smoothstep(.0,.08,-p.y);
	if(on_vest){bleed+=.05+.12*mid;}
	float soak=1.-smoothstep(.48,1.05,bleed);
	float wet=1.-smoothstep(.34,.79,bleed+small*.09);
	float specks=smoothstep(.74,.87,mid*.71+small*.29)*(1.-smoothstep(.85,1.84,d));
	float mist=smoothstep(.78,.93,small)*(1.-smoothstep(.6,1.45,d));
	if(on_vest && metallic_hit){ soak*=.12; wet*=.12; specks*=.05; mist*=.08; }
	float value=dot(base,vec3(.3,.55,.15));
	vec3 dyed=base*vec3(.48,.07,.043)+vec3(.021,.001,.001);
	vec3 stain=mix(dyed,vec3(.088,.003,.002)*(.29+value*2.55+mid*.58),wet);
	vec3 col=mix(base,stain,clamp(soak+specks+mist*.6,0.,1.));
	vec3 tear=(on_vest && metallic_hit)?vec3(.014,.014,.013):vec3(.048,.0018,.0012);
	col=mix(col,tear*(.08+mid*small*2.8+weave*.31),cut);
	col=mix(col,base*.42+vec3(.049,.031,.018),lip*(.13+.85*weave));
	col=mix(col,base*.65+vec3(.16,.104,.052),yarn*.78);
	ALPHA=opacity*clamp(soak+specks+mist*.6+cut+lip,0.,1.);
	ALBEDO=col*(.84+.3*grit1);
	ROUGHNESS=clamp(.89-.32*wet-.11*mid+.18*lip,.24,.92);
	float h=small*.00062+wet*mid*.0008+lip*(.0018+.002*weave)+yarn*.0014-cut*.004-dent*.012;
	vec3 n=FRONT_FACING?NORMAL:-NORMAL;
	vec3 dx=dFdx(VERTEX),dy=dFdy(VERTEX);
	vec3 g=cross(dy,n)*dFdx(h)+cross(n,dx)*dFdy(h);
	NORMAL=normalize(n-g/max(abs(dot(dx,cross(dy,n))),.00000008));
}"""
	var layer=ShaderMaterial.new()
	layer.shader=fabric_shader
	layer.set_shader_parameter("uniform_map",texture)
	layer.set_shader_parameter("seed",seed_value)
	layer.set_shader_parameter("size_xy",Vector2.ONE)
	return layer

func _attach_fabric(id,group):
	var intensity=_percent("fabric_percent",85)*0.01
	if intensity<=0: return
	var first=group[0]
	var body=first.body
	var original=body.get_active_material(0)
	var texture=null
	if original is StandardMaterial3D:
		texture=original.albedo_texture
	elif original is ShaderMaterial:
		texture=original.get_shader_parameter("albedo_tex")
	if not texture is Texture2D: return
	var local_rng=RandomNumberGenerator.new()
	local_rng.seed=id
	var layer=_fabric_material(texture,local_rng.randf_range(0,100))
	layer.set_shader_parameter("opacity",intensity)
	layer.set_shader_parameter("count",group.size())
	layer.set_shader_parameter("wound",false)
	layer.set_shader_parameter("tear_site",0)
	var spans=Vector4.ZERO
	var torso=false
	for i in group.size():
		var e=group[i]
		torso=torso or e.torso
		spans[i]=0.29 if e.torso else local_rng.randf_range(.145,.215)
		var loose=_fabric_material(texture,local_rng.randf_range(0,100))
		loose.set_shader_parameter("opacity",intensity)
		loose.set_shader_parameter("loose",true)
		loose.set_shader_parameter("spans",Vector4.ONE*spans[i])
		if not e.head: e.limb.material_overlay=loose
		for parent in [e.cap,e.limb]:
			for mesh in parent.find_children("*","MeshInstance3D",true,false):
				if mesh.material_override==original:
					mesh.material_overlay=layer if parent==e.cap else loose
	layer.set_shader_parameter("spans",spans)
	var rig=[]
	for name in ["LeftUpperArm","RightUpperArm","Neck","Spine"]:
		rig.append(first.sk.find_bone(name))
	var hit=selected[id]
	if not torso and not rig.has(-1) and hit.chance>0.35 and local_rng.randf()*100.0<_percent("vest_percent",55):
		var side=local_rng.randf()<0.5
		var style=local_rng.randi_range(0,11 if side else 23)
		var direction=_world(first.sk,rig[0])-_world(first.sk,rig[1])
		var sign_x=1.0 if direction.dot(hit.origin-_world(first.sk,rig[3]))>=0 else -1.0
		layer.set_shader_parameter("wound",true)
		layer.set_shader_parameter("side_hit",side)
		layer.set_shader_parameter("style",style)
		layer.set_shader_parameter("metallic_hit",not side and style in [0,1,7,13,16,19,23])
		var offset=Vector3(sign_x*.155,-local_rng.randf_range(.19,.34),.046) if side else Vector3(sign_x*local_rng.randf_range(.01,.09),-local_rng.randf_range(.16,.29),.155)
		layer.set_shader_parameter("offset",offset)
		layer.set_shader_parameter("rotation",local_rng.randf_range(-1.25,1.25))
		layer.set_shader_parameter("size_xy",Vector2(local_rng.randf_range(.05,.106),local_rng.randf_range(.017,.045)))
		first.rig=rig
	# Use a separate stream from gameplay effects so changing the slider
	# cannot change the casualty plan or the flight of a detached part.
	if not rig.has(-1) and local_rng.randf()*100.0<_percent("tear_percent",50):
		var choices=[0,1,2]
		for part in group:
			if part.head: choices.erase(2)
			if part.idx==rig[0]: choices.erase(0)
			if part.idx==rig[1]: choices.erase(1)
		if not choices.is_empty():
			var site=choices[local_rng.randi_range(0,choices.size()-1)]
			var collar=site==2
			var side_sign=1.0 if local_rng.randf()<.5 else -1.0
			var tip=first.sk.find_bone("Head" if collar else ("LeftLowerArm" if site==0 else "RightLowerArm"))
			if tip>=0:
				first.tear=[rig[site],tip,local_rng.randf_range(.06,.38) if collar else local_rng.randf_range(.29,.72),side_sign]
				first.rig=rig
				layer.set_shader_parameter("tear_site",2 if collar else 1)
				layer.set_shader_parameter("tear_size",Vector2(local_rng.randf_range(.048,.085),local_rng.randf_range(.013,.029)))
				layer.set_shader_parameter("tear_angle",local_rng.randf_range(-.87,.87))
	var head_index=first.sk.find_bone("Head")
	if head_index>=0 and rig[2]>=0:
		first.head_mask=[rig[2],head_index]
	first.fabric=layer
	first.previous_overlay=body.material_overlay
	layer.next_pass=first.previous_overlay
	body.material_overlay=layer
	_update_fabric(group)

func _update_fabric(group):
	if group.is_empty() or not group[0].has("fabric"): return
	var e=group[0]
	if not is_instance_valid(e.sk): return
	var anchors=PackedVector3Array([Vector3.ZERO,Vector3.ZERO,Vector3.ZERO,Vector3.ZERO])
	for i in group.size(): anchors[i]=group[i].cap.global_position
	if not e.has("last_anchors") or anchors!=e.last_anchors:
		e.fabric.set_shader_parameter("anchor",anchors)
		e.last_anchors=anchors
	if e.has("head_mask"):
		var neck_base=_world(e.sk,e.head_mask[0])
		var skull=_world(e.sk,e.head_mask[1])
		var direction=(skull-neck_base).normalized()
		var guard=neck_base.lerp(skull,0.65)
		var frame_key=[guard,direction]
		if e.get("last_guard")!=frame_key:
			e.fabric.set_shader_parameter("head_guard",Vector4(guard.x,guard.y,guard.z,.154))
			e.fabric.set_shader_parameter("head_axis",direction)
			e.last_guard=frame_key
	if not e.has("rig"): return
	var bones=e.rig
	var neck=_world(e.sk,bones[2])
	var up=(neck-_world(e.sk,bones[3])).normalized()
	var across=(_world(e.sk,bones[0])-_world(e.sk,bones[1])).slide(up).normalized()
	if across.length_squared()<.9 or up.length_squared()<.9: return
	var frame=Transform3D(Basis(across,up,across.cross(up)),neck)
	if not e.has("last_frame") or not e.last_frame.is_equal_approx(frame):
		e.fabric.set_shader_parameter("chest",frame.affine_inverse())
		e.last_frame=frame

	if e.has("tear"):
		var info=e.tear
		var a=_world(e.sk,info[0])
		var b=_world(e.sk,info[1])
		var axis=(b-a).normalized()
		var collar=info[0]==bones[2]
		var normal=frame.basis.z
		if collar: normal=(normal+across*info[3]).normalized()
		normal=normal.slide(axis).normalized()
		if axis.length_squared()<.9: return
		if normal.length_squared()<.9:
			normal=across.slide(axis).normalized()
		if normal.length_squared()<.9: return
		var basis=Basis(axis,normal.cross(axis),normal)
		var center=a.lerp(b,info[2])+normal*(.058 if collar else .054)
		var transform=Transform3D(basis,center)
		if not e.has("last_tear") or not e.last_tear.is_equal_approx(transform):
			e.fabric.set_shader_parameter("tear_frame",transform.affine_inverse())
			e.last_tear=transform
