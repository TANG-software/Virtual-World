## Builds every plant mesh and reports triangles per species.
##   godot --headless --path . --script tools/baseworld_flora_report.gd
extends SceneTree

func _initialize() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 12345
	var f = load("res://scripts/baseworld/baseworld_flora_meshes.gd")
	var specs := ["grass_clump", "herb", "flower", "shrub", "reed_clump", "fern", "sapling",
		"fallen_log", "pebble", "tree_broadleaf", "tree_conifer", "tree_birch", "boulder"]
	var total := 0
	for name in specs:
		var t0 := Time.get_ticks_msec()
		var mesh: ArrayMesh = f.call(name, rng)
		var ms := Time.get_ticks_msec() - t0
		if mesh == null:
			print("  %-16s FAILED to build" % name)
			continue
		var arrays := mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var cols = arrays[Mesh.ARRAY_COLOR]
		var norms = arrays[Mesh.ARRAY_NORMAL]
		var tris := verts.size() / 3
		total += tris
		print("  %-16s %5d tris  %5d verts  colors=%s normals=%s  (%d ms)" % [
			name, tris, verts.size(), str(cols != null), str(norms != null), ms
		])
	print("all species: %d triangles total" % total)
	quit()
