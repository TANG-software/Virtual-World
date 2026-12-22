class_name VistaHud
extends CanvasLayer
## Loading screen, crosshair, live stats and transient toasts.

var world: Node

var _loading: Control
var _bar: ProgressBar
var _stage: Label
var _tip: Label
var _crosshair: Control
var _stats: Label
var _toast: Label
var _toast_time: float = 0.0
var _hint: Label

func _ready() -> void:
	layer = 5
	_build()

func _build() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	# --- crosshair ---------------------------------------------------------
	_crosshair = Control.new()
	_crosshair.set_anchors_preset(Control.PRESET_FULL_RECT)
	_crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_crosshair)
	var dot := ColorRect.new()
	dot.color = Color(1, 1, 1, 0.72)
	dot.size = Vector2(3, 3)
	dot.set_anchors_preset(Control.PRESET_CENTER)
	dot.position = Vector2(-1.5, -1.5)
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_crosshair.add_child(dot)

	# --- stats -------------------------------------------------------------
	_stats = Label.new()
	_stats.position = Vector2(16, 12)
	_stats.add_theme_font_size_override("font_size", 13)
	_stats.add_theme_color_override("font_color", Color(0.92, 0.97, 1.0, 0.95))
	_stats.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.75))
	_stats.add_theme_constant_override("shadow_offset_x", 1)
	_stats.add_theme_constant_override("shadow_offset_y", 1)
	_stats.visible = false
	root.add_child(_stats)

	# --- toast -------------------------------------------------------------
	_toast = Label.new()
	_toast.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_toast.position = Vector2(-160, 70)
	_toast.custom_minimum_size = Vector2(320, 0)
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast.add_theme_font_size_override("font_size", 17)
	_toast.add_theme_color_override("font_color", Color(0.95, 0.98, 1.0))
	_toast.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	_toast.add_theme_constant_override("shadow_offset_x", 2)
	_toast.add_theme_constant_override("shadow_offset_y", 2)
	_toast.modulate.a = 0.0
	root.add_child(_toast)

	# --- control hint ------------------------------------------------------
	_hint = Label.new()
	_hint.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_hint.position = Vector2(18, -42)
	_hint.add_theme_font_size_override("font_size", 13)
	_hint.add_theme_color_override("font_color", Color(0.85, 0.92, 1.0, 0.75))
	_hint.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.7))
	_hint.add_theme_constant_override("shadow_offset_x", 1)
	_hint.add_theme_constant_override("shadow_offset_y", 1)
	root.add_child(_hint)
	_refresh_hint()

	# --- loading -----------------------------------------------------------
	_loading = Control.new()
	_loading.set_anchors_preset(Control.PRESET_FULL_RECT)
	_loading.mouse_filter = Control.MOUSE_FILTER_STOP
	root.add_child(_loading)

	var bg := ColorRect.new()
	bg.color = Color(0.035, 0.048, 0.065, 1.0)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_loading.add_child(bg)

	var centre := CenterContainer.new()
	centre.set_anchors_preset(Control.PRESET_FULL_RECT)
	_loading.add_child(centre)

	var vb := VBoxContainer.new()
	vb.custom_minimum_size = Vector2(430, 0)
	vb.add_theme_constant_override("separation", 14)
	centre.add_child(vb)

	var title := Label.new()
	title.text = "VIRTUAL WORLD"
	title.add_theme_font_size_override("font_size", 40)
	title.add_theme_color_override("font_color", Color(0.94, 0.97, 1.0))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(title)

	var sub := Label.new()
	sub.text = "procedural mountains · plateaus · plains · rivers · ground fog"
	sub.add_theme_font_size_override("font_size", 14)
	sub.add_theme_color_override("font_color", Color(0.55, 0.66, 0.78))
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(sub)

	_bar = ProgressBar.new()
	_bar.min_value = 0.0
	_bar.max_value = 1.0
	_bar.value = 0.0
	_bar.show_percentage = false
	_bar.custom_minimum_size = Vector2(430, 10)
	var fill := StyleBoxFlat.new()
	fill.bg_color = Color(0.35, 0.72, 0.95)
	fill.set_corner_radius_all(5)
	var back := StyleBoxFlat.new()
	back.bg_color = Color(0.12, 0.16, 0.21)
	back.set_corner_radius_all(5)
	_bar.add_theme_stylebox_override("fill", fill)
	_bar.add_theme_stylebox_override("background", back)
	vb.add_child(_bar)

	_stage = Label.new()
	_stage.text = "Starting"
	_stage.add_theme_font_size_override("font_size", 14)
	_stage.add_theme_color_override("font_color", Color(0.75, 0.83, 0.92))
	_stage.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(_stage)

	_tip = Label.new()
	_tip.add_theme_font_size_override("font_size", 12)
	_tip.add_theme_color_override("font_color", Color(0.45, 0.54, 0.64))
	_tip.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tip.custom_minimum_size = Vector2(430, 0)
	vb.add_child(_tip)

# ---------------------------------------------------------------- public ----

func show_loading(label_text: String, progress: float) -> void:
	if _loading == null:
		return
	_loading.visible = true
	_loading.modulate.a = 1.0
	set_progress(progress, label_text)
	if _tip != null:
		_tip.text = _random_tip()

func set_progress(progress: float, label_text: String) -> void:
	if _bar != null:
		_bar.value = clampf(progress, 0.0, 1.0)
	if _stage != null:
		_stage.text = label_text

func hide_loading() -> void:
	if _loading == null:
		return
	var tw := create_tween()
	tw.tween_property(_loading, "modulate:a", 0.0, 0.45)
	tw.tween_callback(func() -> void: _loading.visible = false)

func attach(world_root: Node) -> void:
	world = world_root
	_refresh_hint()

func toast(text: String) -> void:
	if _toast == null:
		return
	_toast.text = text
	_toast_time = 2.2

func _refresh_hint() -> void:
	if _hint == null:
		return
	if VistaSettings.touch_controls:
		_hint.text = "Left: move · Right: look · buttons: jump / run / fly"
	else:
		_hint.text = "WASD move · Shift run · Space jump · F fly · Esc menu · F3 stats"

func _random_tip() -> String:
	var tips := [
		"Rivers always run downhill — follow one to find the lowlands.",
		"Snow starts above the tree line. Look up.",
		"Ground fog is thickest at dawn, when the valleys are coldest.",
		"Press F to fly and see the whole range from above.",
		"Lower the fog density in settings to see the mountains sharpen.",
		"Each seed builds a different continent. Try New world.",
	]
	return tips[randi() % tips.size()]

# ---------------------------------------------------------------- runtime ---

func _process(delta: float) -> void:
	if _toast != null and _toast_time > 0.0:
		_toast_time -= delta
		_toast.modulate.a = clampf(_toast_time, 0.0, 1.0)
	if _stats != null:
		_stats.visible = VistaSettings.show_stats
		if VistaSettings.show_stats:
			_stats.text = _stats_text()
	if _hint != null and world != null:
		_hint.modulate.a = 0.75 if VistaSettings.show_stats else 0.5

func _stats_text() -> String:
	var lines := PackedStringArray()
	lines.append("FPS %d   %.1f ms" % [Engine.get_frames_per_second(), 1000.0 / maxf(Engine.get_frames_per_second(), 1.0)])
	lines.append("Quality %s  ·  Anim %s  ·  scale %.2f" % [
		VistaSettings.quality_name(), VistaSettings.animation_name(), VistaSettings.render_scale
	])
	if world != null:
		var p = world.get("player")
		if p != null and is_instance_valid(p):
			var pos: Vector3 = p.global_position
			lines.append("X %.0f  Z %.0f  alt %.0f m" % [pos.x, pos.z, p.altitude()])
			lines.append("Biome %s%s" % [p.biome_name(), "  · FLYING" if p.fly_mode else ""])
		var atm = world.get("atmosphere")
		if atm != null and is_instance_valid(atm):
			var h: float = atm.time_of_day
			lines.append("Time %02d:%02d" % [int(h), int(fmod(h, 1.0) * 60.0)])
		var t = world.get("terrain")
		if t != null and is_instance_valid(t):
			lines.append("VistaTerrain %d x %d @ %.2fm" % [t.hm_n, t.hm_n, t.cell])
			lines.append("Height %.0f .. %.0f m" % [t.min_h, t.max_h])
	return "\n".join(lines)
