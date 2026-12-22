## Integration test: boots the real main scene headless and checks the world.
##   godot --headless --path . --script tools/test_world.gd
##
## Verifies the things that are easy to get subtly wrong and impossible to see without
## a GPU: chunk count, height field vs. physics collision alignment, spawn placement,
## river water meshes and vegetation instancing.
extends SceneTree

var _game: Node
var _frames := 0


var _t0 := 0

func _initialize() -> void:
	_t0 = Time.get_ticks_msec()
	var scene: PackedScene = load("res://scenes/baseworld_world.tscn")
	_game = scene.instantiate()
	root.add_child(_game)
	process_frame.connect(_tick)


func _tick() -> void:
	_frames += 1
	if _game == null:
		quit()
		return
	if not _game.is_ready_flag:
		if _frames > 4000:
			print("TIMEOUT waiting for world_ready")
			quit()
		return
	process_frame.disconnect(_tick)
	_run_checks()


func _run_checks() -> void:
	var failures := 0
	var terrain = _game.terrain
	var data = _game.data
	print("world ready after %d frames, %.1f s wall clock" % [_frames, (Time.get_ticks_msec() - _t0) / 1000.0])
	print("seed=%d  height range %.1f .. %.1f m, rivers %d" % [data.seed_value, data.min_height, data.max_height, data.rivers.size()])

	# 1. chunks
	var chunk_root: Node = terrain.get_node_or_null("Chunks")
	var chunk_count: int = chunk_root.get_child_count() if chunk_root != null else 0
	print("terrain chunks: %d" % chunk_count)
	if chunk_count != 144:
		print("  FAIL expected 144 chunks")
		failures += 1

	# 2. collision alignment: a downward ray must land on the height field
	await physics_frame
	await physics_frame
	var space := root.get_world_3d().direct_space_state
	var worst := 0.0
	var checked := 0
	var samples := [
		Vector2(0, 0), Vector2(120, -80), Vector2(-200, 150),
		Vector2(300, 300), Vector2(-350, -250), Vector2(60, 400),
	]
	for s in samples:
		var ground: float = data.height_at(s.x, s.y)
		var from := Vector3(s.x, 900.0, s.y)
		var to := Vector3(s.x, -60.0, s.y)
		var q := PhysicsRayQueryParameters3D.create(from, to)
		var hit: Dictionary = space.intersect_ray(q)
		if hit.is_empty():
			print("  FAIL no collision hit at %s" % s)
			failures += 1
			continue
		var hit_y: float = (hit["position"] as Vector3).y
		var err: float = absf(hit_y - ground)
		worst = maxf(worst, err)
		checked += 1
		print("  collision at (%.0f, %.0f): mesh %.2f  physics %.2f  delta %.2f" % [s.x, s.y, ground, hit_y, err])
	if checked > 0 and worst > 1.5:
		print("  FAIL collision is misaligned by %.2f m" % worst)
		failures += 1

	# 3. spawn
	var player = _game.player
	if player != null:
		var p: Vector3 = player.global_position
		var expected: float = data.height_at(p.x, p.z)
		print("spawn at (%.1f, %.1f, %.1f), ground there %.1f" % [p.x, p.y, p.z, expected])
		if absf(p.y - expected) > 6.0:
			print("  FAIL spawn is not on the ground")
			failures += 1
		# let gravity settle the player, then confirm it stands on the floor
		for i in 90:
			await physics_frame
		print("after settling: y=%.2f on_floor=%s state=%s" % [
			player.global_position.y, str(player.is_on_floor()), player.state_name
		])
		if not player.is_on_floor() and player.state_name != "swim":
			print("  WARN player is not standing on the floor yet")

	# 4. water
	var water = _game.water
	var sea: Node = water.get_node_or_null("Sea")
	var river_root: Node = water.get_node_or_null("Rivers")
	print("water: sea=%s rivers=%d" % [str(sea != null), river_root.get_child_count() if river_root else -1])
	if sea == null:
		print("  FAIL no sea mesh")
		failures += 1

	# 5. ponds
	print("ponds: %d" % data.ponds.size())
	if data.ponds.size() < 3:
		print("  FAIL expected several ponds")
		failures += 1
	var pond_root: Node = water.get_node_or_null("Ponds")
	var pond_meshes: int = pond_root.get_child_count() if pond_root != null else 0
	print("pond surfaces: %d" % pond_meshes)
	if pond_meshes != data.ponds.size():
		print("  FAIL pond surfaces do not match the ponds")
		failures += 1
	for p_i in mini(3, data.ponds.size()):
		var pd: Dictionary = data.ponds[p_i]
		var c: Vector3 = pd["centre"]
		var ground: float = data.height_at(c.x, c.z)
		print("  pond %d: r=%.0f m water=%.1f m bed=%.1f m depth=%.1f m" % [
			p_i, float(pd["radius"]), float(pd["water_y"]), ground, ground - float(pd["water_y"]) * -1.0
		])
		if ground > float(pd["water_y"]):
			print("  FAIL pond bed is above its water surface")
			failures += 1

	# 6. vegetation species
	var veg = _game.vegetation
	var veg_root: Node = veg.get_node_or_null("Chunks")
	var veg_count: int = veg_root.get_child_count() if veg_root != null else 0
	var instances := 0
	var per_species: Dictionary = {}
	if veg_root != null:
		for c in veg_root.get_children():
			if c is MultiMeshInstance3D:
				var mmi := c as MultiMeshInstance3D
				instances += mmi.multimesh.instance_count
				var species_name: String = mmi.name.split("_")[0]
				per_species[species_name] = int(per_species.get(species_name, 0)) + mmi.multimesh.instance_count
	print("vegetation: %d multimeshes, %d instances" % [veg_count, instances])
	var keys := per_species.keys()
	keys.sort()
	for k in keys:
		print("  %-10s %6d" % [k, per_species[k]])
	for required in ["grass", "flower", "herb", "shrub", "reed", "broadleaf", "conifer", "birch", "boulder"]:
		if int(per_species.get(required, 0)) == 0:
			print("  FAIL no instances of %s" % required)
			failures += 1

	# 7. every plant stands on the ground and none of them grow in water
	# (the scatterer records this itself: MultiMesh buffers are not readable on a
	# headless renderer)
	var stats: Dictionary = veg.last_scatter_stats
	print("placement: %d plants, %d off the ground, %d in water, worst offset %.2f m" % [
		int(stats["instances"]), int(stats["off_ground"]), int(stats["in_water"]),
		float(stats["max_offset"])
	])
	if int(stats["off_ground"]) > 0:
		print("  FAIL plants are floating or buried")
		failures += 1
	if int(stats["in_water"]) > 0:
		print("  FAIL plants are growing in water")
		failures += 1

	# 8. the dense grass ring that follows the player
	var ring = veg.grass_ring
	if ring != null and ring.multimesh != null:
		print("grass ring: %d clumps, radius %.0f m, refilling=%s" % [
			ring.multimesh.instance_count, ring.radius, str(ring._refilling)
		])
		if ring.multimesh.instance_count < 1000:
			print("  FAIL grass ring is empty")
			failures += 1
	else:
		print("  FAIL grass ring missing")
		failures += 1

	# 9. settings round trip (static class, so it is loaded by path in tool scripts)
	var settings_script = load("res://scripts/baseworld/baseworld_settings.gd")
	settings_script.bootstrap()
	settings_script.set_quality(0)
	await process_frame
	settings_script.set_quality(2)
	await process_frame
	print("quality switch survived: LOW -> HIGH, renderer %s" % settings_script.renderer_name())

	if failures == 0:
		print("ALL CHECKS PASSED")
	else:
		print("%d CHECK(S) FAILED" % failures)
	quit()
