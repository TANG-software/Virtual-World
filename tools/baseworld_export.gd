## Dev tool: writes the generated height field to disk so it can be inspected or
## rendered outside Godot.
##   godot --headless --path . --script tools/export_heightmap.gd -- 12345
extends SceneTree

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var world_seed := 12345
	if args.size() > 0:
		world_seed = int(args[0])
	var data := BaseWorldTerrainData.new()
	data.generate(world_seed)

	var f := FileAccess.open("/scratch/work/hm.bin", FileAccess.WRITE)
	f.store_32(data.res)
	f.store_32(data.res)
	f.store_32(world_seed)
	for h in data.heights:
		f.store_float(h)
	f.close()

	var meta := {
		"seed": world_seed,
		"res": data.res,
		"size": data.size,
		"min": data.min_height,
		"max": data.max_height,
		"spawn": [data.find_spawn_point().x, data.find_spawn_point().y, data.find_spawn_point().z],
		"rivers": [],
	}
	for r in data.rivers:
		var pts: PackedVector3Array = r["points"]
		var water: PackedFloat32Array = r["water"]
		var widths: PackedFloat32Array = r["widths"]
		var arr := []
		for i in pts.size():
			arr.append([pts[i].x, water[i], pts[i].z, widths[i]])
		meta["rivers"].append(arr)
	var jf := FileAccess.open("/scratch/work/hm_meta.json", FileAccess.WRITE)
	jf.store_string(JSON.stringify(meta))
	jf.close()
	print("exported res=%d min=%.1f max=%.1f rivers=%d" % [data.res, data.min_height, data.max_height, data.rivers.size()])
	quit()
