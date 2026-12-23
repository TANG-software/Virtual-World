extends SceneTree
## Headless self-test for the world layer.
##
## OWNER: pillar 1 (World / Terrain). Runs without a window or a GPU:
##
##   godot --headless --path . --script tools/selftest.gd
##
## It asserts the things that are expensive to notice by eye: that the island
## actually has mountains and plains, that rivers were found and run downhill,
## that the spawn point is on dry flat land, and that a chunk mesh comes out
## with sane, finite geometry. Run it before every push.

var _failures: int = 0


func _init() -> void:
	print("=== Virtual World · world-layer self-test ===")

	var t0 := Time.get_ticks_msec()
	var gen := HighlandTerrainGenerator.new()
	gen.generate()
	var ms := Time.get_ticks_msec() - t0
	print("heightfield generated in %d ms (%d samples)" % [ms, HighlandTerrainGenerator.MAP * HighlandTerrainGenerator.MAP])

	_check_heights(gen)
	_check_rivers(gen)
	_check_ponds(gen)
	_check_spawn(gen)
	_check_chunk(gen)
	_check_materials()

	if _failures == 0:
		print("RESULT: PASS")
	else:
		print("RESULT: FAIL (%d)" % _failures)
	quit(0 if _failures == 0 else 1)


func _ok(condition: bool, message: String) -> void:
	if condition:
		print("  ok   %s" % message)
	else:
		print("  FAIL %s" % message)
		_failures += 1


func _check_heights(gen: HighlandTerrainGenerator) -> void:
	print("- heightfield")
	var lo := INF
	var hi := -INF
	var land := 0
	var mountain := 0
	var plateau := 0
	var bad := 0
	for h in gen.heights:
		if not is_finite(h):
			bad += 1
			continue
		lo = minf(lo, h)
		hi = maxf(hi, h)
		if h > HighlandTerrainGenerator.SEA_LEVEL:
			land += 1
		if h > 260.0:
			mountain += 1

	var total := float(gen.heights.size())
	var land_frac := float(land) / total
	var mountain_frac := float(mountain) / total

	print("  range %.1f .. %.1f m, land %.0f%%, above 260 m %.1f%%" % [lo, hi, land_frac * 100.0, mountain_frac * 100.0])
	_ok(bad == 0, "no NaN/Inf heights")
	_ok(lo < -60.0, "ocean floor exists (lowest point below -60 m)")
	_ok(hi > 320.0, "mountains reach above 320 m")
	_ok(land_frac > 0.35 and land_frac < 0.90, "island covers 35-90%% of the map (got %.0f%%)" % (land_frac * 100.0))
	_ok(mountain_frac > 0.01, "mountain terrain is present (got %.1f%%)" % (mountain_frac * 100.0))

	# Plateaus: a bench is a run of dead-flat cells next to a steep riser.
	# Measuring the pair together is what distinguishes a plateau from a hill.
	var mid := 0
	var flat := 0
	var risers := 0
	for j in range(1, HighlandTerrainGenerator.MAP - 1):
		var row := j * HighlandTerrainGenerator.MAP
		for i in range(1, HighlandTerrainGenerator.MAP - 1):
			var h := gen.heights[row + i]
			if h < 55.0 or h > 300.0:
				continue
			mid += 1
			var hr := gen.heights[row + i + 1]
			var hd := gen.heights[row + HighlandTerrainGenerator.MAP + i]
			if absf(h - hr) < 0.35 and absf(h - hd) < 0.35:
				flat += 1
			if absf(h - hr) > 7.0:
				risers += 1
	var flat_pct := 100.0 * float(flat) / maxf(float(mid), 1.0)
	print("  mid-altitude cells: %d, dead flat: %.1f%%, terrace risers: %d" % [mid, flat_pct, risers])
	_ok(flat_pct > 6.0, "plateau tops are flat (%.1f%% of mid-altitude ground)" % flat_pct)
	_ok(risers > 400, "plateau and canyon walls exist (%d riser cells)" % risers)


func _check_rivers(gen: HighlandTerrainGenerator) -> void:
	print("- rivers")
	_ok(gen.rivers.size() >= 4, "at least 4 rivers were traced (got %d)" % gen.rivers.size())

	var longest := 0.0
	var total := 0.0
	var uphill := 0
	var reached_sea := 0
	var lengths := PackedFloat32Array()
	for path in gen.rivers:
		var run := 0.0
		for i in range(1, path.size()):
			run += Vector2(path[i].x - path[i - 1].x, path[i].z - path[i - 1].z).length()
			if path[i].y > path[i - 1].y + 0.0001:
				uphill += 1
		lengths.append(run)
		total += run
		longest = maxf(longest, run)
		if path[path.size() - 1].y < HighlandTerrainGenerator.SEA_LEVEL + 2.0:
			reached_sea += 1

	for r in gen.rivers.size():
		var path: PackedVector3Array = gen.rivers[r]
		print("    river %d: %d pts, %.0f m -> %.0f m, ends at (%.0f, %.0f)" % [
			r, path.size(), path[0].y, path[path.size() - 1].y,
			path[path.size() - 1].x, path[path.size() - 1].z
		])
	lengths.sort()
	var median := lengths[lengths.size() / 2] if lengths.size() > 0 else 0.0
	print("  %d rivers, total %.0f m, median %.0f m, longest %.0f m, %d reach the sea" % [
		gen.rivers.size(), total, median, longest, reached_sea
	])
	_ok(longest > 600.0, "the longest river is over 600 m (%.0f m)" % longest)
	_ok(median > 200.0, "rivers are not stubs (median %.0f m)" % median)
	_ok(uphill == 0, "every river runs downhill (uphill steps: %d)" % uphill)
	_ok(reached_sea >= 2, "%d rivers reach the sea" % reached_sea)

	var carved := 0
	for v in gen.river_mask:
		if v == 1:
			carved += 1
	_ok(carved > 500, "river channels carved into the heightfield (%d cells)" % carved)

	var banks := 0
	for v in gen.bank_mask:
		if v == 1:
			banks += 1
	_ok(banks > carved, "bank mask is wider than the channel (%d vs %d)" % [banks, carved])


func _check_ponds(gen: HighlandTerrainGenerator) -> void:
	print("- ponds")
	var total_area := 0.0
	var deepest := 0.0
	var largest := 0.0
	var over_ground := 0

	for pond in gen.ponds:
		var level: float = pond["level"]
		var radius: float = pond["radius"]
		var ground := gen.height_at(pond["x"], pond["z"])
		total_area += PI * radius * radius
		largest = maxf(largest, radius)
		deepest = maxf(deepest, level - ground)
		# The invariant that matters: the water plane is above the ground it
		# covers, so the pond reads as water in a hollow and not as a sheet
		# lying across a hillside.
		if level - ground > 0.25:
			over_ground += 1

	print("  %d ponds, %.0f m2 total, largest radius %.0f m, deepest %.1f m" % [
		gen.ponds.size(), total_area, largest, deepest
	])
	_ok(gen.ponds.size() >= 3, "standing water exists (%d ponds)" % gen.ponds.size())
	_ok(total_area > 3000.0, "ponds have real surface area (%.0f m2)" % total_area)
	_ok(over_ground == gen.ponds.size(), "every pond sits over its own ground")
	_ok(deepest > 0.5, "ponds have depth (deepest %.1f m)" % deepest)


func _check_spawn(gen: HighlandTerrainGenerator) -> void:
	print("- spawn point")
	var p := gen.find_spawn_point()
	var h := gen.height_at(p.x, p.z)
	var slope := gen.slope_at(p.x, p.z)
	print("  spawn at (%.0f, %.0f, %.0f), height %.1f m, slope %.2f" % [p.x, p.y, p.z, h, slope])
	_ok(h > HighlandTerrainGenerator.SEA_LEVEL + 2.0, "spawn is above sea level")
	_ok(slope < 0.35, "spawn ground is walkable (slope %.2f)" % slope)
	_ok(not gen.is_bank(p.x, p.z), "spawn is not in a river")


func _check_chunk(gen: HighlandTerrainGenerator) -> void:
	print("- chunk mesh")
	var chunk := HighlandTerrainChunk.new()
	root.add_child(chunk)
	chunk.setup(gen, 4, 4, 512.0, null)
	chunk.build(0, true)

	var mi := chunk.mesh_instance
	_ok(mi != null and mi.mesh != null, "LOD0 chunk produced a mesh")
	if mi == null or mi.mesh == null:
		chunk.queue_free()
		return

	var arrays := mi.mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var expect := 129 * 129
	print("  %d vertices (%d grid + skirt), %d indices" % [verts.size(), expect, idx.size()])
	_ok(verts.size() > expect, "skirt vertices were added")
	_ok(idx.size() > 128 * 128 * 6, "triangles were emitted")
	_ok(colors.size() == verts.size(), "every vertex has a biome colour")
	_ok(chunk.has_collision, "collision shape was built")

	var bad := 0
	for v in verts:
		if not (is_finite(v.x) and is_finite(v.y) and is_finite(v.z)):
			bad += 1
	_ok(bad == 0, "no NaN vertices")

	# Every index must be in range, or the mesh renders garbage.
	var out_of_range := 0
	for i in idx:
		if i < 0 or i >= verts.size():
			out_of_range += 1
	_ok(out_of_range == 0, "all indices in range")

	chunk.queue_free()


func _check_materials() -> void:
	print("- materials")
	for path in [
		"res://shaders/highland_terrain.gdshader",
		"res://shaders/highland_water.gdshader",
		"res://shaders/highland_sky.gdshader",
		"res://shaders/highland_foliage.gdshader",
	]:
		var shader: Shader = load(path)
		_ok(shader != null, "%s loads" % path.get_file())

	var foliage := HighlandWorldMaterials.foliage()
	_ok(foliage.shader != null, "foliage material has a shader")

	var props := [
		HighlandPropFactory.conifer(_rng(), 0),
		HighlandPropFactory.conifer(_rng(), 1),
		HighlandPropFactory.broadleaf(_rng(), 0),
		HighlandPropFactory.broadleaf(_rng(), 1),
		HighlandPropFactory.birch(_rng()),
		HighlandPropFactory.dead_tree(_rng()),
		HighlandPropFactory.shrub(_rng(), false),
		HighlandPropFactory.shrub(_rng(), true),
		HighlandPropFactory.herb(_rng(), false),
		HighlandPropFactory.herb(_rng(), true),
		HighlandPropFactory.flower(_rng(), HighlandPropFactory.FLOWER_PALETTES[1]),
		HighlandPropFactory.fern(_rng(), true),
		HighlandPropFactory.fern(_rng(), false),
		HighlandPropFactory.fallen_log(_rng()),
		HighlandPropFactory.rock(_rng()),
		HighlandPropFactory.grass_tuft(_rng(), true),
		HighlandPropFactory.grass_tuft(_rng(), false),
	]
	var names := ["conifer A", "conifer B", "broadleaf A", "broadleaf B", "birch",
		"dead snag", "shrub", "berried shrub", "herb", "flowering herb",
		"flower", "fern", "small fern", "fallen log", "rock", "tall grass", "short grass"]
	for i in props.size():
		var m: ArrayMesh = props[i]
		var tris := 0
		if m != null:
			tris = m.surface_get_array_len(0) / 3
		print("  %s: %d triangles" % [names[i], tris])
		_ok(m != null and tris > 0, "%s built with geometry" % names[i])


func _rng() -> RandomNumberGenerator:
	var r := RandomNumberGenerator.new()
	r.seed = 12345
	return r
