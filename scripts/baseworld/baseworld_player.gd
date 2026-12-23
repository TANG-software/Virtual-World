## BaseWorldPlayer — first person controller tuned for both mouse and thumbs.
##
## Owner: agent-world-base.
##
## States: ground, air, swim, fly. Everything the touch layer needs is a public
## property (`touch_move`, `touch_look`, `jump_requested`, `sprint_held`), so the
## on-screen controls never have to reach into physics code.
class_name BaseWorldPlayer
extends CharacterBody3D

signal state_changed(state_name: String)

@export var walk_speed: float = 5.4
@export var sprint_speed: float = 9.6
@export var crouch_speed: float = 2.6
@export var swim_speed: float = 3.2
@export var fly_speed: float = 26.0
@export var jump_velocity: float = 7.6
@export var ground_acceleration: float = 42.0
@export var air_acceleration: float = 12.0
@export var friction: float = 14.0
@export var mouse_sensitivity: float = 0.0024
@export var touch_look_sensitivity: float = 0.16
@export var bob_amount: float = 0.045

# ---- written by the touch layer
var touch_move := Vector2.ZERO
var touch_look := Vector2.ZERO
var jump_requested := false
var sprint_held := false

var fly_mode := false
var state_name := "ground"

var camera: Camera3D
var pivot: Node3D
var terrain: BaseWorldTerrain
var water: BaseWorldWater

var _yaw: float = 0.0
var _pitch: float = -0.05
var _bob_time: float = 0.0
var _coyote: float = 0.0
var _eye_height: float = 1.68
var _crouching: bool = false
var _fov_target: float = 75.0
var _gravity: float = 22.0
var _spawn_point := Vector3.ZERO


func _ready() -> void:
	_gravity = float(ProjectSettings.get_setting("physics/3d/default_gravity", 22.0))
	collision_layer = 2
	collision_mask = 1
	floor_max_angle = deg_to_rad(52.0)
	floor_snap_length = 0.55
	slide_on_ceiling = true

	var shape := CapsuleShape3D.new()
	shape.radius = 0.36
	shape.height = 1.8
	var col := CollisionShape3D.new()
	col.name = "Body"
	col.shape = shape
	col.position = Vector3(0.0, 0.9, 0.0)
	add_child(col)

	pivot = Node3D.new()
	pivot.name = "CameraPivot"
	pivot.position = Vector3(0.0, _eye_height, 0.0)
	add_child(pivot)

	camera = Camera3D.new()
	camera.name = "Camera"
	camera.fov = BaseWorldSettings.field_of_view
	camera.near = 0.08
	camera.far = BaseWorldSettings.render_distance() + 30.0
	camera.current = true
	pivot.add_child(camera)

	_fov_target = BaseWorldSettings.field_of_view
	BaseWorldSettings.add_listener(self)


func setup(p_terrain: BaseWorldTerrain, p_water: BaseWorldWater, spawn: Vector3) -> void:
	terrain = p_terrain
	water = p_water
	_spawn_point = spawn
	global_position = spawn + Vector3(0.0, 0.6, 0.0)
	_yaw = 0.0
	_pitch = -0.05
	_apply_rotation()


func respawn() -> void:
	global_position = _spawn_point + Vector3(0.0, 0.6, 0.0)
	velocity = Vector3.ZERO


# ------------------------------------------------------------------ input

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var motion := event as InputEventMouseMotion
		_look(motion.relative * mouse_sensitivity * BaseWorldSettings.camera_sensitivity)
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event.is_action_pressed("baseworld_toggle_fly"):
		fly_mode = not fly_mode
		velocity = Vector3.ZERO


func _look(delta_px: Vector2) -> void:
	_yaw -= delta_px.x
	_pitch -= delta_px.y * (-1.0 if BaseWorldSettings.invert_look_y else 1.0)
	_pitch = clampf(_pitch, deg_to_rad(-88.0), deg_to_rad(84.0))
	_apply_rotation()


func _apply_rotation() -> void:
	rotation.y = _yaw
	if pivot != null:
		pivot.rotation.x = _pitch


# ------------------------------------------------------------------ physics

func _physics_process(delta: float) -> void:
	# thumb stick look, applied per frame so it feels smooth on a phone
	if touch_look.length_squared() > 0.0001:
		_look(touch_look * touch_look_sensitivity * BaseWorldSettings.camera_sensitivity)
	touch_look = Vector2.ZERO

	var input := Input.get_vector("baseworld_move_left", "baseworld_move_right", "baseworld_move_forward", "baseworld_move_back")
	var move := input
	if touch_move.length_squared() > 0.0001:
		move = touch_move if touch_move.length() > input.length() else input
	if move.length() > 1.0:
		move = move.normalized()

	var sprinting := sprint_held or Input.is_action_pressed("baseworld_sprint")
	_crouching = Input.is_action_pressed("baseworld_crouch") and not fly_mode
	var jump_pressed := jump_requested or Input.is_action_just_pressed("baseworld_jump")
	jump_requested = false

	if fly_mode:
		_fly(delta, move, sprinting, jump_pressed)
	else:
		_walk(delta, move, sprinting, jump_pressed)

	move_and_slide()
	_update_eye(delta, move, sprinting)
	_update_state()


func _walk(delta: float, move: Vector2, sprinting: bool, jump_pressed: bool) -> void:
	var swim_depth := _swim_depth()
	var in_water := swim_depth > 0.35

	var speed := walk_speed
	if _crouching:
		speed = crouch_speed
	elif sprinting and move.length() > 0.1:
		speed = sprint_speed
	if in_water:
		speed = minf(speed, swim_speed)

	var wish := (transform.basis.x * move.x + transform.basis.z * move.y)
	wish.y = 0.0
	if wish.length() > 1.0:
		wish = wish.normalized()
	wish *= speed

	var grounded := is_on_floor()
	var accel := ground_acceleration if grounded else air_acceleration
	if in_water:
		accel *= 0.6

	var horizontal := Vector3(velocity.x, 0.0, velocity.z)
	horizontal = horizontal.move_toward(wish, accel * delta)
	velocity.x = horizontal.x
	velocity.z = horizontal.z

	if grounded:
		_coyote = 0.12
	else:
		_coyote = maxf(_coyote - delta, 0.0)

	if in_water:
		# buoyancy: sink slowly, paddle up with jump
		var surface: float = water.surface_height_at(global_position.x, global_position.z) if water else 0.0
		var float_target := surface - 1.15
		var dy: float = float_target - global_position.y
		velocity.y = lerpf(velocity.y, clampf(dy * 2.4, -2.2, 3.4), 0.35)
		if jump_pressed:
			velocity.y = 3.2
	else:
		if jump_pressed and _coyote > 0.0:
			velocity.y = jump_velocity
			_coyote = 0.0
		velocity.y -= _gravity * delta

	# friction when there is no input and we are on the ground
	if grounded and move.length() < 0.05 and not in_water:
		velocity.x = move_toward(velocity.x, 0.0, friction * delta * 4.0)
		velocity.z = move_toward(velocity.z, 0.0, friction * delta * 4.0)


func _fly(delta: float, move: Vector2, sprinting: bool, ascend: bool) -> void:
	var speed := fly_speed * (2.6 if sprinting else 1.0)
	var forward := -transform.basis.z * move.y * -1.0
	var right := transform.basis.x * move.x
	var up := Vector3.UP * (1.0 if ascend else 0.0)
	if Input.is_action_pressed("baseworld_crouch"):
		up = Vector3.DOWN
	var wish := (forward + right).normalized() * speed if (forward + right).length() > 0.01 else Vector3.ZERO
	wish += up * speed * 0.8
	velocity = velocity.lerp(wish, clampf(delta * 6.0, 0.0, 1.0))


func _swim_depth() -> float:
	if water == null:
		return 0.0
	var surface: float = water.surface_height_at(global_position.x, global_position.z)
	if surface == -INF:
		return 0.0
	return surface - global_position.y


func _update_eye(delta: float, move: Vector2, sprinting: bool) -> void:
	var target_eye: float = 1.15 if _crouching else 1.68
	_eye_height = lerpf(_eye_height, target_eye, clampf(delta * 9.0, 0.0, 1.0))

	var speed := Vector2(velocity.x, velocity.z).length()
	var bob := Vector3.ZERO
	if BaseWorldSettings.animations_enabled and is_on_floor() and speed > 0.4:
		_bob_time += delta * (speed * 1.9)
		var amp: float = bob_amount * clampf(speed / walk_speed, 0.0, 1.8)
		bob = Vector3(sin(_bob_time) * amp * 0.7, absf(cos(_bob_time)) * amp, 0.0)
	else:
		_bob_time = lerpf(_bob_time, 0.0, clampf(delta * 4.0, 0.0, 1.0))

	if pivot != null:
		pivot.position = Vector3(bob.x, _eye_height + bob.y, bob.z)

	var target_fov := BaseWorldSettings.field_of_view + (7.0 if (sprinting and speed > walk_speed + 0.5) else 0.0)
	if camera != null:
		_fov_target = target_fov
		camera.fov = lerpf(camera.fov, _fov_target, clampf(delta * 5.0, 0.0, 1.0))


func _update_state() -> void:
	var new_state := "ground"
	if fly_mode:
		new_state = "fly"
	elif _swim_depth() > 0.35:
		new_state = "swim"
	elif not is_on_floor():
		new_state = "air"
	if new_state != state_name:
		state_name = new_state
		state_changed.emit(state_name)


func _on_options_changed() -> void:
	if camera != null:
		_fov_target = BaseWorldSettings.field_of_view


func _on_quality_changed(_preset: int) -> void:
	if camera != null:
		# nothing past the draw distance is rendered at all
		camera.far = BaseWorldSettings.render_distance() + 30.0


## What the HUD shows in the corner.
func describe_location() -> String:
	if terrain == null or terrain.data == null:
		return "Loading"
	var h: float = terrain.height_at(global_position.x, global_position.z)
	var region := "Plains"
	if h > 150.0:
		region = "Mountains"
	elif h > 55.0:
		region = "Plateau"
	elif h < 3.0:
		region = "Coast"
	return "%s  %d m" % [region, int(round(h))]

## Reactions to the shared options (see BaseWorldSettings.add_listener).
func on_baseworld_settings(kind: String) -> void:
	match kind:
		"quality":
			_on_quality_changed(BaseWorldSettings.quality)
		"options":
			_on_options_changed()
