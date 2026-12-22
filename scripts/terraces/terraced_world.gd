extends Node3D
## Entry point. Builds the world, the player and the UI, then hands control to
## the main menu.
##
## Everything is constructed in code from `scenes/terraced_world.tscn`, which
## holds a single `Node3D` root. That keeps the scene file tiny and makes it easy
## for several people (or agents) to work on different systems at the same time
## without fighting over a `.tscn`.
##
## This is **World C — Terraces**, a third complete world implementation living
## beside World A (`scenes/main.tscn`) and World B (`scenes/pillar_world.tscn`).
## It owns `scripts/terraces/` and `shaders/terraced_*.gdshader` and touches
## nothing else, so the three worlds can be developed in parallel.

const WORLD_SEED := 20261222

var field: TerracedField
var atmosphere: TerracedAtmosphere
var terrain: TerracedTerrain
var water: TerracedWater
var scatter: TerracedScatter
var ambience: TerracedAmbience
var player: TerracedPlayer

var ui_layer: CanvasLayer
var hud: TerracedHud
var touch: TerracedTouch
var settings_menu: TerracedSettingsMenu
var main_menu: TerracedMenu

var spawn_point := Vector3.ZERO
var playing := false
var _mouse_free := false


func _ready() -> void:
	TS.init()
	_setup_world()
	_setup_ui()
	_connect_signals()
	await _warmup()
	main_menu.ready_to_play()


# ---------------------------------------------------------------------------
# World
# ---------------------------------------------------------------------------

func _setup_world() -> void:
	field = TerracedField.new(WORLD_SEED)
	field.generate()
	spawn_point = field.find_spawn()

	atmosphere = TerracedAtmosphere.new()
	atmosphere.name = "TerracedAtmosphere"
	add_child(atmosphere)

	terrain = TerracedTerrain.new()
	terrain.name = "TerracedTerrain"
	add_child(terrain)
	terrain.setup(field)

	water = TerracedWater.new()
	water.name = "Water"
	add_child(water)
	water.build(field)

	scatter = TerracedScatter.new()
	scatter.name = "TerracedScatter"
	add_child(scatter)
	scatter.setup(field)
	terrain.scatter = scatter

	player = TerracedPlayer.new()
	player.name = "TerracedPlayer"
	add_child(player)
	player.field = field
	player.set_spawn(spawn_point + Vector3(0.0, 2.5, 0.0))
	player.input_enabled = false

	ambience = TerracedAmbience.new()
	ambience.name = "Ambience"
	add_child(ambience)
	ambience.setup(field, player)

	terrain.player = player
	terrain.player.global_position = spawn_point + Vector3(0.0, 2.5, 0.0)
	terrain._refresh_stream()


func _warmup() -> void:
	await terrain.warmup(spawn_point, 1)
	main_menu.set_progress(1.0)
	print("[Virtual World] seed=%d  rivers=%d  lakes=%d  spawn=(%.0f, %.0f, %.0f)  chunks=%d" % [
		WORLD_SEED, field.rivers.size(), field.lakes.size(),
		spawn_point.x, spawn_point.y, spawn_point.z, terrain.chunk_count()])


# ---------------------------------------------------------------------------
# UI
# ---------------------------------------------------------------------------

func _setup_ui() -> void:
	ui_layer = CanvasLayer.new()
	ui_layer.name = "UI"
	ui_layer.layer = 10
	add_child(ui_layer)

	hud = TerracedHud.new()
	hud.player = player
	hud.terrain = terrain
	hud.atmosphere = atmosphere
	ui_layer.add_child(hud)

	touch = TerracedTouch.new()
	touch.player = player
	ui_layer.add_child(touch)

	main_menu = TerracedMenu.new()
	ui_layer.add_child(main_menu)

	settings_menu = TerracedSettingsMenu.new()
	ui_layer.add_child(settings_menu)

	main_menu.set_progress(0.0)


func _connect_signals() -> void:
	hud.settings_requested.connect(_open_settings)
	touch.menu_requested.connect(_open_settings)
	main_menu.play_pressed.connect(_start_game)
	main_menu.settings_pressed.connect(_open_settings)
	main_menu.quit_pressed.connect(func() -> void: get_tree().quit())
	settings_menu.closed.connect(_on_settings_closed)


# ---------------------------------------------------------------------------
# Flow
# ---------------------------------------------------------------------------

func _start_game() -> void:
	playing = true
	main_menu.visible = false
	player.input_enabled = true
	_capture_mouse(true)


func _open_settings() -> void:
	settings_menu.open()
	player.input_enabled = false

	ambience = TerracedAmbience.new()
	ambience.name = "Ambience"
	add_child(ambience)
	ambience.setup(field, player)
	touch.suspend(true)
	_capture_mouse(false)


func _on_settings_closed() -> void:
	touch.suspend(false)
	if playing:
		player.input_enabled = true
		_capture_mouse(true)


func _capture_mouse(capture: bool) -> void:
	if TS.is_mobile_device():
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		return
	_mouse_free = not capture
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if capture else Input.MOUSE_MODE_VISIBLE


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("terraced_menu"):
		if settings_menu.is_open():
			settings_menu.close()
		elif playing:
			_open_settings()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("terraced_fullscreen"):
		var mode := DisplayServer.window_get_mode()
		if mode == DisplayServer.WINDOW_MODE_FULLSCREEN:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		else:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	elif event.is_action_pressed("terraced_view") and playing:
		TS.set_third_person(not TS.third_person)
