class_name VistaHydrology
extends Node3D
## Rivers and lakes.
##
## Rivers are traced downhill on a lightly smoothed copy of the terrain, then
## carved into the real heightfield as a flat bed with sloping banks. The water
## surface of each cross-section sits exactly where the bank meets the bed, so
## the ribbon edge is flush with the shore instead of floating.
##
## When a river runs into a closed basin the basin is flooded with a
## priority-flood style expansion until it finds a spill point — that produces
## natural lakes at the foot of the mountains.

const MAX_LAKES := 5
const MAX_LAKE_CELLS := 4200
const BANK_SLOPE := 1.1

var terrain: VistaTerrain
var rivers: Array[Dictionary] = []
var lakes: Array[Dictionary] = []
var ponds: Array[Dictionary] = []

## Moisture field: 0 = dry ridge, 1 = water's edge. Vegetation reads this so
## reeds crowd the shore, flowers fill the meadows and pines stay on the slopes.
var _moisture := PackedFloat32Array()
## Water surface height per cell, or -INF where nothing is wet.
var _water_level := PackedFloat32Array()
var _gw: int = 0
var _gcell: float = 1.0
var _ghalf: float = 0.0

var material: ShaderMaterial
var _water_root: Node3D

# ---------------------------------------------------------------- public ----

func carve(progress: Callable) -> void:
	if _water_root != null:
		_water_root.queue_free()
	rivers.clear()
	lakes.clear()

	progress.call(0.41, "Routing water")
	var tg: Dictionary = _trace_grid()
	var g: PackedFloat32Array = tg["grid"]
	var m: int = int(tg["n"])
	var step: int = int(tg["step"])
	g = _fill_pits(g, m, 3)
	await get_tree().process_frame

	progress.call(0.44, "Tracing river courses")
	var sources: Array[int] = _pick_sources(g, m)
	for s in sources:
		var path: PackedInt32Array = _trace(s, g, m, 4000)
		if path.size() < 18:
			continue
		rivers.append(_make_river(path, m, step))
		if rivers.size() >= 9:
			break

	progress.call(0.47, "Carving valleys")
	var carved := 0
	for r: Dictionary in rivers:
		_carve_river(r)
		carved += 1
		if carved % 2 == 0:
			await get_tree().process_frame

	progress.call(0.51, "Filling lakes")
	for r: Dictionary in rivers:
		if lakes.size() >= MAX_LAKES:
			break
		var pts: Array = r["points"]
		var last: Vector3 = pts[pts.size() - 1]
		var idx: int = terrain.sample_index(last.x, last.z)
		var lake: Dictionary = _flood(idx, terrain.hm)
		if lake.is_empty():
			continue
		var duplicate := false
		for l: Dictionary in lakes:
			if Vector2(l["center"]).distance_to(Vector2(lake["center"])) < 70.0:
				duplicate = true
				break
		if duplicate:
			continue
		lakes.append(lake)
		_apply_lake(lake)

	progress.call(0.53, "Finding ponds")
	await _find_ponds()

	terrain._recompute_bounds()
	progress.call(0.545, "Seeping moisture")
	_build_grids()
	_build_water_meshes()
	progress.call(0.56, "Water bodies ready")

## Contract for scripts/flora/: lily pads need {"center": Vector3, "radius": float}.
func get_ponds() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for p: Dictionary in ponds:
		var c: Vector2 = p["center"]
		out.append({
			"center": Vector3(c.x, float(p["level"]), c.y),
			"radius": float(p["radius"]),
		})
	for l: Dictionary in lakes:
		var c2: Vector2 = l["center"]
		out.append({
			"center": Vector3(c2.x, float(l["level"]), c2.y),
			"radius": float(l["radius"]),
		})
	return out

func water_y_near(x: float, z: float) -> float:
	## Height of the water surface at (x,z), or -INF when there is none.
	var best: float = -INF
	for r: Dictionary in rivers:
		var ys: PackedFloat32Array = r["water_y"]
		var pts: Array = r["points"]
		for i in range(0, pts.size(), 3):
			var p: Vector3 = pts[i]
			if absf(p.x - x) < 26.0 and absf(p.z - z) < 26.0:
				best = maxf(best, ys[i])
	for l: Dictionary in lakes:
		var c: Vector2 = l["center"]
		if Vector2(x, z).distance_to(c) < float(l["radius"]):
			best = maxf(best, float(l["level"]))
	return best

func is_near_water(x: float, z: float, margin: float = 8.0) -> bool:
	return water_y_near(x, z) > -INF + 1.0

# --------------------------------------------------------------- tracing ----

## Rivers are routed on a half-resolution copy of the heightfield whose local
## pits have been filled. Greedy descent on raw noise stops in the first hollow
## it meets (which is why naive river code produces 6-cell stubs); lifting the
## pits guarantees a continuous downhill path from the peaks to the lowlands.
func _trace_grid() -> Dictionary:
	var n: int = terrain.hm_n
	var step: int = 2
	var m: int = (n - 1) / step + 1
	var g := PackedFloat32Array()
	g.resize(m * m)
	for j in range(m):
		var sj: int = mini(j * step, n - 1)
		var j0: int = maxi(sj - 1, 0)
		var j1: int = mini(sj + 1, n - 1)
		for i in range(m):
			var si: int = mini(i * step, n - 1)
			var i0: int = maxi(si - 1, 0)
			var i1: int = mini(si + 1, n - 1)
			var sum := 0.0
			for jj in range(j0, j1 + 1):
				var row: int = jj * n
				for ii in range(i0, i1 + 1):
					sum += terrain.hm[row + ii]
			g[j * m + i] = sum / float((j1 - j0 + 1) * (i1 - i0 + 1))
	return {"grid": g, "n": m, "step": step}

func _fill_pits(src: PackedFloat32Array, m: int, passes: int) -> PackedFloat32Array:
	var a: PackedFloat32Array = src
	var b: PackedFloat32Array = src.duplicate()
	for _p in range(passes):
		for j in range(1, m - 1):
			var row: int = j * m
			for i in range(1, m - 1):
				var k: int = row + i
				var low: float = a[k - 1]
				if a[k + 1] < low: low = a[k + 1]
				if a[k - m] < low: low = a[k - m]
				if a[k + m] < low: low = a[k + m]
				if a[k - m - 1] < low: low = a[k - m - 1]
				if a[k - m + 1] < low: low = a[k - m + 1]
				if a[k + m - 1] < low: low = a[k + m - 1]
				if a[k + m + 1] < low: low = a[k + m + 1]
				b[k] = low + 0.01 if a[k] <= low else a[k]
		var t: PackedFloat32Array = a
		a = b
		b = t
	return a

func _pick_sources(g: PackedFloat32Array, m: int) -> Array[int]:
	var lo: float = INF
	var hi: float = -INF
	for v in g:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	var span: float = maxf(hi - lo, 1.0)
	var threshold: float = lo + span * 0.34
	var rng := RandomNumberGenerator.new()
	rng.seed = 99173 + m * 7
	var candidates: Array[int] = []
	var edge: int = maxi(6, int(float(m) * 0.10))
	for _t in range(6000):
		var i: int = rng.randi_range(edge, m - 1 - edge)
		var j: int = rng.randi_range(edge, m - 1 - edge)
		var k: int = j * m + i
		if g[k] < threshold:
			continue
		var lowest: float = g[k]
		for d in [1, -1, m, -m]:
			lowest = minf(lowest, g[k + d])
		if lowest > g[k]:
			continue
		candidates.append(k)
		if candidates.size() >= 90:
			break
	var picked: Array[int] = []
	var min_dist: float = float(m) * 0.16
	for k in candidates:
		var ok := true
		for p: int in picked:
			var dx: float = float(k % m - p % m)
			var dz: float = float(k / m - p / m)
			if sqrt(dx * dx + dz * dz) < min_dist:
				ok = false
				break
		if ok:
			picked.append(k)
		if picked.size() >= 12:
			break
	return picked

func _trace(start: int, g: PackedFloat32Array, m: int, max_steps: int) -> PackedInt32Array:
	var path := PackedInt32Array()
	var cur: int = start
	path.append(cur)
	var visited := PackedByteArray()
	visited.resize(g.size())
	visited[cur] = 1
	var dir_x: int = 0
	var dir_z: int = 0
	var offsets := [
		Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
		Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1)
	]
	for _s in range(max_steps):
		var ci: int = cur % m
		var cj: int = cur / m
		var here: float = g[cur]
		var best: int = -1
		var best_score: float = INF

		# 1. Preferred: the steepest downhill step in the 8-neighbourhood.
		for o: Vector2i in offsets:
			var ni: int = ci + o.x
			var nj: int = cj + o.y
			if ni < 1 or nj < 1 or ni >= m - 1 or nj >= m - 1:
				continue
			var nk: int = nj * m + ni
			if visited[nk] == 1:
				continue
			var h: float = g[nk]
			if h > here + 0.001:
				continue
			# Flat shelves left by pit filling are walkable; the visited set
			# keeps that from looping. The direction bonus only breaks ties.
			var score: float = h + (0.0 if h < here else 0.75)
			if o.x == dir_x and o.y == dir_z:
				score -= 0.05
			elif o.x * dir_x + o.y * dir_z > 0:
				score -= 0.02
			if score < best_score:
				best_score = score
				best = nk

		# 2. Trapped in a hollow: widen the search until something lower turns
		#    up. This is what lets a river cross the small pits that noisy
		#    terrain is full of instead of dying after five samples.
		if best < 0:
			for r in range(2, 10):
				var lowest: float = INF
				var lowest_k: int = -1
				for dj in range(-r, r + 1):
					for di in range(-r, r + 1):
						if absi(di) != r and absi(dj) != r:
							continue
						var ni: int = ci + di
						var nj: int = cj + dj
						if ni < 1 or nj < 1 or ni >= m - 1 or nj >= m - 1:
							continue
						var nk: int = nj * m + ni
						if visited[nk] == 1:
							continue
						if g[nk] < lowest:
							lowest = g[nk]
							lowest_k = nk
				if lowest_k >= 0 and lowest < here - 0.05:
					best = lowest_k
					break

		if best < 0:
			break
		dir_x = best % m - ci
		dir_z = best / m - cj
		# A ring escape can jump several cells; clamp the direction for the bonus.
		dir_x = clampi(dir_x, -1, 1)
		dir_z = clampi(dir_z, -1, 1)
		cur = best
		visited[cur] = 1
		path.append(cur)
		if cur % m < 2 or cur / m < 2 or cur % m > m - 3 or cur / m > m - 3:
			break
	return path

# --------------------------------------------------------------- rivers -----

func _make_river(path: PackedInt32Array, m: int, step: int) -> Dictionary:
	var pts: Array[Vector3] = []
	var widths := PackedFloat32Array()
	var depth := PackedFloat32Array()
	var water_y := PackedFloat32Array()
	var bed_y := PackedFloat32Array()

	var prev_h: float = INF
	for i in range(path.size()):
		var k: int = path[i]
		var x: float = -terrain.half + float(k % m) * float(step) * terrain.cell
		var z: float = -terrain.half + float(k / m) * float(step) * terrain.cell
		# Water always runs downhill: clamp each level to the previous one so a
		# noisy bed can never make the surface climb.
		var h: float = minf(terrain.height_at(x, z), prev_h)
		prev_h = h
		var t: float = float(i) / float(maxi(path.size() - 1, 1))
		var w: float = 2.6 + 8.5 * pow(t, 0.75)
		var d: float = 0.8 + 1.5 * pow(t, 0.6)
		pts.append(Vector3(x, h, z))
		widths.append(w)
		depth.append(d)
		bed_y.append(h - d)
		water_y.append(h)
	return {
		"points": pts,
		"widths": widths,
		"depth": depth,
		"bed_y": bed_y,
		"water_y": water_y,
	}

func _carve_river(r: Dictionary) -> void:
	var pts: Array = r["points"]
	var widths: PackedFloat32Array = r["widths"]
	var bed: PackedFloat32Array = r["bed_y"]
	for i in range(pts.size()):
		var p: Vector3 = pts[i]
		terrain.carve_waterway(p.x, p.z, widths[i] * 0.5, bed[i], BANK_SLOPE)

# ---------------------------------------------------------------- lakes -----

func _flood(seed_idx: int, smooth: PackedFloat32Array, min_cells: int = 150,
		max_cells: int = MAX_LAKE_CELLS, max_rise: float = 26.0) -> Dictionary:
	var n: int = terrain.hm_n
	var size: int = smooth.size()
	if seed_idx < 0 or seed_idx >= size:
		return {}
	var visited := PackedByteArray()
	visited.resize(size)
	visited[seed_idx] = 1
	var level: float = smooth[seed_idx]
	var start_level: float = level
	var frontier: Array = [seed_idx]
	var region: Array = []
	var sum_x := 0.0
	var sum_z := 0.0

	for _iter in range(26):
		var next: Array[int] = []
		var boundary_min: float = INF
		for c: int in frontier:
			region.append(c)
			sum_x += float(c % n)
			sum_z += float(c / n)
			var ci: int = c % n
			var cj: int = c / n
			for o: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var ni: int = ci + o.x
				var nj: int = cj + o.y
				if ni < 1 or nj < 1 or ni >= n - 1 or nj >= n - 1:
					continue
				var nk: int = nj * n + ni
				if visited[nk] == 1:
					continue
				if smooth[nk] <= level + 0.03:
					visited[nk] = 1
					next.append(nk)
				else:
					boundary_min = minf(boundary_min, smooth[nk])
		if region.size() > max_cells:
			return {}
		if next.is_empty():
			if boundary_min == INF or boundary_min > start_level + max_rise:
				break
			if boundary_min <= level + 0.03:
				break
			level = boundary_min + 0.02
			# Re-examine the whole shore at the new level.
			frontier = region.duplicate()
			continue
		frontier = next
		if region.size() + next.size() > max_cells:
			break

	if region.size() < min_cells:
		return {}
	var cx: float = -terrain.half + (sum_x / float(region.size())) * terrain.cell
	var cz: float = -terrain.half + (sum_z / float(region.size())) * terrain.cell
	var radius: float = sqrt(float(region.size())) * terrain.cell * 0.62
	return {
		"level": level,
		"cells": region,
		"center": Vector2(cx, cz),
		"radius": radius,
	}

## Small bodies of water: every closed hollow in the lowlands that is too small
## to be a lake still becomes a pond, which is what makes a valley feel wet.
func _find_ponds() -> void:
	var want: int = int(VistaSettings.tier_value("ponds"))
	if want <= 0:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = 5531 + terrain.hm_n
	var span: float = maxf(terrain.max_h - terrain.min_h, 1.0)
	var tries := 0
	while ponds.size() < want and tries < 500:
		tries += 1
		var x: float = rng.randf_range(-terrain.half * 0.82, terrain.half * 0.82)
		var z: float = rng.randf_range(-terrain.half * 0.82, terrain.half * 0.82)
		var h: float = terrain.height_at(x, z)
		if h > terrain.min_h + span * 0.42:
			continue
		if terrain.slope_at(x, z) > 0.22:
			continue
		var idx: int = terrain.sample_index(x, z)
		var pond: Dictionary = _flood(idx, terrain.hm, 22, 460, 9.0)
		if pond.is_empty():
			continue
		var c: Vector2 = pond["center"]
		var too_close := false
		for l: Dictionary in lakes:
			if Vector2(l["center"]).distance_to(c) < float(l["radius"]) + 30.0:
				too_close = true
				break
		if not too_close:
			for o: Dictionary in ponds:
				if Vector2(o["center"]).distance_to(c) < 55.0:
					too_close = true
					break
		if too_close:
			continue
		ponds.append(pond)
		_apply_pond(pond)
		if ponds.size() % 3 == 0:
			await get_tree().process_frame

func _apply_pond(pond: Dictionary) -> void:
	var level: float = float(pond["level"])
	var cells: Array = pond["cells"]
	var bed: float = level - 0.9
	for c: int in cells:
		if terrain.hm[c] > bed:
			terrain.hm[c] = minf(terrain.hm[c], bed)

## Rasterises rivers, lakes and ponds into the moisture and water-level fields.
func _build_grids() -> void:
	_gw = 257
	_gcell = terrain.world_size / float(_gw - 1)
	_ghalf = terrain.half
	_moisture.resize(_gw * _gw)
	_water_level.resize(_gw * _gw)
	for i in range(_water_level.size()):
		_moisture[i] = 0.0
		_water_level[i] = -INF

	for r: Dictionary in rivers:
		var pts: Array = r["points"]
		var wy: PackedFloat32Array = r["water_y"]
		var i := 0
		while i < pts.size():
			var p: Vector3 = pts[i]
			_splat(p.x, p.z, wy[i], 1.0, 34.0)
			i += 2
	for l: Dictionary in lakes:
		var c: Vector2 = l["center"]
		var rad: float = float(l["radius"]) + 26.0
		_splat_disc(c.x, c.y, float(l["level"]), rad)
	for p: Dictionary in ponds:
		var c: Vector2 = p["center"]
		var rad: float = float(p["radius"]) + 16.0
		_splat_disc(c.x, c.y, float(p["level"]), rad)

func _splat(x: float, z: float, level: float, strength: float, radius_m: float) -> void:
	var r_cells: int = maxi(1, int(radius_m / _gcell))
	var ci: int = int((x + _ghalf) / _gcell)
	var cj: int = int((z + _ghalf) / _gcell)
	for dj in range(-r_cells, r_cells + 1):
		var jj: int = cj + dj
		if jj < 0 or jj >= _gw:
			continue
		for di in range(-r_cells, r_cells + 1):
			var ii: int = ci + di
			if ii < 0 or ii >= _gw:
				continue
			var d: float = sqrt(float(di * di + dj * dj)) / float(r_cells)
			if d > 1.0:
				continue
			var k: int = jj * _gw + ii
			var w: float = 1.0 - d
			_moisture[k] = maxf(_moisture[k], strength * (0.30 + 0.70 * w))
			if d <= 0.55:
				_water_level[k] = maxf(_water_level[k], level)

func _splat_disc(x: float, z: float, level: float, radius: float) -> void:
	_splat(x, z, level, 1.0, radius)

## 0 (dry) .. 1 (water's edge).
func moisture_at(x: float, z: float) -> float:
	if _moisture.is_empty():
		return 0.0
	var fx: float = clampf((x + _ghalf) / _gcell, 0.0, float(_gw - 2))
	var fz: float = clampf((z + _ghalf) / _gcell, 0.0, float(_gw - 2))
	var i: int = int(fx)
	var j: int = int(fz)
	var tx: float = fx - float(i)
	var tz: float = fz - float(j)
	var k: int = j * _gw + i
	var a: float = lerpf(_moisture[k], _moisture[k + 1], tx)
	var b: float = lerpf(_moisture[k + _gw], _moisture[k + _gw + 1], tx)
	return clampf(lerpf(a, b, tz), 0.0, 1.0)

## Water surface height at (x, z), or -INF when the cell is dry.
func water_level_at(x: float, z: float) -> float:
	if _water_level.is_empty():
		return -INF
	var i: int = clampi(int((x + _ghalf) / _gcell), 0, _gw - 1)
	var j: int = clampi(int((z + _ghalf) / _gcell), 0, _gw - 1)
	return _water_level[j * _gw + i]

func _apply_lake(lake: Dictionary) -> void:
	var level: float = float(lake["level"])
	var cells: Array = lake["cells"]
	var bed: float = level - 2.2
	for c: int in cells:
		if terrain.hm[c] > bed:
			terrain.hm[c] = minf(terrain.hm[c], bed)

# ---------------------------------------------------------------- meshes ----

func _ensure_material() -> void:
	if material != null:
		return
	material = ShaderMaterial.new()
	material.shader = load("res://shaders/vista_water.gdshader")

	var nz := FastNoiseLite.new()
	nz.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	nz.seed = 771
	nz.frequency = 0.06
	nz.fractal_octaves = 3
	var tex := NoiseTexture2D.new()
	tex.width = 256
	tex.height = 256
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.noise = nz
	material.set_shader_parameter("ripple_tex", tex)
	material.set_shader_parameter("flow_speed", 0.55 * VistaSettings.animation_scale())
	material.set_shader_parameter("wave_strength", 0.35 * maxf(VistaSettings.animation_scale(), 0.25))
	if not VistaSettings.animation_changed.is_connected(_on_animation_changed):
		VistaSettings.animation_changed.connect(_on_animation_changed)

func _on_animation_changed(_mode: int) -> void:
	if material == null:
		return
	var a: float = VistaSettings.animation_scale()
	material.set_shader_parameter("flow_speed", 0.55 * a)
	material.set_shader_parameter("wave_strength", 0.35 * maxf(a, 0.25))

func _build_water_meshes() -> void:
	_ensure_material()
	_water_root = Node3D.new()
	_water_root.name = "Water"
	add_child(_water_root)

	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	var depth_attr := PackedFloat32Array()

	for r: Dictionary in rivers:
		_append_river_strip(r, verts, norms, uvs, idx, depth_attr)
	for l: Dictionary in lakes:
		_append_lake_patch(l, verts, norms, uvs, idx, depth_attr)
	for pd: Dictionary in ponds:
		_append_lake_patch(pd, verts, norms, uvs, idx, depth_attr)

	if verts.is_empty():
		return
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mi := MeshInstance3D.new()
	mi.name = "WaterSurface"
	mi.mesh = mesh
	mi.material_override = material
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_water_root.add_child(mi)

func _append_river_strip(r: Dictionary, verts: PackedVector3Array, norms: PackedVector3Array,
		uvs: PackedVector2Array, idx: PackedInt32Array, _depth_attr: PackedFloat32Array) -> void:
	var pts: Array = r["points"]
	var widths: PackedFloat32Array = r["widths"]
	var depth: PackedFloat32Array = r["depth"]
	var water_y: PackedFloat32Array = r["water_y"]
	if pts.size() < 4:
		return
	var base: int = verts.size()
	var run: float = 0.0
	for i in range(pts.size()):
		var p: Vector3 = pts[i]
		var prev: Vector3 = pts[maxi(i - 1, 0)]
		var nxt: Vector3 = pts[mini(i + 1, pts.size() - 1)]
		var tan := Vector3(nxt.x - prev.x, 0.0, nxt.z - prev.z)
		if tan.length_squared() < 0.0001:
			tan = Vector3(0.0, 0.0, 1.0)
		tan = tan.normalized()
		var perp := Vector3(-tan.z, 0.0, tan.x)
		var hw: float = widths[i] * 0.5 + depth[i] / BANK_SLOPE + 0.5
		var wy: float = water_y[i]
		if i > 0:
			run += p.distance_to(prev)
		verts.append(Vector3(p.x - perp.x * hw, wy, p.z - perp.z * hw))
		verts.append(Vector3(p.x + perp.x * hw, wy, p.z + perp.z * hw))
		norms.append(Vector3.UP)
		norms.append(Vector3.UP)
		uvs.append(Vector2(0.0, run / 9.0))
		uvs.append(Vector2(1.0, run / 9.0))
	for i in range(pts.size() - 1):
		var a: int = base + i * 2
		var b: int = a + 1
		var c: int = a + 2
		var d: int = a + 3
		idx.append(a); idx.append(c); idx.append(b)
		idx.append(b); idx.append(c); idx.append(d)

func _append_lake_patch(l: Dictionary, verts: PackedVector3Array, norms: PackedVector3Array,
		uvs: PackedVector2Array, idx: PackedInt32Array, _depth_attr: PackedFloat32Array) -> void:
	var cells: Array = l["cells"]
	var level: float = float(l["level"])
	var n: int = terrain.hm_n
	var cell: float = terrain.cell
	var half: float = terrain.half
	for c: int in cells:
		var ci: int = c % n
		var cj: int = c / n
		var x0: float = -half + float(ci) * cell
		var z0: float = -half + float(cj) * cell
		var base: int = verts.size()
		verts.append(Vector3(x0, level, z0))
		verts.append(Vector3(x0 + cell, level, z0))
		verts.append(Vector3(x0, level, z0 + cell))
		verts.append(Vector3(x0 + cell, level, z0 + cell))
		for _i in range(4):
			norms.append(Vector3.UP)
		uvs.append(Vector2(x0, z0) * 0.11)
		uvs.append(Vector2(x0 + cell, z0) * 0.11)
		uvs.append(Vector2(x0, z0 + cell) * 0.11)
		uvs.append(Vector2(x0 + cell, z0 + cell) * 0.11)
		idx.append(base); idx.append(base + 1); idx.append(base + 2)
		idx.append(base + 1); idx.append(base + 3); idx.append(base + 2)
