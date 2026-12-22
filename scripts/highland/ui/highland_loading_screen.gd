class_name HighlandLoadingScreen
extends CanvasLayer
## Pillar 4 — the loading screen shown while the heightfield and chunks build.
##
## OWNER: pillar 4 agent. Contract:
##
##   methods   set_progress(fraction, label)
##             finish()
##
## Kept deliberately plain: a title, a bar, and the name of the stage. It sits
## above everything and fades out once the world reports `world_ready`.

var _root: ColorRect
var _bar: ProgressBar
var _status: Label
var _title: Label
var _done := false


func _ready() -> void:
	layer = 50
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()


func _build() -> void:
	_root = ColorRect.new()
	_root.color = Color(0.035, 0.05, 0.075, 1.0)
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(center)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 14)
	column.custom_minimum_size = Vector2(420.0, 0.0)
	center.add_child(column)

	_title = Label.new()
	_title.text = "VIRTUAL WORLD"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.add_theme_font_size_override("font_size", 34)
	_title.add_theme_color_override("font_color", Color(0.78, 0.88, 1.0))
	column.add_child(_title)

	var subtitle := Label.new()
	subtitle.text = "mountains · plateaus · plains · rivers"
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.add_theme_font_size_override("font_size", 13)
	subtitle.add_theme_color_override("font_color", Color(0.52, 0.64, 0.76))
	column.add_child(subtitle)

	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0.0, 12.0)
	column.add_child(gap)

	_bar = ProgressBar.new()
	_bar.min_value = 0.0
	_bar.max_value = 1.0
	_bar.value = 0.0
	_bar.show_percentage = false
	_bar.custom_minimum_size = Vector2(420.0, 8.0)
	column.add_child(_bar)

	_status = Label.new()
	_status.text = "Surveying the island"
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.add_theme_font_size_override("font_size", 13)
	_status.add_theme_color_override("font_color", Color(0.62, 0.72, 0.82))
	column.add_child(_status)


func set_progress(fraction: float, label: String) -> void:
	if _done:
		return
	if _bar:
		_bar.value = clampf(fraction, 0.0, 1.0)
	if _status and label != "":
		_status.text = label


func finish() -> void:
	if _done:
		return
	_done = true
	if _bar:
		_bar.value = 1.0
	if _status:
		_status.text = "Ready"

	var tween := create_tween()
	tween.tween_property(_root, "modulate:a", 0.0, 0.55)
	tween.tween_callback(queue_free)
