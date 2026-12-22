class_name TerracedSettingsMenu
extends Control
## The in-game settings panel, built in code so it needs no theme assets and no
## scene file (which keeps merges between agents trivial).
##
## Every control writes straight into the `Settings` singleton; the world picks
## the change up through `TS.changed`. That means quality, animations and
## the touch controls can all be switched live, mid-game.

signal closed

var _panel: PanelContainer
var _quality_opt: OptionButton
var _anim_check: CheckButton
var _touch_check: CheckButton
var _fps_check: CheckButton
var _view_check: CheckButton
var _fog_slider: HSlider
var _fog_value: Label
var _sens_slider: HSlider
var _sens_value: Label
var _day_slider: HSlider
var _day_value: Label
var _ambience_check: CheckButton
var _vol_slider: HSlider
var _vol_value: Label
var _note: Label
var _building := false


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_build()
	_sync_ui()
	TS.add_listener(_sync_ui)


func open() -> void:
	visible = true
	_sync_ui()


func close() -> void:
	visible = false
	closed.emit()


func is_open() -> bool:
	return visible


# ---------------------------------------------------------------------------
# Construction
# ---------------------------------------------------------------------------

func _build() -> void:
	_building = true

	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.025, 0.035, 0.62)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	_panel = PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.062, 0.070, 0.086, 0.975)
	style.border_color = Color(0.30, 0.42, 0.52, 0.55)
	style.set_border_width_all(1)
	style.set_corner_radius_all(16)
	style.set_content_margin_all(24)
	style.shadow_color = Color(0, 0, 0, 0.5)
	style.shadow_size = 22
	_panel.add_theme_stylebox_override("panel", style)
	_panel.custom_minimum_size = Vector2(560, 0)
	center.add_child(_panel)

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 560)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_panel.add_child(scroll)

	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", 14)
	scroll.add_child(vb)

	var title := Label.new()
	title.text = "SETTINGS"
	title.add_theme_font_size_override("font_size", 28)
	title.add_theme_color_override("font_color", Color(0.92, 0.96, 1.0))
	vb.add_child(title)

	_note = Label.new()
	_note.text = "Changes apply instantly. Your choices are saved."
	_note.add_theme_font_size_override("font_size", 13)
	_note.add_theme_color_override("font_color", Color(0.62, 0.70, 0.78))
	vb.add_child(_note)

	_add_separator(vb, "GRAPHICS")

	# Quality preset.
	_quality_opt = OptionButton.new()
	for i in range(TS.QUALITY_LABELS.size()):
		_quality_opt.add_item(TS.QUALITY_LABELS[i], i)
	_quality_opt.item_selected.connect(func(idx: int) -> void:
		if not _building:
			TS.set_quality(idx))
	_add_row(vb, "Quality preset", _quality_opt)

	_fog_slider = _make_slider(0.0, 2.5, 0.05, TS.fog_amount)
	_fog_value = _add_row(vb, "Fog density", _fog_slider, true)
	_fog_slider.value_changed.connect(func(v: float) -> void:
		_fog_value.text = "%.2f" % v
		if not _building:
			TS.set_fog_amount(v))

	_fps_check = _make_check("Show FPS / position")
	_fps_check.toggled.connect(func(on: bool) -> void:
		if not _building:
			TS.set_show_fps(on))
	_add_row(vb, "Overlay", _fps_check)

	_add_separator(vb, "FEEL")

	_anim_check = _make_check("Animations (wind, water, day cycle)")
	_anim_check.toggled.connect(func(on: bool) -> void:
		if not _building:
			TS.set_animations(on))
	_add_row(vb, "Animations", _anim_check)

	_touch_check = _make_check("On-screen touch controls")
	_touch_check.toggled.connect(func(on: bool) -> void:
		if not _building:
			TS.set_touch_controls(on))
	_add_row(vb, "Touch controls", _touch_check)

	_view_check = _make_check("Third person camera")
	_view_check.toggled.connect(func(on: bool) -> void:
		if not _building:
			TS.set_third_person(on))
	_add_row(vb, "Camera", _view_check)

	_sens_slider = _make_slider(0.02, 1.2, 0.01, TS.mouse_sensitivity)
	_sens_value = _add_row(vb, "Look sensitivity", _sens_slider, true)
	_sens_slider.value_changed.connect(func(v: float) -> void:
		_sens_value.text = "%.2f" % v
		if not _building:
			TS.set_mouse_sensitivity(v))

	_add_separator(vb, "WORLD")

	_day_slider = _make_slider(0.0, 20.0, 0.5, TS.day_cycle_speed)
	_day_value = _add_row(vb, "Day cycle speed", _day_slider, true)
	_day_slider.value_changed.connect(func(v: float) -> void:
		_day_value.text = "%.1fx" % v
		if not _building:
			TS.set_day_cycle_speed(v))

	_add_separator(vb, "AUDIO")

	_ambience_check = _make_check("Wind and water ambience")
	_ambience_check.toggled.connect(func(on: bool) -> void:
		if not _building:
			TS.set_ambience(on))
	_add_row(vb, "Ambience", _ambience_check)

	_vol_slider = _make_slider(0.0, 1.0, 0.01, TS.master_volume)
	_vol_value = _add_row(vb, "Master volume", _vol_slider, true)
	_vol_slider.value_changed.connect(func(v: float) -> void:
		_vol_value.text = "%d%%" % int(round(v * 100.0))
		if not _building:
			TS.set_master_volume(v))

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 12)
	buttons.alignment = BoxContainer.ALIGNMENT_END
	vb.add_child(buttons)

	var reset := Button.new()
	reset.text = "Reset to defaults"
	reset.pressed.connect(func() -> void:
		TS.reset_to_defaults()
		_sync_ui())
	buttons.add_child(reset)

	var close_btn := Button.new()
	close_btn.text = "Done"
	close_btn.custom_minimum_size = Vector2(140, 44)
	close_btn.pressed.connect(close)
	buttons.add_child(close_btn)

	var hint := Label.new()
	hint.text = "Esc  close   ·   V  camera   ·   T  hide touch controls"
	hint.add_theme_font_size_override("font_size", 12)
	hint.add_theme_color_override("font_color", Color(0.52, 0.60, 0.68))
	vb.add_child(hint)

	_building = false


func _add_separator(parent: VBoxContainer, text: String) -> void:
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 8)
	parent.add_child(spacer)
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 13)
	label.add_theme_color_override("font_color", Color(0.52, 0.74, 0.86))
	parent.add_child(label)
	var line := HSeparator.new()
	parent.add_child(line)


func _add_row(parent: VBoxContainer, text: String, control: Control, with_value: bool = false) -> Label:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	parent.add_child(row)

	var label := Label.new()
	label.text = text
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.add_theme_font_size_override("font_size", 15)
	label.add_theme_color_override("font_color", Color(0.86, 0.90, 0.95))
	row.add_child(label)

	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	control.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(control)

	var value_label := Label.new()
	value_label.custom_minimum_size = Vector2(64, 0)
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value_label.add_theme_font_size_override("font_size", 14)
	value_label.add_theme_color_override("font_color", Color(0.66, 0.76, 0.86))
	if with_value:
		row.add_child(value_label)
	return value_label


func _make_check(text: String) -> CheckButton:
	var check := CheckButton.new()
	check.text = text
	check.add_theme_font_size_override("font_size", 14)
	return check


func _make_slider(min_v: float, max_v: float, step: float, value: float) -> HSlider:
	var slider := HSlider.new()
	slider.min_value = min_v
	slider.max_value = max_v
	slider.step = step
	slider.value = value
	slider.custom_minimum_size = Vector2(220, 26)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return slider


# ---------------------------------------------------------------------------

func _sync_ui() -> void:
	if _quality_opt == null:
		return
	var was := _building
	_building = true
	_quality_opt.selected = clampi(TS.quality, 0, TS.QUALITY_LABELS.size() - 1)
	_anim_check.button_pressed = TS.animations_enabled
	_touch_check.button_pressed = TS.touch_controls_enabled
	_fps_check.button_pressed = TS.show_fps
	_view_check.button_pressed = TS.third_person
	_fog_slider.value = TS.fog_amount
	_fog_value.text = "%.2f" % TS.fog_amount
	_sens_slider.value = TS.mouse_sensitivity
	_sens_value.text = "%.2f" % TS.mouse_sensitivity
	_day_slider.value = TS.day_cycle_speed
	_day_value.text = "%.1fx" % TS.day_cycle_speed
	_ambience_check.button_pressed = TS.ambience_enabled
	_vol_slider.value = TS.master_volume
	_vol_value.text = "%d%%" % int(round(TS.master_volume * 100.0))
	_building = was
