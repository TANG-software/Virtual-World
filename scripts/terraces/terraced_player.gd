class_name TerracedPlayer
extends CharacterBody3D
## Third/first person character controller.
##
## Reads keyboard, mouse, gamepad and (through `TerracedTouch`) the on-screen
## sticks. All tuning lives in the constants below so other agents can adjust
## the feel in one place.

signal jumped
signal landed

const WALK_SPEED := 5.6
const SPRINT_SPEED := 9.8
const JUMP_VELOCITY := 7.4
const GRAVITY := 22.0
const GROUND_ACCEL := 16.0
const AIR_ACCEL := 5.0
const GROUND_FRICTION := 14.0
const COYOTE_TIME := 0.14
const JUMP_BUFFER_TIME := 0.16
const MOUSE_SENS_MULT := 1.0
const SWIM_SPEED := 2.9
const BUOYANCY := 6.0

const THIRD_PERSON_DISTANCE := 4.4
const FIRST_PERSON_HEIGHT := 1.62

var input_enabled := false

## Set by terraced_world.gd: lets the player swim in lakes and deep channels.
var field: TerracedField = null
var in_water := false
var water_surface := 0.0

## Written by TerracedTouch every frame.
var touch_move := Vector2.ZERO
var touch_sprint := false

var yaw := 0.0
var pitch := -0.10

var rig: Node3D
var pivot: Node3D
var spring: SpringArm3D
var camera: Camera3D
var body_mesh: MeshInstance3D
var capsule: CollisionShape3D

var _look_accum := Vector2.ZERO
var _coyote := 0.0
var _jump_buffer := 0.0
var _was_on_floor := true
var _spawn_point := Vector3.ZERO
var _gravity := GRAVITY


func _ready() -> void:
	motion_mode = CharacterBody3D.MOTION_MODE_GROUNDED
	up_direction = Vector3.UP
	floor_max_angle = deg_to_rad(52.0)
	floor_snap_length = 0.55
	floor_stop_on_slope = true
	slide_on_ceiling = true
	collision_layer = 3
	collision_mask = 1
	_gravity = float(ProjectSettings.get_setting("physics/3d/default_gravity", GRAVITY))

	_build_collision()
	_build_visual()
	_build_camera()
	_apply_view_mode()
	TS.add_listener(_apply_view_mode)


# ---------------------------------------------------------------------------
# Construction
# ---------------------------------------------------------------------------

func _build_collision() -> void:
	var shape := CapsuleShape3D.new()
	shape.radius = 0.38
	shape.height = 1.8
	capsule = CollisionShape3D.new()
	capsule.shape = shape
	capsule.position = Vector3(0.0, 0.9, 0.0)
	add_child(capsule)


func _build_visual() -> void:
	var mesh := CapsuleMesh.new()
	mesh.radius = 0.36
	mesh.height = 1.72
	mesh.radial_segments = 16
	mesh.rings = 6

	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.78, 0.68, 0.52)
	mat.roughness = 0.85
	mat.metallic = 0.0

	body_mesh = MeshInstance3D.new()
	body_mesh.name = "Body"
	body_mesh.mesh = mesh
	body_mesh.material_override = mat
	body_mesh.position = Vector3(0.0, 0.9, 0.0)
	body_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(body_mesh)


func _build_camera() -> void:
	rig = Node3D.new()
	rig.name = "CameraRig"
	rig.position = Vector3(0.0, 1.5, 0.0)
	add_child(rig)

	pivot = Node3D.new()
	pivot.name = "Pivot"
	rig.add_child(pivot)

	spring = SpringArm3D.new()
	spring.name = "SpringArm"
	spring.spring_length = THIRD_PERSON_DISTANCE
	spring.margin = 0.35
	spring.collision_mask = 1
	spring.add_excluded_object(get_rid())
	pivot.add_child(spring)

	camera = Camera3D.new()
	camera.name = "Camera"
	camera.fov = 72.0
	camera.near = 0.08
	camera.far = 12000.0
	spring.add_child(camera)
	camera.current = true


func _apply_view_mode() -> void:
	var third := TS.third_person
	spring.spring_length = THIRD_PERSON_DISTANCE if third else 0.0
	spring.margin = 0.35 if third else 0.05
	if body_mesh != null:
		body_mesh.visible = third
	if rig != null:
		rig.position.y = 1.5 if third else FIRST_PERSON_HEIGHT
	TS.third_person = third


# ---------------------------------------------------------------------------
# Input
# ---------------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if not input_enabled:
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var rel: Vector2 = event.relative
		add_look(rel * float(TS.mouse_sensitivity) * MOUSE_SENS_MULT)
	elif event.is_action_pressed("terraced_view"):
		TS.set_third_person(not TS.third_person)


func add_look(delta: Vector2) -> void:
	_look_accum += delta


func request_jump() -> void:
	_jump_buffer = JUMP_BUFFER_TIME


func set_spawn(pos: Vector3) -> void:
	_spawn_point = pos
	global_position = pos


# ---------------------------------------------------------------------------
# Simulation
# ---------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	# --- look ---------------------------------------------------------------
	if _look_accum != Vector2.ZERO:
		var s := 0.0022
		var inv := -1.0 if TS.invert_look_y else 1.0
		yaw -= _look_accum.x * s
		pitch = clampf(pitch - _look_accum.y * s * inv, deg_to_rad(-85.0), deg_to_rad(80.0))
		_look_accum = Vector2.ZERO
	if rig != null:
		rig.rotation.y = yaw
	if pivot != null:
		pivot.rotation.x = pitch

	if not input_enabled:
		velocity.x = move_toward(velocity.x, 0.0, GROUND_FRICTION * delta * 4.0)
		velocity.z = move_toward(velocity.z, 0.0, GROUND_FRICTION * delta * 4.0)
		if not is_on_floor():
			velocity.y -= _gravity * delta
		move_and_slide()
		return

	_update_water()

	# --- movement intent ----------------------------------------------------
	var input_vec := Vector2.ZERO
	if TS.touch_controls_enabled and touch_move != Vector2.ZERO:
		input_vec = touch_move
	else:
		input_vec = Input.get_vector("terraced_left", "terraced_right", "terraced_forward", "terraced_back")

	var sprinting := Input.is_action_pressed("terraced_sprint") or touch_sprint
	var target_speed := SPRINT_SPEED if sprinting else WALK_SPEED
	if in_water:
		target_speed = minf(target_speed, SWIM_SPEED)

	var forward := Vector3(-sin(yaw), 0.0, -cos(yaw))
	var right := Vector3(cos(yaw), 0.0, -sin(yaw))
	var wish := forward * (-input_vec.y) + right * input_vec.x
	if wish.length_squared() > 1.0:
		wish = wish.normalized()

	var accel := GROUND_ACCEL if is_on_floor() else AIR_ACCEL
	var target := wish * target_speed
	var horizontal := Vector3(velocity.x, 0.0, velocity.z)
	if wish.length_squared() < 0.0001 and is_on_floor():
		horizontal = horizontal.move_toward(Vector3.ZERO, GROUND_FRICTION * delta * target_speed * 0.5)
	else:
		horizontal = horizontal.move_toward(target, accel * delta * 3.0)
	velocity.x = horizontal.x
	velocity.z = horizontal.z

	# --- water / gravity / jump ---------------------------------------------
	if in_water:
		# Buoyancy: rise towards the surface, never rocket out of it.
		var depth := water_surface - (global_position.y + 0.95)
		var rise := clampf(depth * 3.2, -1.2, 2.6)
		velocity.y = move_toward(velocity.y, rise, BUOYANCY * delta)
		_coyote = 0.0
		_jump_buffer = 0.0
		var was_wet := _was_on_floor
		move_and_slide()
		_was_on_floor = is_on_floor()
		if is_on_floor() and not was_wet:
			landed.emit()
		return

	if is_on_floor():
		_coyote = COYOTE_TIME
	else:
		_coyote = maxf(_coyote - delta, 0.0)
		velocity.y -= _gravity * delta

	_jump_buffer = maxf(_jump_buffer - delta, 0.0)
	if Input.is_action_just_pressed("terraced_jump"):
		_jump_buffer = JUMP_BUFFER_TIME

	if _jump_buffer > 0.0 and _coyote > 0.0:
		velocity.y = JUMP_VELOCITY
		_jump_buffer = 0.0
		_coyote = 0.0
		jumped.emit()

	var was := _was_on_floor
	move_and_slide()
	_was_on_floor = is_on_floor()
	if is_on_floor() and not was:
		landed.emit()

	# --- safety net ---------------------------------------------------------
	if global_position.y < -150.0:
		global_position = _spawn_point + Vector3(0.0, 2.0, 0.0)
		velocity = Vector3.ZERO


## True when the capsule centre is below the water surface of a river or lake.
## The carve field stores the bed height (already 0.55 m under the bed), so the
## surface sits 1.10 m above it.
func _update_water() -> void:
	in_water = false
	if field == null:
		return
	var surf := field.water_surface_at(global_position.x, global_position.z)
	if surf < -1000.0:
		return
	water_surface = surf
	in_water = (global_position.y + 0.95) < water_surface


func current_speed() -> float:
	return Vector2(velocity.x, velocity.z).length()


func altitude() -> float:
	return global_position.y
