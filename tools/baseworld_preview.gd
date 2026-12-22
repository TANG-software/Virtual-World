## Development tool: renders a top-down hillshaded preview of the generated world so
## the terrain can be judged without a GPU. Not used at runtime.
##
##   godot --headless --path . --script tools/preview_world.gd
extends SceneTree


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var world_seed := 12345
	if args.size() > 0:
		world_seed = int(args[0])

	var t0 := Time.get_ticks_msec()
	var data := BaseWorldTerrainData.new()
	data.generate(world_seed)
	var gen_ms := Time.get_ticks_msec() - t0

	print("seed=%d  gen=%d ms  min=%.1f max=%.1f  rivers=%d" % [
		world_seed, gen_ms, data.min_height, data.max_height, data.rivers.size()
	])
	for i in data.rivers.size():
		var r: Dictionary = data.rivers[i]
		print("  river %d: %d pts, %.0f m long, width %.1f..%.1f" % [
			i, (r["points"] as PackedVector3Array).size(), r["total_length"],
			(r["widths"] as PackedFloat32Array)[0],
			(r["widths"] as PackedFloat32Array)[(r["widths"] as PackedFloat32Array).size() - 1]
		])
	var sp := data.find_spawn_point()
	print("spawn=%s  height there=%.1f" % [sp, data.height_at(sp.x, sp.z)])

	var res := data.res
	var img := Image.create(res, res, false, Image.FORMAT_RGB8)
	var sun := Vector3(-0.55, 0.72, -0.42).normalized()
	var lo := maxf(data.min_height, -20.0)
	var hi := data.max_height

	for z in res:
		for x in res:
			var wx := -data.half + float(x) * data.cell
			var wz := -data.half + float(z) * data.cell
			var h := data.heights[z * res + x]
			var col: Color
			if h < BaseWorldTerrainData.SEA_LEVEL:
				var depth := clampf((BaseWorldTerrainData.SEA_LEVEL - h) / 24.0, 0.0, 1.0)
				col = Color(0.06, 0.22, 0.34).lerp(Color(0.02, 0.08, 0.16), depth)
			else:
				# absolute elevation bands, so the biome split is easy to judge
				if h < 4.0:
					col = Color(0.72, 0.66, 0.48)
				elif h < 30.0:
					col = Color(0.72, 0.66, 0.48).lerp(Color(0.30, 0.47, 0.18), (h - 4.0) / 26.0)
				elif h < 70.0:
					col = Color(0.30, 0.47, 0.18)
				elif h < 170.0:
					col = Color(0.30, 0.47, 0.18).lerp(Color(0.50, 0.45, 0.30), (h - 70.0) / 100.0)
				elif h < 260.0:
					col = Color(0.50, 0.45, 0.30).lerp(Color(0.42, 0.40, 0.38), (h - 170.0) / 90.0)
				else:
					col = Color(0.42, 0.40, 0.38).lerp(Color(0.95, 0.96, 0.98), clampf((h - 260.0) / 90.0, 0.0, 1.0))
				var n := data.normal_at(wx, wz)
				var light := clampf(n.dot(sun), 0.0, 1.0) * 0.85 + 0.25
				col = Color(col.r * light, col.g * light, col.b * light)
			img.set_pixel(x, z, col)

	# paint rivers on top
	for river in data.rivers:
		var pts: PackedVector3Array = river["points"]
		var widths: PackedFloat32Array = river["widths"]
		for i in pts.size():
			var p := pts[i]
			var gx := int(round((p.x + data.half) / data.cell))
			var gz := int(round((p.z + data.half) / data.cell))
			var r := maxi(1, int(widths[i] / data.cell))
			for dz in range(-r, r + 1):
				for dx in range(-r, r + 1):
					if dx * dx + dz * dz > r * r:
						continue
					var px: int = gx + dx
					var pz: int = gz + dz
					if px < 0 or pz < 0 or px >= res or pz >= res:
						continue
					img.set_pixel(px, pz, Color(0.18, 0.42, 0.62))

	var out := "res://preview_world.png"
	img.save_png(out)
	print("wrote ", ProjectSettings.globalize_path(out))
	quit()
