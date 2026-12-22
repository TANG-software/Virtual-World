class_name TerracedMenu
extends Control
## Title screen. Also shows the world-generation progress bar while the first
## ring of terrain chunks is being built.

signal play_pressed
signal settings_pressed
signal quit_pressed

var _progress_bar: ProgressBar
var _status: Label
var _play: Button
var _buttons: VBoxContainer


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()


func _build() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.035, 0.045, 0.062, 0.78)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	_buttons = VBoxContainer.new()
	_buttons.add_theme_constant_override("separation", 14)
	_buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	center.add_child(_buttons)

	var title := Label.new()
	title.text = "VIRTUAL WORLD"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 62)
	title.add_theme_color_override("font_color", Color(0.94, 0.97, 1.0))
	title.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.55))
	title.add_theme_constant_override("shadow_offset_x", 0)
	title.add_theme_constant_override("shadow_offset_y", 3)
	_buttons.add_child(title)

	var subtitle := Label.new()
	subtitle.text = "Mountains · Plateaus · Plains · Rivers · Ground-to-sky fog"
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.add_theme_font_size_override("font_size", 16)
	subtitle.add_theme_color_override("font_color", Color(0.66, 0.80, 0.92))
	_buttons.add_child(subtitle)

	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 26)
	_buttons.add_child(spacer)

	_play = _make_button("Play", 280)
	_play.pressed.connect(func() -> void: play_pressed.emit())
	_buttons.add_child(_play)

	var settings_btn := _make_button("Settings", 280)
	settings_btn.pressed.connect(func() -> void: settings_pressed.emit())
	_buttons.add_child(settings_btn)

	var quit := _make_button("Quit", 280)
	quit.pressed.connect(func() -> void: quit_pressed.emit())
	_buttons.add_child(quit)

	_progress_bar = ProgressBar.new()
	_progress_bar.custom_minimum_size = Vector2(320, 10)
	_progress_bar.show_percentage = false
	_progress_bar.value = 0.0
	_progress_bar.visible = false
	_buttons.add_child(_progress_bar)

	_status = Label.new()
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.add_theme_font_size_override("font_size", 13)
	_status.add_theme_color_override("font_color", Color(0.60, 0.72, 0.84))
	_status.text = "Generating world…"
	_buttons.add_child(_status)

	var hint := Label.new()
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.add_theme_font_size_override("font_size", 12)
	hint.add_theme_color_override("font_color", Color(0.50, 0.58, 0.66))
	hint.text = "WASD / left stick to move · Space to jump · Shift to sprint · V camera · Esc settings"
	_buttons.add_child(hint)


func _make_button(text: String, width: float) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(width, 52)
	b.add_theme_font_size_override("font_size", 19)
	return b


func set_progress(value: float) -> void:
	_progress_bar.visible = value < 1.0
	_progress_bar.value = clampf(value, 0.0, 1.0) * 100.0
	_status.text = "Generating world…  %d%%" % int(round(clampf(value, 0.0, 1.0) * 100.0))
	_play.disabled = value < 1.0


func ready_to_play() -> void:
	_progress_bar.visible = false
	_status.text = "World ready."
	_play.disabled = false
