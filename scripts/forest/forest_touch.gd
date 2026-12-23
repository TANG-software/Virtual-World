class_name ForestTouch
extends Control
## On-screen controls for World G. Left third of the screen is a floating stick,
## the rest is look-drag, plus jump, run and menu. Drawn with primitives, so
## nothing to ship and it scales to any aspect ratio.

signal menu_requested

const STICK_RADIUS := 86.0
const KNOB_RADIUS := 38.0
const JUMP_RADIUS := 58.0
const RUN_RADIUS := 46.0
const MENU_RADIUS := 28.0
const LOOK_SCALE := 0.55

var player: ForestPlayer = null
var enabled := true

var _joy_index := -1
var _look_index := -1
var _run_index := -1
var _joy_origin := Vector2.ZERO
var _joy_pos := Vector2.ZERO
var _joy_vector := Vector2.ZERO
var _run_held := false

var _stick_center := Vector2.ZERO
var _jump_center := Vector2.ZERO
var _run_center := Vector2.ZERO
var _menu_center := Vector2.ZERO


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	process_mode = Node.PROCESS_MODE_ALWAYS
	get_viewport().size_changed.connect(_layout)
	FC.add_listener(_apply_settings)
	_layout()
	_apply_settings()


func _apply_settings() -> void:
	enabled = FC.touch_controls_enabled
	visible = enabled
	if not enabled:
		_release_all()
	queue_redraw()


func suspend(on: bool) -> void:
	visible = (not on) and enabled
	if on:
		_release_all()
	queue_redraw()


func _layout() -> void:
	var size := get_viewport_rect().size
	var pad := 24.0
	_stick_center = Vector2(STICK_RADIUS + pad + 26.0, size.y - STICK_RADIUS - pad)
	_jump_center = Vector2(size.x - JUMP_RADIUS - pad - 18.0, size.y - JUMP_RADIUS - pad - 24.0)
	_run_center = Vector2(size.x - JUMP_RADIUS * 2.0 - RUN_RADIUS - pad - 52.0, size.y - RUN_RADIUS - pad - 4.0)
	_menu_center = Vector2(size.x - MENU_RADIUS - pad, MENU_RADIUS + pad)
	if _joy_index == -1:
		_joy_origin = _stick_center
		_joy_pos = _stick_center
	queue_redraw()


# ---------------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	if not enabled or not visible:
		return
	if event.is_action_pressed("forest_touch_toggle"):
		FC.set_touch_controls(false)
		return

	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		var handled := false
		if touch.pressed:
			handled = _press(touch.index, touch.position)
		else:
			handled = _release(touch.index)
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


func _press(index: int, pos: Vector2) -> bool:
	if pos.distance_to(_menu_center) < MENU_RADIUS + 22.0:
		menu_requested.emit()
		return true
	if pos.distance_to(_jump_center) < JUMP_RADIUS + 24.0:
		if player != null:
			player.request_jump()
		return true
	if pos.distance_to(_run_center) < RUN_RADIUS + 24.0:
		_run_index = index
		_run_held = true
		if player != null:
			player.touch_run = true
		queue_redraw()
		return true
	if pos.x < get_viewport_rect().size.x * 0.42:
		_joy_index = index
		_joy_origin = pos
		_joy_pos = pos
		_update_stick(pos)
		return true
	_look_index = index
	return true


func _release(index: int) -> bool:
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
	if index == _run_index:
		_run_index = -1
		_run_held = false
		if player != null:
			player.touch_run = false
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
	_run_index = -1
	_run_held = false
	_joy_vector = Vector2.ZERO
	_joy_origin = _stick_center
	_joy_pos = _stick_center
	if player != null:
		player.touch_move = Vector2.ZERO
		player.touch_run = false


# ---------------------------------------------------------------------------

func _draw() -> void:
	if not enabled:
		return
	var font := ThemeDB.fallback_font
	var base := _joy_origin if _joy_index != -1 else _stick_center

	draw_circle(base, STICK_RADIUS, Color(1, 1, 1, 0.05))
	draw_arc(base, STICK_RADIUS, 0.0, TAU, 48, Color(1, 1, 1, 0.20), 2.0, true)
	draw_circle(_joy_pos, KNOB_RADIUS, Color(1, 1, 1, 0.15))
	draw_arc(_joy_pos, KNOB_RADIUS, 0.0, TAU, 32, Color(1, 1, 1, 0.40), 2.0, true)

	draw_circle(_jump_center, JUMP_RADIUS, Color(0.62, 0.82, 0.66, 0.16))
	draw_arc(_jump_center, JUMP_RADIUS, 0.0, TAU, 40, Color(0.74, 0.96, 0.80, 0.5), 2.5, true)
	draw_string(font, _jump_center + Vector2(-JUMP_RADIUS, 5.0), "JUMP",
		HORIZONTAL_ALIGNMENT_CENTER, JUMP_RADIUS * 2.0, 14, Color(1, 1, 1, 0.85))

	var run_col := Color(0.98, 0.86, 0.52, 0.28) if _run_held else Color(0.98, 0.86, 0.52, 0.12)
	draw_circle(_run_center, RUN_RADIUS, run_col)
	draw_arc(_run_center, RUN_RADIUS, 0.0, TAU, 36, Color(0.99, 0.90, 0.60, 0.5), 2.0, true)
	draw_string(font, _run_center + Vector2(-RUN_RADIUS, 4.0), "RUN",
		HORIZONTAL_ALIGNMENT_CENTER, RUN_RADIUS * 2.0, 12, Color(1, 1, 1, 0.8))

	draw_circle(_menu_center, MENU_RADIUS, Color(0, 0, 0, 0.28))
	draw_arc(_menu_center, MENU_RADIUS, 0.0, TAU, 28, Color(1, 1, 1, 0.42), 2.0, true)
	for i in range(3):
		var y := _menu_center.y - 7.0 + float(i) * 7.0
		draw_line(Vector2(_menu_center.x - 11.0, y), Vector2(_menu_center.x + 11.0, y),
			Color(1, 1, 1, 0.85), 2.0, true)
