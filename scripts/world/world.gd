extends Node3D
## World — root of the running game.
##
## Builds the whole scene in code: environment, streaming terrain, water,
## player and UI. Keeping construction here (instead of a deep .tscn) means
## every system is one readable script and the project stays easy for several
## people to work on at once.

var environment: EnvironmentController
var terrain: TerrainWorld
var water: WaterPlane
var player: PlayerController
var ui: UIRoot


func _ready() -> void:
	_setup_environment()
	_setup_terrain()
	_setup_water()
	_setup_player()
	_setup_ui()
	print("[VirtualWorld] ready — quality=%s seed=%d" % [GameSettings.quality_name(), GameSettings.world_seed])
	if "--world-report" in OS.get_cmdline_user_args():
		_world_report()


## Dev helper: `godot --headless -- --world-report` prints the state of the
## running world a few seconds in, which catches streaming or grounding bugs
## without opening the editor.
func _world_report() -> void:
	await get_tree().create_timer(3.0).timeout
	print("[report] chunks=%d  player=%s  on_ground=%s  quality=%s" % [
		terrain.chunk_count(), player.global_position, player.on_ground, GameSettings.quality_name()])
	print("[report] terrain height at spawn=%.1f  sea=%.1f" % [
		terrain.sample_height(player.global_position.x, player.global_position.z), terrain.sea_level()])
	get_tree().quit()


func _setup_environment() -> void:
	environment = EnvironmentController.new()
	environment.name = "Environment"
	add_child(environment)


func _setup_terrain() -> void:
	terrain = TerrainWorld.new()
	terrain.name = "Terrain"
	add_child(terrain)


func _setup_water() -> void:
	water = WaterPlane.new()
	water.name = "Water"
	add_child(water)


func _setup_player() -> void:
	player = PlayerController.new()
	player.name = "Player"
	player.terrain = terrain
	add_child(player)

	var spawn := terrain.find_spawn_point()
	player.global_position = spawn + Vector3(0.0, 0.4, 0.0)
	# Face roughly towards the highest nearby ground so the first view is a good one.
	player.yaw = deg_to_rad(-35.0)
	terrain.set_target(player)


func _setup_ui() -> void:
	ui = UIRoot.new()
	ui.name = "UI"
	add_child(ui)
	ui.bind(player, terrain, environment)
