class_name VistaTouchControls
extends CanvasLayer
## On-screen controls for phones and tablets (works with a mouse too, so the
## layout can be tested on desktop).
##
## Left zone  : floating virtual joystick — it appears wherever the thumb lands.
## Right zone : drag to look around.
## Buttons    : jump, sprint toggle, fly toggle, pause.
##
## The whole layer is switched off by Settings.touch_controls, and every widget
## re-lays itself out on viewport resize so it stays usable in both landscape
## and portrait.

signal pause_pressed

const LOOK_SENSITIVITY := 0.0045

var player: VistaPlayer

var _layer: DrawLayer
var _root: Control
var _buttons: Array[Button] = []
var _btn_jump: Button
var _btn_sprint: Button
var _btn_fly: Button
var _btn_pause: Button

var _joy_index: int = -1
var _joy_origin := Vector2.ZERO
## Resting place of the joystick, drawn faintly so a thumb knows where to land
## before it has ever touched the screen.
var _joy_home := Vector2.ZERO
var _joy_knob := Vector2.ZERO
var _joy_radius: float = 90.0
var _look_index: int = -1
var _look_last := Vector2.ZERO
var _enabled: bool = true
## Godot mirrors touch as mouse events for the GUI (which is what makes the
## buttons work), so the mouse fallback must be off on a real touchscreen or the
## mirrored events fight the touch ones for the same gesture.
var _mouse_fallback: bool = not DisplayServer.is_touchscreen_available()

class DrawLayer extends Control:
	var host = null
	func _draw() -> void:
		if host != null:
			host.paint(self)

func setup() -> void:
	layer = 10
	_root = Control.new()
	_root.name = "Root"
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)

	_layer = DrawLayer.new()
	_layer.host = self
	_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_layer)

	_btn_jump = _make_button("Jump", Color(0.36, 0.72, 0.95, 0.30))
	_btn_sprint = _make_button("Run", Color(0.95, 0.75, 0.35, 0.26))
	_btn_fly = _make_button("Fly", Color(0.72, 0.55, 0.95, 0.26))
	_btn_pause = _make_button("II", Color(0.15, 0.18, 0.22, 0.45))

	_btn_jump.button_down.connect(func() -> void:
		if player != null:
			player.touch_jump = true)
	_btn_sprint.toggle_mode = true
	_btn_sprint.toggled.connect(func(on: bool) -> void:
		if player != null:
			player.touch_sprint = on)
	_btn_fly.pressed.connect(func() -> void:
		if player != null:
			player.fly_mode = not player.fly_mode
			_btn_fly.text = "Land" if player.fly_mode else "Fly")
	_btn_pause.pressed.connect(func() -> void: pause_pressed.emit())

	VistaSettings.touch_controls_changed.connect(_on_setting_changed)
	get_viewport().size_changed.connect(_layout)
	_on_setting_changed(VistaSettings.touch_controls)
	_layout()

func _make_button(label: String, tint: Color) -> Button:
	var b := Button.new()
	b.text = label
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 20)
	b.add_theme_color_override("font_color", Color(1, 1, 1, 0.95))
	b.add_theme_color_override("font_pressed_color", Color(1, 1, 1, 1))
	var sb := StyleBoxFlat.new()
	sb.bg_color = tint
	sb.corner_radius_top_left = 999
	sb.corner_radius_top_right = 999
	sb.corner_radius_bottom_left = 999
	sb.corner_radius_bottom_right = 999
	sb.border_width_left = 2
	sb.border_width_top = 2
	sb.border_width_right = 2
	sb.border_width_bottom = 2
	sb.border_color = Color(1, 1, 1, 0.22)
	var sbp: StyleBoxFlat = sb.duplicate() as StyleBoxFlat
	sbp.bg_color = Color(tint.r, tint.g, tint.b, minf(tint.a * 1.9, 0.85))
	b.add_theme_stylebox_override("normal", sb)
	b.add_theme_stylebox_override("hover", sb)
	b.add_theme_stylebox_override("pressed", sbp)
	b.add_theme_stylebox_override("focus", sb)
	b.add_theme_stylebox_override("disabled", sb)
	_root.add_child(b)
	_buttons.append(b)
	return b

func _layout() -> void:
	var vs := get_viewport().get_visible_rect().size
	var short: float = minf(vs.x, vs.y)
	var btn: float = clampf(short * 0.135, 56.0, 118.0)
	var margin: float = btn * 0.45
	_joy_radius = clampf(short * 0.17, 66.0, 150.0)
	_joy_home = Vector2(vs.x * 0.19, vs.y * 0.76)
	if _layer != null:
		_layer.queue_redraw()

	_btn_pause.size = Vector2(btn * 0.72, btn * 0.72)
	_btn_pause.position = Vector2(vs.x - _btn_pause.size.x - margin * 0.7, margin * 0.7)

	_btn_jump.size = Vector2(btn * 1.18, btn * 1.18)
	_btn_jump.position = Vector2(vs.x - _btn_jump.size.x - margin, vs.y - _btn_jump.size.y - margin)

	_btn_sprint.size = Vector2(btn * 0.92, btn * 0.92)
	_btn_sprint.position = Vector2(_btn_jump.position.x - _btn_sprint.size.x - btn * 0.24,
			vs.y - _btn_sprint.size.y - margin * 1.05)

	_btn_fly.size = Vector2(btn * 0.92, btn * 0.92)
	_btn_fly.position = Vector2(_btn_jump.position.x - _btn_fly.size.x - btn * 0.24,
			_btn_sprint.position.y - _btn_fly.size.y - btn * 0.2)
	for b in _buttons:
		b.add_theme_font_size_override("font_size", int(clampf(btn * 0.24, 13.0, 22.0)))

func _on_setting_changed(enabled: bool) -> void:
	_enabled = enabled
	visible = enabled
	if not enabled:
		_joy_index = -1
		_look_index = -1
		if player != null:
			player.move_input = Vector2.ZERO
	set_process_input(enabled)

# ---------------------------------------------------------------- input -----

func _hit_button(p: Vector2) -> bool:
	for b in _buttons:
		if b.visible and b.get_global_rect().grow(8.0).has_point(p):
			return true
	return false

func _input(event: InputEvent) -> void:
	if not _enabled:
		return
	var vs := get_viewport().get_visible_rect().size
	if event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if st.pressed:
			if _hit_button(st.position):
				return
			if st.position.x < vs.x * 0.45 and st.position.y > vs.y * 0.30 and _joy_index == -1:
				_joy_index = st.index
				_joy_origin = st.position
				_joy_knob = st.position
				_layer.queue_redraw()
			elif _look_index == -1:
				_look_index = st.index
				_look_last = st.position
		else:
			if st.index == _joy_index:
				_joy_index = -1
				if player != null:
					player.move_input = Vector2.ZERO
				_layer.queue_redraw()
			elif st.index == _look_index:
				_look_index = -1
	elif event is InputEventScreenDrag:
		var sd := event as InputEventScreenDrag
		if sd.index == _joy_index:
			_update_joystick(sd.position)
		elif sd.index == _look_index:
			_apply_look(sd.position - _look_last)
			_look_last = sd.position
	elif event is InputEventMouseButton and _mouse_fallback:
		# Mouse fallback so the layout is testable without a touchscreen.
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				if _hit_button(mb.position):
					return
				if mb.position.x < vs.x * 0.45 and mb.position.y > vs.y * 0.30 and _joy_index == -1:
					_joy_index = 0
					_joy_origin = mb.position
					_joy_knob = mb.position
					_layer.queue_redraw()
				elif _look_index == -1:
					_look_index = 0
					_look_last = mb.position
			else:
				if _joy_index == 0:
					_joy_index = -1
					if player != null:
						player.move_input = Vector2.ZERO
					_layer.queue_redraw()
				elif _look_index == 0:
					_look_index = -1
	elif event is InputEventMouseMotion and _mouse_fallback:
		var mm := event as InputEventMouseMotion
		if _look_index == 0 and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			_apply_look(mm.relative)
		elif _joy_index == 0:
			_update_joystick(mm.position)

func _update_joystick(pos: Vector2) -> void:
	var offset: Vector2 = pos - _joy_origin
	var r: float = _joy_radius
	if offset.length() > r:
		offset = offset.normalized() * r
	_joy_knob = _joy_origin + offset
	var v: Vector2 = offset / r
	if v.length() < 0.14:
		v = Vector2.ZERO
	if player != null:
		player.move_input = v
	_layer.queue_redraw()

func _apply_look(delta: Vector2) -> void:
	if player == null:
		return
	var s: float = LOOK_SENSITIVITY * VistaSettings.sensitivity
	player.look_delta += Vector2(delta.x * s, delta.y * s * (1.0 if VistaSettings.invert_y else -1.0))

# ---------------------------------------------------------------- paint -----

func paint(ci: CanvasItem) -> void:
	if _joy_index == -1:
		# Idle state: a ghost of the pad, not a hole in the screen.
		ci.draw_circle(_joy_home, _joy_radius, Color(1, 1, 1, 0.045))
		ci.draw_arc(_joy_home, _joy_radius, 0.0, TAU, 48, Color(1, 1, 1, 0.17), 2.0, true)
		ci.draw_circle(_joy_home, _joy_radius * 0.40, Color(0.85, 0.93, 1.0, 0.11))
		return
	ci.draw_circle(_joy_origin, _joy_radius, Color(1, 1, 1, 0.10))
	ci.draw_arc(_joy_origin, _joy_radius, 0.0, TAU, 48, Color(1, 1, 1, 0.30), 2.5, true)
	ci.draw_circle(_joy_knob, _joy_radius * 0.40, Color(0.85, 0.93, 1.0, 0.34))
	ci.draw_arc(_joy_knob, _joy_radius * 0.40, 0.0, TAU, 32, Color(1, 1, 1, 0.55), 2.0, true)
