extends SceneTree
## World G — Cedar: headless diagnostic.
##
##   godot --headless --path . --script res://tools/forest_diagnose.gd
##
## Prints terrain, river and vegetation statistics, the triangle budget for one
## chunk at each level of detail, and writes a top-down plan view of the valley
## to `user://forest_preview.png` so a terrain change can be judged without a GPU.

const PREVIEW := 720

func _initialize() -> void:
	FC.init()
	var field := ForestField.new(5150123)
	var t0 := Time.get_ticks_msec()
	field.generate()
	print("field generate: ", Time.get_ticks_msec() - t0, " ms")
	print("river nodes: ", field.river.size(), "  water level at source: ",
		snappedf(field.water_level, 0.01))

	# Height bands.
	var bands := [0, 0, 0, 0, 0]
	var total := 0
	var hmin := 1e9
	var hmax := -1e9
	for j in range(80):
		for i in range(80):
			var h := field.get_height(-700.0 + float(i) * 17.5, -700.0 + float(j) * 17.5)
			hmin = minf(hmin, h)
			hmax = maxf(hmax, h)
			total += 1
			if h < 20.0:
				bands[0] += 1
			elif h < 40.0:
				bands[1] += 1
			elif h < 70.0:
				bands[2] += 1
			elif h < 120.0:
				bands[3] += 1
			else:
				bands[4] += 1
	print("height ", snappedf(hmin, 0.1), " .. ", snappedf(hmax, 0.1),
		"  bands <20:", bands[0] * 100 / total, "%  20-40:", bands[1] * 100 / total,
		"%  40-70:", bands[2] * 100 / total, "%  70-120:", bands[3] * 100 / total,
		"%  >120:", bands[4] * 100 / total, "%")

	# Water sanity along the river.
	var bad := 0
	for node in field.river:
		var p: Vector2 = node.pos
		var surf := field.water_surface_at(p.x, p.y)
		var bed := field.get_height(p.x, p.y)
		if surf < -1000.0 or surf - bed < 0.4:
			bad += 1
	print("river points with no water above the bed (BUG if > 0): ", bad)

	var spawn := field.find_spawn()
	print("spawn: ", spawn, "  slope: ", snappedf(field.get_slope(spawn.x, spawn.z), 0.001),
		"  wet: ", field.is_underwater(spawn.x, spawn.z, 0.2))

	# Vegetation: build one chunk at each LOD and count.
	var trees := ForestTrees.new()
	trees.setup(field)
	var under := ForestUnderstory.new()
	under.setup(field)

	for lod in [0, 1, 2]:
		var coord := Vector2i(9, 9)
		var res: int = ForestTerrain.CHUNK_RES[lod]
		var gn := res + 3
		var step := ForestTerrain.CHUNK_SIZE / float(res)
		var ox := -ForestField.HALF_SIZE + float(coord.x) * ForestTerrain.CHUNK_SIZE
		var oz := -ForestField.HALF_SIZE + float(coord.y) * ForestTerrain.CHUNK_SIZE
		var heights := PackedFloat32Array()
		heights.resize(gn * gn)
		for j in range(gn):
			for i in range(gn):
				heights[j * gn + i] = field.get_height(
					ox + (float(i) - 1.0) * step, oz + (float(j) - 1.0) * step)

		var dist := 10.0 + float(lod) * 45.0
		var t1 := Time.get_ticks_msec()
		var ctx := trees.populate(coord, heights, gn, ForestTerrain.CHUNK_SIZE, field, dist, lod)
		var tree_ms := Time.get_ticks_msec() - t1
		var tris := _tris_of(ctx.items)
		var instances := _instances_of(ctx.items)

		var under_items: Array = []
		var under_ms := 0
		if dist <= ForestUnderstory.UNDERSTORY_RANGE + ForestTerrain.CHUNK_SIZE:
			var t2 := Time.get_ticks_msec()
			under_items = under.populate(coord, heights, gn, ForestTerrain.CHUNK_SIZE, field,
				dist, ctx.trunks)
			under_ms = Time.get_ticks_msec() - t2

		print("chunk lod ", lod, " (dist ", dist, " m): trees ", instances, " in ", tree_ms,
			" ms / ", tris, " tris   understory ", _instances_of(under_items), " in ", under_ms,
			" ms / ", _tris_of(under_items), " tris")

	# How many chunks and instances at the 100 m wall.
	var r := 100.0
	var chunk := ForestTerrain.CHUNK_SIZE
	var chunks := 0
	var radius := int(ceil(r / chunk)) + 1
	for dz in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			if Vector2(float(dx), float(dz)).length() * chunk <= r + chunk * 0.6:
				chunks += 1
	var preset := FC.get_preset()
	print("at %.0f m: %d chunks, ~%d trees, ~%d understory plants" % [
		r, chunks, chunks * int(preset.trees_per_chunk),
		chunks * (int(preset.ferns_per_chunk) + int(preset.grass_per_chunk) + int(preset.bushes_per_chunk))])

	_write_preview(field, trees)
	quit()


func _tris_of(items: Array) -> int:
	var total := 0
	for item in items:
		if not is_instance_valid(item):
			continue
		var mm: MultiMesh = item.multimesh
		if mm == null or mm.mesh == null:
			continue
		total += _mesh_tris(mm.mesh) * mm.instance_count
	return total


func _instances_of(items: Array) -> int:
	var total := 0
	for item in items:
		if not is_instance_valid(item):
			continue
		var mm: MultiMesh = item.multimesh
		if mm != null:
			total += mm.instance_count
	return total


func _mesh_tris(mesh: Mesh) -> int:
	var total := 0
	for s in range(mesh.get_surface_count()):
		var arrays: Array = mesh.surface_get_arrays(s)
		var idx: Variant = arrays[Mesh.ARRAY_INDEX]
		if idx is PackedInt32Array and (idx as PackedInt32Array).size() > 0:
			total += (idx as PackedInt32Array).size() / 3
		else:
			total += (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3
	return total


## Top-down plan view: shaded ground, the river in blue, trees as dark dots.
func _write_preview(field: ForestField, trees: ForestTrees) -> void:
	var img := Image.create(PREVIEW, PREVIEW, false, Image.FORMAT_RGB8)
	var world := ForestField.WORLD_SIZE
	var step := world / float(PREVIEW)

	var hmap := PackedFloat32Array()
	hmap.resize(PREVIEW * PREVIEW)
	for j in range(PREVIEW):
		var z := -ForestField.HALF_SIZE + (float(j) + 0.5) * step
		for i in range(PREVIEW):
			var x := -ForestField.HALF_SIZE + (float(i) + 0.5) * step
			hmap[j * PREVIEW + i] = field.get_height(x, z)

	var sun := Vector3(-0.55, 0.62, 0.56).normalized()
	for j in range(PREVIEW):
		for i in range(PREVIEW):
			var h := hmap[j * PREVIEW + i]
			var hl := hmap[j * PREVIEW + maxi(i - 1, 0)]
			var hr := hmap[j * PREVIEW + mini(i + 1, PREVIEW - 1)]
			var hd := hmap[maxi(j - 1, 0) * PREVIEW + i]
			var hu := hmap[mini(j + 1, PREVIEW - 1) * PREVIEW + i]
			var n := Vector3((hl - hr) / (2.0 * step), 1.0, (hd - hu) / (2.0 * step)).normalized()
			var shade := clampf(n.dot(sun) * 1.4, 0.2, 1.3)

			var c := Color(0.13, 0.20, 0.09).lerp(Color(0.26, 0.28, 0.15), clampf(h / 90.0, 0.0, 1.0))
			if n.y < 0.8:
				c = c.lerp(Color(0.30, 0.28, 0.26), clampf((0.8 - n.y) * 3.0, 0.0, 1.0))

			var x := -ForestField.HALF_SIZE + (float(i) + 0.5) * step
			var z := -ForestField.HALF_SIZE + (float(j) + 0.5) * step
			var g := field.gravel_at(x, z)
			if g > 0.1:
				c = c.lerp(Color(0.55, 0.52, 0.45), g)

			c = Color(c.r * shade, c.g * shade, c.b * shade)
			img.set_pixel(i, j, c)

	# Water exactly where the water mesh is, not everywhere the carve field
	# reports a surface: that is what the player actually sees.
	for node in field.river:
		var p: Vector2 = node.pos
		var r: float = float(node.width) * ForestWater.HALF_WIDTH_SCALE
		var ci := int((p.x + ForestField.HALF_SIZE) / step)
		var cj := int((p.y + ForestField.HALF_SIZE) / step)
		var span := int(ceil(r / step)) + 1
		for j in range(cj - span, cj + span + 1):
			if j < 0 or j >= PREVIEW:
				continue
			for i in range(ci - span, ci + span + 1):
				if i < 0 or i >= PREVIEW:
					continue
				var dx := (float(i) + 0.5) * step - ForestField.HALF_SIZE - p.x
				var dz := (float(j) + 0.5) * step - ForestField.HALF_SIZE - p.y
				if dx * dx + dz * dz <= r * r:
					img.set_pixel(i, j, Color(0.17, 0.42, 0.55))

	# Trees as dots, so the canopy density is visible at a glance.
	var rng := RandomNumberGenerator.new()
	rng.seed = 1234
	for k in range(26000):
		var x := rng.randf_range(-ForestField.HALF_SIZE, ForestField.HALF_SIZE)
		var z := rng.randf_range(-ForestField.HALF_SIZE, ForestField.HALF_SIZE)
		if field.is_underwater(x, z, 0.2) or field.gravel_at(x, z) > 0.45:
			continue
		if field.sample_patch(x, z) < 0.22:
			continue
		var i := int((x + ForestField.HALF_SIZE) / step)
		var j := int((z + ForestField.HALF_SIZE) / step)
		if i < 0 or i >= PREVIEW or j < 0 or j >= PREVIEW:
			continue
		img.set_pixel(i, j, Color(0.06, 0.11, 0.05))

	var path := ProjectSettings.globalize_path("user://forest_preview.png")
	img.save_png(path)
	print("preview written to: ", path)
