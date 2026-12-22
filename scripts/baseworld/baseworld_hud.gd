## HUD — loading screen, crosshair, readout, pause button, and the home of the UI.
##
## Owner: agent-world-base.
##
## Everything is built in code so the scene file stays readable and other agents can
## add their own overlays as children of this layer without touching .tscn files.
class_name BaseWorldHud
extends CanvasLayer

signal settings_opened()
signal settings_closed()

var touch_controls: BaseWorldTouchControls
var settings_panel: BaseWorldSettingsPanel
var player: BaseWorldPlayer

var _loading: Control
var _loading_bar: ProgressBar
var _loading_label: Label
var _info: Label
var _toast: Label
var _crosshair: Control
var _pause_button: Button
var _toast_timer: float = 0.0
var _hint: Label


func _ready() -> void:
	layer = 10
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_loading()
	_build_overlay()
	_build_controls()
	BaseWorldSettings.add_listener(self)


# ------------------------------------------------------------------ construction

func _build_loading() -> void:
	_loading = Control.new()
	_loading.name = "Loading"
	_loading.set_anchors_preset(Control.PRESET_FULL_RECT)
	_loading.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_loading)

	var bg := ColorRect.new()
	bg.color = Color(0.031, 0.043, 0.055, 1.0)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_loading.add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_loading.add_child(center)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 16)
	box.custom_minimum_size = Vector2(520, 0)
	center.add_child(box)

	var title := Label.new()
	title.text = "VIRTUAL WORLD"
	title.add_theme_font_size_override("font_size", 44)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)

	var sub := Label.new()
	sub.text = "raising mountains, carving rivers, seeding the plains"
	sub.add_theme_font_size_override("font_size", 16)
	sub.modulate = Color(0.66, 0.75, 0.83)
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(sub)

	_loading_bar = ProgressBar.new()
	_loading_bar.min_value = 0.0
	_loading_bar.max_value = 1.0
	_loading_bar.value = 0.0
	_loading_bar.custom_minimum_size = Vector2(520, 14)
	_loading_bar.show_percentage = false
	box.add_child(_loading_bar)

	_loading_label = Label.new()
	_loading_label.text = "Preparing"
	_loading_label.add_theme_font_size_override("font_size", 15)
	_loading_label.modulate = Color(0.7, 0.78, 0.85)
	_loading_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_loading_label)


func _build_overlay() -> void:
	_crosshair = Control.new()
	_crosshair.name = "Crosshair"
	_crosshair.set_anchors_preset(Control.PRESET_FULL_RECT)
	_crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_crosshair.draw.connect(_draw_crosshair)
	add_child(_crosshair)

	_info = Label.new()
	_info.name = "Info"
	_info.position = Vector2(18, 14)
	_info.add_theme_font_size_override("font_size", 15)
	_info.modulate = Color(0.92, 0.96, 1.0, 0.85)
	add_child(_info)

	_hint = Label.new()
	_hint.name = "Hint"
	_hint.add_theme_font_size_override("font_size", 14)
	_hint.modulate = Color(0.85, 0.92, 1.0, 0.7)
	_hint.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_hint.position = Vector2(18, -46)
	add_child(_hint)

	_toast = Label.new()
	_toast.name = "Toast"
	_toast.add_theme_font_size_override("font_size", 18)
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_toast.position = Vector2(-160, 96)
	_toast.custom_minimum_size = Vector2(320, 0)
	_toast.modulate = Color(1, 1, 1, 0)
	add_child(_toast)


func _build_controls() -> void:
	_pause_button = Button.new()
	_pause_button.name = "PauseButton"
	_pause_button.text = "SETTINGS"
	_pause_button.add_theme_font_size_override("font_size", 15)
	_pause_button.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_pause_button.position = Vector2(-140, 12)
	_pause_button.custom_minimum_size = Vector2(124, 40)
	_pause_button.pressed.connect(toggle_settings)
	add_child(_pause_button)

	touch_controls = BaseWorldTouchControls.new()
	add_child(touch_controls)

	settings_panel = BaseWorldSettingsPanel.new()
	add_child(settings_panel)
	settings_panel.closed.connect(_on_settings_closed)


func bind_player(p: BaseWorldPlayer) -> void:
	player = p
	if touch_controls != null:
		touch_controls.player = p
	if settings_panel != null:
		settings_panel.player = p


func bind_sky(sky: BaseWorldSky) -> void:
	if settings_panel != null:
		settings_panel.sky = sky


func set_seed(value: int) -> void:
	if settings_panel != null:
		settings_panel.set_seed(value)


# ------------------------------------------------------------------ state

func set_loading(visible_state: bool, label: String = "", progress: float = -1.0) -> void:
	_loading.visible = visible_state
	if label != "":
		_loading_label.text = label
	if progress >= 0.0:
		_loading_bar.value = clampf(progress, 0.0, 1.0)


func set_hint(text: String) -> void:
	_hint.text = text


func toast(text: String, seconds: float = 2.5) -> void:
	_toast.text = text
	_toast.modulate.a = 1.0
	_toast_timer = seconds


func toggle_settings() -> void:
	if settings_panel.visible:
		settings_panel.close()
	else:
		open_settings()


func open_settings() -> void:
	if touch_controls != null:
		touch_controls.release_all()
	settings_panel.open()
	get_tree().paused = true
	settings_opened.emit()


func _on_settings_closed() -> void:
	get_tree().paused = false
	settings_closed.emit()
	if not BaseWorldSettings.touch_controls_enabled and not OS.has_feature("mobile"):
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _process(delta: float) -> void:
	if _toast_timer > 0.0:
		_toast_timer -= delta
		_toast.modulate.a = clampf(_toast_timer, 0.0, 1.0)
	if player != null and BaseWorldSettings.show_fps:
		_info.text = "%d FPS   ·   %s   ·   %s" % [
			int(Engine.get_frames_per_second()),
			player.describe_location(),
			BaseWorldSettings.QUALITY_NAMES[BaseWorldSettings.quality],
		]
	elif not BaseWorldSettings.show_fps:
		_info.text = ""
	_crosshair.queue_redraw()


func _refresh_quality_hint() -> void:
	if BaseWorldSettings.quality == BaseWorldSettings.Quality.LOW:
		set_hint("Low preset: no grass, no volumetric fog, half resolution render")
	else:
		set_hint("")


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("baseworld_toggle_menu"):
		toggle_settings()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("baseworld_toggle_touch_ui"):
		BaseWorldSettings.set_touch_controls_enabled(not BaseWorldSettings.touch_controls_enabled)
		toast("On-screen controls %s" % ("on" if BaseWorldSettings.touch_controls_enabled else "off"))


func _draw_crosshair() -> void:
	var centre := _crosshair.size * 0.5
	var alpha := 0.55
	if touch_controls != null and touch_controls.visible:
		alpha = 0.3
	var col := Color(1, 1, 1, alpha)
	_crosshair.draw_line(centre + Vector2(-9, 0), centre + Vector2(-3, 0), col, 1.5)
	_crosshair.draw_line(centre + Vector2(3, 0), centre + Vector2(9, 0), col, 1.5)
	_crosshair.draw_line(centre + Vector2(0, -9), centre + Vector2(0, -3), col, 1.5)
	_crosshair.draw_line(centre + Vector2(0, 3), centre + Vector2(0, 9), col, 1.5)
	_crosshair.draw_circle(centre, 1.4, col)

## Reactions to the shared options (see BaseWorldSettings.add_listener).
func on_baseworld_settings(kind: String) -> void:
	match kind:
		"quality":
			_refresh_quality_hint()
		"options":
			pass
