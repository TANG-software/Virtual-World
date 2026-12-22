class_name TouchControls
extends Control
## On-screen controls for phones and tablets.
##
## • left half  — virtual thumb stick (appears where you press)
## • right half — drag to look around
## • buttons    — jump, run, camera, fly
##
## Multi-touch is handled by tracking one finger per role, and touches that
## land on a button are left alone so the buttons still work normally.

signal settings_requested()

var player: PlayerController

const STICK_RADIUS := 92.0
const STICK_DEADZONE := 0.14

var _stick_origin := Vector2.ZERO
var _stick_pos := Vector2.ZERO
var _stick_active := false
var _stick_touch := -1

var _look_touch := -1
var _look_last := Vector2.ZERO

var _buttons: Array[Button] = []
var _run_button: Button
var _jump_button: Button


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build_buttons()
	visible = GameSettings.touch_controls
	GameSettings.settings_changed.connect(_on_settings_changed)


func _on_settings_changed(section: String) -> void:
	if section in ["controls", "all"]:
		visible = GameSettings.touch_controls
		if not visible:
			_reset_touches()


# ── Buttons ─────────────────────────────────────────────────────────────────

func _build_buttons() -> void:
	_jump_button = _make_button("JUMP", Vector2(-190, -190), Vector2(-70, -70), 118.0)
	_jump_button.button_down.connect(func() -> void:
		if player:
			player.request_jump())

	_run_button = _make_button("RUN", Vector2(-330, -170), Vector2(-210, -50), 100.0)
	_run_button.button_down.connect(func() -> void:
		if player:
			player.touch_run = true)
	_run_button.button_up.connect(func() -> void:
		if player:
			player.touch_run = false)

	_make_button("CAM", Vector2(-190, -320), Vector2(-90, -220), 84.0).button_down.connect(
		func() -> void:
			if player:
				player.toggle_camera())

	_make_button("FLY", Vector2(-320, -300), Vector2(-220, -200), 84.0).button_down.connect(
		func() -> void:
			if player:
				player.toggle_flight())

	_make_button("MENU", Vector2(-120, -40), Vector2(-16, -4), 68.0).button_down.connect(
		func() -> void:
			settings_requested.emit())


func _make_button(text: String, top_left: Vector2, bottom_right: Vector2, radius: float) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.anchor_left = 1.0
	b.anchor_top = 1.0
	b.anchor_right = 1.0
	b.anchor_bottom = 1.0
	b.offset_left = top_left.x
	b.offset_top = top_left.y
	b.offset_right = bottom_right.x
	b.offset_bottom = bottom_right.y
	b.add_theme_font_size_override("font_size", 14)
	b.add_theme_color_override("font_color", Color(0.95, 0.97, 1.0))
	b.add_theme_stylebox_override("normal", _round_style(Color(1, 1, 1, 0.13), radius))
	b.add_theme_stylebox_override("hover", _round_style(Color(1, 1, 1, 0.22), radius))
	b.add_theme_stylebox_override("pressed", _round_style(Color(0.36, 0.78, 0.92, 0.55), radius))
	add_child(b)
	_buttons.append(b)
	return b


func _round_style(bg: Color, radius: float) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.corner_radius_top_left = int(radius)
	sb.corner_radius_top_right = int(radius)
	sb.corner_radius_bottom_left = int(radius)
	sb.corner_radius_bottom_right = int(radius)
	sb.border_width_left = 1
	sb.border_width_right = 1
	sb.border_width_top = 1
	sb.border_width_bottom = 1
	sb.border_color = Color(1, 1, 1, 0.18)
	return sb


# ── Touch handling ──────────────────────────────────────────────────────────

func _input(event: InputEvent) -> void:
	if not visible:
		return

	if event is InputEventScreenTouch:
		var pos: Vector2 = event.position
		if event.pressed:
			if _is_over_button(pos):
				return
			if pos.x < size.x * 0.46:
				if _stick_touch == -1:
					_stick_touch = event.index
					_stick_active = true
					_stick_origin = pos
					_stick_pos = pos
					_update_stick(pos)
					queue_redraw()
			elif _look_touch == -1:
				_look_touch = event.index
				_look_last = pos
		else:
			if event.index == _stick_touch:
				_reset_stick()
			elif event.index == _look_touch:
				_look_touch = -1

	elif event is InputEventScreenDrag:
		var pos: Vector2 = event.position
		if event.index == _stick_touch:
			_update_stick(pos)
			queue_redraw()
		elif event.index == _look_touch:
			var delta := pos - _look_last
			_look_last = pos
			if player:
				player.add_look(delta, true)

	# Desktop fallback so the touch UI can be tested with a mouse.
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		var pos: Vector2 = event.position
		if event.pressed:
			if _is_over_button(pos):
				return
			if pos.x < size.x * 0.46:
				_stick_touch = -2
				_stick_active = true
				_stick_origin = pos
				_update_stick(pos)
				queue_redraw()
			else:
				_look_touch = -2
				_look_last = pos
		else:
			if _stick_touch == -2:
				_reset_stick()
			if _look_touch == -2:
				_look_touch = -1

	elif event is InputEventMouseMotion and _look_touch == -2:
		var delta: Vector2 = event.relative
		if player:
			player.add_look(delta * 2.0, true)


func _is_over_button(pos: Vector2) -> bool:
	for b in _buttons:
		if b.visible and b.get_global_rect().has_point(pos):
			return true
	return false


func _update_stick(pos: Vector2) -> void:
	var offset := pos - _stick_origin
	if offset.length() > STICK_RADIUS:
		offset = offset.normalized() * STICK_RADIUS
	_stick_pos = _stick_origin + offset
	var value := offset / STICK_RADIUS
	if value.length() < STICK_DEADZONE:
		value = Vector2.ZERO
	if player:
		player.set_touch_move(value)


func _reset_stick() -> void:
	_stick_touch = -1
	_stick_active = false
	queue_redraw()
	if player:
		player.set_touch_move(Vector2.ZERO)
		player.touch_run = false


func _reset_touches() -> void:
	_reset_stick()
	_look_touch = -1


# ── Drawing ─────────────────────────────────────────────────────────────────

func _draw() -> void:
	if not _stick_active:
		# Idle hint ring so the player knows where to put their thumb.
		var idle := Vector2(size.x * 0.16, size.y * 0.76)
		draw_circle(idle, STICK_RADIUS, Color(1, 1, 1, 0.06))
		draw_arc(idle, STICK_RADIUS, 0.0, TAU, 48, Color(1, 1, 1, 0.20), 2.0, true)
		return

	draw_circle(_stick_origin, STICK_RADIUS, Color(1, 1, 1, 0.07))
	draw_arc(_stick_origin, STICK_RADIUS, 0.0, TAU, 48, Color(1, 1, 1, 0.28), 2.0, true)
	draw_circle(_stick_pos, STICK_RADIUS * 0.42, Color(0.36, 0.78, 0.92, 0.55))
	draw_arc(_stick_pos, STICK_RADIUS * 0.42, 0.0, TAU, 32, Color(1, 1, 1, 0.65), 2.0, true)
