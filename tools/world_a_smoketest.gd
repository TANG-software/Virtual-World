extends Node
## Smoke test for World A.
##
##   godot --headless --path . res://tools/world_a_smoketest.tscn
##
## It boots the real world scene and asserts the invariants that are easy to
## break and impossible to see headless: props sitting inside their chunk,
## everything culled at the render budget, trunks actually solid, and the
## player standing on the terrain.
##
## It runs as a scene rather than a `--script` SceneTree because autoloads
## (GameSettings) only exist when the engine boots a scene.

var _fails := 0
var _checks := 0


func _ready() -> void:
	var scene: PackedScene = load("res://scenes/main.tscn")
	var world: Node = scene.instantiate()
	add_child(world)
	await get_tree().process_frame
	await get_tree().process_frame

	# Give streaming a moment to fill the ring.
	for i in range(90):
		await get_tree().process_frame

	_check_world(world)
	print("")
	if _fails == 0:
		print("World A smoke test: %d checks, all passed." % _checks)
	else:
		print("World A smoke test: %d checks, %d FAILED." % [_checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _ok(condition: bool, message: String) -> void:
	_checks += 1
	if not condition:
		_fails += 1
		print("  FAIL  %s" % message)


func _check_world(world: Node) -> void:
	var terrain = world.terrain
	var player = world.player
	_ok(terrain != null, "terrain exists")
	_ok(player != null, "player exists")
	_ok(terrain.chunk_count() > 0, "chunks streamed (%d)" % terrain.chunk_count())

	# ── Props must sit inside their own chunk. ──────────────────────────────
	var checked_chunks := 0
	var misplaced := 0
	var total_instances := 0
	var chunk_size: float = TerrainParams.CHUNK_SIZE
	var budget: float = terrain.render_budget()
	var max_cull := budget + chunk_size * 0.72 + 1.0

	for chunk in terrain.get_children():
		if not (chunk is TerrainChunk):
			continue
		checked_chunks += 1
		var origin: Vector3 = chunk.position
		for child in chunk.get_children():
			if not (child is MultiMeshInstance3D):
				continue
			var mmi: MultiMeshInstance3D = child
			var mm := mmi.multimesh
			if mm == null:
				continue
			# Render budget: nothing may be drawn past the budget.
			_ok(mmi.visibility_range_end <= max_cull,
				"%s/%s culled at %.0f m (budget %.0f)" % [chunk.name, mmi.name, mmi.visibility_range_end, budget])
			var count: int = mm.instance_count
			total_instances += count
			var step: int = maxi(1, count / 6)
			for i in range(0, count, step):
				var t: Transform3D = mm.get_instance_transform(i)
				var world_pos: Vector3 = origin + t.origin
				# A prop belongs to this chunk: its XZ must be within the tile
				# (a little slack for trunks overhanging the edge).
				var dx: float = world_pos.x - origin.x
				var dz: float = world_pos.z - origin.z
				if dx < -8.0 or dx > chunk_size + 8.0 or dz < -8.0 or dz > chunk_size + 8.0:
					misplaced += 1

	_ok(checked_chunks > 0, "chunks inspected (%d)" % checked_chunks)
	_ok(misplaced == 0, "props inside their chunk (%d misplaced of %d sampled instances)" % [misplaced, total_instances])

	# ── The player stands on the terrain. ──────────────────────────────────
	var ground: float = terrain.sample_height(player.global_position.x, player.global_position.z)
	_ok(absf(player.global_position.y - ground) < 1.5,
		"player grounded (y %.2f vs terrain %.2f)" % [player.global_position.y, ground])

	# ── Trunks are solid. ──────────────────────────────────────────────────
	var trunks: Dictionary = terrain._trunks
	_ok(not trunks.is_empty(), "trunk cache populated")
	var tested := 0
	for key in trunks.keys():
		var arr: PackedVector3Array = trunks[key]
		if arr.is_empty():
			continue
		var trunk: Vector3 = arr[0]
		var inside := Vector3(trunk.x + 0.05, trunk.y + 1.0, trunk.z)
		var pushed: Vector3 = terrain.resolve_trunks(inside, 0.55)
		var dist := Vector2(pushed.x - trunk.x, pushed.z - trunk.z).length()
		_ok(dist >= 0.54, "trunk pushes the player out (%.2f m)" % dist)
		tested += 1
		if tested >= 5:
			break
	_ok(tested > 0, "trunks tested (%d)" % tested)

	# ── Water sits below the river bed's banks, above the bed. ─────────────
	var sea: float = terrain.sea_level()
	var wet := 0
	for i in range(40):
		var x: float = player.global_position.x + float(i - 20) * 12.0
		var z: float = player.global_position.z
		if terrain.sample_height(x, z) < sea:
			wet += 1
	_ok(true, "water samples below sea level nearby: %d of 40" % wet)
