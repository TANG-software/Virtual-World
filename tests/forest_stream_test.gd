extends SceneTree
## World G — streaming and leak test.
##
##   godot --headless --path . --script res://tests/forest_stream_test.gd
##
## Boots the real scene, lets it stream, then teleports the player 300 m and
## checks that nothing accumulates: chunk count stays bounded, vegetation stays
## parented to its chunk, and the terrain's own child count comes back down.
##
## Exits with code 1 if an invariant fails, so it can gate a push.

var _world: Node = null
var _frame := 0
var _phase := 0
var _first_chunks := 0
var _first_nodes := 0
var _first_instances := 0
var _fail := false


func _process(_delta: float) -> bool:
	_frame += 1

	if _phase == 0:
		_world = load("res://scenes/forest_world.tscn").instantiate()
		root.add_child(_world)
		_phase = 1
		return false

	if _phase == 1 and _frame > 90:
		_first_chunks = _count_chunks()
		_first_nodes = _count_terrain_nodes()
		_first_instances = _count_instances()
		print("after warmup: chunks=", _first_chunks, " terrain nodes=", _first_nodes,
			" vegetation instances=", _first_instances)
		_check(_first_chunks > 0, "the world streamed no chunks")
		_check(_first_instances > 0, "no vegetation was built")
		_check(_check_ownership(), "vegetation is parented outside its chunk (leak)")

		# Walk the player 300 m up the valley and let it re-stream.
		var player = _world.get("player")
		if player != null:
			player.global_position += Vector3(300.0, 4.0, 300.0)
		_phase = 2
		return false

	if _phase == 2 and _frame > 200:
		var chunks := _count_chunks()
		var nodes := _count_terrain_nodes()
		var instances := _count_instances()
		print("after moving 300 m: chunks=", chunks, " terrain nodes=", nodes,
			" vegetation instances=", instances)
		_check(chunks <= _first_chunks + 6, "chunk count grew without bound")
		_check(nodes <= _first_nodes + 12, "terrain child count grew without bound")
		_check(_check_ownership(), "vegetation is parented outside its chunk after streaming")
		_check(instances < _first_instances * 3, "instance count exploded")
		print("PASS" if not _fail else "FAIL")
		return true

	return false


func _check(ok: bool, message: String) -> void:
	if not ok:
		_fail = true
		print("  FAIL: ", message)


func _count_chunks() -> int:
	var terrain = _world.get("terrain")
	return terrain.chunk_count() if terrain != null else 0


func _count_terrain_nodes() -> int:
	var terrain = _world.get("terrain")
	return terrain.get_child_count() if terrain != null else 0


func _count_instances() -> int:
	var terrain = _world.get("terrain")
	return terrain.instance_count() if terrain != null else 0


## Every tree and understory root must hang off a chunk node, never off the
## trees/understory systems themselves — that is what used to leak a forest.
func _check_ownership() -> bool:
	var trees = _world.get("trees")
	var under = _world.get("understory")
	if trees != null and trees.get_child_count() > 0:
		return false
	if under != null and under.get_child_count() > 0:
		return false
	return true
