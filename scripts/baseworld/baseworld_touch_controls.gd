## BaseWorldTouchControls — the on-screen gamepad.
##
## Owner: agent-world-base.
##
## Layout
##   * left 45 % of the screen: floating joystick (appears where the thumb lands)
##   * right 55 %: drag to look
##   * bottom right: JUMP / SPRINT (hold) / FLY / MENU
##
## Everything is drawn in code, so there are no textures to import and the whole
## layout scales from a 5" phone to a tablet. Safe area insets are respected so the
## buttons never sit under a notch.
class_name BaseWorldTouchControls
extends Control

signal jump_pressed()
signal sprint_changed(held: bool)
signal fly_pressed()
signal menu_pressed()

const JOY_DEADZONE := 0.14

var enabled := true
var player: BaseWorldPlayer

var _joy_index: int = -1
var _joy_center := Vector2.ZERO
var _joy_tip := Vector2.ZERO
var _joy_radius: float = 110.0
var _joy_vector := Vector2.ZERO

var _look_index: int = -1
var _look_last := Vector2.ZERO

var _btn_touch: Dictionary = {}          # touch index -> button id
var _btn_pressed: Dictionary = {}        # button id -> true
var _buttons: Dictionary = {}            # button id -> {center, radius, label, kind}
var _safe := Rect2()

var _font: Font
var _ui_alpha := 0.42


func _ready() -> void:
	name = "BaseWorldTouchControls"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_font = ThemeDB.fallback_font
	_layout()
	resized.connect(_layout)
	BaseWorldSettings.add_listener(self)
	visible = BaseWorldSettings.touch_controls_enabled
	enabled = visible


func _on_touch_setting_changed(value: bool) -> void:
	enabled = value
	visible = value


# ------------------------------------------------------------------ layout

func _layout() -> void:
	var rect := get_viewport_rect()
	var safe := DisplayServer.get_display_safe_area()
	if safe.size.x > 0 and safe.size.y > 0 and OS.has_feature("mobile"):
		_safe = Rect2(safe.position, safe.size)
	else:
		_safe = Rect2(Vector2.ZERO, rect.size)

	var size_px: Vector2 = _safe.size
	var unit: float = minf(size_px.x, size_px.y)
	_joy_radius = clampf(unit * 0.155, 72.0, 170.0)

	var btn_r: float = clampf(unit * 0.072, 34.0, 74.0)
	var margin: float = btn_r * 0.85
	var base := Vector2(
		_safe.position.x + size_px.x - margin - btn_r,
		_safe.position.y + size_px.y - margin - btn_r
	)
	_buttons = {
		"baseworld_jump": {"center": base, "radius": btn_r * 1.18, "label": "JUMP", "kind": "tap"},
		"baseworld_sprint": {
			"center": base + Vector2(-btn_r * 2.35, -btn_r * 0.35),
			"radius": btn_r * 0.92, "label": "RUN", "kind": "hold"
		},
		"fly": {
			"center": base + Vector2(-btn_r * 1.05, -btn_r * 2.15),
			"radius": btn_r * 0.78, "label": "FLY", "kind": "tap"
		},
		"menu": {
			"center": Vector2(
				_safe.position.x + size_px.x - margin * 0.7 - btn_r * 0.6,
				_safe.position.y + margin * 0.7 + btn_r * 0.6
			),
			"radius": btn_r * 0.62, "label": "II", "kind": "tap"
		},
	}
	queue_redraw()


# ------------------------------------------------------------------ input

func _input(event: InputEvent) -> void:
	if not enabled or not visible:
		return

	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.pressed:
			_touch_down(t.index, t.position)
		else:
			_touch_up(t.index)
	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		_touch_drag(d.index, d.position)
	elif event is InputEventMouseButton and event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_touch_down(0, mb.position)
			else:
				_touch_up(0)
	elif event is InputEventMouseMotion:
		if _look_index == 0 or _joy_index == 0:
			_touch_drag(0, (event as InputEventMouseMotion).position)


func _touch_down(index: int, pos: Vector2) -> void:
	# buttons first: they sit on top of the look area
	for id in _buttons:
		var b: Dictionary = _buttons[id]
		if pos.distance_to(b["center"]) <= float(b["radius"]) * 1.05:
			_btn_touch[index] = id
			_btn_pressed[id] = true
			_on_button_down(id)
			queue_redraw()
			return

	if pos.x < _safe.position.x + _safe.size.x * 0.45:
		if _joy_index == -1:
			_joy_index = index
			_joy_center = pos
			_joy_tip = pos
			_joy_vector = Vector2.ZERO
			queue_redraw()
	else:
		if _look_index == -1:
			_look_index = index
			_look_last = pos


func _touch_drag(index: int, pos: Vector2) -> void:
	if index == _joy_index:
		var offset := pos - _joy_center
		if offset.length() > _joy_radius:
			# let the stick origin follow the thumb so it never feels stuck
			_joy_center = pos - offset.normalized() * _joy_radius
			offset = pos - _joy_center
		_joy_tip = pos
		var v := offset / _joy_radius
		if v.length() < JOY_DEADZONE:
			v = Vector2.ZERO
		_joy_vector = v
		if player != null:
			player.touch_move = v
		queue_redraw()
	elif index == _look_index:
		var delta := pos - _look_last
		_look_last = pos
		if player != null:
			player.touch_look += delta
	elif _btn_touch.has(index):
		# sliding off a hold button releases it
		var id: String = _btn_touch[index]
		var b: Dictionary = _buttons.get(id, {})
		if not b.is_empty() and pos.distance_to(b["center"]) > float(b["radius"]) * 1.6:
			_touch_up(index)


func _touch_up(index: int) -> void:
	if index == _joy_index:
		_joy_index = -1
		_joy_vector = Vector2.ZERO
		if player != null:
			player.touch_move = Vector2.ZERO
		queue_redraw()
	elif index == _look_index:
		_look_index = -1
	elif _btn_touch.has(index):
		var id: String = _btn_touch[index]
		_btn_touch.erase(index)
		_btn_pressed.erase(id)
		if id == "baseworld_sprint":
			sprint_changed.emit(false)
			if player != null:
				player.sprint_held = false
		queue_redraw()


func _on_button_down(id: String) -> void:
	match id:
		"baseworld_jump":
			jump_pressed.emit()
			if player != null:
				player.jump_requested = true
		"baseworld_sprint":
			sprint_changed.emit(true)
			if player != null:
				player.sprint_held = true
		"fly":
			fly_pressed.emit()
			if player != null:
				player.fly_mode = not player.fly_mode
				player.velocity = Vector3.ZERO
		"menu":
			menu_pressed.emit()


## Release everything — used when the settings panel opens.
func release_all() -> void:
	_joy_index = -1
	_look_index = -1
	_joy_vector = Vector2.ZERO
	_btn_touch.clear()
	_btn_pressed.clear()
	if player != null:
		player.touch_move = Vector2.ZERO
		player.sprint_held = false
	queue_redraw()


# ------------------------------------------------------------------ drawing

func _draw() -> void:
	if not enabled:
		return

	# joystick
	var idle_center := Vector2(
		_safe.position.x + _joy_radius * 1.35,
		_safe.position.y + _safe.size.y - _joy_radius * 1.35
	)
	var centre: Vector2 = _joy_center if _joy_index != -1 else idle_center
	var alpha: float = _ui_alpha * (1.0 if _joy_index != -1 else 0.62)
	draw_circle(centre, _joy_radius, Color(0.05, 0.07, 0.09, alpha * 0.55))
	draw_arc(centre, _joy_radius, 0.0, TAU, 48, Color(1, 1, 1, alpha), 2.5, true)
	draw_circle(centre, _joy_radius * 0.42, Color(0.05, 0.07, 0.09, alpha * 0.5))
	draw_arc(centre, _joy_radius * 0.42, 0.0, TAU, 32, Color(1, 1, 1, alpha * 0.8), 2.0, true)
	var knob: Vector2 = centre + _joy_vector * _joy_radius
	draw_circle(knob, _joy_radius * 0.34, Color(0.85, 0.92, 1.0, alpha * 1.15))
	draw_arc(knob, _joy_radius * 0.34, 0.0, TAU, 32, Color(1, 1, 1, alpha * 1.4), 2.0, true)

	# buttons
	for id in _buttons:
		var b: Dictionary = _buttons[id]
		var pressed: bool = _btn_pressed.get(id, false)
		var r: float = b["radius"]
		var c: Vector2 = b["center"]
		var fill := Color(0.10, 0.14, 0.18, 0.50)
		if pressed:
			fill = Color(0.36, 0.72, 0.98, 0.55)
		draw_circle(c, r, fill)
		draw_arc(c, r, 0.0, TAU, 40, Color(1, 1, 1, 0.45), 2.0, true)
		var label: String = b["label"]
		var fsize: int = int(r * 0.62)
		var text_size: Vector2 = _font.get_string_size(label, HORIZONTAL_ALIGNMENT_CENTER, -1, fsize)
		draw_string(
			_font, c - text_size * 0.5 + Vector2(0, text_size.y * 0.36), label,
			HORIZONTAL_ALIGNMENT_CENTER, -1, fsize, Color(1, 1, 1, 0.86)
		)

## Reactions to the shared options (see BaseWorldSettings.add_listener).
func on_baseworld_settings(kind: String) -> void:
	match kind:
		"touch":
			_on_touch_setting_changed(BaseWorldSettings.touch_controls_enabled)
