## BaseWorldRoot — World E: a living terrain of mountains, plateaus, plains and rivers.
##
## Owner: agent-world-base. Entry scene: `scenes/baseworld_world.tscn`.
##
## The whole world is built from code: this node creates the sky, the terrain, the
## water, the vegetation, the player and the UI as its children, so the scene file stays
## a single node and nothing here can disturb Worlds A..D.
##
## Boot order (all of it visible on the loading screen):
##   1. BaseWorldTerrainData.generate() on a worker thread — height field and rivers
##   2. BaseWorldTerrain.build_async() — chunk meshes, a couple per frame
##   3. BaseWorldWater.build() — sea, river ribbons, ponds
##   4. BaseWorldVegetation.build_async() — grass, trees, boulders
##   5. player + HUD, then the loading screen goes away
##
## Other agents: `await world_ready` and then use `terrain`, `water`, `player`, `sky`,
## `hud` and `data` below. Add your systems as children of this node.
class_name BaseWorldRoot
extends Node3D

signal world_ready(data: BaseWorldTerrainData)
signal world_generating()

@export var world_seed: int = 12345
@export var auto_spawn: bool = true

var terrain: BaseWorldTerrain
var water: BaseWorldWater
var vegetation: BaseWorldVegetation
var player: BaseWorldPlayer
var sky: BaseWorldSky
var hud: BaseWorldHud

var data: BaseWorldTerrainData
var is_ready_flag := false

var _gen_task_id: int = -1
var _generated: BaseWorldTerrainData
var _busy := false


func _ready() -> void:
	name = "BaseWorld"
	BaseWorldSettings.bootstrap()
	_build_nodes()

	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--baseworld-seed="):
			world_seed = int(arg.substr(17))

	_begin_generation(world_seed)


func _build_nodes() -> void:
	sky = BaseWorldSky.new()
	sky.name = "SkyCycle"
	add_child(sky)

	terrain = BaseWorldTerrain.new()
	terrain.name = "Terrain"
	add_child(terrain)

	water = BaseWorldWater.new()
	water.name = "Water"
	add_child(water)

	vegetation = BaseWorldVegetation.new()
	vegetation.name = "Vegetation"
	add_child(vegetation)

	player = BaseWorldPlayer.new()
	player.name = "Player"
	add_child(player)

	hud = BaseWorldHud.new()
	hud.name = "UI"
	add_child(hud)

	if hud.settings_panel != null:
		hud.settings_panel.regenerate_requested.connect(_on_regenerate_requested)


# ------------------------------------------------------------------ generation

func _begin_generation(p_seed: int) -> void:
	world_seed = p_seed
	is_ready_flag = false
	_busy = true
	world_generating.emit()
	if hud != null:
		hud.set_loading(true, "Shaping the land", 0.02)
	_generated = null
	_gen_task_id = WorkerThreadPool.add_task(_generate_terrain_data, false, "baseworld terrain")


func _generate_terrain_data() -> void:
	var generated := BaseWorldTerrainData.new()
	generated.generate(world_seed)
	_generated = generated


func _process(_delta: float) -> void:
	if _gen_task_id == -1:
		return
	if not WorkerThreadPool.is_task_completed(_gen_task_id):
		return
	WorkerThreadPool.wait_for_task_completion(_gen_task_id)
	_gen_task_id = -1
	var generated := _generated
	_generated = null
	if generated == null:
		return
	_finish_world(generated)


func _finish_world(generated: BaseWorldTerrainData) -> void:
	data = generated
	if hud != null:
		hud.set_loading(true, "Raising terrain", 0.15)

	terrain.build_progress.connect(_on_terrain_progress, CONNECT_ONE_SHOT)
	await terrain.build_async(data)

	if hud != null:
		hud.set_loading(true, "Filling the rivers", 0.78)
	await get_tree().process_frame

	if water != null:
		water.build(data)

	if hud != null:
		hud.set_loading(true, "Growing the forest", 0.88)
	await get_tree().process_frame

	var spawn := data.find_spawn_point()

	if vegetation != null:
		vegetation.build_progress.connect(_on_vegetation_progress)
		await vegetation.build_async(data, spawn)
		vegetation.build_progress.disconnect(_on_vegetation_progress)

	await get_tree().process_frame

	if auto_spawn and player != null:
		player.setup(terrain, water, spawn)

	if vegetation != null and player != null:
		vegetation.set_player(player)

	if hud != null:
		hud.bind_player(player)
		hud.bind_sky(sky)
		hud.set_seed(data.seed_value)
		hud.set_loading(false)
		hud.toast("Welcome to Virtual World", 3.0)
		hud.set_hint(_controls_hint())

	if not BaseWorldSettings.touch_controls_enabled and not BaseWorldSettings.is_mobile_platform():
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

	is_ready_flag = true
	_busy = false
	world_ready.emit(data)


func _on_terrain_progress(fraction: float, label: String) -> void:
	if hud != null:
		hud.set_loading(true, label, 0.15 + fraction * 0.6)


func _on_vegetation_progress(fraction: float, label: String) -> void:
	if hud != null:
		hud.set_loading(true, label, 0.88 + fraction * 0.11)


func _controls_hint() -> String:
	if BaseWorldSettings.touch_controls_enabled:
		return "Left thumb: move   ·   Right thumb: look   ·   RUN to sprint   ·   FLY to explore"
	return "WASD move   ·   Mouse look   ·   Space jump   ·   Shift sprint   ·   F fly   ·   Esc settings"


# ------------------------------------------------------------------ world actions

func regenerate(new_seed: int) -> void:
	if _busy:
		return
	if vegetation != null:
		for child in vegetation.get_children():
			child.queue_free()
	if water != null:
		for child in water.get_children():
			child.queue_free()
	_begin_generation(new_seed)


func _on_regenerate_requested(new_seed: int) -> void:
	regenerate(new_seed)
	if hud != null:
		hud.toast("Growing world %d" % new_seed, 2.0)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		BaseWorldSettings.save_settings()


## Convenience for other agents and for the console.
func world_height_at(x: float, z: float) -> float:
	return terrain.height_at(x, z) if terrain != null else 0.0


func on_baseworld_settings(kind: String) -> void:
	if kind == "touch" and hud != null:
		hud.set_hint(_controls_hint())
