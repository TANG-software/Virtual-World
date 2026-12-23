class_name PlayerController
extends CharacterBody3D
## Third/first person explorer.
##
## Ground contact is resolved analytically against the terrain height field
## (see TerrainGenerator), which is exact, seam-free and costs no physics
## bodies — the reason this runs at 60 fps on a phone.

signal camera_mode_changed(third_person: bool)
signal flight_changed(flying: bool)

const GRAVITY := 24.0
const WALK_SPEED := 5.6
const RUN_SPEED := 10.5
const JUMP_VELOCITY := 8.6
const FLY_SPEED := 22.0
const MOUSE_SENS := 0.0022
const TOUCH_SENS := 0.0055
const SLIDE_THRESHOLD := 0.62  # normal.y below this = too steep to stand on

var terrain: TerrainWorld

var yaw := 0.0
var pitch := -0.12
var third_person := true
var flying := false
var on_ground := false
var wading := false

# Written by the on-screen controls.
var touch_move := Vector2.ZERO
var touch_run := false
var touch_jump := false

var _yaw_node: Node3D
var _pitch_node: Node3D
var _camera: Camera3D
var _model: Node3D
var _bob_phase := 0.0
var _cam_distance := 5.4
var _jump_queued := false
var _mouse_captured := false


func _ready() -> void:
	third_person = GameSettings.third_person
	_build_rig()
	GameSettings.settings_changed.connect(_on_settings_changed)
	_capture_mouse(not GameSettings.touch_controls)


# ── Rig ─────────────────────────────────────────────────────────────────────

func _build_rig() -> void:
	collision_layer = 0
	collision_mask = 0
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.4
	capsule.height = 1.8
	shape.shape = capsule
	shape.position = Vector3(0.0, 0.9, 0.0)
	add_child(shape)

	# Visible body (third person).
	_model = Node3D.new()
	_model.name = "Model"
	add_child(_model)

	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = Color(0.22, 0.42, 0.58)
	body_mat.roughness = 0.55

	var body := MeshInstance3D.new()
	var capsule_mesh := CapsuleMesh.new()
	capsule_mesh.radius = 0.36
	capsule_mesh.height = 1.55
	body.mesh = capsule_mesh
	body.material_override = body_mat
	body.position = Vector3(0.0, 0.85, 0.0)
	_model.add_child(body)

	var head := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.26
	sphere.height = 0.52
	head.mesh = sphere
	head.material_override = body_mat
	head.position = Vector3(0.0, 1.68, 0.0)
	_model.add_child(head)

	# Camera rig: yaw -> pitch -> camera.
	_yaw_node = Node3D.new()
	_yaw_node.name = "Yaw"
	_yaw_node.position = Vector3(0.0, 1.55, 0.0)
	add_child(_yaw_node)

	_pitch_node = Node3D.new()
	_pitch_node.name = "Pitch"
	_yaw_node.add_child(_pitch_node)

	_camera = Camera3D.new()
	_camera.name = "Camera"
	_camera.fov = 72.0
	_camera.near = 0.06
	_camera.current = true
	_pitch_node.add_child(_camera)
	_apply_camera_mode()


func _apply_camera_mode() -> void:
	if _camera == null:
		return
	third_person = GameSettings.third_person
	if third_person:
		_camera.position = Vector3(0.6, 0.35, _cam_distance)
		_camera.fov = 72.0
	else:
		_camera.position = Vector3(0.0, 0.1, 0.0)
		_camera.fov = 78.0
	if _model:
		_model.visible = third_person
	# Nothing past the render budget is drawn, so the far plane sits just
	# beyond it — that is what keeps the frame time flat on a phone.
	_camera.far = clampf(float(GameSettings.render_distance) * 1.2 + 15.0, 90.0, 280.0)
	camera_mode_changed.emit(third_person)


# ── Input ───────────────────────────────────────────────────────────────────

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and _mouse_captured and not GameSettings.touch_controls:
		add_look(event.relative, false)
	elif event is InputEventMouseButton and event.pressed:
		if not _mouse_captured:
			_capture_mouse(true)
	elif event.is_action_pressed("toggle_camera"):
		GameSettings.third_person = not GameSettings.third_person
		GameSettings.save_settings()
		_apply_camera_mode()
	elif event.is_action_pressed("toggle_fly"):
		flying = not flying
		velocity = Vector3.ZERO
		flight_changed.emit(flying)
	elif event.is_action_pressed("jump"):
		_jump_queued = true
	elif event.is_action_pressed("toggle_fullscreen"):
		var mode := DisplayServer.window_get_mode()
		if mode == DisplayServer.WINDOW_MODE_FULLSCREEN:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		else:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)


func add_look(relative: Vector2, from_touch := false) -> void:
	var sens := TOUCH_SENS if from_touch else MOUSE_SENS
	sens *= clampf(GameSettings.look_sensitivity, 0.1, 4.0)
	yaw -= relative.x * sens
	var dy := relative.y * sens
	if GameSettings.invert_look:
		pitch += dy
	else:
		pitch -= dy
	pitch = clampf(pitch, -1.35, 1.0)


func _capture_mouse(capture: bool) -> void:
	if GameSettings.touch_controls:
		_mouse_captured = false
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		return
	_mouse_captured = capture
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED if capture else Input.MOUSE_MODE_VISIBLE)

## Called by the UI when the settings panel opens or closes, so the cursor is
## free to click while the panel is up.
func set_ui_open(ui_open: bool) -> void:
	_capture_mouse(not ui_open and not GameSettings.touch_controls)


func _read_move_input() -> Vector2:
	var kb := Vector2.ZERO
	if not GameSettings.touch_controls:
		kb = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var v := touch_move
	if kb.length_squared() > v.length_squared():
		v = kb
	return v.limit_length(1.0)


# ── Movement ────────────────────────────────────────────────────────────────

func _physics_process(delta: float) -> void:
	if terrain == null:
		return

	_yaw_node.rotation.y = yaw
	_pitch_node.rotation.x = pitch

	var input := _read_move_input()
	var dir := Vector3(input.x, 0.0, input.y)
	if dir.length_squared() > 0.0001:
		dir = dir.normalized().rotated(Vector3.UP, yaw)

	var running := touch_run or Input.is_action_pressed("sprint")
	var speed := RUN_SPEED if running else WALK_SPEED
	if wading:
		speed *= 0.55
	if flying:
		speed = FLY_SPEED * (1.8 if running else 1.0)

	if flying:
		_update_flight(delta, dir, speed)
		_update_model(delta, dir)
		return

	# Horizontal acceleration with ground friction.
	var target := dir * speed
	var accel := 12.0 if on_ground else 3.0
	velocity.x = lerpf(velocity.x, target.x, clampf(accel * delta, 0.0, 1.0))
	velocity.z = lerpf(velocity.z, target.z, clampf(accel * delta, 0.0, 1.0))

	velocity.y -= GRAVITY * delta
	if (_jump_queued or touch_jump) and on_ground:
		velocity.y = JUMP_VELOCITY
		on_ground = false
	_jump_queued = false
	touch_jump = false

	var next := global_position + velocity * delta
	var ground := terrain.sample_height(next.x, next.z)

	# Wading / swimming: the water surface slows you down and floats you.
	wading = next.y < TerrainParams.SEA_LEVEL + 0.35
	if wading and next.y < TerrainParams.SEA_LEVEL - 0.4:
		velocity.y = lerpf(velocity.y, 2.0, clampf(2.0 * delta, 0.0, 1.0))

	if next.y <= ground + 0.02:
		next.y = ground
		if velocity.y < 0.0:
			velocity.y = 0.0
		on_ground = true
	else:
		on_ground = false

	# Too steep to stand on: slide downhill instead of walking up a cliff.
	if on_ground:
		var n := terrain.sample_normal(next.x, next.z)
		if n.y < SLIDE_THRESHOLD:
			var downhill := Vector3(n.x, 0.0, n.z)
			if downhill.length_squared() > 0.0001:
				next += downhill.normalized() * (1.0 - n.y) * 26.0 * delta

	# Trunks are solid — walk into a tree and you stop, as in a real forest.
	next = terrain.resolve_trunks(next, 0.55)
	global_position = next
	_update_model(delta, dir)
	_update_camera(delta, speed, running)


func _update_flight(delta: float, dir: Vector3, speed: float) -> void:
	var vertical := 0.0
	if Input.is_action_pressed("jump"):
		vertical += 1.0
	if Input.is_action_pressed("crouch"):
		vertical -= 1.0
	var move := (dir + Vector3.UP * vertical) * speed
	velocity = velocity.lerp(move, clampf(6.0 * delta, 0.0, 1.0))
	global_position += velocity * delta
	wading = global_position.y < TerrainParams.SEA_LEVEL
	on_ground = false
	_update_camera(delta, speed, false)


func _update_model(delta: float, dir: Vector3) -> void:
	if _model == null:
		return
	var horizontal := Vector3(velocity.x, 0.0, velocity.z)
	if horizontal.length() > 0.4:
		var target_yaw := atan2(-horizontal.x, -horizontal.z)
		_model.rotation.y = lerp_angle(_model.rotation.y, target_yaw, clampf(12.0 * delta, 0.0, 1.0))


func _update_camera(delta: float, speed: float, running: bool) -> void:
	if _camera == null:
		return

	# Walk bob (first person) — disabled when animations are off.
	if GameSettings.animations_enabled and on_ground and not third_person:
		var moving := Vector3(velocity.x, 0.0, velocity.z).length()
		if moving > 0.6:
			_bob_phase += delta * (13.0 if running else 9.0)
			_camera.position.y = 0.1 + sin(_bob_phase) * 0.035
		else:
			_bob_phase = lerpf(_bob_phase, 0.0, clampf(6.0 * delta, 0.0, 1.0))
			_camera.position.y = lerpf(_camera.position.y, 0.1, clampf(6.0 * delta, 0.0, 1.0))

	# Keep the camera above the ground it is flying over.
	var cam_pos := _camera.global_position
	var ground := terrain.sample_height(cam_pos.x, cam_pos.z) + 0.85
	if cam_pos.y < ground:
		_camera.global_position = Vector3(cam_pos.x, ground, cam_pos.z)


# ── Settings ────────────────────────────────────────────────────────────────

func _on_settings_changed(section: String) -> void:
	if section in ["controls", "all", "graphics"]:
		_apply_camera_mode()
		_capture_mouse(not GameSettings.touch_controls)

# ── Public helpers used by the UI ───────────────────────────────────────────

func set_touch_move(v: Vector2) -> void:
	touch_move = v.limit_length(1.0)


func request_jump() -> void:
	touch_jump = true


func toggle_camera() -> void:
	GameSettings.third_person = not GameSettings.third_person
	GameSettings.save_settings()
	_apply_camera_mode()


func toggle_flight() -> void:
	flying = not flying
	velocity = Vector3.ZERO
	flight_changed.emit(flying)


func camera() -> Camera3D:
	return _camera


func speed_kmh() -> float:
	return Vector3(velocity.x, 0.0, velocity.z).length() * 3.6
