class_name UIRoot
extends CanvasLayer
## Heads-up display, settings panel and the on-screen controls.
## Built entirely in code so there are no scene files to keep in sync.

var player: PlayerController
var terrain: TerrainWorld
var environment: EnvironmentController

var _hud: PanelContainer
var _stats: Label
var _hint: Label
var _toast: Label
var _settings: SettingsMenu
var _touch: TouchControls
var _update_timer := 0.0
var _toast_timer := 0.0


func _ready() -> void:
	layer = 10
	var theme := UITheme.build_theme()
	var root := Control.new()
	root.name = "UILayer"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.theme = theme
	add_child(root)

	_build_hud(root)

	_touch = TouchControls.new()
	_touch.name = "TouchControls"
	root.add_child(_touch)
	_touch.settings_requested.connect(_open_settings)

	_settings = SettingsMenu.new()
	_settings.name = "SettingsMenu"
	root.add_child(_settings)
	_settings.closed.connect(_on_settings_closed)

	GameSettings.settings_changed.connect(_on_settings_changed)


func bind(p: PlayerController, t: TerrainWorld, e: EnvironmentController) -> void:
	player = p
	terrain = t
	environment = e
	if _touch:
		_touch.player = p


func _build_hud(root: Control) -> void:
	_hud = PanelContainer.new()
	_hud.name = "Stats"
	_hud.add_theme_stylebox_override("panel", UITheme.panel_style(0.72, 14, false))
	_hud.position = Vector2(18, 18)
	_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_hud)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	_hud.add_child(box)

	_stats = UITheme.label("", 14, UITheme.TEXT)
	box.add_child(_stats)

	_hint = UITheme.label("", 12, UITheme.TEXT_DIM)
	box.add_child(_hint)

	# Menu button (works on desktop and touch).
	var menu_btn := Button.new()
	menu_btn.text = "MENU"
	menu_btn.focus_mode = Control.FOCUS_NONE
	menu_btn.anchor_left = 1.0
	menu_btn.anchor_right = 1.0
	menu_btn.offset_left = -110
	menu_btn.offset_right = -18
	menu_btn.offset_top = 18
	menu_btn.offset_bottom = 58
	menu_btn.add_theme_stylebox_override("normal", UITheme.button_style(Color(1, 1, 1, 0.12), 12))
	menu_btn.pressed.connect(_open_settings)
	root.add_child(menu_btn)

	# Transient message line (quality changes, new world, ...).
	_toast = UITheme.label("", 15, UITheme.ACCENT)
	_toast.anchor_left = 0.5
	_toast.anchor_right = 0.5
	_toast.offset_left = -260
	_toast.offset_right = 260
	_toast.offset_top = 26
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast.modulate.a = 0.0
	root.add_child(_toast)

	_refresh_hint()


func _refresh_hint() -> void:
	if GameSettings.touch_controls:
		_hint.text = "Left: move   Right: look   Buttons: jump / run"
	else:
		_hint.text = "WASD move · Shift run · Space jump · V camera · F fly · Esc settings"


func _process(delta: float) -> void:
	_update_timer -= delta
	if _update_timer <= 0.0:
		_update_timer = 0.25
		_update_stats()
	if _toast_timer > 0.0:
		_toast_timer -= delta
		_toast.modulate.a = clampf(_toast_timer, 0.0, 1.0)


func _update_stats() -> void:
	if _stats == null:
		return
	var fps := Engine.get_frames_per_second()
	var chunks := terrain.chunk_count() if terrain else 0
	var pos: Vector3 = player.global_position if player else Vector3.ZERO
	var t := environment.time_of_day if environment else 0.0
	_stats.text = "%d fps   %s   %d chunks\nx %.0f  y %.0f  z %.0f   %02d:%02d" % [
		fps,
		GameSettings.quality_name(),
		chunks,
		pos.x, pos.y, pos.z,
		int(t), int(fmod(t, 1.0) * 60.0),
	]


func _toast_message(text: String) -> void:
	if _toast == null:
		return
	_toast.text = text
	_toast_timer = 2.2


# ── Settings panel ──────────────────────────────────────────────────────────

func _open_settings() -> void:
	if _settings == null:
		return
	_settings.open()
	if player:
		player.set_ui_open(true)


func _on_settings_closed() -> void:
	if player:
		player.set_ui_open(false)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_settings"):
		if _settings and _settings.visible:
			_settings.close()
			_on_settings_closed()
		else:
			_open_settings()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("toggle_hud"):
		if _hud:
			_hud.visible = not _hud.visible


func _on_settings_changed(section: String) -> void:
	if section in ["controls", "all"]:
		_refresh_hint()
	if section in ["graphics", "all"]:
		_toast_message("Quality: %s" % GameSettings.quality_name())
