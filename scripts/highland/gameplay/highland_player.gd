class_name HighlandPlayer
extends CharacterBody3D
## Pillar 3 — the player. Movement, gravity, jumping, and the body you see.
##
## OWNER: pillar 3 agent. Contract:
##
##   signals   moved(position)        main.gd forwards this to the terrain
##             landed(impact)         camera shake
##             jumped
##   methods   set_touch_move(vec)    from HighlandTouchControls, -1..1 per axis
##             set_sprinting(bool)
##
## Movement is camera-relative: push forward and the character walks away from
## the camera, not down the world -Z. That one detail is the difference between
## a demo and a game, and it is why `camera_rig` is a hard dependency.
##
## The body is generated from HighlandMeshBuilder, not imported, so the project stays
## text-only and every agent can restyle the character by editing numbers here.

signal moved(position: Vector3)
signal landed(impact: float)
signal jumped
signal mode_changed(mode: int)

enum Mode { GROUND, FLY }

const WALK_SPEED := 5.4
const SPRINT_SPEED := 9.6
const CROUCH_SPEED := 2.6
const FLY_SPEED := 26.0
const JUMP_VELOCITY := 8.2
const GRAVITY := 24.0
const GROUND_ACCEL := 14.0
const AIR_ACCEL := 3.2
const TURN_SPEED := 12.0
const COYOTE_TIME := 0.12
const JUMP_BUFFER := 0.14
const CAPSULE_RADIUS := 0.34
const CAPSULE_HEIGHT := 1.8

var camera_rig: HighlandCameraRig
var mode: int = Mode.GROUND
var sprinting: bool = false
var crouching: bool = false

## Set by HighlandTouchControls each frame. Overrides keyboard when non-zero.
var touch_move := Vector2.ZERO

var _coyote := 0.0
var _jump_buffer := 0.0
var _jump_request := false
var _was_on_floor := true
var _fall_speed := 0.0
var _body_root: Node3D
var _shape: CollisionShape3D


func _ready() -> void:
	collision_layer = 2
	collision_mask = 1
	floor_max_angle = deg_to_rad(54.0)
	floor_snap_length = 0.5
	wall_min_slide_angle = deg_to_rad(12.0)
	up_direction = Vector3.UP

	_build_collision()
	_build_body()


func _build_collision() -> void:
	_shape = CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = CAPSULE_RADIUS
	capsule.height = CAPSULE_HEIGHT
	_shape.shape = capsule
	_shape.position = Vector3(0.0, CAPSULE_HEIGHT * 0.5, 0.0)
	add_child(_shape)


func _build_body() -> void:
	_body_root = Node3D.new()
	_body_root.name = "Body"
	add_child(_body_root)

	var b := HighlandMeshBuilder.new()
	var jacket := Color(0.20, 0.29, 0.42)
	var jacket_dark := Color(0.15, 0.22, 0.33)
	var trousers := Color(0.18, 0.19, 0.23)
	var skin := Color(0.74, 0.58, 0.46)
	var boots := Color(0.12, 0.12, 0.14)

	# Legs
	b.add_cylinder(Vector3(-0.13, 0.05, 0.0), 0.10, 0.085, 0.86, 6, trousers, 0.0, 0.0)
	b.add_cylinder(Vector3(0.13, 0.05, 0.0), 0.10, 0.085, 0.86, 6, trousers, 0.0, 0.0)
	# Boots
	b.add_cylinder(Vector3(-0.13, 0.0, 0.0), 0.115, 0.105, 0.12, 6, boots, 0.0, 0.0)
	b.add_cylinder(Vector3(0.13, 0.0, 0.0), 0.115, 0.105, 0.12, 6, boots, 0.0, 0.0)
	# Torso
	b.add_cylinder(Vector3(0.0, 0.88, 0.0), 0.235, 0.215, 0.62, 8, jacket, 0.0, 0.0)
	# Shoulders / arms
	b.add_cylinder(Vector3(-0.30, 0.90, 0.0), 0.075, 0.065, 0.58, 5, jacket_dark, 0.0, 0.0)
	b.add_cylinder(Vector3(0.30, 0.90, 0.0), 0.075, 0.065, 0.58, 5, jacket_dark, 0.0, 0.0)
	# Neck + head
	b.add_cylinder(Vector3(0.0, 1.50, 0.0), 0.07, 0.07, 0.08, 5, skin, 0.0, 0.0)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	b.add_blob(Vector3(0.0, 1.66, 0.0), 0.155, 7, 4, 0.03, rng, skin, 0.0)
	# A little pack on the back so the silhouette reads at distance.
	b.add_cylinder(Vector3(0.0, 1.02, 0.24), 0.16, 0.14, 0.34, 6, Color(0.30, 0.24, 0.18), 0.0, 0.0)

	var mesh := b.commit()
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	mi.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.86
	mat.metallic = 0.0
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_body_root.add_child(mi)


func _physics_process(delta: float) -> void:
	if camera_rig == null:
		return

	_handle_toggles()

	if mode == Mode.FLY:
		_fly(delta)
	else:
		_walk(delta)

	var before := global_position
	move_and_slide()

	# Report the landing so the camera can shake and audio can thud.
	var on_floor := is_on_floor()
	if on_floor and not _was_on_floor and _fall_speed > 4.0:
		landed.emit(_fall_speed)
	_was_on_floor = on_floor
	_fall_speed = -velocity.y if velocity.y < 0.0 else 0.0

	if global_position != before:
		moved.emit(global_position)


func _walk(delta: float) -> void:
	# --- input -> world direction, relative to the camera -------------------
	var input := _read_move()
	var basis := camera_rig.flat_basis()
	var dir := basis * Vector3(input.x, 0.0, input.y)
	if dir.length_squared() > 1.0:
		dir = dir.normalized()

	var speed := WALK_SPEED
	if crouching:
		speed = CROUCH_SPEED
	elif sprinting:
		speed = SPRINT_SPEED

	# --- horizontal acceleration -------------------------------------------
	var target := dir * speed
	var accel := GROUND_ACCEL if is_on_floor() else AIR_ACCEL
	velocity.x = move_toward(velocity.x, target.x, accel * speed * delta)
	velocity.z = move_toward(velocity.z, target.z, accel * speed * delta)

	# --- gravity ------------------------------------------------------------
	if is_on_floor():
		_coyote = COYOTE_TIME
	else:
		_coyote = maxf(_coyote - delta, 0.0)
		velocity.y -= GRAVITY * delta

	# --- jump, with coyote time and an input buffer -------------------------
	_jump_buffer = maxf(_jump_buffer - delta, 0.0)
	if Input.is_action_just_pressed("jump") or _jump_request:
		_jump_buffer = JUMP_BUFFER
		_jump_request = false
	if _jump_buffer > 0.0 and _coyote > 0.0:
		velocity.y = JUMP_VELOCITY
		_jump_buffer = 0.0
		_coyote = 0.0
		jumped.emit()

	# --- face the direction of travel ---------------------------------------
	if dir.length_squared() > 0.02:
		var want := atan2(dir.x, dir.z)
		rotation.y = lerp_angle(rotation.y, want, clampf(TURN_SPEED * delta, 0.0, 1.0))


func _fly(delta: float) -> void:
	var input := _read_move()
	var basis := camera_rig.flat_basis()
	var dir := basis * Vector3(input.x, 0.0, input.y)

	var vertical := 0.0
	if Input.is_action_pressed("jump") or Input.is_action_pressed("fly_up"):
		vertical += 1.0
	if Input.is_action_pressed("crouch") or Input.is_action_pressed("fly_down"):
		vertical -= 1.0

	var speed := FLY_SPEED * (2.5 if sprinting else 1.0)
	var target := dir * speed + Vector3.UP * vertical * speed * 0.7
	velocity = velocity.lerp(target, clampf(delta * 6.0, 0.0, 1.0))

	if dir.length_squared() > 0.02:
		var want := atan2(dir.x, dir.z)
		rotation.y = lerp_angle(rotation.y, want, clampf(TURN_SPEED * delta, 0.0, 1.0))


func _read_move() -> Vector2:
	var v := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	if touch_move.length_squared() > 0.0025:
		v = touch_move
	return v.limit_length(1.0)


func _handle_toggles() -> void:
	if Input.is_action_just_pressed("sprint"):
		sprinting = not sprinting
	if Input.is_action_just_pressed("crouch"):
		crouching = not crouching
	if Input.is_action_just_pressed("toggle_fly"):
		set_mode(Mode.GROUND if mode == Mode.FLY else Mode.FLY)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_camera") and camera_rig:
		camera_rig.toggle_first_person()


# --- public API --------------------------------------------------------------

func set_mode(new_mode: int) -> void:
	mode = new_mode
	if mode == Mode.FLY:
		velocity = Vector3.ZERO
	mode_changed.emit(mode)


func set_touch_move(value: Vector2) -> void:
	touch_move = value


## Called by the on-screen JUMP button. Buffered like a real key press.
func request_jump() -> void:
	_jump_request = true


func set_sprinting(value: bool) -> void:
	sprinting = value


func head_position() -> Vector3:
	return global_position + Vector3(0.0, 1.5, 0.0)


func set_body_visible(value: bool) -> void:
	if _body_root:
		_body_root.visible = value


func teleport(pos: Vector3) -> void:
	global_position = pos
	velocity = Vector3.ZERO
