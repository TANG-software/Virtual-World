class_name TerracedTouch
extends Control
## On-screen controls for phones and tablets.
##
## Left half: a floating virtual stick. Right half: drag to look. Plus jump,
## sprint and a menu button. Everything is drawn with primitives, so there are
## no textures to ship, and it can be switched off entirely from Settings
## (or with the T key while testing on desktop).

signal menu_requested

const STICK_RADIUS := 88.0
const KNOB_RADIUS := 40.0
const JUMP_RADIUS := 62.0
const SPRINT_RADIUS := 50.0
const MENU_RADIUS := 30.0

const LOOK_SCALE := 0.55

var player: TerracedPlayer = null
var enabled := true

var _joy_index := -1
var _look_index := -1
var _sprint_index := -1
var _joy_origin := Vector2.ZERO
var _joy_pos := Vector2.ZERO
var _joy_vector := Vector2.ZERO
var _sprint_held := false

var _stick_center := Vector2.ZERO
var _jump_center := Vector2.ZERO
var _sprint_center := Vector2.ZERO
var _menu_center := Vector2.ZERO


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	process_mode = Node.PROCESS_MODE_ALWAYS
	get_viewport().size_changed.connect(_layout)
	TS.add_listener(_apply_settings)
	_layout()
	_apply_settings()


func _apply_settings() -> void:
	enabled = TS.touch_controls_enabled
	visible = enabled
	if not enabled:
		_release_all()
	queue_redraw()


## Temporarily hide the controls (used while a menu is open) without changing
## the user's setting.
func suspend(on: bool) -> void:
	visible = (not on) and enabled
	if on:
		_release_all()
	queue_redraw()


func _layout() -> void:
	var size := get_viewport_rect().size
	var pad := 26.0
	_stick_center = Vector2(STICK_RADIUS + pad + 30.0, size.y - STICK_RADIUS - pad - 10.0)
	_jump_center = Vector2(size.x - JUMP_RADIUS - pad - 24.0, size.y - JUMP_RADIUS - pad - 30.0)
	_sprint_center = Vector2(size.x - JUMP_RADIUS * 2.0 - SPRINT_RADIUS - pad - 60.0, size.y - SPRINT_RADIUS - pad - 6.0)
	_menu_center = Vector2(size.x - MENU_RADIUS - pad, MENU_RADIUS + pad)
	if _joy_index == -1:
		_joy_origin = _stick_center
		_joy_pos = _stick_center
	queue_redraw()


# ---------------------------------------------------------------------------
# Input
# ---------------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	if not enabled or not visible:
		return
	if event.is_action_pressed("terraced_touch_toggle"):
		TS.set_touch_controls(false)
		return

	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		var handled := false
		if touch.pressed:
			handled = _handle_press(touch.index, touch.position)
		else:
			handled = _handle_release(touch.index)
		if handled:
			get_viewport().set_input_as_handled()

	elif event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if drag.index == _joy_index:
			_update_stick(drag.position)
			get_viewport().set_input_as_handled()
		elif drag.index == _look_index and player != null:
			player.add_look(drag.relative * LOOK_SCALE)
			get_viewport().set_input_as_handled()


## Returns true when this touch belongs to the on-screen controls. Touches
## anywhere else (the TerracedHud button, a menu) are left for the GUI to handle.
func _handle_press(index: int, pos: Vector2) -> bool:
	if pos.distance_to(_menu_center) < MENU_RADIUS + 22.0:
		menu_requested.emit()
		return true
	if pos.distance_to(_jump_center) < JUMP_RADIUS + 26.0:
		if player != null:
			player.request_jump()
		return true
	if pos.distance_to(_sprint_center) < SPRINT_RADIUS + 26.0:
		_sprint_index = index
		_sprint_held = true
		if player != null:
			player.touch_sprint = true
		queue_redraw()
		return true
	# Left part of the screen drives the stick, the rest looks around.
	if pos.x < get_viewport_rect().size.x * 0.42:
		_joy_index = index
		_joy_origin = pos
		_joy_pos = pos
		_update_stick(pos)
		return true
	_look_index = index
	return true


func _handle_release(index: int) -> bool:
	if index == _joy_index:
		_joy_index = -1
		_joy_vector = Vector2.ZERO
		_joy_origin = _stick_center
		_joy_pos = _stick_center
		if player != null:
			player.touch_move = Vector2.ZERO
		queue_redraw()
		return true
	if index == _look_index:
		_look_index = -1
		return true
	if index == _sprint_index:
		_sprint_index = -1
		_sprint_held = false
		if player != null:
			player.touch_sprint = false
		queue_redraw()
		return true
	return false


func _update_stick(pos: Vector2) -> void:
	var delta := pos - _joy_origin
	if delta.length() > STICK_RADIUS:
		delta = delta.normalized() * STICK_RADIUS
	_joy_pos = _joy_origin + delta
	_joy_vector = delta / STICK_RADIUS
	if player != null:
		player.touch_move = _joy_vector
	queue_redraw()


func _release_all() -> void:
	_joy_index = -1
	_look_index = -1
	_sprint_index = -1
	_sprint_held = false
	_joy_vector = Vector2.ZERO
	_joy_origin = _stick_center
	_joy_pos = _stick_center
	if player != null:
		player.touch_move = Vector2.ZERO
		player.touch_sprint = false


# ---------------------------------------------------------------------------
# Drawing
# ---------------------------------------------------------------------------

func _draw() -> void:
	if not enabled:
		return
	var font := ThemeDB.fallback_font
	var font_size := 15

	# --- stick -------------------------------------------------------------
	var base := _joy_origin if _joy_index != -1 else _stick_center
	draw_circle(base, STICK_RADIUS, Color(1, 1, 1, 0.055))
	draw_arc(base, STICK_RADIUS, 0.0, TAU, 48, Color(1, 1, 1, 0.22), 2.0, true)
	draw_arc(base, STICK_RADIUS * 0.45, 0.0, TAU, 32, Color(1, 1, 1, 0.10), 1.5, true)
	draw_circle(_joy_pos, KNOB_RADIUS, Color(1, 1, 1, 0.16))
	draw_arc(_joy_pos, KNOB_RADIUS, 0.0, TAU, 32, Color(1, 1, 1, 0.42), 2.0, true)

	# --- jump --------------------------------------------------------------
	draw_circle(_jump_center, JUMP_RADIUS, Color(0.55, 0.80, 0.62, 0.18))
	draw_arc(_jump_center, JUMP_RADIUS, 0.0, TAU, 40, Color(0.72, 0.95, 0.78, 0.55), 2.5, true)
	draw_string(font, _jump_center + Vector2(-JUMP_RADIUS, 5.0), "JUMP",
		HORIZONTAL_ALIGNMENT_CENTER, JUMP_RADIUS * 2.0, font_size, Color(1, 1, 1, 0.85))

	# --- sprint ------------------------------------------------------------
	var sprint_col := Color(0.95, 0.80, 0.45, 0.30) if _sprint_held else Color(0.95, 0.80, 0.45, 0.14)
	draw_circle(_sprint_center, SPRINT_RADIUS, sprint_col)
	draw_arc(_sprint_center, SPRINT_RADIUS, 0.0, TAU, 36, Color(0.98, 0.86, 0.55, 0.5), 2.0, true)
	draw_string(font, _sprint_center + Vector2(-SPRINT_RADIUS, 4.0), "RUN",
		HORIZONTAL_ALIGNMENT_CENTER, SPRINT_RADIUS * 2.0, font_size - 2, Color(1, 1, 1, 0.8))

	# --- menu --------------------------------------------------------------
	draw_circle(_menu_center, MENU_RADIUS, Color(0, 0, 0, 0.28))
	draw_arc(_menu_center, MENU_RADIUS, 0.0, TAU, 28, Color(1, 1, 1, 0.42), 2.0, true)
	for i in range(3):
		var y := _menu_center.y - 8.0 + float(i) * 8.0
		draw_line(Vector2(_menu_center.x - 12.0, y), Vector2(_menu_center.x + 12.0, y),
			Color(1, 1, 1, 0.85), 2.0, true)
