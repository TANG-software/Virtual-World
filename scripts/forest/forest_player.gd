class_name ForestPlayer
extends CharacterBody3D
## Walker for World G.
##
## First person by default — a 4 m spring arm in a closed-canopy forest spends
## its life inside a tree. Third person is one toggle away.
##
## Trees are solid without a physics body each: the terrain keeps a list of trunk
## positions per chunk and the player pushes itself out of any trunk it walks
## into. That costs nothing at rest and keeps thousands of stems collision-free.

const WALK_SPEED := 3.4
const RUN_SPEED := 6.6
const WADE_SPEED := 1.9
const JUMP_VELOCITY := 5.2
const GRAVITY := 20.0
const ACCEL := 14.0
const AIR_ACCEL := 3.0
const FRICTION := 12.0
const COYOTE := 0.13
const JUMP_BUFFER := 0.15

var input_enabled := false
var touch_move := Vector2.ZERO
var touch_run := false

var field: ForestField
var terrain: ForestTerrain

var yaw := 0.0
var pitch := -0.05
var rig: Node3D
var pivot: Node3D
var spring: SpringArm3D
var camera: Camera3D
var body_mesh: MeshInstance3D
var in_water := false
var water_surface := 0.0

var _look := Vector2.ZERO
var _coyote := 0.0
var _buffer := 0.0
var _spawn := Vector3.ZERO


func _ready() -> void:
	motion_mode = CharacterBody3D.MOTION_MODE_GROUNDED
	up_direction = Vector3.UP
	floor_max_angle = deg_to_rad(50.0)
	floor_snap_length = 0.4
	collision_layer = 3
	collision_mask = 1
	_build()
	_apply_view()
	FC.add_listener(_apply_view)


func _build() -> void:
	var shape := CapsuleShape3D.new()
	shape.radius = 0.34
	shape.height = 1.75
	var col := CollisionShape3D.new()
	col.shape = shape
	col.position = Vector3(0.0, 0.875, 0.0)
	add_child(col)

	var mesh := CapsuleMesh.new()
	mesh.radius = 0.32
	mesh.height = 1.7
	mesh.radial_segments = 12
	mesh.rings = 4
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.36, 0.30, 0.22)
	mat.roughness = 0.9
	body_mesh = MeshInstance3D.new()
	body_mesh.mesh = mesh
	body_mesh.material_override = mat
	body_mesh.position = Vector3(0.0, 0.875, 0.0)
	add_child(body_mesh)

	rig = Node3D.new()
	rig.name = "Rig"
	rig.position = Vector3(0.0, 1.62, 0.0)
	add_child(rig)

	pivot = Node3D.new()
	rig.add_child(pivot)

	spring = SpringArm3D.new()
	spring.spring_length = 3.2
	spring.margin = 0.25
	spring.collision_mask = 1
	pivot.add_child(spring)

	camera = Camera3D.new()
	camera.fov = 75.0
	camera.near = 0.05
	camera.far = 120.0
	spring.add_child(camera)
	camera.current = true


func _apply_view() -> void:
	var third := FC.third_person
	spring.spring_length = 3.2 if third else 0.0
	spring.margin = 0.25 if third else 0.03
	if body_mesh != null:
		body_mesh.visible = third
	if rig != null:
		rig.position.y = 1.55 if third else 1.62


# ---------------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if not input_enabled:
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		add_look((event as InputEventMouseMotion).relative * FC.mouse_sensitivity)
	elif event.is_action_pressed("forest_view"):
		FC.set_third_person(not FC.third_person)


func add_look(delta: Vector2) -> void:
	_look += delta


func request_jump() -> void:
	_buffer = JUMP_BUFFER


func set_spawn(pos: Vector3) -> void:
	_spawn = pos
	global_position = pos


# ---------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if _look != Vector2.ZERO:
		var s := 0.0024
		var inv := -1.0 if FC.invert_look_y else 1.0
		yaw -= _look.x * s
		pitch = clampf(pitch - _look.y * s * inv, deg_to_rad(-85.0), deg_to_rad(80.0))
		_look = Vector2.ZERO
	if rig != null:
		rig.rotation.y = yaw
	if pivot != null:
		pivot.rotation.x = pitch

	_update_water()

	if not input_enabled:
		velocity.x = move_toward(velocity.x, 0.0, FRICTION * delta * 3.0)
		velocity.z = move_toward(velocity.z, 0.0, FRICTION * delta * 3.0)
		if not is_on_floor():
			velocity.y -= GRAVITY * delta
		move_and_slide()
		return

	var input := Vector2.ZERO
	if FC.touch_controls_enabled and touch_move != Vector2.ZERO:
		input = touch_move
	else:
		input = Input.get_vector("forest_left", "forest_right", "forest_forward", "forest_back")

	var running := Input.is_action_pressed("forest_run") or touch_run
	var speed := RUN_SPEED if running else WALK_SPEED
	if in_water:
		speed = WADE_SPEED

	var forward := Vector3(-sin(yaw), 0.0, -cos(yaw))
	var right := Vector3(cos(yaw), 0.0, -sin(yaw))
	var wish := forward * (-input.y) + right * input.x
	if wish.length_squared() > 1.0:
		wish = wish.normalized()

	var accel := ACCEL if is_on_floor() else AIR_ACCEL
	var horizontal := Vector3(velocity.x, 0.0, velocity.z)
	if wish.length_squared() < 0.0001 and is_on_floor():
		horizontal = horizontal.move_toward(Vector3.ZERO, FRICTION * delta * speed)
	else:
		horizontal = horizontal.move_toward(wish * speed, accel * delta * 3.0)
	velocity.x = horizontal.x
	velocity.z = horizontal.z

	if is_on_floor():
		_coyote = COYOTE
	else:
		_coyote = maxf(_coyote - delta, 0.0)
		velocity.y -= GRAVITY * delta

	_buffer = maxf(_buffer - delta, 0.0)
	if Input.is_action_just_pressed("forest_jump"):
		_buffer = JUMP_BUFFER
	if _buffer > 0.0 and _coyote > 0.0 and not in_water:
		velocity.y = JUMP_VELOCITY
		_buffer = 0.0
		_coyote = 0.0

	move_and_slide()
	_resolve_trunks()
	_keep_in_bounds()

	if global_position.y < -80.0:
		global_position = _spawn + Vector3(0.0, 2.0, 0.0)
		velocity = Vector3.ZERO


func _update_water() -> void:
	in_water = false
	if field == null:
		return
	var surf := field.water_surface_at(global_position.x, global_position.z)
	if surf < -1000.0:
		return
	water_surface = surf
	in_water = (global_position.y + 0.85) < surf


## Push out of any trunk we are standing inside. Cheap: only nearby chunks.
func _resolve_trunks() -> void:
	if terrain == null:
		return
	var trunks := terrain.trunks_near(global_position, 2.2)
	if trunks.is_empty():
		return
	var body_radius := 0.42
	for i in range(0, trunks.size(), 3):
		var dx := global_position.x - trunks[i]
		var dz := global_position.z - trunks[i + 1]
		var min_d := trunks[i + 2] + body_radius
		var d2 := dx * dx + dz * dz
		if d2 >= min_d * min_d or d2 < 0.000001:
			continue
		var d := sqrt(d2)
		var push := (min_d - d)
		global_position.x += (dx / d) * push
		global_position.z += (dz / d) * push
		# Kill the component of velocity going into the trunk.
		var nx := dx / d
		var nz := dz / d
		var vn := velocity.x * nx + velocity.z * nz
		if vn < 0.0:
			velocity.x -= vn * nx
			velocity.z -= vn * nz


func _keep_in_bounds() -> void:
	var limit := ForestField.HALF_SIZE - 4.0
	global_position.x = clampf(global_position.x, -limit, limit)
	global_position.z = clampf(global_position.z, -limit, limit)
