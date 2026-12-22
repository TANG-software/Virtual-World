class_name HighlandCameraRig
extends Node3D
## Pillar 3 — third-person orbit camera (and a first-person mode).
##
## OWNER: pillar 3 agent. Contract:
##
##   methods   follow(target)        start tracking a node
##             apply_look(dx, dy)    called by touch controls
##             flat_basis()          yaw-only basis, used by HighlandPlayer for movement
##             toggle_first_person()
##             shake(amount)
##
## A SpringArm3D does the collision work: it pulls the camera in when a hill or
## a tree gets between the player and the lens, so the camera never ends up
## inside the terrain — the single most common way a third-person game feels
## broken.

const MOUSE_SENSITIVITY := 0.0022
const TOUCH_SENSITIVITY := 0.0032
const PITCH_MIN := deg_to_rad(-78.0)
const PITCH_MAX := deg_to_rad(58.0)
const FOLLOW_SPEED := 16.0

var target: Node3D
var camera: Camera3D
var spring: SpringArm3D

var yaw := 0.0
var pitch := -0.20
var first_person := false
var distance := 5.2

var _shake := 0.0
var _fov_target := 78.0
var _follow := Vector3.ZERO


func _ready() -> void:
	spring = SpringArm3D.new()
	spring.name = "Spring"
	spring.spring_length = distance
	spring.margin = 0.35
	spring.collision_mask = 1
	add_child(spring)

	camera = Camera3D.new()
	camera.name = "Camera"
	camera.fov = HighlandConfig.camera_fov
	camera.near = 0.08
	camera.far = 9000.0
	camera.current = true
	spring.add_child(camera)

	_fov_target = HighlandConfig.camera_fov
	HighlandConfig.settings_changed.connect(_on_settings_changed)


func _on_settings_changed() -> void:
	_fov_target = HighlandConfig.camera_fov


func follow(node: Node3D) -> void:
	target = node
	if node is CollisionObject3D:
		spring.add_excluded_object((node as CollisionObject3D).get_rid())
	if node:
		_follow = node.global_position + Vector3(0.0, 1.5, 0.0)
		global_position = _follow


func _physics_process(delta: float) -> void:
	if target == null:
		return

	# Smooth follow: the rig chases the head, it is not welded to it.
	var want := target.global_position + Vector3(0.0, 1.45, 0.0)
	_follow = _follow.lerp(want, clampf(delta * FOLLOW_SPEED, 0.0, 1.0))
	global_position = _follow

	rotation = Vector3(0.0, yaw, 0.0)
	spring.rotation = Vector3(pitch, 0.0, 0.0)

	# First person: no arm, and the body is hidden so it cannot clip the lens.
	spring.spring_length = lerpf(spring.spring_length, 0.0 if first_person else distance, clampf(delta * 10.0, 0.0, 1.0))

	# Camera shake from landings and footsteps.
	if _shake > 0.001:
		_shake = maxf(_shake - delta * 2.2, 0.0)
		var t := Time.get_ticks_msec() * 0.001
		camera.h_offset = sin(t * 47.0) * _shake * 0.22
		camera.v_offset = sin(t * 61.0) * _shake * 0.18
	else:
		camera.h_offset = 0.0
		camera.v_offset = 0.0

	camera.fov = lerpf(camera.fov, _fov_target, clampf(delta * 6.0, 0.0, 1.0))


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var s := MOUSE_SENSITIVITY * HighlandConfig.mouse_sensitivity
		apply_look(event.relative.x * s, event.relative.y * s)

	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		# Never steal the click when the on-screen controls are driving input.
		if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED \
				and not HighlandConfig.is_touch_device() \
				and not HighlandConfig.wants_touch_controls():
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

	elif event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


## Touch and mouse both funnel through here. dx/dy are already scaled by the
## caller's sensitivity preference where relevant.
func apply_look(dx: float, dy: float) -> void:
	var invert := -1.0 if HighlandConfig.invert_look_y else 1.0
	yaw -= dx
	pitch = clampf(pitch - dy * invert, PITCH_MIN, PITCH_MAX)


func shake(amount: float) -> void:
	_shake = clampf(maxf(_shake, amount), 0.0, 1.0)


func toggle_first_person() -> void:
	first_person = not first_person
	var player := target as HighlandPlayer
	if player:
		player.set_body_visible(not first_person)


func flat_basis() -> Basis:
	return Basis(Vector3.UP, yaw)


## Camera forward on the ground plane — handy for interactions.
func forward_flat() -> Vector3:
	return -flat_basis().z
