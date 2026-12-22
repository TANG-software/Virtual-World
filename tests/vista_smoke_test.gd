extends Node
## Headless smoke test. Run it as a scene so the autoloads and the real main
## loop are set up exactly as they are for a player:
##
##   godot --headless --path . res://tests/smoke_test.tscn
##
## It boots the real main scene, waits for generation to finish, then asserts
## the things that break silently: heightmap/collider alignment, rivers and
## lakes, chunk count, vegetation scatter and player grounding.
## Exit code 0 = pass, 1 = failure, so it can gate a commit.

var _failures: Array[String] = []
var _checks: int = 0

func _ready() -> void:
	_run()

func _fail(msg: String) -> void:
	_failures.append(msg)
	print("  FAIL  ", msg)

func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("  ok    ", msg)
	else:
		_fail(msg)

func _run() -> void:
	# Pin the tier so a saved settings file from a previous run cannot change
	# what this test is checking.
	VistaSettings.quality = 2
	VistaSettings.flora = 1
	VistaSettings.animations = 2
	# Override for a one-off check: godot --headless --path . res://tests/vista_smoke_test.tscn -- --quality=3 --flora=2
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--quality="):
			VistaSettings.quality = int(arg.split("=")[1])
		elif arg.begins_with("--flora="):
			VistaSettings.flora = int(arg.split("=")[1])
	print("=== Virtual World smoke test ===")
	print("  user dir: ", ProjectSettings.globalize_path("user://"))
	print("  quality at boot: ", VistaSettings.quality, " (", VistaSettings.quality_name(), ")  seed ", VistaSettings.world_seed)
	var packed: PackedScene = load("res://scenes/vista_world.tscn")
	if packed == null:
		_fail("main.tscn failed to load")
		get_tree().quit(1)
		return
	var main: Node = packed.instantiate()
	var t_start: int = Time.get_ticks_msec()
	add_child(main)

	var waited := 0
	while waited < 9000:
		await get_tree().process_frame
		waited += 1
		var vg: VistaVegetation = main.get("vegetation") as VistaVegetation
		if vg != null and vg.is_settled():
			break

	var terrain: VistaTerrain = main.get("terrain") as VistaTerrain
	var hydro: VistaHydrology = main.get("hydrology") as VistaHydrology
	var veg: VistaVegetation = main.get("vegetation") as VistaVegetation
	var atm: VistaAtmosphere = main.get("atmosphere") as VistaAtmosphere
	var player: VistaPlayer = main.get("player") as VistaPlayer

	if terrain == null:
		_fail("terrain was never built (waited %d frames)" % waited)
		get_tree().quit(1)
		return

	print("--- build ---")
	print("  generation took %.1f s" % (float(Time.get_ticks_msec() - t_start) / 1000.0))
	print("--- terrain ---")
	print("  ", terrain.stats())
	_check(terrain.hm_n > 100, "heightmap has %d samples per side" % terrain.hm_n)
	var span: float = terrain.max_h - terrain.min_h
	_check(span > 150.0, "relief spans %.0f m (%.0f..%.0f)" % [span, terrain.min_h, terrain.max_h])
	var plains := 0
	var plateau := 0
	var mountains := 0
	for i in range(0, terrain.hm.size(), 37):
		var rel: float = (terrain.hm[i] - terrain.min_h) / span
		var x: float = -terrain.half + float(i % terrain.hm_n) * terrain.cell
		var z: float = -terrain.half + float(i / terrain.hm_n) * terrain.cell
		var slope: float = terrain.slope_at(x, z)
		if rel > 0.52 or slope > 0.5:
			mountains += 1
		elif rel > 0.20 and slope < 0.32:
			plateau += 1
		else:
			plains += 1
	var total: int = maxi(plains + plateau + mountains, 1)
	print("  biome split  plains %.0f%%  plateau %.0f%%  mountains %.0f%%" % [
		100.0 * plains / total, 100.0 * plateau / total, 100.0 * mountains / total])
	_check(plains > 0, "plains exist")
	_check(plateau > 0, "plateaus exist")
	_check(mountains > 0, "mountains exist")

	print("--- chunks ---")
	var mesh_count := 0
	for c in terrain.get_children():
		if c.name == "Chunks":
			mesh_count = c.get_child_count()
	var expect: int = terrain.grid * terrain.grid * terrain.lod_count
	print("  chunk mesh instances %d (expect %d)" % [mesh_count, expect])
	_check(mesh_count == expect, "chunk mesh count matches tier")

	print("--- hydrology ---")
	print("  rivers %d  lakes %d  ponds %d" % [hydro.rivers.size(), hydro.lakes.size(), hydro.ponds.size()])
	_check(hydro.rivers.size() >= 2, "%d rivers carved" % hydro.rivers.size())
	var longest := 0
	for r: Dictionary in hydro.rivers:
		longest = maxi(longest, (r["points"] as Array).size())
	_check(longest > 40, "longest river is %d samples" % longest)
	_check(hydro.ponds.size() >= 1, "%d ponds flooded" % hydro.ponds.size())
	var wet := 0
	var dry := 0
	for k in range(200):
		var x: float = -terrain.half * 0.8 + terrain.world_size * 0.8 * float(k % 20) / 19.0 + 0.31
		var z: float = -terrain.half * 0.8 + terrain.world_size * 0.8 * float(k / 20) / 9.0 + 0.31
		if hydro.water_level_at(x, z) > -INF + 1.0:
			wet += 1
		else:
			dry += 1
	print("  water grid: %d wet / %d dry probes" % [wet, dry])
	_check(wet > 0, "water-level field has wet cells")
	_check(dry > 0, "water-level field has dry cells")
	var wet_near_river := false
	var river_pt: Vector3 = (hydro.rivers[0]["points"] as Array)[0]
	_check(hydro.moisture_at(river_pt.x, river_pt.z) > 0.4,
			"moisture is high at a river (%.2f)" % hydro.moisture_at(river_pt.x, river_pt.z))
	wet_near_river = true

	print("--- flora (world scatter) ---")
	var counts: Dictionary = veg.counts()
	var total_world := 0
	for key: String in counts:
		print("  %-10s %d" % [key, int(counts[key])])
		total_world += int(counts[key])
	_check(int(counts.get("pine", 0)) > 0, "conifers placed")
	_check(int(counts.get("broadleaf", 0)) > 0, "broadleaf trees placed")
	_check(int(counts.get("shrub", 0)) > 0, "shrubs placed")
	_check(int(counts.get("rock", 0)) > 0, "rocks placed")
	_check(total_world > 400, "%d world flora instances" % total_world)

	print("--- flora (ground cover) ---")
	var disc: Dictionary = veg.disc_counts()
	for key: String in disc:
		print("  %-10s %d" % [key, int(disc[key])])
	_check(int(disc.get("grass", 0)) > 0, "grass tufts exist")
	var flowers: int = int(disc.get("flower_a", 0)) + int(disc.get("flower_b", 0)) + int(disc.get("flower_c", 0))
	# The Low tier deliberately ships no herbs or flowers; only assert them when
	# the tier asks for them.
	var tier_now: Dictionary = VistaSettings.tier()
	if float(tier_now["herbs"]) > 0.0:
		_check(int(disc.get("herb", 0)) > 0, "herbs exist")
	else:
		print("  (herbs disabled at this tier)")
	if float(tier_now["flowers"]) > 0.0:
		_check(flowers > 0, "%d flower cards" % flowers)
	else:
		print("  (flowers disabled at this tier)")
	_check(int(disc.get("reed", 0)) > 0, "reeds exist")
	_check(int(disc.get("lily", 0)) > 0, "lily pads exist")

	# The ground cover is re-scattered in slices; wait for it to settle.
	var guard := 0
	while not veg.is_settled() and guard < 3000:
		await get_tree().process_frame
		guard += 1

	var report: Dictionary = veg.disc_report()
	var placed := 0
	var hidden := 0
	for id: String in report:
		var r: Dictionary = report[id]
		placed += int(r["placed"])
		hidden += int(r["hidden"])
	print("  ground cover placed %d, hidden %d" % [placed, hidden])
	_check(placed > 500, "%d ground-cover instances placed" % placed)
	_check(placed > hidden, "most ground cover found a home")

	# Every lily pad must float exactly on a water surface.
	var lilies: Array = veg.placed_of("lily")
	var lily_refs: PackedFloat32Array = veg.refs_of("lily")
	var lily_ok := 0
	var lily_bad := 0
	for i in range(lilies.size()):
		var xf: Transform3D = lilies[i]
		if xf.origin.y < -100.0:
			continue
		var lvl: float = lily_refs[i]
		if lvl > -INF + 1.0 and absf(xf.origin.y - lvl) < 0.35:
			lily_ok += 1
		else:
			lily_bad += 1
	print("  lily pads on the water surface: %d ok, %d off" % [lily_ok, lily_bad])
	_check(lily_bad == 0, "every lily pad sits on a water surface")
	_check(lily_ok > 0, "%d lily pads placed on water" % lily_ok)

	# Reeds must hug the shoreline, not wander into the meadow.
	var reeds: Array = veg.placed_of("reed")
	var reed_refs: PackedFloat32Array = veg.refs_of("reed")
	var reed_ok := 0
	var reed_bad := 0
	for i in range(reeds.size()):
		var xf: Transform3D = reeds[i]
		if xf.origin.y < -100.0:
			continue
		var lvl: float = reed_refs[i]
		if lvl > -INF + 1.0 and xf.origin.y >= lvl - 0.6 and xf.origin.y <= lvl + 2.1:
			reed_ok += 1
		else:
			reed_bad += 1
	print("  reeds at the water's edge: %d ok, %d off" % [reed_ok, reed_bad])
	_check(reed_bad == 0, "every reed grows at the shoreline")
	_check(reed_ok > 0, "%d reeds found a shoreline" % reed_ok)

	print("--- flora placement rules ---")
	var sample: Array = veg.world_sample()
	var above_ground := 0
	var plants_below_snow := 0
	var plants_above_snow := 0
	var pines_high := 0
	var pines_low := 0
	for it: Dictionary in sample:
		var xf: Transform3D = it["xf"]
		var g: float = terrain.height_at(xf.origin.x, xf.origin.z)
		if xf.origin.y > g - 1.2:
			above_ground += 1
		# Rock belongs on the peaks; living plants must stay under the snow line.
		if String(it["id"]) != "rock":
			if xf.origin.y < terrain.snow_line:
				plants_below_snow += 1
			else:
				plants_above_snow += 1
		if String(it["id"]) == "pine":
			if xf.origin.y > terrain.min_h + (terrain.max_h - terrain.min_h) * 0.18:
				pines_high += 1
			else:
				pines_low += 1
	print("  sampled %d placements: %d on/above ground, %d plants below the snow line, %d above" % [
		sample.size(), above_ground, plants_below_snow, plants_above_snow])
	_check(sample.size() > 50, "placement sample collected")
	_check(above_ground >= int(sample.size() * 0.98), "plants sit on the terrain surface")
	_check(plants_above_snow == 0, "no living plant above the snow line")
	_check(pines_high > pines_low * 2,
			"conifers favour the higher ground (%d high / %d low)" % [pines_high, pines_low])

	print("--- collider alignment ---")
	var space: PhysicsDirectSpaceState3D = get_viewport().world_3d.direct_space_state
	var worst := 0.0
	var probes := 0
	for k in range(40):
		# +0.37 keeps the probe off exact sample creases, where a razor-thin ray
		# can slip between two triangles that share an edge.
		var x: float = -terrain.half * 0.6 + terrain.world_size * 0.6 * float(k % 8) / 7.0 + 0.37
		var z: float = -terrain.half * 0.6 + terrain.world_size * 0.6 * float(k / 8) / 4.0 + 0.37
		var expect_h: float = terrain.height_at_tri(x, z)
		var q := PhysicsRayQueryParameters3D.create(Vector3(x, expect_h + 120.0, z), Vector3(x, expect_h - 120.0, z))
		var hit: Dictionary = space.intersect_ray(q)
		if hit.is_empty():
			_fail("no collider under (%.1f, %.1f)" % [x, z])
			continue
		probes += 1
		worst = maxf(worst, absf(float(hit["position"].y) - expect_h))
	print("  %d probes, worst height error %.3f m" % [probes, worst])
	_check(probes == 40, "all collider probes hit")
	# height_at_tri() uses the same p10-p01 diagonal as the chunk mesh and the
	# HeightMapShape3D, so this must agree almost exactly.
	_check(worst < 0.05, "collider matches the rendered mesh within 0.05 m")

	print("--- player ---")
	if player == null:
		_fail("player missing")
	else:
		var spawn: Vector3 = player.global_position
		print("  spawn (%.0f, %.0f, %.0f)" % [spawn.x, spawn.y, spawn.z])
		for i in range(240):
			await get_tree().physics_frame
		var pos: Vector3 = player.global_position
		var ground: float = terrain.height_at(pos.x, pos.z)
		print("  after 240 physics frames: y %.2f  ground %.2f  on_floor %s" % [
			pos.y, ground, str(player.is_on_floor())])
		_check(pos.y > ground - 1.2, "player is not under the terrain")
		_check(pos.y - ground < 3.0, "player is standing on the ground")

	print("--- atmosphere ---")
	_check(atm != null, "atmosphere present")
	if atm != null:
		_check(atm.env.fog_enabled, "fog enabled")
		print("  fog density %.4f  height %.0f  height density %.4f  volumetric %s" % [
			atm.env.fog_density, atm.env.fog_height, atm.env.fog_height_density,
			str(atm.env.volumetric_fog_enabled)])
		_check(atm.env.fog_height_density > 0.0, "height fog active (ground to sky gradient)")

	print("--- ui ---")
	var menu: VistaSettingsMenu = main.get("menu") as VistaSettingsMenu
	var touch: VistaTouchControls = main.get("touch") as VistaTouchControls
	_check(menu != null, "settings menu created")
	_check(touch != null, "touch controls created")
	if menu != null:
		menu.open_pause()
		_check(menu.is_open(), "pause menu opens")
		_check(get_tree().paused, "tree pauses while the menu is open")
		menu.close()
		_check(not menu.is_open(), "pause menu closes")
		_check(not get_tree().paused, "tree resumes on close")
	if touch != null:
		VistaSettings.touch_controls = true
		await get_tree().process_frame
		_check(touch.visible, "touch layer shown when enabled")
		VistaSettings.touch_controls = false
		await get_tree().process_frame
		_check(not touch.visible, "touch layer hidden when disabled")

	print("--- settings ---")
	print("  quality %s  animations %s  touch %s  render scale %.2f" % [
		VistaSettings.quality_name(), VistaSettings.animation_name(), str(VistaSettings.touch_controls), VistaSettings.render_scale])
	VistaSettings.quality = 0
	await get_tree().process_frame
	_check(VistaSettings.quality == 0, "quality switch to Low accepted")
	VistaSettings.quality = 3
	await get_tree().process_frame
	_check(VistaSettings.quality == 3, "quality switch to Ultra accepted")
	# Ultra changes terrain density, so wait for the rebuild to finish.
	var settle := 0
	while settle < 6000:
		await get_tree().process_frame
		settle += 1
		if (main.get("terrain") as VistaTerrain) != null and main.get("vegetation") != null:
			break
	VistaSettings.animations = 0
	await get_tree().process_frame
	_check(VistaSettings.animations == 0, "animations can be turned off")
	VistaSettings.animations = 2
	VistaSettings.touch_controls = true
	await get_tree().process_frame
	_check(VistaSettings.touch_controls, "on-screen controls can be turned on")
	VistaSettings.touch_controls = false
	VistaSettings.quality = 2

	print("--- rebuild on quality change ---")
	VistaSettings.quality = 0
	var rw := 0
	var rebuilt: VistaTerrain = null
	while rw < 6000:
		await get_tree().process_frame
		rw += 1
		rebuilt = main.get("terrain") as VistaTerrain
		if rebuilt != null and rebuilt.grid == 6 and (main.get("vegetation") as VistaVegetation) != null:
			break
	if rebuilt == null:
		_fail("world did not rebuild")
	else:
		_check(rebuilt.grid == 6, "world rebuilt at Low density (%d chunks per side)" % rebuilt.grid)
		_check(rebuilt.hm_n == 6 * 48 + 1, "heightmap resampled to %d samples" % rebuilt.hm_n)

	print("")
	if _failures.is_empty():
		print("=== PASS (%d checks) ===" % _checks)
		get_tree().quit(0)
	else:
		print("=== FAIL: %d problem(s) of %d checks ===" % [_failures.size(), _checks])
		for f in _failures:
			print("  - ", f)
		get_tree().quit(1)
