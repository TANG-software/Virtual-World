extends SceneTree
## World C — Terraces: headless diagnostic.
##
## Prints world statistics and writes a top-down shaded-relief PNG so a terrain
## change can be judged without a GPU. Run with:
##
##   godot --headless --path . --script res://tools/terraced_diagnose.gd
##
## It only touches `TerracedField`, which is a plain RefCounted, so it needs no
## autoload and no scene.

const SIZE := 640

func _initialize() -> void:
	var field := TerracedField.new(20261222)
	var t0 := Time.get_ticks_msec()
	field.generate()
	print("generate: ", Time.get_ticks_msec() - t0, " ms")
	print("rivers: ", field.rivers.size(), "  lakes: ", field.lakes.size(),
		"  ponds: ", field.ponds.size())

	# Height bands across the whole world.
	var bands := [0, 0, 0, 0, 0, 0]
	var total := 0
	for j in range(80):
		for i in range(80):
			var h := field.get_height(-1600.0 + float(i) * 40.0, -1600.0 + float(j) * 40.0)
			total += 1
			if h < 20.0:
				bands[0] += 1
			elif h < 80.0:
				bands[1] += 1
			elif h < 160.0:
				bands[2] += 1
			elif h < 280.0:
				bands[3] += 1
			elif h < 420.0:
				bands[4] += 1
			else:
				bands[5] += 1
	print("bands  <20:", bands[0] * 100 / total, "%  20-80:", bands[1] * 100 / total,
		"%  80-160:", bands[2] * 100 / total, "%  160-280:", bands[3] * 100 / total,
		"%  280-420:", bands[4] * 100 / total, "%  >420:", bands[5] * 100 / total, "%")

	# Rivers must always descend.
	var bad := 0
	for river in field.rivers:
		for i in range(1, river.size()):
			if float(river[i].bed) > float(river[i - 1].bed) + 0.001:
				bad += 1
	print("river steps that climb (BUG if > 0): ", bad)

	var spawn := field.find_spawn()
	print("spawn: ", spawn, "  slope: ", snappedf(field.get_slope(spawn.x, spawn.z), 0.001))
	print("underwater at spawn (BUG if true): ", field.is_underwater(spawn.x, spawn.z, 4.0))

	# Water must sit inside its channel: sample a cross-section.
	if field.rivers.size() > 0:
		var river = field.rivers[0]
		var mid = river[int(river.size() * 0.6)]
		var p: Vector2 = mid.pos
		var level: float = float(mid.bed) + 0.55
		var covered := 0
		for k in range(21):
			var off := (float(k) / 20.0 - 0.5) * float(mid.width) * 2.0
			if field.get_height(p.x + off, p.y) < level:
				covered += 1
		print("cross-section below water level: ", covered, "/21  (channel width ",
			snappedf(float(mid.width), 0.1), " m)")

	# Ponds must sit in hollows, with water above the bed.
	var bad_ponds := 0
	for pond in field.ponds:
		var pc: Vector2 = pond.center
		var surf := field.water_surface_at(pc.x, pc.y)
		if surf - field.get_height(pc.x, pc.y) < 0.5:
			bad_ponds += 1
	print("ponds whose water is not above their bed (BUG if > 0): ", bad_ponds)
	if field.ponds.size() > 0:
		var p0 = field.ponds[0]
		print("first pond: r=", snappedf(float(p0.radius), 0.1),
			" surface-bed=", snappedf(field.water_surface_at(p0.center.x, p0.center.y)
				- field.get_height(p0.center.x, p0.center.y), 0.01))

	# Water surface must sit above the bed and below the banks.
	for lake in field.lakes.slice(0, 3):
		var c: Vector2 = lake.center
		var surf := field.water_surface_at(c.x, c.y)
		var bed := field.get_height(c.x, c.y)
		print("lake: surface-bed = ", snappedf(surf - bed, 0.01),
			"  (must be > 0; the lake depth is ", snappedf(float(field.lake_depth), 0.1), " m)")
	if field.rivers.size() > 0:
		var r0 = field.rivers[0]
		var mid = r0[int(r0.size() * 0.6)]
		var p: Vector2 = mid.pos
		var s_r := field.water_surface_at(p.x, p.y)
		var bed_r := field.get_height(p.x, p.y)
		print("river: surface-bed = ", snappedf(s_r - bed_r, 0.01), "  (must be > 0, nominal 1.1)")

	_write_preview(field)
	quit()


func _write_preview(field: TerracedField) -> void:
	var img := Image.create(SIZE, SIZE, false, Image.FORMAT_RGB8)
	var hmap := PackedFloat32Array()
	hmap.resize(SIZE * SIZE)

	var world := TerracedField.WORLD_SIZE
	var step := world / float(SIZE)
	for j in range(SIZE):
		var z := -TerracedField.HALF_SIZE + (float(j) + 0.5) * step
		for i in range(SIZE):
			var x := -TerracedField.HALF_SIZE + (float(i) + 0.5) * step
			hmap[j * SIZE + i] = field.get_height(x, z)

	var sun := Vector3(-0.55, 0.62, 0.56).normalized()
	for j in range(SIZE):
		for i in range(SIZE):
			var h := hmap[j * SIZE + i]
			var hl := hmap[j * SIZE + maxi(i - 1, 0)]
			var hr := hmap[j * SIZE + mini(i + 1, SIZE - 1)]
			var hd := hmap[maxi(j - 1, 0) * SIZE + i]
			var hu := hmap[mini(j + 1, SIZE - 1) * SIZE + i]
			var n := Vector3((hl - hr) / (2.0 * step), 1.0, (hd - hu) / (2.0 * step)).normalized()
			var shade := clampf(n.dot(sun) * 1.35, 0.12, 1.35)
			var slope := 1.0 - n.y

			var c := Color(0.22, 0.32, 0.14).lerp(Color(0.42, 0.42, 0.26), clampf(h / 420.0, 0.0, 1.0))
			if slope > 0.25:
				c = c.lerp(Color(0.36, 0.34, 0.32), clampf((slope - 0.25) * 2.2, 0.0, 1.0))
			if h > 380.0:
				c = c.lerp(Color(0.95, 0.96, 0.99), clampf((h - 380.0) / 110.0, 0.0, 1.0))
			if h < 16.0:
				c = c.lerp(Color(0.62, 0.56, 0.40), 0.6)

			var x := -TerracedField.HALF_SIZE + (float(i) + 0.5) * step
			var z := -TerracedField.HALF_SIZE + (float(j) + 0.5) * step
			var carve := field.carve_sample(x, z)
			if carve.y > 0.15 and h < carve.x + 0.6:
				c = Color(0.16, 0.42, 0.62)

			c = Color(c.r * shade, c.g * shade, c.b * shade)
			img.set_pixel(i, j, c)

	# Rivers and lakes on top, so the network is legible.
	for river in field.rivers:
		for node in river:
			var p: Vector2 = node.pos
			var i := int((p.x + TerracedField.HALF_SIZE) / world * float(SIZE))
			var j := int((p.y + TerracedField.HALF_SIZE) / world * float(SIZE))
			if i >= 0 and i < SIZE and j >= 0 and j < SIZE:
				img.set_pixel(i, j, Color(0.35, 0.75, 1.0))

	for pond in field.ponds:
		var pc2: Vector2 = pond.center
		var pr: float = float(pond.radius) * 1.28
		var pi0 := int((pc2.x - pr + TerracedField.HALF_SIZE) / world * float(SIZE))
		var pi1 := int((pc2.x + pr + TerracedField.HALF_SIZE) / world * float(SIZE))
		var pj0 := int((pc2.y - pr + TerracedField.HALF_SIZE) / world * float(SIZE))
		var pj1 := int((pc2.y + pr + TerracedField.HALF_SIZE) / world * float(SIZE))
		for j in range(maxi(pj0, 0), mini(pj1, SIZE)):
			for i in range(maxi(pi0, 0), mini(pi1, SIZE)):
				var pdx := (float(i) + 0.5) * step - TerracedField.HALF_SIZE - pc2.x
				var pdz := (float(j) + 0.5) * step - TerracedField.HALF_SIZE - pc2.y
				if Vector2(pdx, pdz).length() < field.lake_radius_at(pond, atan2(pdz, pdx)):
					img.set_pixel(i, j, Color(0.26, 0.60, 0.82))

	for lake in field.lakes:
		var c2: Vector2 = lake.center
		var r: float = float(lake.radius) * 1.28
		var i0 := int((c2.x - r + TerracedField.HALF_SIZE) / world * float(SIZE))
		var i1 := int((c2.x + r + TerracedField.HALF_SIZE) / world * float(SIZE))
		var j0 := int((c2.y - r + TerracedField.HALF_SIZE) / world * float(SIZE))
		var j1 := int((c2.y + r + TerracedField.HALF_SIZE) / world * float(SIZE))
		for j in range(maxi(j0, 0), mini(j1, SIZE)):
			for i in range(maxi(i0, 0), mini(i1, SIZE)):
				var dx := (float(i) + 0.5) * step - TerracedField.HALF_SIZE - c2.x
				var dz := (float(j) + 0.5) * step - TerracedField.HALF_SIZE - c2.y
				if Vector2(dx, dz).length() < field.lake_radius_at(lake, atan2(dz, dx)):
					img.set_pixel(i, j, Color(0.22, 0.55, 0.78))

	var path := ProjectSettings.globalize_path("user://terraced_preview.png")
	img.save_png(path)
	print("preview written to: ", path)
