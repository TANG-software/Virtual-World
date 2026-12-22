extends CharacterBody3D
class_name PillarPlayer
##
## VIRTUAL WORLD - third-person explorer.
##
## Deliberately self-contained: it builds its own collision capsule, its own
## procedural character rig and its own camera rig in code, so it can be spawned
## with a single line and needs no .tscn, no imported model and no animation
## files. The "walk animation" is a lightweight procedural rig (limb swing, body
## bob, idle breathing) which costs almost nothing and can be switched off with
## the global animations setting.
##
## Input arrives two ways and is merged:
##   * keyboard / mouse read directly through Input (desktop)
##   * virtual axes pushed in by GameShell (touch joystick + drag look)
##
## PUBLIC API:
##   teleport_to(pos)            -> snap + reset camera
##   set_look_sensitivity(x)     -> radians per pixel for touch
##   set_animations_enabled(b)   -> freeze/allow the procedural rig
##   set_input_enabled(b)        -> used while the settings panel is open
##   get_look_yaw()              -> current yaw in radians
## -----------------------------------------------------------------------------

@export_group("Movement")
@export var walk_speed: float = 5.6
@export var run_speed: float = 9.4
@export var crouch_speed: float = 2.6
@export var acceleration: float = 14.0
@export var air_control: float = 0.35
@export var friction: float = 12.0
@export var jump_velocity: float = 5.9
@export var gravity: float = 19.6
@export var coyote_time: float = 0.12
@export var jump_buffer: float = 0.14
@export var max_slope_degrees: float = 48.0
@export var step_height: float = 0.45

@export_group("Camera")
@export var third_person: bool = true
@export var camera_distance: float = 4.8
@export var camera_height: float = 1.55
@export var camera_fov: float = 74.0
@export var min_pitch: float = -68.0
@export var max_pitch: float = 64.0
@export var camera_lag: float = 12.0

@export_group("Look")
## Radians per pixel of mouse movement.
@export var mouse_sensitivity: float = 0.0024
## Radians per pixel of touch drag (touch needs more travel per radian).
@export var touch_sensitivity: float = 0.0075
@export var invert_y: bool = false

# --- virtual input, written by GameShell --------------------------------------
var virtual_move: Vector2 = Vector2.ZERO     # x = strafe, y = forward
var virtual_look: Vector2 = Vector2.ZERO     # consumed each frame (pixels)
var virtual_jump: bool = false
var sprint_held: bool = false
var crouch_held: bool = false
var input_enabled: bool = true
var animations_enabled: bool = true

# --- rig ----------------------------------------------------------------------
var cam_yaw: Node3D
var cam_pitch: Node3D
var spring_arm: SpringArm3D
var camera: Camera3D
var body_root: Node3D
var _arm_l: Node3D
var _arm_r: Node3D
var _leg_l: Node3D
var _leg_r: Node3D
var _head: Node3D

var _yaw: float = 0.0
var _pitch: float = -8.0
var _coyote: float = 0.0
var _buffer: float = 0.0
var _walk_phase: float = 0.0
var _bob_offset: float = 0.0
var _was_on_floor: bool = true
var _body_materials: Array = []
var _fall_limit: float = -220.0

const _MAT_BODY := Color(0.29, 0.36, 0.46)
const _MAT_SKIN := Color(0.76, 0.61, 0.48)
const _MAT_ACCENT := Color(0.82, 0.55, 0.22)


func _ready() -> void:
	floor_snap_length = 0.5
	floor_max_angle = deg_to_rad(max_slope_degrees)
	floor_stop_on_slope = true
	slide_on_ceiling = true
	wall_min_slide_angle = deg_to_rad(12.0)
	_build_collider()
	_build_rig()
	_build_camera()
	_capture_mouse()


# -----------------------------------------------------------------------------
# CONSTRUCTION
# -----------------------------------------------------------------------------
func _build_collider() -> void:
	var shape := CapsuleShape3D.new()
	shape.radius = 0.36
	shape.height = 1.75
	var cs := CollisionShape3D.new()
	cs.name = "Body"
	cs.shape = shape
	cs.position.y = 0.875
	add_child(cs)


func _build_rig() -> void:
	body_root = Node3D.new()
	body_root.name = "Rig"
	add_child(body_root)

	var torso_mat := _mat(_MAT_BODY, 0.62, 0.1)
	var skin_mat := _mat(_MAT_SKIN, 0.78, 0.0)
	var accent_mat := _mat(_MAT_ACCENT, 0.55, 0.05)

	# Torso
	var torso := MeshInstance3D.new()
	var tmesh := CapsuleMesh.new()
	tmesh.radius = 0.30
	tmesh.height = 1.02
	torso.mesh = tmesh
	torso.material_override = torso_mat
	torso.position.y = 1.12
	torso.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	body_root.add_child(torso)

	# Head on a small pivot so it can look around a little
	_head = Node3D.new()
	_head.name = "HeadPivot"
	_head.position.y = 1.66
	body_root.add_child(_head)

	var head := MeshInstance3D.new()
	var hmesh := SphereMesh.new()
	hmesh.radius = 0.155
	hmesh.height = 0.31
	head.mesh = hmesh
	head.material_override = skin_mat
	_head.add_child(head)

	# A simple shoulder pack reads as "explorer" from a distance.
	var pack := MeshInstance3D.new()
	var pmesh := BoxMesh.new()
	pmesh.size = Vector3(0.34, 0.42, 0.20)
	pack.mesh = pmesh
	pack.material_override = accent_mat
	pack.position = Vector3(0.0, 1.18, 0.24)
	body_root.add_child(pack)

	# Limbs: pivot at the joint, mesh hangs below it.
	_arm_l = _limb(body_root, Vector3(-0.34, 1.44, 0.0), 0.09, 0.62, torso_mat)
	_arm_r = _limb(body_root, Vector3(0.34, 1.44, 0.0), 0.09, 0.62, torso_mat)
	_leg_l = _limb(body_root, Vector3(-0.13, 0.66, 0.0), 0.11, 0.66, accent_mat)
	_leg_r = _limb(body_root, Vector3(0.13, 0.66, 0.0), 0.11, 0.66, accent_mat)


func _limb(parent: Node3D, offset: Vector3, radius: float, length: float,
		mat: Material) -> Node3D:
	var pivot := Node3D.new()
	pivot.position = offset
	parent.add_child(pivot)

	var mi := MeshInstance3D.new()
	var mesh := CapsuleMesh.new()
	mesh.radius = radius
	mesh.height = length + radius * 2.0
	mi.mesh = mesh
	mi.material_override = mat
	mi.position.y = -length * 0.5
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	pivot.add_child(mi)
	return pivot


func _mat(c: Color, roughness: float, metallic: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = roughness
	m.metallic = metallic
	_body_materials.append(m)
	return m


func _build_camera() -> void:
	cam_yaw = Node3D.new()
	cam_yaw.name = "CamYaw"
	cam_yaw.position.y = camera_height
	add_child(cam_yaw)

	cam_pitch = Node3D.new()
	cam_pitch.name = "CamPitch"
	cam_yaw.add_child(cam_pitch)

	spring_arm = SpringArm3D.new()
	spring_arm.name = "SpringArm"
	spring_arm.spring_length = camera_distance
	spring_arm.margin = 0.35
	spring_arm.collision_mask = 1
	var sphere := SphereShape3D.new()
	sphere.radius = 0.30
	spring_arm.shape = sphere
	cam_pitch.add_child(spring_arm)

	camera = Camera3D.new()
	camera.name = "Camera"
	camera.fov = camera_fov
	camera.near = 0.08
	camera.far = 2600.0
	camera.current = true
	spring_arm.add_child(camera)

	cam_pitch.rotation_degrees.x = _pitch


func _capture_mouse() -> void:
	if DisplayServer.get_name() == "headless":
		return
	if OS.has_feature("mobile"):
		return
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


# -----------------------------------------------------------------------------
# INPUT
# -----------------------------------------------------------------------------
func _unhandled_input(event: InputEvent) -> void:
	if not input_enabled:
		return

	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var m := event as InputEventMouseMotion
		_apply_look(m.relative * mouse_sensitivity)

	if event is InputEventMouseButton and event.pressed:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_capture_mouse()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			spring_arm.spring_length = clampf(spring_arm.spring_length - 0.6, 1.6, 12.0)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			spring_arm.spring_length = clampf(spring_arm.spring_length + 0.6, 1.6, 12.0)

	if event.is_action_pressed("ui_cancel"):
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _apply_look(delta_px: Vector2) -> void:
	_yaw -= delta_px.x
	_pitch -= delta_px.y * (-1.0 if invert_y else 1.0)
	_pitch = clampf(_pitch, deg_to_rad(min_pitch), deg_to_rad(max_pitch))


# -----------------------------------------------------------------------------
# PHYSICS
# -----------------------------------------------------------------------------
func _physics_process(delta: float) -> void:
	# --- look from touch ----------------------------------------------------
	if virtual_look != Vector2.ZERO:
		_apply_look(virtual_look * touch_sensitivity)
		virtual_look = Vector2.ZERO

	cam_yaw.rotation.y = _yaw
	cam_pitch.rotation.x = _pitch

	# --- gather movement ----------------------------------------------------
	var input_vec := Vector2.ZERO
	if input_enabled:
		input_vec = _keyboard_vector() + virtual_move
		if input_vec.length() > 1.0:
			input_vec = input_vec.normalized()

	var running := sprint_held or (input_enabled and Input.is_key_pressed(KEY_SHIFT))
	var crouching := crouch_held or (input_enabled and Input.is_key_pressed(KEY_CTRL))

	var speed := walk_speed
	if crouching:
		speed = crouch_speed
	elif running:
		speed = run_speed

	# Movement is relative to where the camera looks. The camera looks down its
	# own -Z, so "forward" on the stick is -Z in yaw space.
	var basis_yaw := Basis(Vector3.UP, _yaw)
	var wish := basis_yaw * Vector3(input_vec.x, 0.0, -input_vec.y)
	wish.y = 0.0
	if wish.length() > 1.0:
		wish = wish.normalized()

	# --- gravity ------------------------------------------------------------
	if not is_on_floor():
		velocity.y -= gravity * delta
		_coyote -= delta
	else:
		_coyote = coyote_time
		if velocity.y < 0.0:
			velocity.y = -0.5

	# --- jump ---------------------------------------------------------------
	var want_jump := virtual_jump or (input_enabled and Input.is_key_pressed(KEY_SPACE))
	virtual_jump = false
	if want_jump:
		_buffer = jump_buffer
	else:
		_buffer = maxf(_buffer - delta, 0.0)

	if _buffer > 0.0 and _coyote > 0.0:
		velocity.y = jump_velocity
		_buffer = 0.0
		_coyote = 0.0

	# --- horizontal ---------------------------------------------------------
	var target := wish * speed
	var horiz := Vector3(velocity.x, 0.0, velocity.z)
	var control := 1.0 if is_on_floor() else air_control
	if wish.length() > 0.01:
		horiz = horiz.lerp(target, clampf(acceleration * control * delta, 0.0, 1.0))
	else:
		horiz = horiz.lerp(Vector3.ZERO, clampf(friction * control * delta, 0.0, 1.0))
	velocity.x = horiz.x
	velocity.z = horiz.z

	# Step-up assist so small ledges do not stop the player dead.
	if is_on_floor() and wish.length() > 0.1:
		if test_move(global_transform, wish.normalized() * 0.25):
			var lift := global_position + Vector3.UP * step_height
			if not test_move(Transform3D(global_basis, lift), Vector3.ZERO):
				global_position.y += step_height * delta * 8.0

	move_and_slide()

	# Turn the rig to face the direction of travel (model front is -Z).
	if wish.length() > 0.05:
		var target_angle := atan2(-wish.x, -wish.z)
		var diff := wrapf(target_angle - body_root.rotation.y, -PI, PI)
		body_root.rotation.y += diff * clampf(delta * 11.0, 0.0, 1.0)

	# --- procedural animation ----------------------------------------------
	_animate(delta, Vector2(velocity.x, velocity.z).length(), speed)


func _keyboard_vector() -> Vector2:
	var v := Vector2.ZERO
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		v.y += 1.0
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		v.y -= 1.0
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		v.x -= 1.0
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		v.x += 1.0
	return v


# -----------------------------------------------------------------------------
# PROCEDURAL RIG ANIMATION
# -----------------------------------------------------------------------------
func _animate(delta: float, ground_speed: float, max_speed: float) -> void:
	if not animations_enabled:
		# Snap to a neutral pose so the character still reads correctly.
		_arm_l.rotation.x = 0.0
		_arm_r.rotation.x = 0.0
		_leg_l.rotation.x = 0.0
		_leg_r.rotation.x = 0.0
		body_root.position.y = 0.0
		cam_yaw.position.y = camera_height
		return

	var moving := ground_speed > 0.35
	var rate := clampf(ground_speed / maxf(max_speed, 0.1), 0.0, 1.0)
	_walk_phase += delta * (4.4 + rate * 5.6) * (1.0 if moving else 0.35)

	if moving:
		var swing := sin(_walk_phase) * (0.28 + rate * 0.62)
		var swing2 := sin(_walk_phase + PI)
		_leg_l.rotation.x = swing
		_leg_r.rotation.x = swing2
		# Arms counter-swing against the legs.
		_arm_l.rotation.x = swing2 * 0.72
		_arm_r.rotation.x = swing * 0.72
		# Vertical bob at twice the stride frequency.
		_bob_offset = sin(_walk_phase * 2.0) * (0.028 + rate * 0.055)
	else:
		# Idle: slow breathing, arms settle.
		var breathe := sin(_walk_phase * 0.9) * 0.018
		_bob_offset = breathe
		_arm_l.rotation.x = lerpf(_arm_l.rotation.x, 0.06, delta * 6.0)
		_arm_r.rotation.x = lerpf(_arm_r.rotation.x, 0.06, delta * 6.0)
		_leg_l.rotation.x = lerpf(_leg_l.rotation.x, 0.0, delta * 8.0)
		_leg_r.rotation.x = lerpf(_leg_r.rotation.x, 0.0, delta * 8.0)

	if not is_on_floor():
		# Tuck in the air.
		_leg_l.rotation.x = lerpf(_leg_l.rotation.x, -0.45, delta * 6.0)
		_leg_r.rotation.x = lerpf(_leg_r.rotation.x, 0.30, delta * 6.0)
		_arm_l.rotation.x = lerpf(_arm_l.rotation.x, -0.7, delta * 5.0)
		_arm_r.rotation.x = lerpf(_arm_r.rotation.x, -0.7, delta * 5.0)

	body_root.position.y = _bob_offset
	cam_yaw.position.y = camera_height + _bob_offset * 0.55

	# Head turns slightly toward the camera's yaw for life.
	if _head != null:
		var local_yaw := wrapf(_yaw - rotation.y - body_root.rotation.y, -PI, PI)
		_head.rotation.y = clampf(local_yaw, -0.6, 0.6) * 0.55


# -----------------------------------------------------------------------------
# PUBLIC
# -----------------------------------------------------------------------------
func teleport_to(pos: Vector3) -> void:
	global_position = pos
	velocity = Vector3.ZERO
	_fall_limit = pos.y - 260.0


func set_look_sensitivity(px_per_rad: float) -> void:
	touch_sensitivity = maxf(px_per_rad, 0.0005)


func set_animations_enabled(enabled: bool) -> void:
	animations_enabled = enabled


func set_input_enabled(enabled: bool) -> void:
	input_enabled = enabled
	if enabled and not DisplayServer.get_name() == "headless":
		if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and not OS.has_feature("mobile"):
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func get_look_yaw() -> float:
	return _yaw


func set_camera_distance(d: float) -> void:
	camera_distance = clampf(d, 1.8, 12.0)
	if spring_arm != null:
		spring_arm.spring_length = camera_distance


func get_camera() -> Camera3D:
	return camera


## Call from the shell each frame: recovers a player who falls out of the world.
func check_bounds() -> void:
	if global_position.y < _fall_limit:
		teleport_to(global_position + Vector3.UP * 40.0)
