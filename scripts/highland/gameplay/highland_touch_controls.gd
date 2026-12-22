class_name HighlandTouchControls
extends Control
## Pillar 3 — on-screen controls for phones and tablets.
##
## OWNER: pillar 3 agent. Contract:
##
##   signals   move_changed(vec)     -1..1 per axis, from the left stick
##             look_changed(delta)   raw pixels dragged on the right half
##             jump_pressed / camera_pressed / menu_pressed / fly_pressed
##             sprint_changed(on)
##   methods   set_sprint_state(on)
##
## All input is handled by hand in `_input` rather than with Control buttons,
## because a phone sends several fingers at once and Godot's built-in Button
## only ever sees the one touch that it emulates as a mouse. Here every finger
## is tracked by index: one owns the stick, one owns the camera, and a third can
## still press JUMP without any of them letting go.
##
## Everything is drawn with `_draw()` — no textures, no theme — so the controls
## scale to any screen and cost nothing to ship.

signal move_changed(value: Vector2)
signal look_changed(delta: Vector2)
signal jump_pressed
signal camera_pressed
signal menu_pressed
signal fly_pressed
signal sprint_changed(on: bool)

const LOOK_AREA_START := 0.28

var _joy_center := Vector2.ZERO
var _joy_radius := 100.0
var _knob := Vector2.ZERO

var _buttons: Array = []
var _move_index := -1
var _look_index := -1
var _last_look := Vector2.ZERO
var _sprint_on := false


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	resized.connect(_layout)
	_layout()


func _layout() -> void:
	var s := size
	if s.x < 1.0 or s.y < 1.0:
		return

	var short := minf(s.x, s.y)
	_joy_radius = clampf(short * 0.155, 58.0, 136.0)
	var margin := clampf(short * 0.05, 16.0, 46.0)

	_joy_center = Vector2(margin + _joy_radius, s.y - margin - _joy_radius)

	var br := clampf(short * 0.078, 28.0, 58.0)
	var bx := s.x - margin - br
	var by := s.y - margin - br

	_buttons = [
		{"id": "jump", "center": Vector2(bx, by), "radius": br, "label": "JUMP", "index": -1},
		{"id": "sprint", "center": Vector2(bx - br * 2.35, by + br * 0.12), "radius": br * 0.86, "label": "RUN", "index": -1},
		{"id": "camera", "center": Vector2(bx, by - br * 2.35), "radius": br * 0.82, "label": "CAM", "index": -1},
		{"id": "fly", "center": Vector2(bx - br * 2.35, by - br * 2.25), "radius": br * 0.70, "label": "FLY", "index": -1},
		{"id": "menu", "center": Vector2(s.x - margin - br * 0.85, margin + br * 0.85), "radius": br * 0.80, "label": "MENU", "index": -1},
	]
	queue_redraw()


# --- drawing -----------------------------------------------------------------

func _draw() -> void:
	var font := ThemeDB.fallback_font
	if font == null:
		return

	# --- left stick ---
	draw_circle(_joy_center, _joy_radius, Color(1.0, 1.0, 1.0, 0.10))
	draw_arc(_joy_center, _joy_radius, 0.0, TAU, 56, Color(1.0, 1.0, 1.0, 0.26), 2.0, true)

	var knob := _joy_center + _knob * _joy_radius * 0.82
	draw_circle(knob, _joy_radius * 0.40, Color(1.0, 1.0, 1.0, 0.26))
	draw_arc(knob, _joy_radius * 0.40, 0.0, TAU, 40, Color(1.0, 1.0, 1.0, 0.55), 2.0, true)

	# --- buttons ---
	for b in _buttons:
		var center: Vector2 = b["center"]
		var radius: float = b["radius"]
		var pressed: bool = b["index"] >= 0
		var fill := Color(0.55, 0.78, 1.0, 0.38) if pressed else Color(1.0, 1.0, 1.0, 0.10)
		draw_circle(center, radius, fill)
		draw_arc(center, radius, 0.0, TAU, 40, Color(1.0, 1.0, 1.0, 0.34), 2.0, true)

		var label: String = b["label"]
		if b["id"] == "sprint" and _sprint_on:
			label = "RUN*"
		var fs := int(radius * 0.62)
		var width := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var max_width := radius * 1.5
		if width > max_width:
			fs = int(float(fs) * max_width / width)
		fs = maxi(fs, 8)
		var ts := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		draw_string(
			font,
			center + Vector2(-ts.x * 0.5, ts.y * 0.34),
			label,
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			fs,
			Color(1.0, 1.0, 1.0, 0.92)
		)


# --- input -------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	if not visible:
		return

	if event is InputEventScreenTouch:
		_handle_touch(event.index, event.position, event.pressed)
	elif event is InputEventScreenDrag:
		_handle_drag(event.index, event.position)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		# Desktop fallback so the controls can be tested without a phone.
		_handle_touch(0, event.position, event.pressed)
	elif event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
		_handle_drag(0, event.position)


func _handle_touch(index: int, pos: Vector2, pressed: bool) -> void:
	if pressed:
		for b in _buttons:
			if b["index"] >= 0:
				continue
			var center: Vector2 = b["center"]
			var radius: float = b["radius"]
			if pos.distance_to(center) <= radius * 1.12:
				b["index"] = index
				_fire(b["id"])
				queue_redraw()
				return

		if pos.distance_to(_joy_center) <= _joy_radius * 1.65:
			if _move_index < 0:
				_move_index = index
				_update_stick(pos)
			return

		if pos.x > size.x * LOOK_AREA_START and _look_index < 0:
			_look_index = index
			_last_look = pos
		return

	# --- release ---
	for b in _buttons:
		if b["index"] == index:
			b["index"] = -1
			queue_redraw()

	if index == _move_index:
		_move_index = -1
		_knob = Vector2.ZERO
		move_changed.emit(Vector2.ZERO)
		queue_redraw()

	if index == _look_index:
		_look_index = -1


func _handle_drag(index: int, pos: Vector2) -> void:
	if index == _move_index:
		_update_stick(pos)
	elif index == _look_index:
		var d := pos - _last_look
		_last_look = pos
		look_changed.emit(d)


func _update_stick(pos: Vector2) -> void:
	var v := pos - _joy_center
	var r := _joy_radius * 0.82
	if v.length() > r:
		v = v.normalized() * r
	_knob = v / r
	if _knob.length() < 0.12:
		_knob = Vector2.ZERO
	move_changed.emit(_knob)
	queue_redraw()


func _fire(id: String) -> void:
	match id:
		"jump":
			jump_pressed.emit()
		"sprint":
			_sprint_on = not _sprint_on
			sprint_changed.emit(_sprint_on)
		"camera":
			camera_pressed.emit()
		"fly":
			fly_pressed.emit()
		"menu":
			menu_pressed.emit()


# --- public API --------------------------------------------------------------

func set_sprint_state(on: bool) -> void:
	_sprint_on = on
	queue_redraw()


## Forget every finger. Called when the controls are hidden mid-touch so a
## stuck joystick cannot keep the player walking after the menu opens.
func release_all() -> void:
	for b in _buttons:
		b["index"] = -1
	_move_index = -1
	_look_index = -1
	_knob = Vector2.ZERO
	move_changed.emit(Vector2.ZERO)
	queue_redraw()
