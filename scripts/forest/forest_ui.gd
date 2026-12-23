class_name ForestUI
extends CanvasLayer
## Everything on screen for World G: title screen, settings panel, HUD and the
## on-screen controls. Built in code so there is no theme to ship and no `.tscn`
## to fight over.

signal play_pressed
signal settings_closed
signal quit_pressed
signal resume_pressed

var player: ForestPlayer
var terrain: ForestTerrain

var _root: Control
var _menu: Control
var _settings: Control
var _hud: Control
var _stats: Label
var _readout: Label
var _gear: Button
var _progress: ProgressBar
var _status: Label
var _play_button: Button
var _building := false
var _acc := 0.0

# settings widgets
var _quality: OptionButton
var _distance: OptionButton
var _animations: CheckButton
var _touch: CheckButton
var _fps: CheckButton
var _view: CheckButton
var _fog: HSlider
var _fog_value: Label
var _sens: HSlider
var _sens_value: Label
var _volume: HSlider
var _volume_value: Label


func _ready() -> void:
	layer = 10
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)

	_build_hud()
	_build_menu()
	_build_settings()
	FC.add_listener(_sync_ui)
	_sync_ui()


# ---------------------------------------------------------------------------
# HUD
# ---------------------------------------------------------------------------

func _build_hud() -> void:
	_hud = Control.new()
	_hud.set_anchors_preset(Control.PRESET_FULL_RECT)
	_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_hud)

	_stats = Label.new()
	_stats.position = Vector2(18, 12)
	_stats.add_theme_font_size_override("font_size", 14)
	_stats.add_theme_color_override("font_color", Color(1, 1, 1, 0.85))
	_stats.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.7))
	_stats.add_theme_constant_override("shadow_offset_x", 1)
	_stats.add_theme_constant_override("shadow_offset_y", 1)
	_hud.add_child(_stats)

	_readout = Label.new()
	_readout.position = Vector2(18, 34)
	_readout.add_theme_font_size_override("font_size", 13)
	_readout.add_theme_color_override("font_color", Color(0.86, 0.94, 0.90, 0.75))
	_readout.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.7))
	_readout.add_theme_constant_override("shadow_offset_x", 1)
	_readout.add_theme_constant_override("shadow_offset_y", 1)
	_hud.add_child(_readout)

	_gear = Button.new()
	_gear.text = "MENU"
	_gear.custom_minimum_size = Vector2(66, 32)
	_gear.size = Vector2(66, 32)
	_gear.focus_mode = Control.FOCUS_NONE
	_gear.add_theme_font_size_override("font_size", 12)
	_gear.pressed.connect(func() -> void: open_settings())
	_hud.add_child(_gear)
	get_viewport().size_changed.connect(_layout)


func _layout() -> void:
	if _gear == null:
		return
	var size := get_viewport().get_visible_rect().size
	_gear.position = Vector2(size.x - 84.0, 12.0)


func _process(delta: float) -> void:
	_acc += delta
	if _acc < 0.25:
		return
	_acc = 0.0
	_stats.visible = FC.show_fps
	_readout.visible = FC.show_fps
	if not FC.show_fps:
		return
	var fps := Engine.get_frames_per_second()
	_stats.text = "%d fps  ·  %s  ·  %.0f m  ·  %d chunks" % [
		fps, FC.quality_label(), FC.render_distance, terrain.chunk_count() if terrain else 0]
	if player != null:
		var p := player.global_position
		_readout.text = "x %.0f  y %.0f  z %.0f   %s" % [
			p.x, p.y, p.z, "wading" if player.in_water else "on foot"]


# ---------------------------------------------------------------------------
# Title screen
# ---------------------------------------------------------------------------

func _build_menu() -> void:
	_menu = Control.new()
	_menu.set_anchors_preset(Control.PRESET_FULL_RECT)
	_menu.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(_menu)

	var bg := ColorRect.new()
	bg.color = Color(0.030, 0.042, 0.036, 0.82)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_STOP
	_menu.add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_menu.add_child(center)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 13)
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	center.add_child(vb)

	var title := Label.new()
	title.text = "CEDAR"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 68)
	title.add_theme_color_override("font_color", Color(0.93, 0.97, 0.93))
	title.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.6))
	title.add_theme_constant_override("shadow_offset_y", 3)
	vb.add_child(title)

	var sub := Label.new()
	sub.text = "a closed-canopy forest and the river that runs through it"
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.add_theme_font_size_override("font_size", 15)
	sub.add_theme_color_override("font_color", Color(0.70, 0.84, 0.74))
	vb.add_child(sub)

	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 24)
	vb.add_child(gap)

	_play_button = _button("Walk in", 280)
	_play_button.pressed.connect(func() -> void: play_pressed.emit())
	vb.add_child(_play_button)

	var settings_btn := _button("Settings", 280)
	settings_btn.pressed.connect(func() -> void: open_settings())
	vb.add_child(settings_btn)

	var quit := _button("Quit", 280)
	quit.pressed.connect(func() -> void: quit_pressed.emit())
	vb.add_child(quit)

	_progress = ProgressBar.new()
	_progress.custom_minimum_size = Vector2(320, 8)
	_progress.show_percentage = false
	_progress.visible = false
	vb.add_child(_progress)

	_status = Label.new()
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.add_theme_font_size_override("font_size", 13)
	_status.add_theme_color_override("font_color", Color(0.66, 0.78, 0.70))
	_status.text = "growing the forest…"
	vb.add_child(_status)

	var hint := Label.new()
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.add_theme_font_size_override("font_size", 12)
	hint.add_theme_color_override("font_color", Color(0.55, 0.65, 0.58))
	hint.text = "WASD move · Shift run · Space jump · V camera · Esc settings"
	vb.add_child(hint)


func _button(text: String, width: float) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(width, 50)
	b.add_theme_font_size_override("font_size", 19)
	return b


func set_progress(value: float) -> void:
	_progress.visible = value < 1.0
	_progress.value = clampf(value, 0.0, 1.0) * 100.0
	_status.text = "growing the forest…  %d%%" % int(round(clampf(value, 0.0, 1.0) * 100.0))
	_play_button.disabled = value < 1.0


func ready_to_play() -> void:
	_progress.visible = false
	_status.text = "the forest is ready."
	_play_button.disabled = false


func hide_menu() -> void:
	_menu.visible = false


func show_menu() -> void:
	_menu.visible = true


# ---------------------------------------------------------------------------
# Settings
# ---------------------------------------------------------------------------

func _build_settings() -> void:
	_settings = Control.new()
	_settings.set_anchors_preset(Control.PRESET_FULL_RECT)
	_settings.mouse_filter = Control.MOUSE_FILTER_STOP
	_settings.visible = false
	_root.add_child(_settings)

	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.03, 0.025, 0.62)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_settings.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_settings.add_child(center)

	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.055, 0.070, 0.058, 0.975)
	style.border_color = Color(0.28, 0.42, 0.30, 0.6)
	style.set_border_width_all(1)
	style.set_corner_radius_all(14)
	style.set_content_margin_all(22)
	style.shadow_color = Color(0, 0, 0, 0.5)
	style.shadow_size = 20
	panel.add_theme_stylebox_override("panel", style)
	panel.custom_minimum_size = Vector2(540, 0)
	center.add_child(panel)

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 520)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	panel.add_child(scroll)

	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", 12)
	scroll.add_child(vb)

	var title := Label.new()
	title.text = "SETTINGS"
	title.add_theme_font_size_override("font_size", 26)
	title.add_theme_color_override("font_color", Color(0.92, 0.97, 0.92))
	vb.add_child(title)

	_section(vb, "GRAPHICS")

	_quality = OptionButton.new()
	for i in range(FC.QUALITY_LABELS.size()):
		_quality.add_item(FC.QUALITY_LABELS[i], i)
	_quality.item_selected.connect(func(i: int) -> void:
		if not _building:
			FC.set_quality(i))
	_row(vb, "Quality", _quality)

	_distance = OptionButton.new()
	for i in range(FC.DISTANCE_CHOICES.size()):
		_distance.add_item("%d m" % int(FC.DISTANCE_CHOICES[i]), i)
	_distance.item_selected.connect(func(i: int) -> void:
		if not _building:
			FC.set_render_distance(FC.DISTANCE_CHOICES[clampi(i, 0, FC.DISTANCE_CHOICES.size() - 1)]))
	_row(vb, "Render distance", _distance)

	_fog = _slider(0.0, 2.5, 0.05, FC.fog_amount)
	_fog_value = _row(vb, "Mist", _fog, true)
	_fog.value_changed.connect(func(v: float) -> void:
		_fog_value.text = "%.2f" % v
		if not _building:
			FC.set_fog_amount(v))

	_fps = _check("Show FPS and position")
	_fps.toggled.connect(func(on: bool) -> void:
		if not _building:
			FC.set_show_fps(on))
	_row(vb, "Overlay", _fps)

	_section(vb, "FEEL")

	_animations = _check("Animations (wind, water, sun)")
	_animations.toggled.connect(func(on: bool) -> void:
		if not _building:
			FC.set_animations(on))
	_row(vb, "Animations", _animations)

	_touch = _check("On-screen controls")
	_touch.toggled.connect(func(on: bool) -> void:
		if not _building:
			FC.set_touch_controls(on))
	_row(vb, "Touch controls", _touch)

	_view = _check("Third person camera")
	_view.toggled.connect(func(on: bool) -> void:
		if not _building:
			FC.set_third_person(on))
	_row(vb, "Camera", _view)

	_sens = _slider(0.02, 1.2, 0.01, FC.mouse_sensitivity)
	_sens_value = _row(vb, "Look sensitivity", _sens, true)
	_sens.value_changed.connect(func(v: float) -> void:
		_sens_value.text = "%.2f" % v
		if not _building:
			FC.set_mouse_sensitivity(v))

	_section(vb, "AUDIO")

	_volume = _slider(0.0, 1.0, 0.01, FC.master_volume)
	_volume_value = _row(vb, "Master volume", _volume, true)
	_volume.value_changed.connect(func(v: float) -> void:
		_volume_value.text = "%d%%" % int(round(v * 100.0))
		if not _building:
			FC.set_master_volume(v))

	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_END
	buttons.add_theme_constant_override("separation", 10)
	vb.add_child(buttons)

	var reset := Button.new()
	reset.text = "Reset"
	reset.pressed.connect(func() -> void:
		FC.reset_to_defaults()
		_sync_ui())
	buttons.add_child(reset)

	var done := Button.new()
	done.text = "Done"
	done.custom_minimum_size = Vector2(130, 42)
	done.pressed.connect(close_settings)
	buttons.add_child(done)


func _section(parent: VBoxContainer, text: String) -> void:
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 6)
	parent.add_child(gap)
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 12)
	label.add_theme_color_override("font_color", Color(0.52, 0.76, 0.56))
	parent.add_child(label)
	parent.add_child(HSeparator.new())


func _row(parent: VBoxContainer, text: String, control: Control, with_value := false) -> Label:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	parent.add_child(row)

	var label := Label.new()
	label.text = text
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.add_theme_font_size_override("font_size", 14)
	label.add_theme_color_override("font_color", Color(0.86, 0.92, 0.87))
	row.add_child(label)

	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	control.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(control)

	var value := Label.new()
	value.custom_minimum_size = Vector2(58, 0)
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value.add_theme_font_size_override("font_size", 13)
	value.add_theme_color_override("font_color", Color(0.70, 0.82, 0.72))
	if with_value:
		row.add_child(value)
	return value


func _check(text: String) -> CheckButton:
	var c := CheckButton.new()
	c.text = text
	c.add_theme_font_size_override("font_size", 13)
	return c


func _slider(min_v: float, max_v: float, step: float, value: float) -> HSlider:
	var s := HSlider.new()
	s.min_value = min_v
	s.max_value = max_v
	s.step = step
	s.value = value
	s.custom_minimum_size = Vector2(200, 24)
	return s


func open_settings() -> void:
	_settings.visible = true
	_sync_ui()


func close_settings() -> void:
	_settings.visible = false
	settings_closed.emit()


func settings_open() -> bool:
	return _settings.visible


func _sync_ui() -> void:
	if _quality == null:
		return
	var was := _building
	_building = true
	_quality.selected = clampi(FC.quality, 0, FC.QUALITY_LABELS.size() - 1)
	var best := 0
	for i in range(FC.DISTANCE_CHOICES.size()):
		if absf(FC.DISTANCE_CHOICES[i] - FC.render_distance) < 1.0:
			best = i
	_distance.selected = best
	_animations.button_pressed = FC.animations_enabled
	_touch.button_pressed = FC.touch_controls_enabled
	_fps.button_pressed = FC.show_fps
	_view.button_pressed = FC.third_person
	_fog.value = FC.fog_amount
	_fog_value.text = "%.2f" % FC.fog_amount
	_sens.value = FC.mouse_sensitivity
	_sens_value.text = "%.2f" % FC.mouse_sensitivity
	_volume.value = FC.master_volume
	_volume_value.text = "%d%%" % int(round(FC.master_volume * 100.0))
	_building = was
