class_name VistaSettingsMenu
extends CanvasLayer
## Pause menu + settings.
##
## Every option writes straight to the Settings autoload, which persists to
## user://settings.cfg and re-tunes the renderer live. Changing the quality
## tier changes terrain density, so WorldRoot rebuilds the world; the menu gets
## out of the way while that happens.

var world: Node

var _dim: ColorRect
var _panel: PanelContainer
var _scroll: ScrollContainer
var _open: bool = false

var _opt_quality: OptionButton
var _opt_anim: OptionButton
var _opt_flora: OptionButton
var _sl_render: HSlider
var _sl_fog: HSlider
var _sl_fov: HSlider
var _sl_day: HSlider
var _sl_sens: HSlider
var _chk_touch: CheckButton
var _chk_invert: CheckButton
var _lbl_seed: Label
var _lbl_quality_note: Label

func setup(w: Node) -> void:
	world = w
	layer = 20
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()
	close()

# ---------------------------------------------------------------- build -----

func _build() -> void:
	_dim = ColorRect.new()
	_dim.color = Color(0.02, 0.03, 0.04, 0.62)
	_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_dim)

	var centre := CenterContainer.new()
	centre.set_anchors_preset(Control.PRESET_FULL_RECT)
	centre.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(centre)

	_panel = PanelContainer.new()
	_panel.custom_minimum_size = Vector2(520, 0)
	_panel.add_theme_stylebox_override("panel", _panel_style())
	centre.add_child(_panel)

	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.custom_minimum_size = Vector2(0, 0)
	_panel.add_child(_scroll)

	var pad := MarginContainer.new()
	pad.add_theme_constant_override("margin_left", 22)
	pad.add_theme_constant_override("margin_right", 22)
	pad.add_theme_constant_override("margin_top", 18)
	pad.add_theme_constant_override("margin_bottom", 18)
	_scroll.add_child(pad)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	pad.add_child(vb)

	var title := Label.new()
	title.text = "VIRTUAL WORLD"
	title.add_theme_font_size_override("font_size", 26)
	title.add_theme_color_override("font_color", Color(0.93, 0.96, 1.0))
	vb.add_child(title)
	var sub := Label.new()
	sub.text = "Mountains · Plateaus · Plains · Rivers · Ground fog"
	sub.add_theme_font_size_override("font_size", 13)
	sub.add_theme_color_override("font_color", Color(0.62, 0.70, 0.80))
	vb.add_child(sub)
	vb.add_child(_rule())

	# --- video -------------------------------------------------------------
	vb.add_child(_section("GRAPHICS"))
	_opt_quality = OptionButton.new()
	for name in ["Low", "Medium", "High", "Ultra"]:
		_opt_quality.add_item(name)
	_opt_quality.selected = VistaSettings.quality
	_opt_quality.item_selected.connect(_on_quality_selected)
	vb.add_child(_row("Quality preset", _opt_quality))

	_lbl_quality_note = Label.new()
	_lbl_quality_note.add_theme_font_size_override("font_size", 12)
	_lbl_quality_note.add_theme_color_override("font_color", Color(0.58, 0.66, 0.75))
	vb.add_child(_lbl_quality_note)
	_refresh_note()

	_sl_render = _slider(0.5, 1.0, 0.05, VistaSettings.render_scale)
	_sl_render.value_changed.connect(func(v: float) -> void: VistaSettings.render_scale = v)
	vb.add_child(_row("Resolution scale", _sl_render))

	_sl_fog = _slider(0.0, 2.0, 0.05, VistaSettings.fog_density)
	_sl_fog.value_changed.connect(func(v: float) -> void: VistaSettings.fog_density = v)
	vb.add_child(_row("Fog density", _sl_fog))

	_sl_fov = _slider(55.0, 110.0, 1.0, VistaSettings.fov)
	_sl_fov.value_changed.connect(func(v: float) -> void: VistaSettings.fov = v)
	vb.add_child(_row("Field of view", _sl_fov))

	# --- motion ------------------------------------------------------------
	vb.add_child(_rule())
	vb.add_child(_section("MOTION & ANIMATION"))
	_opt_anim = OptionButton.new()
	for name in ["Off", "Reduced", "Full"]:
		_opt_anim.add_item(name)
	_opt_anim.selected = VistaSettings.animations
	_opt_anim.item_selected.connect(func(i: int) -> void: VistaSettings.animations = i)
	vb.add_child(_row("Animations", _opt_anim))

	_sl_day = _slider(0.0, 60.0, 1.0, VistaSettings.day_length)
	_sl_day.value_changed.connect(func(v: float) -> void: VistaSettings.day_length = v)
	vb.add_child(_row("Day cycle (minutes, 0 = fixed)", _sl_day))

	# --- controls ----------------------------------------------------------
	vb.add_child(_rule())
	vb.add_child(_section("CONTROLS"))
	_chk_touch = CheckButton.new()
	_chk_touch.button_pressed = VistaSettings.touch_controls
	_chk_touch.toggled.connect(func(on: bool) -> void: VistaSettings.touch_controls = on)
	vb.add_child(_row("On-screen controls", _chk_touch))

	_chk_invert = CheckButton.new()
	_chk_invert.button_pressed = VistaSettings.invert_y
	_chk_invert.toggled.connect(func(on: bool) -> void: VistaSettings.invert_y = on)
	vb.add_child(_row("Invert look Y", _chk_invert))

	_sl_sens = _slider(0.2, 3.0, 0.05, VistaSettings.sensitivity)
	_sl_sens.value_changed.connect(func(v: float) -> void: VistaSettings.sensitivity = v)
	vb.add_child(_row("Look sensitivity", _sl_sens))

	# --- world -------------------------------------------------------------
	vb.add_child(_rule())
	vb.add_child(_section("WORLD"))
	_lbl_seed = Label.new()
	_lbl_seed.text = "Seed %d" % VistaSettings.world_seed
	_lbl_seed.add_theme_font_size_override("font_size", 13)
	_lbl_seed.add_theme_color_override("font_color", Color(0.66, 0.74, 0.84))
	vb.add_child(_lbl_seed)

	var world_row := HBoxContainer.new()
	world_row.add_theme_constant_override("separation", 10)
	var btn_new := _button("New world")
	btn_new.pressed.connect(_on_new_world)
	world_row.add_child(btn_new)
	var btn_same := _button("Rebuild")
	btn_same.pressed.connect(func() -> void: _regenerate(VistaSettings.world_seed))
	world_row.add_child(btn_same)
	vb.add_child(world_row)

	# --- actions -----------------------------------------------------------
	vb.add_child(_rule())
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 10)
	var btn_resume := _button("Resume")
	btn_resume.pressed.connect(close)
	actions.add_child(btn_resume)
	var btn_reset := _button("Reset settings")
	btn_reset.pressed.connect(_on_reset)
	actions.add_child(btn_reset)
	var btn_quit := _button("Quit")
	btn_quit.pressed.connect(func() -> void: get_tree().quit())
	actions.add_child(btn_quit)
	vb.add_child(actions)

# ---------------------------------------------------------------- widgets ---

func _panel_style() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.055, 0.070, 0.090, 0.94)
	sb.border_color = Color(0.25, 0.32, 0.40, 0.85)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(14)
	sb.set_content_margin_all(6)
	sb.shadow_color = Color(0, 0, 0, 0.5)
	sb.shadow_size = 18
	return sb

func _rule() -> HSeparator:
	var s := HSeparator.new()
	s.add_theme_constant_override("separation", 14)
	return s

func _section(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 13)
	l.add_theme_color_override("font_color", Color(0.45, 0.78, 0.95))
	return l

func _row(label_text: String, control: Control) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 14)
	var l := Label.new()
	l.text = label_text
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", 14)
	l.add_theme_color_override("font_color", Color(0.82, 0.87, 0.93))
	h.add_child(l)
	control.custom_minimum_size = Vector2(maxf(control.custom_minimum_size.x, 170.0),
			control.custom_minimum_size.y)
	h.add_child(control)
	return h

func _slider(minv: float, maxv: float, step: float, value: float) -> HSlider:
	var s := HSlider.new()
	s.min_value = minv
	s.max_value = maxv
	s.step = step
	s.value = value
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	s.custom_minimum_size = Vector2(170, 24)
	return s

func _button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", 14)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.14, 0.19, 0.25, 0.95)
	sb.set_corner_radius_all(8)
	sb.set_content_margin_all(8)
	sb.border_color = Color(0.28, 0.38, 0.48, 0.9)
	sb.set_border_width_all(1)
	var hov: StyleBoxFlat = sb.duplicate() as StyleBoxFlat
	hov.bg_color = Color(0.20, 0.28, 0.36, 0.98)
	b.add_theme_stylebox_override("normal", sb)
	b.add_theme_stylebox_override("hover", hov)
	b.add_theme_stylebox_override("pressed", hov)
	b.add_theme_stylebox_override("focus", sb)
	return b

# ---------------------------------------------------------------- actions ---

func _on_quality_selected(index: int) -> void:
	# Terrain density follows the tier, so WorldRoot rebuilds the world on its
	# own quality_changed signal; the menu just gets out of the way.
	VistaSettings.quality = index
	_refresh_note()
	close()

func _on_flora_selected(index: int) -> void:
	# Plant density is baked into the per-chunk MultiMeshes, so this rebuilds the
	# world; the menu steps aside and the loading screen takes over.
	VistaSettings.flora = index
	close()

func _refresh_note() -> void:
	var t: Dictionary = VistaSettings.tier()
	_lbl_quality_note.text = "terrain %dx%d chunks · %d LODs · shadows %d · volumetric fog %s" % [
		int(t["grid"]), int(t["grid"]), int(t["lods"]), int(t["shadow_size"]),
		"on" if bool(t["vol_fog"]) else "off"
	]

func _on_new_world() -> void:
	var s := randi()
	_regenerate(s)

func _regenerate(s: int) -> void:
	VistaSettings.world_seed = s
	if _lbl_seed != null:
		_lbl_seed.text = "Seed %d" % s
	close()
	VistaSettings.regenerate_requested.emit(s)

func _on_reset() -> void:
	VistaSettings.quality = 2
	VistaSettings.animations = 2
	VistaSettings.render_scale = 1.0
	VistaSettings.fog_density = 1.0
	VistaSettings.fov = 75.0
	VistaSettings.sensitivity = 1.0
	VistaSettings.invert_y = false
	VistaSettings.day_length = 12.0
	if _opt_quality != null:
		_opt_quality.selected = VistaSettings.quality
	if _opt_anim != null:
		_opt_anim.selected = VistaSettings.animations
	if _sl_render != null:
		_sl_render.value = VistaSettings.render_scale
	if _sl_fog != null:
		_sl_fog.value = VistaSettings.fog_density
	if _sl_fov != null:
		_sl_fov.value = VistaSettings.fov
	if _sl_sens != null:
		_sl_sens.value = VistaSettings.sensitivity
	if _sl_day != null:
		_sl_day.value = VistaSettings.day_length
	if _chk_invert != null:
		_chk_invert.button_pressed = VistaSettings.invert_y
	_refresh_note()

# ---------------------------------------------------------------- open/close

func open_pause(pause: bool = true) -> void:
	_open = true
	visible = true
	if _lbl_seed != null:
		_lbl_seed.text = "Seed %d" % VistaSettings.world_seed
	if _opt_quality != null:
		_opt_quality.selected = VistaSettings.quality
	if _opt_anim != null:
		_opt_anim.selected = VistaSettings.animations
	_refresh_note()
	if pause:
		get_tree().paused = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func close() -> void:
	_open = false
	visible = false
	get_tree().paused = false
	if not VistaSettings.touch_controls and not VistaSettings.is_mobile_device():
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func is_open() -> bool:
	return _open

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("vista_toggle_pause"):
		if _open:
			close()
		else:
			open_pause()
		get_viewport().set_input_as_handled()

func _ready() -> void:
	get_viewport().size_changed.connect(_relayout)
	_relayout()

func _relayout() -> void:
	if _panel == null:
		return
	var vs: Vector2 = get_viewport().get_visible_rect().size
	_panel.custom_minimum_size = Vector2(minf(560.0, vs.x * 0.94), 0.0)
	_scroll.custom_minimum_size = Vector2(0.0, minf(760.0, vs.y * 0.84))
