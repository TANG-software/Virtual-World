class_name VistaPlayer
extends CharacterBody3D
## First-person explorer with a fly/spectator mode.
##
## Desktop: WASD + mouse, Shift to sprint, Space to jump, F to fly.
## Mobile:  every one of those comes from TouchControls instead — the player
## only reads `move_input` / `look_delta`, so both input paths share one body.

@export var walk_speed: float = 4.8
@export var sprint_speed: float = 9.2
@export var fly_speed: float = 26.0
@export var jump_height: float = 1.25
@export var ground_accel: float = 42.0
@export var air_accel: float = 12.0
@export var friction: float = 14.0
@export var max_step_slope: float = 0.92

var camera: Camera3D
var head: Node3D
var world: Node3D
var terrain_ref: VistaTerrain

## Filled by TouchControls when on-screen controls are enabled.
var move_input := Vector2.ZERO
var look_delta := Vector2.ZERO
var touch_jump := false
var touch_sprint := false

var fly_mode := false
var grounded := true

var _gravity: float = 22.0
var _pitch: float = 0.0
var _bob_phase: float = 0.0
var _bob_amount: float = 0.0
var _roll: float = 0.0
var _coyote: float = 0.0
var _jump_buffer: float = 0.0
var _step_smooth: float = 0.0
var _last_y: float = 0.0
var _fov_target: float = 75.0
var _active: bool = true

func _ready() -> void:
	head = get_node_or_null("Head") as Node3D
	camera = get_node_or_null("Head/Camera3D") as Camera3D
	_gravity = float(ProjectSettings.get_setting("physics/3d/default_gravity", 22.0))
	floor_max_angle = max_step_slope
	_last_y = global_position.y
	if camera != null:
		camera.fov = VistaSettings.fov
		_fov_target = VistaSettings.fov
	VistaSettings.display_changed.connect(_on_display_changed)
	if not VistaSettings.is_mobile_device() and not VistaSettings.touch_controls:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _on_display_changed() -> void:
	if camera != null:
		_fov_target = VistaSettings.fov
		camera.far = float(VistaSettings.tier_value("far"))

func setup(root: Node3D, t: VistaTerrain = null) -> void:
	world = root
	terrain_ref = t

func set_active(value: bool) -> void:
	_active = value
	if not value:
		move_input = Vector2.ZERO
		look_delta = Vector2.ZERO

# ---------------------------------------------------------------- input -----

func _unhandled_input(event: InputEvent) -> void:
	if not _active:
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var mm := event as InputEventMouseMotion
		var sens: float = 0.0022 * VistaSettings.sensitivity
		look_delta += Vector2(mm.relative.x * sens, mm.relative.y * sens * (-1.0 if VistaSettings.invert_y else 1.0))
	elif event.is_action_pressed("vista_toggle_fly"):
		fly_mode = not fly_mode
		velocity = Vector3.ZERO
	elif event.is_action_pressed("vista_jump"):
		_jump_buffer = 0.14

func _read_move() -> Vector2:
	var v := Vector2(
		Input.get_action_strength("vista_move_right") - Input.get_action_strength("vista_move_left"),
		Input.get_action_strength("vista_move_forward") - Input.get_action_strength("vista_move_back")
	)
	if VistaSettings.touch_controls:
		# TouchControls writes move_input every frame; it is zero when idle.
		# Keyboard still works so the layout can be driven from a desktop.
		v += move_input
	return v.limit_length(1.0)

func _sprinting() -> bool:
	return Input.is_action_pressed("vista_sprint") or touch_sprint

# ---------------------------------------------------------------- physics ---

func _physics_process(delta: float) -> void:
	if not _active:
		return
	_consume_look(delta)
	var input := _read_move()

	if fly_mode:
		_fly(delta, input)
		return

	grounded = is_on_floor()
	if grounded:
		_coyote = 0.12
	else:
		_coyote = maxf(0.0, _coyote - delta)
	_jump_buffer = maxf(0.0, _jump_buffer - delta)
	if touch_jump:
		_jump_buffer = 0.14
		touch_jump = false

	var yaw := Basis(Vector3.UP, rotation.y)
	var dir := yaw * Vector3(input.x, 0.0, -input.y)
	var speed: float = sprint_speed if _sprinting() else walk_speed

	# Walking uphill is slower, which keeps mountain climbs feeling earned.
	var slope_penalty: float = 1.0
	if grounded and dir.length_squared() > 0.001:
		var n := get_floor_normal()
		var uphill: float = clampf(-dir.normalized().dot(Vector3(n.x, 0.0, n.z)) * 2.2, 0.0, 1.0)
		slope_penalty = lerpf(1.0, 0.55, uphill)

	var target := dir * speed * slope_penalty
	var horizontal := Vector2(velocity.x, velocity.z)
	var accel: float = ground_accel if grounded else air_accel
	if dir.length_squared() < 0.0001 and grounded:
		horizontal = horizontal.move_toward(Vector2.ZERO, friction * delta * 3.0)
	else:
		horizontal = horizontal.move_toward(Vector2(target.x, target.z), accel * delta)
	velocity.x = horizontal.x
	velocity.z = horizontal.y

	if not grounded:
		velocity.y -= _gravity * delta
	elif velocity.y < 0.0:
		velocity.y = -0.5

	if _jump_buffer > 0.0 and _coyote > 0.0:
		velocity.y = sqrt(2.0 * _gravity * jump_height)
		_jump_buffer = 0.0
		_coyote = 0.0

	move_and_slide()
	_apply_head_motion(delta, input, speed)
	_clamp_to_world()

func _fly(delta: float, input: Vector2) -> void:
	var yaw := Basis(Vector3.UP, rotation.y)
	var pitch := Basis(Vector3.RIGHT, _pitch)
	var dir := (yaw * pitch) * Vector3(input.x, 0.0, -input.y)
	var up: float = 0.0
	if Input.is_action_pressed("vista_jump"):
		up += 1.0
	if Input.is_action_pressed("vista_sprint"):
		up -= 1.0
	var boost: float = 2.4 if _sprinting() else 1.0
	var wish := Vector3.ZERO
	if dir.length_squared() > 0.001 or absf(up) > 0.001:
		wish = (dir + Vector3.UP * up).normalized() * fly_speed * boost
	velocity = velocity.lerp(wish, clampf(delta * 8.0, 0.0, 1.0))
	global_position += velocity * delta
	_apply_head_motion(delta, input, fly_speed * boost)
	_clamp_to_world()

func _consume_look(delta: float) -> void:
	if look_delta.length_squared() < 1e-8:
		return
	rotation.y -= look_delta.x
	_pitch = clampf(_pitch - look_delta.y, deg_to_rad(-89.0), deg_to_rad(89.0))
	look_delta = Vector2.ZERO
	if head != null:
		head.rotation.x = _pitch
	if absf(rotation.y) > TAU * 4.0:
		rotation.y = wrapf(rotation.y, -PI, PI)

func _apply_head_motion(delta: float, input: Vector2, speed: float) -> void:
	if head == null:
		return
	var anim: float = VistaSettings.animation_scale()
	var moving: float = clampf(Vector2(velocity.x, velocity.z).length() / maxf(speed, 0.1), 0.0, 1.0)
	_bob_amount = lerpf(_bob_amount, moving if (grounded and not fly_mode) else 0.0, clampf(delta * 6.0, 0.0, 1.0))
	_bob_phase += delta * (5.2 + speed * 0.55) * _bob_amount
	var bob_y: float = sin(_bob_phase * 2.0) * 0.045 * _bob_amount * anim
	var bob_x: float = cos(_bob_phase) * 0.035 * _bob_amount * anim
	var base_y: float = 1.62
	head.position = Vector3(bob_x, base_y + bob_y, 0.0)
	_roll = lerpf(_roll, -input.x * 1.6 * anim * _bob_amount, clampf(delta * 5.0, 0.0, 1.0))
	if camera != null:
		camera.rotation.z = deg_to_rad(_roll)
		var target_fov: float = _fov_target + (6.0 if (_sprinting() and _bob_amount > 0.4) else 0.0)
		camera.fov = lerpf(camera.fov, target_fov, clampf(delta * 4.0, 0.0, 1.0))

func _clamp_to_world() -> void:
	var limit: float = 4000.0
	if terrain_ref != null:
		limit = terrain_ref.half - 4.0
	global_position.x = clampf(global_position.x, -limit, limit)
	global_position.z = clampf(global_position.z, -limit, limit)
	if global_position.y < -220.0:
		global_position = Vector3(0.0, 260.0, 0.0)
		velocity = Vector3.ZERO

func _terrain() -> VistaTerrain:
	return terrain_ref

# ---------------------------------------------------------------- state -----

func altitude() -> float:
	var t := terrain_ref
	if t == null:
		return global_position.y
	return global_position.y - t.min_h

func biome_name() -> String:
	var t := terrain_ref
	if t == null:
		return ""
	var span: float = maxf(t.max_h - t.min_h, 1.0)
	var rel: float = (global_position.y - t.min_h) / span
	var slope: float = t.slope_at(global_position.x, global_position.z)
	if slope > 0.55:
		return "Cliff"
	if rel > 0.60:
		return "Snow Peak"
	if rel > 0.34:
		return "Plateau" if slope < 0.2 else "Highland"
	return "Plains"
