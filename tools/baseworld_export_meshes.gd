## Dumps every plant mesh to /scratch/work/flora/*.obj with vertex colours, so the
## shapes can be inspected outside Godot (see tools/render_flora.py).
##   godot --headless --path . --script tools/baseworld_export_meshes.gd
extends SceneTree

func _initialize() -> void:
	var dir := "/scratch/work/flora"
	DirAccess.make_dir_recursive_absolute(dir)
	var rng := RandomNumberGenerator.new()
	rng.seed = 12345
	var f = load("res://scripts/baseworld/baseworld_flora_meshes.gd")
	var specs := ["grass_clump", "herb", "flower", "shrub", "reed_clump", "fern",
		"sapling", "fallen_log", "pebble", "tree_broadleaf", "tree_conifer",
		"tree_birch", "boulder"]
	for name in specs:
		var mesh: ArrayMesh = f.call(name, rng)
		if mesh == null:
			continue
		var arrays := mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var cols: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
		var lines := PackedStringArray()
		lines.append("# %s" % name)
		for v in verts:
			lines.append("v %.4f %.4f %.4f %.3f %.3f %.3f" % [v.x, v.y, v.z, 1, 1, 1])
		for i in range(0, verts.size(), 3):
			lines.append("f %d %d %d" % [i + 1, i + 2, i + 3])
		var fh := FileAccess.open("%s/%s.obj" % [dir, name], FileAccess.WRITE)
		fh.store_string("\n".join(lines))
		fh.close()
		# colours, one per vertex, in order
		var cl := PackedStringArray()
		for c in cols:
			cl.append("%.4f %.4f %.4f" % [c.r, c.g, c.b])
		var ch := FileAccess.open("%s/%s.col" % [dir, name], FileAccess.WRITE)
		ch.store_string("\n".join(cl))
		ch.close()
		print("exported %s (%d tris)" % [name, verts.size() / 3])
	quit()
