extends Node
##
## VIRTUAL WORLD - headless diagnostic.
##
## Run it to check that the procedural world is healthy without opening a window:
##   godot --headless --path . tools/diagnose.tscn --quit-after 2
##
## It prints the height envelope, the biome split, how many rivers and lakes were
## traced, how much channel carving was pushed into the terrain, and whether the
## spawn point is actually walkable. Useful after changing any noise parameter.
## -----------------------------------------------------------------------------

func _ready() -> void:
	var t0 := Time.get_ticks_msec()
	print("=== VIRTUAL WORLD DIAGNOSTIC ===")

	# A camera so terrain streaming centres on the spawn rather than on (0,0,0).
	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 80.0, 0.0)
	add_child(cam)
	cam.make_current()

	var terrain := TerrainSystem.new()
	add_child(terrain)
	terrain.setup(20261222)
	print("terrain.setup()            %d ms" % (Time.get_ticks_msec() - t0))

	# --- height envelope over a coarse grid ---------------------------------
	var t1 := Time.get_ticks_msec()
	var min_h := INF
	var max_h := -INF
	var sum := 0.0
	var samples := 0
	var above_sea := 0
	var mountain_w := 0.0
	var plateau_w := 0.0
	var plains_w := 0.0
	var snowish := 0
	var step := 16.0
	var half := terrain.half_world
	var x := -half
	while x <= half:
		var z := -half
		while z <= half:
			var h := terrain.get_base_height(x, z)
			min_h = minf(min_h, h)
			max_h = maxf(max_h, h)
			sum += h
			samples += 1
			if h > terrain.sea_level:
				above_sea += 1
			if h > 168.0:
				snowish += 1
			var b := terrain.get_biome(x, z)
			mountain_w += b.x
			plateau_w += b.y
			plains_w += b.z
			z += step
		x += step
	print("height range               %.1f .. %.1f m (mean %.1f)" % [min_h, max_h, sum / float(samples)])
	print("land above sea             %.1f%%" % (100.0 * float(above_sea) / float(samples)))
	print("snow zone (>168 m)         %.1f%%" % (100.0 * float(snowish) / float(samples)))
	print("biome split                mountain %.0f%% / plateau %.0f%% / plains %.0f%%" % [
		100.0 * mountain_w / float(samples),
		100.0 * plateau_w / float(samples),
		100.0 * plains_w / float(samples)])
	print("height sampling            %d ms for %d columns" % [Time.get_ticks_msec() - t1, samples])

	# --- hydrology ----------------------------------------------------------
	var t2 := Time.get_ticks_msec()
	var hydro := HydrologySystem.new()
	add_child(hydro)
	hydro.generate(terrain)
	var ms := Time.get_ticks_msec() - t2
	var st := hydro.get_stats()
	print("hydrology                  %d ms" % ms)
	print("rivers                     %d" % int(st["rivers"]))
	print("lakes                      %d" % int(st["lakes"]))
	print("ponds                      %d" % int(st.get("ponds", 0)))
	print("carve discs                %d" % int(st["carves"]))

	var total_len := 0.0
	var longest := 0.0
	var widest := 0.0
	var water_above_ground := 0
	for r in hydro.get_rivers():
		total_len += r.length
		longest = maxf(longest, r.length)
		for w in r.widths:
			widest = maxf(widest, w)
		# Water must never sit below the carved bed it flows over.
		for p in r.points:
			if p.y < terrain.get_height(p.x, p.z):
				water_above_ground += 1
	print("river length total         %.0f m (longest %.0f m)" % [total_len, longest])
	print("widest river               %.1f m" % widest)
	print("water below bed (BUG if>0) %d" % water_above_ground)

	# --- atmosphere ---------------------------------------------------------
	var atm := AtmosphereSystem.new()
	add_child(atm)
	atm.setup(null, null, terrain)
	print("atmosphere                 %s" % str(atm.get_stats()))

	# --- spawn --------------------------------------------------------------
	var spawn := terrain.find_spawn_point()
	terrain.set_focus(spawn)
	var slope := terrain.get_slope(spawn.x, spawn.z)
	print("spawn point                (%.1f, %.1f, %.1f)" % [spawn.x, spawn.y, spawn.z])
	print("spawn slope                %.3f  (walkable if < 0.22)" % slope)
	print("spawn under water          %s" % str(spawn.y <= terrain.sea_level))

	# --- streaming cost -----------------------------------------------------
	var t3 := Time.get_ticks_msec()
	terrain.begin_streaming()
	print("first streaming pass       %d ms" % (Time.get_ticks_msec() - t3))
	print("terrain stats              %s" % str(terrain.get_stats()))

	# --- props --------------------------------------------------------------
	var t4 := Time.get_ticks_msec()
	var props := PropScatterer.new()
	add_child(props)
	props.setup(terrain, atm)
	props.scatter(spawn)
	props.flush_scatter()
	var scatter_ms := Time.get_ticks_msec() - t4
	print("%-26s %d ms" % ["prop scatter (full)", scatter_ms])
	print("%-26s %.1f ms/frame -> %d frames" % ["  spread over frames at",
			props.frame_budget_ms,
			int(ceil(float(scatter_ms) / maxf(props.frame_budget_ms, 0.1)))])
	print("%-26s %s" % ["props", str(props.get_instance_counts())])

	# --- flora --------------------------------------------------------------
	var t5 := Time.get_ticks_msec()
	var flora := FloraSystem.new()
	add_child(flora)
	flora.setup(terrain, atm, hydro)
	flora.populate(spawn)
	flora.flush_all(spawn)
	var flora_ms := Time.get_ticks_msec() - t5
	print("%-26s %d ms" % ["flora (full)", flora_ms])
	print("%-26s %.1f ms/frame -> %d frames" % ["  spread over frames at",
			flora.frame_budget_ms,
			int(ceil(float(flora_ms) / maxf(flora.frame_budget_ms, 0.1)))])
	print("%-26s %s" % ["plants", str(flora.get_stats())])

	# The placement audit is recorded by FloraSystem itself, because headless
	# MultiMesh buffers do not hand back real instance transforms.
	var fs2: Dictionary = flora.get_stats()
	print("%-26s %d plants, %d underwater, %d on cliffs" % ["placement audit",
			int(fs2.get("total", 0)),
			int(fs2.get("audit_underwater", 0)),
			int(fs2.get("audit_on_cliff", 0))])

	var mesh_stats: Dictionary = flora.get_mesh_stats()
	var total_tris := 0
	for k in mesh_stats:
		var pair: Array = mesh_stats[k]
		total_tris += int(pair[0])
	if mesh_stats.is_empty():
		print("%-26s n/a (headless has no mesh surfaces)" % ["tris per plant mesh"])
	else:
		print("%-26s %s" % ["tris per plant mesh", str(mesh_stats)])

	print("=== DONE in %d ms ===" % (Time.get_ticks_msec() - t0))
