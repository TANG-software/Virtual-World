class_name HighlandSettingsMenu
extends CanvasLayer
## Pillar 4 — the settings menu. Graphics, animation and touch-control switches.
##
## OWNER: pillar 4 agent. Contract:
##
##   signals   closed
##   methods   open() / close() / toggle()
##
## This screen is the mobile contract for the whole project. Every row here
## writes straight into `HighlandConfig`, and every pillar listens to `HighlandConfig`,
## so nothing needs a "reload the game" step:
##
##   Graphics        Low / Medium / High / Ultra  -> draw distance, LOD, shadows,
##                                                   fog, vegetation, render scale
##   Animations      on / off                     -> freezes water, wind, clouds
##                                                   and the day/night cycle
##   On-screen ctrl  Auto / Always on / Always off
##
## It pauses the tree while it is open, and it is built from code so a phone in
## portrait reflows without a second scene file.

signal closed

const ACCENT := Color(0.45, 0.72, 1.0)

var _root: Control
var _panel: PanelContainer
var _rows: VBoxContainer


func _ready() -> void:
	layer = 30
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()
	visible = false


func _build() -> void:
	_root = Control.new()
	_root.name = "Root"
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)

	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.03, 0.05, 0.74)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(center)

	_panel = PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.07, 0.09, 0.12, 0.97)
	sb.set_corner_radius_all(16)
	sb.set_content_margin_all(20)
	sb.border_color = Color(0.30, 0.44, 0.58, 0.65)
	sb.set_border_width_all(1)
	_panel.add_theme_stylebox_override("panel", sb)
	center.add_child(_panel)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(540.0, 500.0)
	_panel.add_child(scroll)

	_rows = VBoxContainer.new()
	_rows.add_theme_constant_override("separation", 10)
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_rows)

	_fill()


func _fill() -> void:
	for child in _rows.get_children():
		child.queue_free()

	var title := Label.new()
	title.text = "SETTINGS"
	title.add_theme_font_size_override("font_size", 26)
	title.add_theme_color_override("font_color", ACCENT)
	_rows.add_child(title)

	# --- graphics -----------------------------------------------------------
	_section("GRAPHICS")

	var quality := _option_row(
		"Quality preset",
		HighlandConfig.QUALITY_NAMES,
		HighlandConfig.quality,
		func(index: int) -> void:
			HighlandConfig.quality = index
			_refresh_summary()
	)
	quality.name = "QualityRow"

	_slider_row("Field of view", 60.0, 105.0, 1.0, HighlandConfig.camera_fov, func(v: float) -> void:
		HighlandConfig.camera_fov = v
	)

	_check_row("Show FPS counter", HighlandConfig.show_fps, func(on: bool) -> void:
		HighlandConfig.show_fps = on
	)

	var summary := Label.new()
	summary.name = "Summary"
	summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	summary.add_theme_font_size_override("font_size", 12)
	summary.add_theme_color_override("font_color", Color(0.66, 0.74, 0.82))
	_rows.add_child(summary)
	_refresh_summary()

	# --- feel ---------------------------------------------------------------
	_section("ANIMATION & FEEL")

	_check_row("Animations (water, wind, clouds, day cycle)", HighlandConfig.animations, func(on: bool) -> void:
		HighlandConfig.animations = on
	)

	_option_row(
		"On-screen controls",
		HighlandConfig.TOUCH_NAMES,
		HighlandConfig.touch_controls,
		func(index: int) -> void:
			HighlandConfig.touch_controls = index
	)

	_slider_row("Mouse sensitivity", 0.2, 3.0, 0.05, HighlandConfig.mouse_sensitivity, func(v: float) -> void:
		HighlandConfig.mouse_sensitivity = v
	)
	_slider_row("Touch sensitivity", 0.2, 3.0, 0.05, HighlandConfig.touch_sensitivity, func(v: float) -> void:
		HighlandConfig.touch_sensitivity = v
	)
	_check_row("Invert look (Y)", HighlandConfig.invert_look_y, func(on: bool) -> void:
		HighlandConfig.invert_look_y = on
	)

	# --- world --------------------------------------------------------------
	_section("WORLD")
	_slider_row("Day length (real minutes)", 1.0, 60.0, 1.0, HighlandConfig.day_length_minutes, func(v: float) -> void:
		HighlandConfig.day_length_minutes = v
	)
	_slider_row("Master volume", 0.0, 1.0, 0.02, HighlandConfig.master_volume, func(v: float) -> void:
		HighlandConfig.master_volume = v
	)

	# --- footer -------------------------------------------------------------
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0.0, 8.0)
	_rows.add_child(spacer)

	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 10)
	_rows.add_child(footer)

	var reset := Button.new()
	reset.text = "Reset defaults"
	reset.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	reset.custom_minimum_size = Vector2(0.0, 44.0)
	reset.pressed.connect(func() -> void:
		HighlandConfig.reset_settings()
		_fill()
	)
	footer.add_child(reset)

	var resume := Button.new()
	resume.text = "Resume"
	resume.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	resume.custom_minimum_size = Vector2(0.0, 44.0)
	resume.pressed.connect(close)
	footer.add_child(resume)


func _refresh_summary() -> void:
	var summary := _rows.get_node_or_null("Summary") as Label
	if summary == null:
		return
	summary.text = "%s  ·  view %d m  ·  shadows %d  ·  fog %s  ·  vegetation %d%%" % [
		HighlandConfig.QUALITY_NAMES[HighlandConfig.quality],
		int(HighlandConfig.q("terrain_view_distance", 2000.0)),
		int(HighlandConfig.q("shadow_size", 4096)),
		"volumetric" if bool(HighlandConfig.q("volumetric_fog", false)) else "height only",
		int(float(HighlandConfig.q("vegetation_density", 1.0)) * 100.0),
	]


# --- row helpers -------------------------------------------------------------

func _section(text: String) -> void:
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0.0, 6.0)
	_rows.add_child(spacer)

	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 14)
	label.add_theme_color_override("font_color", ACCENT)
	_rows.add_child(label)

	var rule := ColorRect.new()
	rule.color = Color(0.30, 0.44, 0.58, 0.35)
	rule.custom_minimum_size = Vector2(0.0, 1.0)
	_rows.add_child(rule)


func _option_row(title: String, items: PackedStringArray, selected: int, on_change: Callable) -> OptionButton:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	_rows.add_child(row)

	var label := Label.new()
	label.text = title
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.add_theme_font_size_override("font_size", 14)
	row.add_child(label)

	var option := OptionButton.new()
	option.custom_minimum_size = Vector2(190.0, 38.0)
	option.add_theme_font_size_override("font_size", 14)
	for i in items.size():
		option.add_item(items[i], i)
	option.selected = clampi(selected, 0, items.size() - 1)
	option.item_selected.connect(on_change)
	row.add_child(option)
	return option


func _slider_row(title: String, min_v: float, max_v: float, step: float, value: float, on_change: Callable) -> HSlider:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	_rows.add_child(row)

	var label := Label.new()
	label.text = title
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.add_theme_font_size_override("font_size", 14)
	row.add_child(label)

	var slider := HSlider.new()
	slider.min_value = min_v
	slider.max_value = max_v
	slider.step = step
	slider.value = value
	slider.custom_minimum_size = Vector2(190.0, 32.0)
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.value_changed.connect(on_change)
	row.add_child(slider)
	return slider


func _check_row(title: String, value: bool, on_change: Callable) -> CheckButton:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	_rows.add_child(row)

	var label := Label.new()
	label.text = title
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", 14)
	row.add_child(label)

	var check := CheckButton.new()
	check.button_pressed = value
	check.custom_minimum_size = Vector2(0.0, 34.0)
	check.toggled.connect(on_change)
	row.add_child(check)
	return check


# --- open / close ------------------------------------------------------------

func open() -> void:
	visible = true
	get_tree().paused = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_fill()


func close() -> void:
	visible = false
	get_tree().paused = false
	HighlandConfig.save_settings()
	closed.emit()


func toggle() -> void:
	if visible:
		close()
	else:
		open()


## This screen owns the pause action. Handling it here (and nowhere else)
## means one press cannot both open and close the menu in the same frame.
func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("pause_menu") or event.is_action_pressed("ui_cancel"):
		toggle()
		get_viewport().set_input_as_handled()
