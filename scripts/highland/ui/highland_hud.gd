class_name HighlandHUD
extends CanvasLayer
## Pillar 4 — the heads-up display: clock, altitude, FPS, and a first-run hint.
##
## OWNER: pillar 4 agent. Contract:
##
##   methods   set_player(node)   so it can read altitude
##             set_hint(text)     transient message
##
## Laid out with containers rather than absolute offsets, so a phone in
## portrait, a phone in landscape and a desktop window all get the same
## margins without a single hard-coded pixel position.

var _clock_label: Label
var _stat_label: Label
var _hint_label: Label
var _player: HighlandPlayer
var _fps_accum := 0.0
var _fps_frames := 0
var _fps := 0.0
var _hint_timer := 0.0


func _ready() -> void:
	layer = 10
	_build()


func _build() -> void:
	var root := Control.new()
	root.name = "Root"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_left", 18)
	margin.add_theme_constant_override("margin_right", 18)
	margin.add_theme_constant_override("margin_top", 12)
	margin.add_theme_constant_override("margin_bottom", 20)
	root.add_child(margin)

	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override("separation", 4)
	margin.add_child(column)

	# --- top row: clock on the left, stats on the right --------------------
	var top := HBoxContainer.new()
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(top)

	_clock_label = _make_label(18)
	_clock_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_clock_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	top.add_child(_clock_label)

	_stat_label = _make_label(14)
	_stat_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_stat_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	top.add_child(_stat_label)

	# --- spacer pushes the hint to the bottom -----------------------------
	var spacer := Control.new()
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(spacer)

	_hint_label = _make_label(15)
	_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint_label.modulate = Color(1.0, 1.0, 1.0, 0.0)
	column.add_child(_hint_label)


func _make_label(font_size: int) -> Label:
	var label := Label.new()
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", Color(1.0, 1.0, 1.0, 0.90))
	label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.70))
	label.add_theme_constant_override("shadow_offset_x", 1)
	label.add_theme_constant_override("shadow_offset_y", 1)
	label.add_theme_constant_override("shadow_outline_size", 4)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


func set_player(node: HighlandPlayer) -> void:
	_player = node


func set_hint(text: String, seconds: float = 7.0) -> void:
	if _hint_label == null:
		return
	_hint_label.text = text
	_hint_timer = seconds
	_hint_label.modulate = Color(1.0, 1.0, 1.0, 0.92)


func _process(delta: float) -> void:
	_fps_accum += delta
	_fps_frames += 1
	if _fps_accum >= 0.4:
		_fps = float(_fps_frames) / _fps_accum
		_fps_accum = 0.0
		_fps_frames = 0

	if _clock_label:
		_clock_label.text = "Day %d  ·  %s" % [HighlandClock.day, HighlandClock.clock_text()]

	if _stat_label:
		var alt := 0.0
		if _player:
			alt = _player.global_position.y
		var lines := PackedStringArray()
		if HighlandConfig.show_fps:
			lines.append("%d fps" % int(round(_fps)))
		lines.append(HighlandConfig.QUALITY_NAMES[HighlandConfig.quality])
		lines.append("%d m" % int(round(alt)))
		_stat_label.text = "\n".join(lines)

	if _hint_timer > 0.0:
		_hint_timer -= delta
		if _hint_timer <= 0.0:
			_hint_label.modulate = Color(1.0, 1.0, 1.0, 0.0)
		elif _hint_timer < 1.5:
			_hint_label.modulate = Color(1.0, 1.0, 1.0, _hint_timer / 1.5)
