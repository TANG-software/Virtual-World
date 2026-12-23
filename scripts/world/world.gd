extends Node3D
## World — root of the running game.
##
## Builds the whole scene in code: environment, streaming terrain, water,
## player and UI. Keeping construction here (instead of a deep .tscn) means
## every system is one readable script and the project stays easy for several
## people to work on at once.

var environment: EnvironmentController
var terrain: TerrainWorld
var vegetation: Vegetation
var water: WaterPlane
var player: PlayerController
var ui: UIRoot


func _ready() -> void:
	_setup_environment()
	_setup_terrain()
	_setup_vegetation()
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
	await get_tree().create_timer(4.0).timeout
	print("[report] chunks=%d  player=%s  on_ground=%s  quality=%s" % [
		terrain.chunk_count(), player.global_position, player.on_ground, GameSettings.quality_name()])
	print("[report] terrain height at spawn=%.1f  sea=%.1f" % [
		sample_height_at_spawn(), terrain.sea_level()])
	print("[report] terrain props: trees=%d ferns=%d bushes=%d saplings=%d logs=%d rocks=%d" % [
		_count_instances(terrain, "TreesFar"), _count_instances(terrain, "Ferns"),
		_count_instances(terrain, "Bushes"), _count_instances(terrain, "Saplings"),
		_count_instances(terrain, "Logs"), _count_instances(terrain, "Rocks")])
	print("[report] vegetation: patches=%d grass=%d flowers=%d herbs=%d reeds=%d" % [
		vegetation.get_child_count(), _count_instances(vegetation, "Grass"), _count_instances(vegetation, "Flowers"),
		_count_instances(vegetation, "Herbs"), _count_instances(vegetation, "Reeds")])
	get_tree().quit()


func sample_height_at_spawn() -> float:
	return terrain.sample_height(player.global_position.x, player.global_position.z)


## Counts instances of every MultiMesh whose name matches, recursively.
func _count_instances(node: Node, name_filter: String) -> int:
	var total := 0
	for child in node.get_children():
		if child is MultiMeshInstance3D and child.multimesh and String(child.name).begins_with(name_filter):
			total += child.multimesh.instance_count
		total += _count_instances(child, name_filter)
	return total


func _setup_environment() -> void:
	environment = EnvironmentController.new()
	environment.name = "Environment"
	add_child(environment)


func _setup_terrain() -> void:
	terrain = TerrainWorld.new()
	terrain.name = "Terrain"
	add_child(terrain)


func _setup_vegetation() -> void:
	vegetation = Vegetation.new()
	vegetation.name = "Vegetation"
	vegetation.terrain = terrain
	vegetation.props = terrain.props
	add_child(vegetation)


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
	vegetation.set_target(player)


func _setup_ui() -> void:
	ui = UIRoot.new()
	ui.name = "UI"
	add_child(ui)
	ui.bind(player, terrain, environment)
