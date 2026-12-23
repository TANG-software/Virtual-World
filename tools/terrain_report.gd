extends SceneTree
## Dev tool: prints a statistical report of the generated world.
##
##   godot --headless --script res://tools/terrain_report.gd
##
## Handy for tuning the generator without opening the editor: it checks that
## mountains, plateaus, plains and rivers all actually exist in the height
## field, and that chunk data is valid.

const SAMPLES := 220
const EXTENT := 2400.0


func _init() -> void:
	var params := TerrainParams.new()
	params.resolution = 65
	var gen := TerrainGenerator.new()
	gen.setup(params)

	var heights := PackedFloat32Array()
	var min_h := INF
	var max_h := -INF
	var sum := 0.0
	var underwater := 0
	var mountains := 0
	var plateaus := 0
	var plains := 0
	var steep := 0
	var nan_count := 0
	var river_points := 0

	for j in range(SAMPLES):
		for i in range(SAMPLES):
			var x := (float(i) / float(SAMPLES - 1) - 0.5) * EXTENT
			var z := (float(j) / float(SAMPLES - 1) - 0.5) * EXTENT
			var h := gen.sample_height(x, z)
			if is_nan(h):
				nan_count += 1
				continue
			heights.append(h)
			min_h = minf(min_h, h)
			max_h = maxf(max_h, h)
			sum += h
			if h < TerrainParams.SEA_LEVEL:
				underwater += 1
			elif h > 150.0:
				mountains += 1
			elif h > 70.0:
				plateaus += 1
			else:
				plains += 1
			var slope := gen.sample_slope(x, z)
			if slope > 0.5:
				steep += 1
			if gen.river_distance(x, z) < params.river_width:
				river_points += 1

	var total := float(heights.size())
	print("── Terrain report ─────────────────────────────")
	print("samples        : %d over %.0f m x %.0f m" % [heights.size(), EXTENT, EXTENT])
	print("height range   : %.1f .. %.1f m (mean %.1f)" % [min_h, max_h, sum / maxf(total, 1.0)])
	print("sea level      : %.1f m" % TerrainParams.SEA_LEVEL)
	print("underwater     : %5.1f %%" % (float(underwater) / total * 100.0))
	print("plains         : %5.1f %%" % (float(plains) / total * 100.0))
	print("plateau/high   : %5.1f %%" % (float(plateaus) / total * 100.0))
	print("mountain       : %5.1f %%" % (float(mountains) / total * 100.0))
	print("steep slopes   : %5.1f %%" % (float(steep) / total * 100.0))
	print("river coverage : %5.1f %%" % (float(river_points) / total * 100.0))
	print("NaN heights    : %d" % nan_count)

	# Ground cover, sampled on the same grid.
	var cover_sum := Vector4.ZERO
	var cover_n := 0
	for j in range(0, SAMPLES, 4):
		for i in range(0, SAMPLES, 4):
			var x := (float(i) / float(SAMPLES - 1) - 0.5) * EXTENT
			var z := (float(j) / float(SAMPLES - 1) - 0.5) * EXTENT
			var h := gen.sample_height(x, z)
			var slope := 1.0 - clampf(gen.sample_normal(x, z).y, 0.0, 1.0)
			cover_sum += gen.ground_cover(x, z, h, slope * 1.4)
			cover_n += 1
	cover_sum /= maxf(float(cover_n), 1.0)
	print("── Ground cover (mean weight) ─────────────────")
	print("grass %.2f  flowers %.2f  shrubs %.2f  herbs %.2f" % [cover_sum.x, cover_sum.y, cover_sum.z, cover_sum.w])

	# Chunk integrity.
	var data: Dictionary = gen.build_chunk_data(0, 0)
	var verts: PackedVector3Array = data["verts"]
	var normals: PackedVector3Array = data["normals"]
	var indices: PackedInt32Array = data["indices"]
	var expected := params.resolution * params.resolution
	# ── Forest density and scatter, measured over a 5x5 block of chunks.
	var fsum := 0.0
	var rsum := 0.0
	var fcount := 0
	for j in range(0, SAMPLES, 5):
		for i in range(0, SAMPLES, 5):
			var x := (float(i) / float(SAMPLES - 1) - 0.5) * EXTENT
			var z := (float(j) / float(SAMPLES - 1) - 0.5) * EXTENT
			fsum += gen.forest_density(x, z)
			rsum += gen.river_factor(x, z)
			fcount += 1
	print("── Ecology ────────────────────────────────────")
	print("forest cover   : %5.1f %%" % (fsum / float(maxi(fcount, 1)) * 100.0))
	print("river/bars     : %5.1f %%" % (rsum / float(maxi(fcount, 1)) * 100.0))

	var trees := 0
	var ferns := 0
	var bushes := 0
	var rocks := 0
	var logs := 0
	var chunk_count := 0
	for cz in range(-2, 3):
		for cx in range(-2, 3):
			var d: Dictionary = gen.build_chunk_data(cx, cz)
			trees += (d["trees"] as Array).size()
			ferns += (d["ferns"] as Array).size()
			bushes += (d["bushes"] as Array).size() + (d["saplings"] as Array).size()
			rocks += (d["rocks"] as Array).size()
			logs += (d["logs"] as Array).size()
			chunk_count += 1
	var area := float(chunk_count) * TerrainParams.CHUNK_SIZE * TerrainParams.CHUNK_SIZE
	print("── Scatter over %d chunks (%d m²) ─────────────" % [chunk_count, int(area)])
	print("trees          : %d  (%.1f per 100 m²)" % [trees, float(trees) / area * 100.0])
	print("ferns          : %d  (%.1f per 100 m²)" % [ferns, float(ferns) / area * 100.0])
	print("bushes/saplings: %d" % bushes)
	print("rocks          : %d   logs %d" % [rocks, logs])

	print("── Chunk (0,0) ────────────────────────────────")
	print("vertices       : %d (expected %d)" % [verts.size(), expected])
	print("indices        : %d (expected %d)" % [indices.size(), (params.resolution - 1) * (params.resolution - 1) * 6])
	print("trees          : %d" % (data["trees"] as Array).size())
	print("ferns          : %d" % (data["ferns"] as Array).size())
	print("bushes         : %d" % (data["bushes"] as Array).size())
	print("saplings       : %d" % (data["saplings"] as Array).size())
	print("rocks          : %d" % (data["rocks"] as Array).size())
	var bad_normals := 0
	for n in normals:
		if n.length() < 0.5:
			bad_normals += 1
	print("bad normals    : %d" % bad_normals)
	print("───────────────────────────────────────────────")
	quit()
