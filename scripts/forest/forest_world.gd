extends Node3D
## World G — Cedar. Entry point.
##
## A closed-canopy forest in a shallow river valley, built to the four reference
## photographs: spruce and fir with drooping branch whorls, white birch trunks,
## sword ferns and salal underfoot, gravel bars and clear shallow water, dappled
## sun through the canopy, and mist that swallows the world at the render wall.
##
## Everything is generated in code. Nothing outside `scripts/forest/` and
## `shaders/forest_*` is touched, so the other worlds in this repository are
## unaffected.

const SEED := 5150123

var field: ForestField
var atmosphere: ForestAtmosphere
var terrain: ForestTerrain
var water: ForestWater
var trees: ForestTrees
var understory: ForestUnderstory
var ambience: ForestAmbience
var player: ForestPlayer
var ui: ForestUI
var touch: ForestTouch

var spawn_point := Vector3.ZERO
var playing := false


func _ready() -> void:
	FC.init()
	_setup_world()
	_setup_ui()
	await _warmup()
	ui.ready_to_play()
	print("[Cedar] seed=%d  river nodes=%d  spawn=(%.0f, %.0f, %.0f)" % [
		SEED, field.river.size(), spawn_point.x, spawn_point.y, spawn_point.z])


# ---------------------------------------------------------------------------

func _setup_world() -> void:
	field = ForestField.new(SEED)
	field.generate()
	spawn_point = field.find_spawn()

	atmosphere = ForestAtmosphere.new()
	atmosphere.name = "Atmosphere"
	add_child(atmosphere)

	terrain = ForestTerrain.new()
	terrain.name = "Terrain"
	add_child(terrain)
	terrain.setup(field)

	water = ForestWater.new()
	water.name = "Water"
	add_child(water)
	water.build(field)

	trees = ForestTrees.new()
	trees.name = "Trees"
	add_child(trees)
	trees.setup(field)

	understory = ForestUnderstory.new()
	understory.name = "Understory"
	add_child(understory)
	understory.setup(field)

	terrain.trees = trees
	terrain.understory = understory

	player = ForestPlayer.new()
	player.name = "Player"
	add_child(player)
	player.field = field
	player.terrain = terrain
	player.set_spawn(spawn_point + Vector3(0.0, 1.2, 0.0))
	player.input_enabled = false

	ambience = ForestAmbience.new()
	ambience.name = "Ambience"
	add_child(ambience)
	ambience.setup(field, player)

	terrain.player = player
	terrain.camera = player.camera
	# The camera is wired after setup(), so apply the render budget once more.
	terrain._apply_settings()


func _setup_ui() -> void:
	ui = ForestUI.new()
	ui.player = player
	ui.terrain = terrain
	add_child(ui)

	touch = ForestTouch.new()
	touch.player = player
	ui.add_child(touch)

	ui.play_pressed.connect(_start)
	ui.quit_pressed.connect(func() -> void: get_tree().quit())
	ui.settings_closed.connect(_on_settings_closed)
	touch.menu_requested.connect(_open_settings)


func _warmup() -> void:
	await terrain.warmup(spawn_point, 1)
	ui.set_progress(1.0)


# ---------------------------------------------------------------------------

func _start() -> void:
	playing = true
	ui.hide_menu()
	player.input_enabled = true
	_capture_mouse(true)


func _open_settings() -> void:
	ui.open_settings()
	player.input_enabled = false
	touch.suspend(true)
	_capture_mouse(false)


func _on_settings_closed() -> void:
	touch.suspend(false)
	if playing:
		player.input_enabled = true
		_capture_mouse(true)


func _capture_mouse(capture: bool) -> void:
	if FC.is_mobile_device():
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		return
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if capture else Input.MOUSE_MODE_VISIBLE


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("forest_menu"):
		if ui.settings_open():
			ui.close_settings()
		elif playing:
			_open_settings()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("forest_fullscreen"):
		var mode := DisplayServer.window_get_mode()
		if mode == DisplayServer.WINDOW_MODE_FULLSCREEN:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		else:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	elif event.is_action_pressed("forest_view") and playing:
		FC.set_third_person(not FC.third_person)
