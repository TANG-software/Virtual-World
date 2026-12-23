class_name SettingsMenu
extends Control
## In-game settings panel.
##
## Everything here writes straight into the GameSettings autoload, which then
## tells the renderer, the terrain streamer, the shaders and the player to
## update themselves — so changes are visible immediately, with no restart.

signal closed()

var _content: VBoxContainer
var _scroll: ScrollContainer
var _rows: Dictionary = {}


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_build()


func open() -> void:
	_refresh()
	visible = true


func close() -> void:
	visible = false
	closed.emit()


func _build() -> void:
	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.03, 0.05, 0.62)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(700, 640)
	panel.add_theme_stylebox_override("panel", UITheme.panel_style(0.95, 20))
	center.add_child(panel)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 12)
	panel.add_child(root)

	# ── Header ───────────────────────────────────────────────────────────────
	var header := HBoxContainer.new()
	root.add_child(header)
	var title := UITheme.label("Settings", 24, Color.WHITE)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	var close_btn := Button.new()
	close_btn.text = "Close"
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.pressed.connect(close)
	header.add_child(close_btn)

	var subtitle := UITheme.label("Graphics, animation and controls — applied live.", 13, UITheme.TEXT_DIM)
	root.add_child(subtitle)

	# ── Scrollable body ──────────────────────────────────────────────────────
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(_scroll)

	_content = VBoxContainer.new()
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", 8)
	_scroll.add_child(_content)

	_build_graphics()
	_build_animation()
	_build_controls()
	_build_world()

	# ── Footer ───────────────────────────────────────────────────────────────
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 10)
	root.add_child(footer)
	var reset := Button.new()
	reset.text = "Reset to defaults"
	reset.focus_mode = Control.FOCUS_NONE
	reset.pressed.connect(func() -> void:
		GameSettings.reset_to_defaults()
		_refresh())
	footer.add_child(reset)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(spacer)
	var done := Button.new()
	done.text = "Back to world"
	done.focus_mode = Control.FOCUS_NONE
	done.pressed.connect(close)
	footer.add_child(done)


# ── Sections ────────────────────────────────────────────────────────────────

func _build_graphics() -> void:
	_section("Graphics")

	var preset := OptionButton.new()
	for n in GameSettings.QUALITY_NAMES:
		preset.add_item(n)
	preset.item_selected.connect(func(i: int) -> void:
		GameSettings.set_quality(i)
		_refresh())
	_row("Quality preset", preset)
	_rows["quality"] = preset

	var scale := _slider(0.5, 1.5, 0.05, GameSettings.render_scale, func(v: float) -> void:
		GameSettings.render_scale = v
		GameSettings.apply_viewport())
	_row("Render scale", scale, _value_label(scale))
	_rows["render_scale"] = scale

	# The render budget is the single most important mobile setting: it decides
	# how many 64 m chunks stream and where the far plane sits.
	var rd := _slider(60.0, 200.0, 5.0, GameSettings.render_distance, func(v: float) -> void:
		GameSettings.render_distance = int(v))
	rd.drag_ended.connect(func(_c: bool) -> void:
		GameSettings.set_render_distance(GameSettings.render_distance))
	_row("Render distance (m)", rd, _value_label(rd))
	_rows["render_distance"] = rd

	var fog := _slider(0.0, 2.5, 0.05, GameSettings.fog_density, func(v: float) -> void:
		GameSettings.fog_density = v
		GameSettings.settings_changed.emit("environment"))
	fog.drag_ended.connect(func(_c: bool) -> void:
		GameSettings.save_settings())
	_row("Fog density", fog, _value_label(fog))
	_rows["fog_density"] = fog

	_rows["volumetric_fog"] = _check("Volumetric fog", GameSettings.volumetric_fog, func(on: bool) -> void:
		GameSettings.volumetric_fog = on
		GameSettings.settings_changed.emit("graphics")
		GameSettings.save_settings())
	_rows["shadows"] = _check("Shadows", GameSettings.shadows, func(on: bool) -> void:
		GameSettings.shadows = on
		GameSettings.settings_changed.emit("graphics")
		GameSettings.save_settings())
	_rows["ssao"] = _check("Ambient occlusion", GameSettings.ssao, func(on: bool) -> void:
		GameSettings.ssao = on
		GameSettings.settings_changed.emit("graphics")
		GameSettings.save_settings())
	_rows["glow"] = _check("Glow & bloom", GameSettings.glow, func(on: bool) -> void:
		GameSettings.glow = on
		GameSettings.settings_changed.emit("graphics")
		GameSettings.save_settings())
	_rows["clouds"] = _check("Cloud layer", GameSettings.clouds, func(on: bool) -> void:
		GameSettings.clouds = on
		GameSettings.settings_changed.emit("graphics")
		GameSettings.save_settings())

	# Rebuilding the vegetation ring is expensive, so it only happens when the
	# slider is released — dragging stays smooth.
	var grass := _slider(0.0, 1.5, 0.05, GameSettings.grass_density, func(v: float) -> void:
		GameSettings.grass_density = v)
	grass.drag_ended.connect(func(_c: bool) -> void:
		GameSettings.set_grass_density(GameSettings.grass_density))
	_row("Grass & plants", grass, _value_label(grass))
	_rows["grass_density"] = grass

	var msaa := OptionButton.new()
	msaa.add_item("Off")
	msaa.add_item("2x")
	msaa.add_item("4x")
	msaa.add_item("8x")
	msaa.item_selected.connect(func(i: int) -> void:
		GameSettings.msaa = i
		GameSettings.apply_viewport()
		GameSettings.save_settings())
	_row("Anti-aliasing", msaa)
	_rows["msaa"] = msaa


func _build_animation() -> void:
	_section("Animation")

	_rows["anim_enabled"] = _check("Animations", GameSettings.animations_enabled, func(on: bool) -> void:
		GameSettings.set_animations_enabled(on))

	var speed := _slider(0.0, 2.0, 0.05, GameSettings.animation_speed, func(v: float) -> void:
		GameSettings.set_animation_speed(v))
	_row("Animation speed", speed, _value_label(speed))
	_rows["anim_speed"] = speed

	_rows["day_cycle"] = _check("Day / night cycle", GameSettings.day_cycle, func(on: bool) -> void:
		GameSettings.day_cycle = on
		GameSettings.save_settings())

	var day_len := _slider(60.0, 900.0, 10.0, GameSettings.day_length, func(v: float) -> void:
		GameSettings.day_length = v
		GameSettings.save_settings())
	_row("Day length (s)", day_len, _value_label(day_len))
	_rows["day_length"] = day_len

	var tod := _slider(0.0, 24.0, 0.25, GameSettings.time_of_day, func(v: float) -> void:
		GameSettings.time_of_day = v
		GameSettings.settings_changed.emit("environment"))
	_row("Time of day", tod, _value_label(tod))
	_rows["time_of_day"] = tod


func _build_controls() -> void:
	_section("Controls")

	_rows["touch"] = _check("On-screen controls", GameSettings.touch_controls, func(on: bool) -> void:
		GameSettings.set_touch_controls(on))

	var sens := _slider(0.2, 3.0, 0.05, GameSettings.look_sensitivity, func(v: float) -> void:
		GameSettings.look_sensitivity = v)
	sens.drag_ended.connect(func(_c: bool) -> void:
		GameSettings.save_settings())
	_row("Look sensitivity", sens, _value_label(sens))
	_rows["sensitivity"] = sens

	_rows["invert"] = _check("Invert look", GameSettings.invert_look, func(on: bool) -> void:
		GameSettings.invert_look = on
		GameSettings.save_settings())

	_rows["third_person"] = _check("Third person camera", GameSettings.third_person, func(on: bool) -> void:
		GameSettings.third_person = on
		GameSettings.settings_changed.emit("controls")
		GameSettings.save_settings())


func _build_world() -> void:
	_section("World")

	var seed_row := HBoxContainer.new()
	seed_row.add_theme_constant_override("separation", 10)
	var seed_label := UITheme.label("Seed  %d" % GameSettings.world_seed, 15, UITheme.TEXT_DIM)
	seed_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	seed_row.add_child(seed_label)
	var new_world := Button.new()
	new_world.text = "Generate new world"
	new_world.focus_mode = Control.FOCUS_NONE
	new_world.pressed.connect(func() -> void:
		GameSettings.world_seed = randi()
		GameSettings.quality_changed.emit()
		GameSettings.save_settings()
		seed_label.text = "Seed  %d" % GameSettings.world_seed)
	seed_row.add_child(new_world)
	_content.add_child(seed_row)


# ── Row helpers ─────────────────────────────────────────────────────────────

func _section(title: String) -> void:
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 8)
	_content.add_child(spacer)
	var l := UITheme.label(title.to_upper(), 13, UITheme.ACCENT)
	_content.add_child(l)
	var line := HSeparator.new()
	_content.add_child(line)


func _row(text: String, control: Control, value_label: Label = null) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var l := UITheme.label(text, 15)
	l.custom_minimum_size = Vector2(230, 0)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(l)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(control)
	if value_label:
		value_label.custom_minimum_size = Vector2(56, 0)
		value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(value_label)
	_content.add_child(row)


func _check(text: String, value: bool, on_change: Callable) -> CheckButton:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var l := UITheme.label(text, 15)
	l.custom_minimum_size = Vector2(230, 0)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(l)
	var cb := CheckButton.new()
	cb.button_pressed = value
	cb.focus_mode = Control.FOCUS_NONE
	cb.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	cb.toggled.connect(on_change)
	row.add_child(cb)
	_content.add_child(row)
	return cb


func _slider(min_v: float, max_v: float, step: float, value: float, on_change: Callable) -> HSlider:
	var s := HSlider.new()
	s.min_value = min_v
	s.max_value = max_v
	s.step = step
	s.value = value
	s.custom_minimum_size = Vector2(180, 24)
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	s.value_changed.connect(on_change)
	return s


func _value_label(slider: HSlider) -> Label:
	var l := UITheme.label("%.2f" % slider.value, 13, UITheme.TEXT_DIM)
	slider.value_changed.connect(func(v: float) -> void:
		l.text = "%.2f" % v)
	return l


# ── Refresh from the live settings ──────────────────────────────────────────

func _refresh() -> void:
	if _rows.has("quality"):
		var q: OptionButton = _rows["quality"]
		q.select(clampi(GameSettings.quality, 0, 3))
	_set_slider("render_scale", GameSettings.render_scale)
	_set_slider("render_distance", GameSettings.render_distance)
	_set_slider("fog_density", GameSettings.fog_density)
	_set_slider("anim_speed", GameSettings.animation_speed)
	_set_slider("day_length", GameSettings.day_length)
	_set_slider("time_of_day", GameSettings.time_of_day)
	_set_slider("sensitivity", GameSettings.look_sensitivity)
	_set_slider("grass_density", GameSettings.grass_density)
	_set_check("volumetric_fog", GameSettings.volumetric_fog)
	_set_check("shadows", GameSettings.shadows)
	_set_check("ssao", GameSettings.ssao)
	_set_check("glow", GameSettings.glow)
	_set_check("clouds", GameSettings.clouds)
	_set_check("anim_enabled", GameSettings.animations_enabled)
	_set_check("day_cycle", GameSettings.day_cycle)
	_set_check("touch", GameSettings.touch_controls)
	_set_check("invert", GameSettings.invert_look)
	_set_check("third_person", GameSettings.third_person)
	if _rows.has("msaa"):
		var m: OptionButton = _rows["msaa"]
		m.select(clampi(GameSettings.msaa, 0, 3))


func _set_slider(key: String, value: float) -> void:
	if not _rows.has(key):
		return
	var s: HSlider = _rows[key]
	s.set_value_no_signal(value)


func _set_check(key: String, value: bool) -> void:
	if not _rows.has(key):
		return
	var c: CheckButton = _rows[key]
	c.set_pressed_no_signal(value)
