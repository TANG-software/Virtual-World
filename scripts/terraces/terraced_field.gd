class_name TerracedField
extends RefCounted
## The world's terrain: an analytic height function plus a carved river/lake
## network.
##
## Everything else in the project asks this object for heights, so the mesh
## builder, the physics collider, the scatter layer and the water meshes always
## agree with each other.
##
## Layers, blended in this order:
##   1. continental plains  — low fbm, gentle rolling ground (8-46 m)
##   2. mountain ranges     — ridged multifractal inside a massif mask, plus a
##                            rim ring so the world edge is closed by peaks
##                            instead of a visible cliff
##   3. plateaus            — terraced highlands with near-vertical cliffs
##   4. river / lake carving — carved into a rasterised carve field so a vertex
##                            query costs a bilinear fetch instead of a path scan
##
## The three landforms are driven by different noise layers and different masks,
## so they read as distinct regions rather than one lumpy surface.

const WORLD_SIZE := 3200.0
const HALF_SIZE := WORLD_SIZE * 0.5

## Carve field resolution (samples per axis). 640 → 5 m cells over the world.
const CARVE_RES := 640
const CARVE_CELL := WORLD_SIZE / float(CARVE_RES)

var seed_value: int = 20261222
var max_height := 640.0
var river_count := 7
var lake_depth := 8.0
var pond_count := 18
var pond_depth := 2.6

## Each river: Array[Dictionary] of { pos: Vector2, bed: float, width: float, t: float }
var rivers: Array = []
## Each lake: { center: Vector2, radius: float, level: float, phase: float }
var lakes: Array = []
## Small standing water in natural hollows, away from the rivers.
## Same shape as a lake: { center, radius, level, phase }
var ponds: Array = []

var _n_plains: FastNoiseLite
var _n_plain_roll: FastNoiseLite
var _n_hills: FastNoiseLite
var _n_ridge: FastNoiseLite
var _n_ridge_fine: FastNoiseLite
var _n_mask_mountain: FastNoiseLite
var _n_massif: FastNoiseLite
var _n_mask_plateau: FastNoiseLite
var _n_plateau: FastNoiseLite
var _n_plateau_edge: FastNoiseLite
var _n_patch: FastNoiseLite

var _carve_h: PackedFloat32Array = PackedFloat32Array()
var _carve_w: PackedFloat32Array = PackedFloat32Array()
## Water surface height per carve cell, so gameplay can ask where the surface is
## (rivers and lakes sit at different heights above their carved bed).
var _carve_s: PackedFloat32Array = PackedFloat32Array()
var _carve_ready := false


func _init(p_seed: int = 20261222) -> void:
	seed_value = p_seed
	_build_noise()


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

## Full pipeline: trace rivers, carve them, then heights are queryable.
func generate() -> void:
	_generate_rivers()
	_generate_ponds()
	_splat_carve_field()


## TerracedTerrain height at a world position, rivers and lakes already carved in.
func get_height(x: float, z: float) -> float:
	var h := _raw_height(x, z)
	if not _carve_ready:
		return h
	var c := _sample_carve(x, z)          # x = carved height, y = weight
	var w := c.y
	if w <= 0.001:
		return h
	return lerpf(h, minf(h, c.x), clampf(w, 0.0, 1.0))


## Height with no water carving — used while tracing rivers.
func get_raw_height(x: float, z: float) -> float:
	return _raw_height(x, z)


## Surface normal of the carved terrain.
func get_normal(x: float, z: float, e: float = 1.5) -> Vector3:
	var hl := get_height(x - e, z)
	var hr := get_height(x + e, z)
	var hd := get_height(x, z - e)
	var hu := get_height(x, z + e)
	return Vector3(hl - hr, 2.0 * e, hd - hu).normalized()


## Slope 0 (flat) … 1 (vertical).
func get_slope(x: float, z: float) -> float:
	return 1.0 - clampf(get_normal(x, z).y, 0.0, 1.0)


## True when the point is under water (river channel or lake).
func is_underwater(x: float, z: float, margin: float = 0.0) -> bool:
	if not _carve_ready:
		return false
	var c := _sample_carve(x, z)
	return c.y > 0.05 and get_height(x, z) < c.x + 1.2 + margin


## Cheap carve-field lookup (no noise evaluation): returns
## (carved height, weight). Used by the scatter layer to avoid planting
## anything in a river or lake.
func carve_sample(x: float, z: float) -> Vector2:
	if not _carve_ready:
		return Vector2(0.0, 0.0)
	return _sample_carve(x, z)


## 0..1 proximity to open water (rivers and lakes), used by the ambience mix.
## Coarse on purpose: it walks the river polylines in strides.
func water_proximity(x: float, z: float) -> float:
	var best := 1.0e9
	for river in rivers:
		var n: int = river.size()
		var stride := maxi(1, n / 64)
		var i := 0
		while i < n:
			var node: Dictionary = river[i]
			var p: Vector2 = node.pos
			var d := Vector2(x - p.x, z - p.y).length() - float(node.width)
			if d < best:
				best = d
			i += stride
	for lake in lakes:
		var c: Vector2 = lake.center
		var d2 := Vector2(x - c.x, z - c.y).length() - float(lake.radius)
		if d2 < best:
			best = d2
	for pond in ponds:
		var pc: Vector2 = pond.center
		var d3 := Vector2(x - pc.x, z - pc.y).length() - float(pond.radius)
		if d3 < best:
			best = d3
	if best > 220.0:
		return 0.0
	return clampf(1.0 - best / 220.0, 0.0, 1.0)


## Water surface height at a world position, or -10000.0 when there is no water
## there. Used for swimming, ambience and anything that needs the waterline.
func water_surface_at(x: float, z: float) -> float:
	if not _carve_ready:
		return -10000.0
	var fx := (x + HALF_SIZE) / CARVE_CELL - 0.5
	var fz := (z + HALF_SIZE) / CARVE_CELL - 0.5
	var i0 := int(floor(fx))
	var j0 := int(floor(fz))
	var tx := fx - float(i0)
	var tz := fz - float(j0)
	var best_w := 0.0
	var best_s := -10000.0
	for dj in range(2):
		for di in range(2):
			var i := clampi(i0 + di, 0, CARVE_RES - 1)
			var j := clampi(j0 + dj, 0, CARVE_RES - 1)
			var idx := j * CARVE_RES + i
			var w := _carve_w[idx]
			if w <= 0.0 or _carve_s[idx] < -1000.0:
				continue
			var bil := (tx if di == 1 else 1.0 - tx) * (tz if dj == 1 else 1.0 - tz)
			var ww := w * bil
			if ww > best_w:
				best_w = ww
				best_s = _carve_s[idx]
	if best_w <= 0.0001:
		return -10000.0
	return best_s


## Water bodies whose shoreline passes through (or near) a square of the world.
## Rivers are represented by circles around their polyline samples, which is
## exactly what the scatter layer needs to plant reeds and lily pads along a bank.
func water_rims_near(ox: float, oz: float, size: float, max_items: int = 24) -> Array:
	var out: Array = []
	var x0 := ox - 25.0
	var x1 := ox + size + 25.0
	var z0 := oz - 25.0
	var z1 := oz + size + 25.0

	for lake in lakes:
		var c: Vector2 = lake.center
		var r: float = float(lake.radius) * 1.18
		if c.x + r < x0 or c.x - r > x1 or c.y + r < z0 or c.y - r > z1:
			continue
		out.append({"center": c, "radius": r})

	for pond in ponds:
		var pc: Vector2 = pond.center
		var pr: float = float(pond.radius) * 1.18
		if pc.x + pr < x0 or pc.x - pr > x1 or pc.y + pr < z0 or pc.y - pr > z1:
			continue
		out.append({"center": pc, "radius": pr})

	for river in rivers:
		var n: int = river.size()
		var stride := maxi(1, n / 160)
		var i := 0
		while i < n:
			var node: Dictionary = river[i]
			var p: Vector2 = node.pos
			if p.x > x0 and p.x < x1 and p.y > z0 and p.y < z1:
				out.append({"center": p, "radius": float(node.width) * 1.55})
			i += stride

	if out.size() > max_items:
		var kept: Array = []
		var step := float(out.size()) / float(max_items)
		for k in range(max_items):
			kept.append(out[int(float(k) * step)])
		return kept
	return out


## Slow-varying 0..1 mask used to break up rock/grass patches.
func sample_patch(x: float, z: float) -> float:
	return _n_patch.get_noise_2d(x, z) * 0.5 + 0.5


## A pleasant, flat, dry starting position in the plains.
func find_spawn() -> Vector3:
	var best := Vector3(0.0, 0.0, 0.0)
	var best_score := -1e9
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value + 77
	for i in range(320):
		var a := rng.randf() * TAU
		var r := sqrt(rng.randf()) * HALF_SIZE * 0.66
		var x := cos(a) * r
		var z := sin(a) * r
		var h := get_height(x, z)
		if h < 14.0 or h > 95.0:
			continue
		var slope := get_slope(x, z)
		if slope > 0.14:
			continue
		if is_underwater(x, z, 8.0):
			continue
		# Prefer open, dry plains with mountains on the horizon.
		var score := 40.0 - absf(h - 40.0) - slope * 140.0
		var near_peak := 0.0
		for k in range(8):
			var dir := Vector2(cos(k * TAU / 8.0), sin(k * TAU / 8.0))
			near_peak = maxf(near_peak, _raw_height(x + dir.x * 700.0, z + dir.y * 700.0))
		score += clampf(near_peak / 45.0, 0.0, 14.0)
		if score > best_score:
			best_score = score
			best = Vector3(x, h, z)
	return best


# ---------------------------------------------------------------------------
# Noise
# ---------------------------------------------------------------------------

func _build_noise() -> void:
	var s := seed_value
	_n_plains = _noise(s + 1, 0.00040, 4, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.5)
	_n_plain_roll = _noise(s + 11, 0.00115, 3, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.48)
	_n_hills = _noise(s + 2, 0.0026, 3, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.45)
	_n_ridge = _noise(s + 3, 0.00098, 4, FastNoiseLite.TYPE_SIMPLEX, 0.5)
	_n_ridge_fine = _noise(s + 4, 0.0042, 3, FastNoiseLite.TYPE_SIMPLEX, 0.42)
	_n_mask_mountain = _noise(s + 5, 0.00031, 3, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.5)
	_n_massif = _noise(s + 6, 0.00062, 2, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.5)
	_n_mask_plateau = _noise(s + 7, 0.00036, 3, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.5)
	_n_plateau = _noise(s + 8, 0.00080, 3, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.5)
	_n_plateau_edge = _noise(s + 9, 0.00340, 3, FastNoiseLite.TYPE_SIMPLEX, 0.5)
	_n_patch = _noise(s + 10, 0.0060, 3, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.5)

	# Organic, non-repetitive ridges.
	_n_ridge.domain_warp_enabled = true
	_n_ridge.domain_warp_amplitude = 58.0
	_n_ridge.domain_warp_frequency = 0.0013
	_n_ridge.domain_warp_fractal_octaves = 2


func _noise(s: int, freq: float, octaves: int, type: int, gain: float) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.seed = s
	n.noise_type = type
	n.frequency = freq
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = octaves
	n.fractal_gain = gain
	n.fractal_lacunarity = 2.05
	return n


# ---------------------------------------------------------------------------
# Height function
# ---------------------------------------------------------------------------

func _raw_height(x: float, z: float) -> float:
	var rim_t := maxf(absf(x), absf(z)) / HALF_SIZE

	# --- 1. plains ---------------------------------------------------------
	var continental := _n_plains.get_noise_2d(x, z) * 0.5 + 0.5      # 0..1
	var h := 8.0 + continental * 26.0
	# Broad undulation plus rolling hills, so the open ground still reads as
	# landform instead of a green sheet.
	h += _n_plain_roll.get_noise_2d(x, z) * 18.0
	h += _n_hills.get_noise_2d(x, z) * 7.0
	h += _n_hills.get_noise_2d(x * 2.6, z * 2.6) * 2.4
	# Faint dendritic drainage lines, so the open ground is not a green sheet.
	var drain := 1.0 - absf(_n_plain_roll.get_noise_2d(x * 1.9, z * 1.9))
	h -= pow(clampf(drain, 0.0, 1.0), 3.0) * 7.0

	# --- 2. mountain ranges ------------------------------------------------
	var m := _n_mask_mountain.get_noise_2d(x, z) * 0.5 + 0.5
	# Bias the main range toward one side of the map so the world has a
	# readable shape: mountains one way, open plains the other.
	m += 0.16 * clampf((z - x) / (HALF_SIZE * 1.15), -1.0, 1.0)
	# Rim ring: the world edge climbs into peaks so there is no visible border.
	m = maxf(smoothstep(0.47, 0.76, m), smoothstep(0.74, 1.04, rim_t) * 0.95)

	if m > 0.002:
		var r1 := 1.0 - absf(_n_ridge.get_noise_2d(x, z))
		r1 = pow(clampf(r1, 0.0, 1.0), 2.5)
		# Massif variation: some ranges tower, others are low ridges.
		var massif := 0.52 + 0.48 * (_n_massif.get_noise_2d(x, z) * 0.5 + 0.5)
		var peak := r1 * max_height * massif
		peak += _n_ridge_fine.get_noise_2d(x, z) * 15.0 * r1
		# Foothills: soften the base of the range so it does not look stamped.
		peak += _n_hills.get_noise_2d(x * 1.7, z * 1.7) * 7.0 * smoothstep(0.0, 0.3, m)
		h = lerpf(h, maxf(h, peak), m)

	# --- 3. plateaus -------------------------------------------------------
	var p := _n_mask_plateau.get_noise_2d(x, z) * 0.5 + 0.5
	p = smoothstep(0.55, 0.70, p) * (1.0 - m)
	if p > 0.002:
		var src := 62.0 + (_n_plateau.get_noise_2d(x, z) * 0.5 + 0.5) * 132.0
		# Warped edges so the cliffs are not straight lines.
		src += _n_plateau_edge.get_noise_2d(x, z) * 6.5
		var step_h := 23.0
		var fq := src / step_h
		var base_step := floorf(fq)
		var frac := fq - base_step
		# Flat top, steep cliff: almost all of the step happens at the end.
		var terraced := (base_step + smoothstep(0.74, 0.99, frac)) * step_h
		h = lerpf(h, maxf(h, terraced), p)

	return h


# ---------------------------------------------------------------------------
# Rivers
# ---------------------------------------------------------------------------

func _generate_rivers() -> void:
	rivers.clear()
	lakes.clear()

	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value

	# Sources: high, spread-out points in the mountains.
	var sources: Array[Vector2] = []
	var attempts := 0
	while sources.size() < river_count and attempts < 1400:
		attempts += 1
		var p := Vector2(
			rng.randf_range(-HALF_SIZE * 0.80, HALF_SIZE * 0.80),
			rng.randf_range(-HALF_SIZE * 0.80, HALF_SIZE * 0.80))
		if _raw_height(p.x, p.y) < 150.0:
			continue
		var far_enough := true
		for s in sources:
			if s.distance_to(p) < WORLD_SIZE * 0.24:
				far_enough = false
				break
		if far_enough:
			sources.append(p)

	for src in sources:
		var nodes := _trace_river(src, rng)
		if nodes.size() >= 18:
			rivers.append(nodes)

	_carve_ready = false


func _trace_river(start: Vector2, rng: RandomNumberGenerator) -> Array:
	var pts: Array[Vector2] = []
	var beds: Array[float] = []
	var pos := start
	var dir := Vector2(0.0, 1.0).rotated(rng.randf() * TAU)
	var step := 12.0
	var stuck := 0

	for i in range(420):
		pts.append(pos)
		var here := _raw_height(pos.x, pos.y)
		beds.append(here)

		# Steepest descent with a forward bias and a little wander. Looking two
		# steps ahead lets the river climb out of small pits instead of dying.
		var best_dir := dir
		var best_score := 1e20
		var best_h := here
		for k in range(16):
			var ang := float(k) / 16.0 * TAU
			var d := Vector2(cos(ang), sin(ang))
			var ahead := pos + d * step * 2.2
			var sample_h := _raw_height(ahead.x, ahead.y)
			var score := sample_h - d.dot(dir) * 6.0
			if score < best_score:
				best_score = score
				best_dir = d
				best_h = sample_h

		# A true basin: nothing lower anywhere nearby. Give it a lake.
		if best_h > here - 0.05:
			stuck += 1
			if stuck > 14:
				break
		else:
			stuck = 0

		dir = (dir * 0.60 + best_dir * 0.40).normalized()
		pos += dir * step

		if absf(pos.x) > HALF_SIZE * 0.95 or absf(pos.y) > HALF_SIZE * 0.95:
			break
		if i > 30 and _raw_height(pos.x, pos.y) < 13.5:
			break
		# Stop if the river runs into an already traced one.
		var hit := false
		for river in rivers:
			for node in river:
				if (node.pos as Vector2).distance_squared_to(pos) < 55.0 * 55.0:
					hit = true
					break
			if hit:
				break
		if hit:
			break

		# Do not let a river curl back over its own channel.
		var limit := pts.size() - 26
		for k in range(0, limit, 3):
			if pts[k].distance_squared_to(pos) < 26.0 * 26.0:
				hit = true
				break
		if hit:
			break

		# Hard length cap: keeps rivers readable at 1:1 scale.
		if float(pts.size()) * step > 3400.0:
			break

	return _package_river(pts, beds, rng)


func _package_river(pts: Array[Vector2], beds: Array[float], rng: RandomNumberGenerator) -> Array:
	var n := pts.size()
	if n < 8:
		return []

	# Smooth the polyline (3-tap) so the water reads as a channel, not a zigzag.
	var smooth: Array[Vector2] = []
	smooth.resize(n)
	for i in range(n):
		var a := pts[maxi(i - 1, 0)]
		var b := pts[i]
		var c := pts[mini(i + 1, n - 1)]
		smooth[i] = (a + b * 2.0 + c) * 0.25

	# Water always flows downhill: enforce a non-increasing bed so a river can
	# never climb. Flat stretches are fine (and realistic on the plains); a
	# forced per-step drop is not, because a long path would dig a canyon.
	var bed: Array[float] = []
	bed.resize(n)
	bed[0] = maxf(beds[0], 14.0)
	for i in range(1, n):
		bed[i] = maxf(minf(beds[i], bed[i - 1]), 9.0)

	var nodes: Array = []
	for i in range(n):
		var t := float(i) / float(n - 1)
		# Width grows downstream; smooth it so the banks do not jump.
		var w := lerpf(7.5, 28.0, pow(t, 0.8))
		nodes.append({
			"pos": smooth[i],
			"bed": bed[i],
			"width": w,
			"t": t,
		})

	var mouth: Dictionary = nodes[n - 1]
	var mouth_bed: float = float(mouth.bed)
	# Lakes are big in the lowlands, small tarns up in the hills.
	var size_t := clampf(1.0 - mouth_bed / 260.0, 0.0, 1.0)
	lakes.append({
		"center": mouth.pos,
		"radius": lerpf(55.0, 165.0, size_t) * (0.85 + rng.randf() * 0.3),
		"level": mouth_bed + 0.55,
		"phase": rng.randf() * TAU,
	})
	return nodes


## Irregular shoreline: the same function shapes both the carved basin and the
## water mesh, so the lake always fits its hole.
func lake_radius_at(lake: Dictionary, angle: float) -> float:
	var r: float = lake.radius
	var ph: float = lake.get("phase", 0.0)
	var wobble := 1.0 \
		+ 0.20 * sin(angle * 3.0 + ph) \
		+ 0.11 * sin(angle * 5.0 + ph * 1.7) \
		+ 0.06 * sin(angle * 8.0 + ph * 2.3)
	return r * wobble


# ---------------------------------------------------------------------------
# Ponds
# ---------------------------------------------------------------------------

## Ponds are found, not placed: a candidate is accepted only where the ground is
## already a hollow (the ring around it is measurably higher), so the water sits
## in a natural dip instead of on a stamped disc.
func _generate_ponds() -> void:
	ponds.clear()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value + 991
	var attempts := 0

	while ponds.size() < pond_count and attempts < 1400:
		attempts += 1
		var p := Vector2(
			rng.randf_range(-HALF_SIZE * 0.86, HALF_SIZE * 0.86),
			rng.randf_range(-HALF_SIZE * 0.86, HALF_SIZE * 0.86))
		var h := _raw_height(p.x, p.y)
		if h < 10.0 or h > 230.0:
			continue

		var r := rng.randf_range(13.0, 44.0)

		# Must be a hollow: the surrounding ring has to sit higher.
		var ring := 0.0
		for k in range(8):
			var a := float(k) / 8.0 * TAU
			ring += _raw_height(p.x + cos(a) * r * 1.75, p.y + sin(a) * r * 1.75)
		ring /= 8.0
		if ring - h < 1.1:
			continue

		# Keep clear of rivers, lakes and other ponds.
		var crowded := false
		for river in rivers:
			for node in river:
				if (node.pos as Vector2).distance_to(p) < 95.0:
					crowded = true
					break
			if crowded:
				break
		if crowded:
			continue
		for lake in lakes:
			if (lake.center as Vector2).distance_to(p) < float(lake.radius) + 130.0:
				crowded = true
				break
		if crowded:
			continue
		for other in ponds:
			if (other.center as Vector2).distance_to(p) < 170.0:
				crowded = true
				break
		if crowded:
			continue

		ponds.append({
			"center": p,
			"radius": r,
			"level": h + 0.85,
			"phase": rng.randf() * TAU,
		})


# ---------------------------------------------------------------------------
# Carve field
# ---------------------------------------------------------------------------

func _splat_carve_field() -> void:
	var n := CARVE_RES
	_carve_h.resize(n * n)
	_carve_w.resize(n * n)
	_carve_s.resize(n * n)
	_carve_h.fill(1.0e9)
	_carve_w.fill(0.0)
	_carve_s.fill(-10000.0)

	for river in rivers:
		for node in river:
			_splat_river_node(node)

	for lake in lakes:
		_splat_lake(lake, lake_depth)
	for pond in ponds:
		_splat_lake(pond, pond_depth)

	_carve_ready = true


func _splat_river_node(node: Dictionary) -> void:
	var n := CARVE_RES
	var p: Vector2 = node.pos
	# Carve a little below the bed so the water surface always has depth and
	# never floats above the ground it sits in.
	var bed: float = float(node.bed) - 0.55
	var w: float = node.width
	var outer: float = w * 1.75
	var inner: float = w * 0.55
	var cells := int(ceil(outer / CARVE_CELL)) + 1
	var cx := int(floor((p.x + HALF_SIZE) / CARVE_CELL))
	var cz := int(floor((p.y + HALF_SIZE) / CARVE_CELL))

	for j in range(cz - cells, cz + cells + 1):
		if j < 0 or j >= n:
			continue
		var wz := -HALF_SIZE + (float(j) + 0.5) * CARVE_CELL
		for i in range(cx - cells, cx + cells + 1):
			if i < 0 or i >= n:
				continue
			var wx := -HALF_SIZE + (float(i) + 0.5) * CARVE_CELL
			var d := Vector2(wx - p.x, wz - p.y).length()
			if d >= outer:
				continue
			var t := clampf((d - inner) / maxf(outer - inner, 0.01), 0.0, 1.0)
			t = t * t * (3.0 - 2.0 * t)
			var weight := 1.0 - t
			var idx := j * n + i
			if bed < _carve_h[idx]:
				_carve_h[idx] = bed
			if weight > _carve_w[idx]:
				_carve_w[idx] = weight
				_carve_s[idx] = float(node.bed) + 0.55


func _splat_lake(lake: Dictionary, depth: float) -> void:
	var n := CARVE_RES
	var c: Vector2 = lake.center
	var radius: float = lake.radius * 1.28
	var level: float = lake.level
	var outer := radius * 1.4
	var cells := int(ceil(outer / CARVE_CELL)) + 1
	var cx := int(floor((c.x + HALF_SIZE) / CARVE_CELL))
	var cz := int(floor((c.y + HALF_SIZE) / CARVE_CELL))

	for j in range(cz - cells, cz + cells + 1):
		if j < 0 or j >= n:
			continue
		var wz := -HALF_SIZE + (float(j) + 0.5) * CARVE_CELL
		for i in range(cx - cells, cx + cells + 1):
			if i < 0 or i >= n:
				continue
			var wx := -HALF_SIZE + (float(i) + 0.5) * CARVE_CELL
			var dx := wx - c.x
			var dz := wz - c.y
			var d := Vector2(dx, dz).length()
			if d >= outer:
				continue
			var r_eff := lake_radius_at(lake, atan2(dz, dx))
			if r_eff < 1.0:
				continue
			var norm := clampf(d / r_eff, 0.0, 1.0)
			var bowl := level - depth * (1.0 - norm * norm)
			var t := smoothstep(1.0, 1.4, d / r_eff)
			var weight := 1.0 - t
			var idx := j * n + i
			if bowl < _carve_h[idx]:
				_carve_h[idx] = bowl
			if weight > _carve_w[idx]:
				_carve_w[idx] = weight
				# Matches the lake mesh height in terraced_water.gd.
				_carve_s[idx] = level + 0.275


## Bilinear fetch of the carve field. Returns (carved_height, weight).
func _sample_carve(x: float, z: float) -> Vector2:
	var fx := (x + HALF_SIZE) / CARVE_CELL - 0.5
	var fz := (z + HALF_SIZE) / CARVE_CELL - 0.5
	var i0 := int(floor(fx))
	var j0 := int(floor(fz))
	var tx := fx - float(i0)
	var tz := fz - float(j0)

	var sum_w := 0.0
	var sum_hw := 0.0
	for dj in range(2):
		for di in range(2):
			var i := clampi(i0 + di, 0, CARVE_RES - 1)
			var j := clampi(j0 + dj, 0, CARVE_RES - 1)
			var idx := j * CARVE_RES + i
			var w := _carve_w[idx]
			if w <= 0.0:
				continue
			var bil := (tx if di == 1 else 1.0 - tx) * (tz if dj == 1 else 1.0 - tz)
			var ww := w * bil
			sum_w += ww
			sum_hw += _carve_h[idx] * ww

	if sum_w <= 0.0001:
		return Vector2(0.0, 0.0)
	return Vector2(sum_hw / sum_w, clampf(sum_w, 0.0, 1.0))
