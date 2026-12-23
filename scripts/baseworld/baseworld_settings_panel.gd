## BaseWorldSettingsPanel — every option the player can change, built for thumbs.
##
## Owner: agent-world-base.
##
## Rows are large enough to hit on a phone, the whole thing scrolls, and every change
## is written straight to BaseWorldSettings (which persists it and broadcasts the signal the
## world listens to).
class_name BaseWorldSettingsPanel
extends Control

signal closed()
signal regenerate_requested(world_seed: int)

var sky: BaseWorldSky
var player: BaseWorldPlayer

var _panel: PanelContainer
var _quality_buttons: Array[Button] = []
var _anim_check: CheckButton
var _touch_check: CheckButton
var _fps_check: CheckButton
var _scale_slider: HSlider
var _distance_slider: HSlider
var _sens_slider: HSlider
var _fov_slider: HSlider
var _day_slider: HSlider
var _time_slider: HSlider
var _info: Label
var _seed_value: int = 12345


func _ready() -> void:
	name = "BaseWorldSettingsPanel"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()


func _build() -> void:
	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.03, 0.04, 0.72)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	_panel = PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.055, 0.071, 0.09, 0.97)
	style.border_color = Color(0.24, 0.36, 0.46, 0.85)
	style.set_border_width_all(2)
	style.set_corner_radius_all(18)
	style.set_content_margin_all(22)
	style.shadow_color = Color(0, 0, 0, 0.5)
	style.shadow_size = 24
	_panel.add_theme_stylebox_override("panel", style)
	_panel.custom_minimum_size = Vector2(560, 0)
	center.add_child(_panel)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(540, 0)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_panel.add_child(scroll)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 14)
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(root)

	_add_title(root, "VIRTUAL WORLD")
	_add_subtitle(root, "A living terrain: mountains, plateaus, plains, rivers and fog")

	# ---- quality
	_add_label(root, "Graphics quality")
	var qrow := HBoxContainer.new()
	qrow.add_theme_constant_override("separation", 8)
	root.add_child(qrow)
	for i in BaseWorldSettings.QUALITY_NAMES.size():
		var b := Button.new()
		b.text = BaseWorldSettings.QUALITY_NAMES[i]
		b.toggle_mode = true
		b.custom_minimum_size = Vector2(0, 56)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", 18)
		b.pressed.connect(_on_quality_pressed.bind(i))
		qrow.add_child(b)
		_quality_buttons.append(b)

	_scale_slider = _add_slider(root, "Render scale", 50.0, 100.0, 5.0, BaseWorldSettings.effective_render_scale() * 100.0)
	_scale_slider.value_changed.connect(_on_scale_changed)

	_distance_slider = _add_slider(root, "Draw distance (metres)", 40.0, 240.0, 10.0,
		BaseWorldSettings.render_distance())
	_distance_slider.value_changed.connect(_on_distance_changed)

	# ---- toggles
	_anim_check = _add_check(root, "Animations (wind, water, day / night)")
	_anim_check.button_pressed = BaseWorldSettings.animations_enabled
	_anim_check.toggled.connect(_on_animations_toggled)

	_touch_check = _add_check(root, "On-screen controls")
	_touch_check.button_pressed = BaseWorldSettings.touch_controls_enabled
	_touch_check.toggled.connect(_on_touch_toggled)

	_fps_check = _add_check(root, "Show FPS and position")
	_fps_check.button_pressed = BaseWorldSettings.show_fps
	_fps_check.toggled.connect(func(v: bool) -> void: BaseWorldSettings.set_show_fps(v))

	# ---- camera and world
	_sens_slider = _add_slider(root, "Look sensitivity", 20.0, 300.0, 5.0, BaseWorldSettings.camera_sensitivity * 100.0)
	_sens_slider.value_changed.connect(func(v: float) -> void: BaseWorldSettings.set_camera_sensitivity(v / 100.0))

	_fov_slider = _add_slider(root, "Field of view", 55.0, 105.0, 1.0, BaseWorldSettings.field_of_view)
	_fov_slider.value_changed.connect(func(v: float) -> void: BaseWorldSettings.set_field_of_view(v))

	_day_slider = _add_slider(root, "Day length (minutes)", 1.0, 60.0, 1.0, BaseWorldSettings.day_length_minutes)
	_day_slider.value_changed.connect(func(v: float) -> void: BaseWorldSettings.set_day_length(v))

	_time_slider = _add_slider(root, "Time of day (hours)", 0.0, 24.0, 0.25, 8.5)
	_time_slider.value_changed.connect(_on_time_changed)

	# ---- actions
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	root.add_child(row)

	var new_world := Button.new()
	new_world.text = "New world"
	new_world.custom_minimum_size = Vector2(0, 56)
	new_world.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	new_world.add_theme_font_size_override("font_size", 18)
	new_world.pressed.connect(_on_new_world)
	row.add_child(new_world)

	var reset := Button.new()
	reset.text = "Reset"
	reset.custom_minimum_size = Vector2(0, 56)
	reset.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	reset.add_theme_font_size_override("font_size", 18)
	reset.pressed.connect(_on_reset)
	row.add_child(reset)

	var resume := Button.new()
	resume.text = "RESUME"
	resume.custom_minimum_size = Vector2(0, 64)
	resume.add_theme_font_size_override("font_size", 22)
	resume.pressed.connect(close)
	root.add_child(resume)

	_info = Label.new()
	_info.add_theme_font_size_override("font_size", 14)
	_info.modulate = Color(0.7, 0.78, 0.85)
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_info)

	_sync()


func _add_title(parent: Node, text: String) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 30)
	parent.add_child(l)


func _add_subtitle(parent: Node, text: String) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 15)
	l.modulate = Color(0.68, 0.76, 0.84)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(l)


func _add_label(parent: Node, text: String) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 17)
	parent.add_child(l)


func _add_check(parent: Node, text: String) -> CheckButton:
	var c := CheckButton.new()
	c.text = text
	c.add_theme_font_size_override("font_size", 17)
	c.custom_minimum_size = Vector2(0, 48)
	parent.add_child(c)
	return c


func _add_slider(parent: Node, text: String, lo: float, hi: float, step: float, value: float) -> HSlider:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	parent.add_child(box)
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 16)
	box.add_child(l)
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = value
	s.custom_minimum_size = Vector2(0, 40)
	box.add_child(s)
	return s


# ------------------------------------------------------------------ sync / handlers

func _sync() -> void:
	for i in _quality_buttons.size():
		_quality_buttons[i].button_pressed = (i == BaseWorldSettings.quality)
	_anim_check.set_pressed_no_signal(BaseWorldSettings.animations_enabled)
	_touch_check.set_pressed_no_signal(BaseWorldSettings.touch_controls_enabled)
	_fps_check.set_pressed_no_signal(BaseWorldSettings.show_fps)
	_scale_slider.set_value_no_signal(BaseWorldSettings.effective_render_scale() * 100.0)
	_distance_slider.set_value_no_signal(BaseWorldSettings.render_distance())
	_sens_slider.set_value_no_signal(BaseWorldSettings.camera_sensitivity * 100.0)
	_fov_slider.set_value_no_signal(BaseWorldSettings.field_of_view)
	_day_slider.set_value_no_signal(BaseWorldSettings.day_length_minutes)
	if sky != null:
		_time_slider.set_value_no_signal(sky.time_of_day)
	if _info != null:
		_info.text = "Renderer: %s   ·   Quality: %s   ·   Seed: %d   ·   FPS: %d" % [
			str(ProjectSettings.get_setting("rendering/renderer/rendering_method",
					"forward_plus")),
			BaseWorldSettings.QUALITY_NAMES[BaseWorldSettings.quality],
			_seed_value,
			int(Engine.get_frames_per_second()),
		]


func set_seed(value: int) -> void:
	_seed_value = value
	_sync()


func _on_quality_pressed(index: int) -> void:
	BaseWorldSettings.set_quality(index)
	_sync()


func _on_animations_toggled(value: bool) -> void:
	BaseWorldSettings.set_animations_enabled(value)


func _on_touch_toggled(value: bool) -> void:
	BaseWorldSettings.set_touch_controls_enabled(value)


func _on_scale_changed(value: float) -> void:
	BaseWorldSettings.set_render_scale(value / 100.0)


func _on_distance_changed(value: float) -> void:
	BaseWorldSettings.set_render_distance(value)


func _on_time_changed(value: float) -> void:
	if sky != null:
		sky.set_time_of_day(value)


func _on_new_world() -> void:
	var new_seed := int(randi() % 1000000)
	_seed_value = new_seed
	close()
	regenerate_requested.emit(new_seed)


func _on_reset() -> void:
	BaseWorldSettings.reset_to_defaults()
	_sync()


# ------------------------------------------------------------------ open / close

func open() -> void:
	visible = true
	_sync()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func close() -> void:
	visible = false
	closed.emit()


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("baseworld_toggle_menu"):
		close()
		get_viewport().set_input_as_handled()
