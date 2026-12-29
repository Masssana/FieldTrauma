extends Node

var api
var original: Camera3D
var camera: Camera3D
var speed := 4.0
var mouse_mode := Input.MOUSE_MODE_VISIBLE

func _mod_init(a):
	api = a
	process_mode = Node.PROCESS_MODE_ALWAYS

func _stop():
	if is_instance_valid(camera):
		if is_instance_valid(original) and original.is_inside_tree():
			original.make_current()
		camera.queue_free()
	camera = null
	original = null
	if Input.mouse_mode==Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = mouse_mode

func _start():
	if not api or api.is_online_mp() or not api.get_game(): return
	original = get_viewport().get_camera_3d()
	if not original: return
	camera = Camera3D.new()
	camera.near = 0.025
	camera.far = original.far
	camera.fov = 65.0
	camera.cull_mask = original.cull_mask
	camera.environment = original.environment
	add_child(camera)
	camera.global_transform = original.global_transform.orthonormalized()
	camera.make_current()
	mouse_mode = Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _input(event):
	if event is InputEventKey and event.pressed and not event.echo:
		var toggle = event.keycode==KEY_F6 or event.physical_keycode==KEY_V
		if toggle and not (event.ctrl_pressed or event.meta_pressed or event.alt_pressed or event.shift_pressed):
			var focus = get_viewport().gui_get_focus_owner()
			if not camera and (focus is LineEdit or focus is TextEdit): return
			if camera: _stop()
			else: _start()
			get_viewport().set_input_as_handled()
			return
	if not camera: return
	if event is InputEventMouseMotion:
		camera.rotation.y -= event.relative.x*0.002
		camera.rotation.x = clampf(camera.rotation.x-event.relative.y*0.002,-1.56,1.56)
	elif event is InputEventMouseButton:
		if event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
			speed = clampf(speed*(1.3 if event.button_index==MOUSE_BUTTON_WHEEL_UP else 1.0/1.3),0.15,60.0)
	elif event is InputEventKey:
		if event.keycode==KEY_ESCAPE and event.pressed: _stop()
		elif not event.physical_keycode in [KEY_W,KEY_A,KEY_S,KEY_D,KEY_Q,KEY_E,KEY_SHIFT]: return
	else: return
	get_viewport().set_input_as_handled()

func _axis(positive,negative):
	return float(Input.is_physical_key_pressed(positive))-float(Input.is_physical_key_pressed(negative))

func _process(dt):
	if not camera: return
	if not is_instance_valid(original) or not original.is_inside_tree() or api.is_online_mp() or not camera.current or not get_window().has_focus():
		_stop()
		return
	var motion = camera.basis*Vector3(_axis(KEY_D,KEY_A),0,_axis(KEY_S,KEY_W))
	motion.y += _axis(KEY_E,KEY_Q)
	camera.global_position += motion.limit_length()*speed*minf(dt,0.08)*(4.0 if Input.is_key_pressed(KEY_SHIFT) else 1.0)

func _mod_unload():
	if camera: _stop()
	api = null

func _exit_tree():
	if camera: _stop()
