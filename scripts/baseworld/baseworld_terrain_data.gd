## BaseWorldTerrainData — procedural height field for Virtual World.
##
## Owner: agent-world-base.
##
## A single, engine independent description of the world surface: a regular height
## grid in metres plus the river networks carved into it. Everything else in the
## project (mesh chunks, collision, water, vegetation, spawn points) reads from here,
## so the world is deterministic for a given seed.
##
## The world is one large land mass with three clearly separated regions:
##   * MOUNTAINS — ridged crests inside narrow belts, 150..430 m, snow on top
##   * PLATEAUS  — terraced uplands with flat treads and steep risers, 70..170 m
##   * PLAINS    — gently undulating lowland, 4..30 m, where the rivers run
## plus the sea that surrounds it and the river network that drains it.
class_name BaseWorldTerrainData
extends RefCounted

const WORLD_SIZE := 1536.0      ## metres across
const HM_RES := 769             ## height samples per side (2 m spacing)
const SEA_LEVEL := 0.0
const MAX_HEIGHT := 430.0

var seed_value: int = 0
var size: float = WORLD_SIZE
var res: int = HM_RES
var cell: float = WORLD_SIZE / float(HM_RES - 1)
var half: float = WORLD_SIZE * 0.5

## Flat row-major grid, index = z * res + x. World position of a sample is
## (-half + x * cell, height, -half + z * cell).
var heights := PackedFloat32Array()
## 0..1 river proximity, used by the terrain shader to darken and smooth the banks.
var wetness := PackedFloat32Array()

## Each river: { points: PackedVector3Array (world x, bed height, z),
##               water: PackedFloat32Array (water surface height per point),
##               widths: PackedFloat32Array (channel half width in metres),
##               total_length: float }
var rivers: Array[Dictionary] = []

## Standing water: bowls carved into hollows, each with its own surface height.
## { centre: Vector3 (y = water level), radius: float, water_y: float, depth: float }
var ponds: Array[Dictionary] = []

var min_height: float = 0.0
var max_height: float = 0.0

var _n_continent: FastNoiseLite
var _n_roll: FastNoiseLite
var _n_mountain_mask: FastNoiseLite
var _n_ridge: FastNoiseLite
var _n_ridge_fine: FastNoiseLite
var _n_plateau_mask: FastNoiseLite
var _n_plateau: FastNoiseLite
var _n_detail: FastNoiseLite
var _n_micro: FastNoiseLite
var _n_edge: FastNoiseLite
var _n_river_jitter: FastNoiseLite
var _n_canopy: FastNoiseLite
## Smoothed copy of the height field. Rivers are traced on this so they follow the
## big valley shapes instead of getting caught in every bump of the micro detail.
var _trace_field := PackedFloat32Array()


# ------------------------------------------------------------------ generation

func generate(p_seed: int = 0) -> void:
	seed_value = p_seed
	size = WORLD_SIZE
	res = HM_RES
	cell = size / float(res - 1)
	half = size * 0.5
	_build_noise()
	heights.resize(res * res)
	wetness.resize(res * res)
	wetness.fill(0.0)
	_fill_base_heights()
	_relax_slopes()
	_build_trace_field()
	_carve_rivers()
	_carve_ponds()
	_finalize_stats()


func _build_noise() -> void:
	_n_continent = _make(seed_value + 11, 0.00075, FastNoiseLite.FRACTAL_FBM, 4, 2.0, 0.5)
	_n_roll = _make(seed_value + 23, 0.0038, FastNoiseLite.FRACTAL_FBM, 4, 2.1, 0.5)
	_n_mountain_mask = _make(seed_value + 37, 0.00075, FastNoiseLite.FRACTAL_FBM, 3, 2.0, 0.5)
	_n_ridge = _make(seed_value + 41, 0.00125, FastNoiseLite.FRACTAL_FBM, 4, 2.0, 0.48)
	_n_ridge_fine = _make(seed_value + 43, 0.0085, FastNoiseLite.FRACTAL_FBM, 3, 2.0, 0.5)
	_n_plateau_mask = _make(seed_value + 53, 0.00095, FastNoiseLite.FRACTAL_FBM, 2, 2.0, 0.5)
	_n_plateau = _make(seed_value + 59, 0.0022, FastNoiseLite.FRACTAL_FBM, 3, 2.0, 0.5)
	_n_detail = _make(seed_value + 67, 0.013, FastNoiseLite.FRACTAL_FBM, 4, 2.0, 0.5)
	_n_micro = _make(seed_value + 71, 0.06, FastNoiseLite.FRACTAL_FBM, 3, 2.0, 0.5)
	_n_edge = _make(seed_value + 83, 0.0032, FastNoiseLite.FRACTAL_FBM, 2, 2.0, 0.5)
	_n_river_jitter = _make(seed_value + 97, 0.006, FastNoiseLite.FRACTAL_FBM, 2, 2.0, 0.5)
	# The forest mask. The vegetation scatters from this and the terrain shader paints
	# the forest floor from it, so the dark ground and the trunks always line up.
	_n_canopy = _make(seed_value + 991, 0.0042, FastNoiseLite.FRACTAL_FBM, 3, 2.0, 0.5)


func _make(s: int, freq: float, fractal: int, octaves: int, lacunarity: float, gain: float) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.seed = s
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = freq
	n.fractal_type = fractal
	n.fractal_octaves = octaves
	n.fractal_lacunarity = lacunarity
	n.fractal_gain = gain
	return n


func _fill_base_heights() -> void:
	for zi in res:
		var wz := -half + float(zi) * cell
		for xi in res:
			var wx := -half + float(xi) * cell
			heights[zi * res + xi] = _sample_base_height(wx, wz)


## Caps the steepness of the raw noise field.
##
## Noise on its own produces needles and vertical sheets; real ground holds a talus
## angle. Each pass lowers a sample that sticks up more than MAX_STEP above any
## neighbour, which rounds the crests into believable ridges and keeps the cliff faces
## of the plateaus steep but walkable.
const MAX_STEP := 2.15   ## metres per 2 m cell  (~47 degrees)

func _relax_slopes() -> void:
	var passes := 4
	for pass_i in passes:
		var src := heights.duplicate()
		for zi in range(1, res - 1):
			var row := zi * res
			for xi in range(1, res - 1):
				var i := row + xi
				var h: float = src[i]
				var limit: float = src[i - 1]
				limit = minf(limit, src[i + 1])
				limit = minf(limit, src[i - res])
				limit = minf(limit, src[i + res])
				limit += MAX_STEP
				if h > limit:
					heights[i] = limit


## Two pass box blur (radius 2 samples = 4 m) — cheap and enough to make the
## descent follow valleys rather than noise.
func _build_trace_field() -> void:
	var tmp := PackedFloat32Array()
	tmp.resize(res * res)
	_trace_field.resize(res * res)
	var r := 2
	for zi in res:
		for xi in res:
			var acc := 0.0
			var count := 0
			for k in range(-r, r + 1):
				var gx: int = xi + k
				if gx < 0 or gx >= res:
					continue
				acc += heights[zi * res + gx]
				count += 1
			tmp[zi * res + xi] = acc / float(count)
	for zi in res:
		for xi in res:
			var acc := 0.0
			var count := 0
			for k in range(-r, r + 1):
				var gz: int = zi + k
				if gz < 0 or gz >= res:
					continue
				acc += tmp[gz * res + xi]
				count += 1
			_trace_field[zi * res + xi] = acc / float(count)


func _sample_base_height(wx: float, wz: float) -> float:
	# ---------------------------------------------------------------- region masks
	# Tight thresholds give the regions crisp borders; broad ones give the
	# intermediate "foothill" bands that keep it looking natural.
	var mmask_raw: float = _n_mountain_mask.get_noise_2d(wx, wz)
	var mountain_mask: float = smoothstep(0.10, 0.42, mmask_raw)

	var pmask_raw: float = _n_plateau_mask.get_noise_2d(wx, wz) + 0.22
	var plateau_mask: float = smoothstep(0.10, 0.30, pmask_raw)
	plateau_mask *= 1.0 - smoothstep(0.25, 0.75, mountain_mask)

	var roll: float = _n_roll.get_noise_2d(wx, wz)              # -1..1
	var continent: float = _n_continent.get_noise_2d(wx, wz) * 0.5 + 0.5   # 0..1

	# ---------------------------------------------------------------- plains
	var plains: float = 4.0 + continent * 15.0 + roll * 2.8

	# ---------------------------------------------------------------- plateaus
	# Terraced uplands: a few flat levels joined by steep risers.
	var pn: float = _n_plateau.get_noise_2d(wx, wz) * 0.5 + 0.5
	var stair: float = _terrace(pn, 3.0)
	var plateau: float = 54.0 + stair * 104.0 + roll * 2.0

	# ---------------------------------------------------------------- mountains
	# 1 - |noise| turns smooth noise into sharp crests with valleys between them.
	var r: float = _n_ridge.get_noise_2d(wx, wz)
	var crest: float = pow(clampf(1.0 - absf(r), 0.0, 1.0), 1.35)
	var rfine: float = _n_ridge_fine.get_noise_2d(wx, wz)
	var crest_fine: float = pow(clampf(1.0 - absf(rfine), 0.0, 1.0), 2.0)
	var mountain: float = 92.0 + crest * 128.0 + crest_fine * 34.0 + crest * crest * 62.0

	# ---------------------------------------------------------------- blend
	var h: float = plains
	h = lerp(h, plateau, plateau_mask)
	h = lerp(h, mountain, mountain_mask)

	# ---------------------------------------------------------------- detail
	# Micro relief is weaker on the flat plateaus and strongest in the mountains.
	var detail_amt: float = lerpf(2.4, 0.8, plateau_mask)
	detail_amt = lerpf(detail_amt, 4.2, mountain_mask)
	h += _n_detail.get_noise_2d(wx, wz) * detail_amt
	h += _n_micro.get_noise_2d(wx, wz) * (0.7 + 0.9 * mountain_mask)

	# ---------------------------------------------------------------- coastline
	var d: float = Vector2(wx, wz).length() / half
	var edge_noise: float = _n_edge.get_noise_2d(wx, wz) * 0.11
	var edge: float = 1.0 - smoothstep(0.66, 0.99, d + edge_noise)
	h = lerp(-16.0, h, edge)

	return clampf(h, -40.0, MAX_HEIGHT)


## Flat treads, steep risers. `t` in 0..1, returns a stepped 0..1 value.
func _terrace(t: float, steps: float) -> float:
	var s: float = t * steps
	var i: float = floorf(s)
	var f: float = s - i
	# hold the tread, then rise quickly: this is what reads as a mesa edge
	var softened: float = smoothstep(0.55, 1.0, f)
	return (i + softened) / steps


# ------------------------------------------------------------------ rivers

func _carve_rivers() -> void:
	rivers.clear()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value * 7919 + 13

	# Sources: high ground, spread around the land mass.
	var candidates: Array[Vector2i] = []
	for attempt in 400:
		var angle: float = rng.randf() * TAU
		var radius: float = half * (0.10 + rng.randf() * 0.58)
		var c := world_to_cell(cos(angle) * radius, sin(angle) * radius)
		if c.x <= 2 or c.y <= 2 or c.x >= res - 3 or c.y >= res - 3:
			continue
		if heights[c.y * res + c.x] > 95.0:
			candidates.append(c)
	if candidates.is_empty():
		var best := Vector2i.ZERO
		var best_h := -INF
		for zi in range(4, res - 4, 4):
			for xi in range(4, res - 4, 4):
				var hh: float = heights[zi * res + xi]
				if hh > best_h:
					best_h = hh
					best = Vector2i(xi, zi)
		candidates.append(best)

	_shuffle(candidates, rng)
	var wanted := 7
	var tried := 0
	for start in candidates:
		if rivers.size() >= wanted or tried > 60:
			break
		tried += 1
		var river := _trace_river(start, rng)
		if not river.is_empty() and not _too_close_to_existing(river):
			rivers.append(river)

	_apply_carve(rivers)


## Follow the steepest descent from `start`, with momentum so the channel meanders
## instead of zig-zagging, and a visited set so it can never turn back on itself.
func _trace_river(start: Vector2i, rng: RandomNumberGenerator) -> Dictionary:
	var cells: Array[Vector2i] = []
	var visited := {}
	var cur := start
	var dir := Vector2(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0)).normalized()
	var stall := 0
	var max_steps := 1600

	for step in max_steps:
		var idx := cur.y * res + cur.x
		cells.append(cur)
		visited[idx] = true
		var h_cur: float = _trace_field[idx]

		if h_cur < SEA_LEVEL + 1.2 and step > 30:
			break

		var best_dir := Vector2.ZERO
		var best_score := INF
		var next := cur
		for dz in [-1, 0, 1]:
			for dx in [-1, 0, 1]:
				if dx == 0 and dz == 0:
					continue
				var nx: int = cur.x + int(dx)
				var nz: int = cur.y + int(dz)
				if nx < 1 or nz < 1 or nx >= res - 1 or nz >= res - 1:
					continue
				var nidx := nz * res + nx
				if visited.has(nidx):
					continue
				var nh: float = _trace_field[nidx]
				var ndir := Vector2(dx, dz).normalized()
				# steepest descent, minus a pull to keep the current heading
				var score: float = (nh - h_cur) - ndir.dot(dir) * 0.22
				score += _n_river_jitter.get_noise_2d(float(nx) * 0.4, float(nz) * 0.4) * 0.30
				if score < best_score:
					best_score = score
					best_dir = ndir
					next = Vector2i(nx, nz)

		if best_dir == Vector2.ZERO:
			break
		dir = (dir * 0.6 + best_dir * 0.4).normalized()
		cur = next
		if best_score > -0.05:
			stall += 1
			if stall > 18:
				break   # reached a basin: end the river here (it becomes a pond)
		else:
			stall = 0

	if cells.size() < 55:
		return {}

	# Sample the centre line every ~4 m.
	var step_cells := maxi(1, int(round(4.0 / cell)))
	var pts := PackedVector3Array()
	var raw_length := 0.0
	for i in range(0, cells.size(), step_cells):
		var c: Vector2i = cells[i]
		pts.append(Vector3(
			-half + float(c.x) * cell,
			heights[c.y * res + c.x],
			-half + float(c.y) * cell
		))
	for i in range(1, cells.size()):
		var ddx := float(cells[i].x - cells[i - 1].x)
		var ddz := float(cells[i].y - cells[i - 1].y)
		raw_length += sqrt(ddx * ddx + ddz * ddz) * cell
	if pts.size() < 8:
		return {}

	return {
		"points": pts,
		"widths": PackedFloat32Array(),
		"water": PackedFloat32Array(),
		"total_length": raw_length,
	}


## Array.shuffle() uses the global RNG, which is seeded from the clock — that would
## make the same world seed produce a different world on every run. This shuffle is
## driven by the world's own generator, so a seed is reproducible.
func _shuffle(list: Array, rng: RandomNumberGenerator) -> void:
	for i in range(list.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, i)
		var tmp: Variant = list[i]
		list[i] = list[j]
		list[j] = tmp


## Keeps river networks from merging into one flooded basin: a new channel must stay
## at least MIN_RIVER_GAP metres from every existing channel, except where it meets
## the sea.
const MIN_RIVER_GAP := 34.0

func _too_close_to_existing(river: Dictionary) -> bool:
	var pts: PackedVector3Array = river["points"]
	var step := maxi(1, int(pts.size() / 60))
	for i in range(0, pts.size(), step):
		var p := pts[i]
		if p.y < SEA_LEVEL + 2.0:
			continue
		for other in rivers:
			var opts: PackedVector3Array = other["points"]
			var ostep := maxi(1, int(opts.size() / 80))
			for j in range(0, opts.size(), ostep):
				var q := opts[j]
				if Vector2(p.x - q.x, p.z - q.z).length() < MIN_RIVER_GAP:
					return true
	return false


func _apply_carve(list: Array[Dictionary]) -> void:
	if list.is_empty():
		return

	# 1. stamp a smooth valley for every river, keeping the deepest cut where two meet
	var carve := PackedFloat32Array()
	carve.resize(res * res)

	for river in list:
		var pts: PackedVector3Array = river["points"]
		var n := pts.size()
		var widths := PackedFloat32Array()
		widths.resize(n)
		for i in n:
			var t: float = float(i) / float(n - 1)
			var w := lerpf(6.0, 24.0, float(pow(t, 0.65)))    # rivers widen downstream
			widths[i] = w
			var p := pts[i]
			var depth: float = 2.2 + w * 0.42
			var radius_cells := int(ceil(w * 2.0 / cell))
			var cx := int(round((p.x + half) / cell))
			var cz := int(round((p.z + half) / cell))
			for dz in range(-radius_cells, radius_cells + 1):
				var gz: int = cz + dz
				if gz < 0 or gz >= res:
					continue
				for dx in range(-radius_cells, radius_cells + 1):
					var gx: int = cx + int(dx)
					if gx < 0 or gx >= res:
						continue
					var dist: float = Vector2(dx, dz).length() * cell
					var falloff: float = exp(-pow(dist / (w * 0.9), 2.0))
					falloff += 0.20 * exp(-pow(dist / (w * 2.2), 2.0))
					var amount: float = falloff * depth
					var gi := gz * res + gx
					if amount > carve[gi]:
						carve[gi] = amount
					# damp ground around the channel
					var wet_amt: float = exp(-pow(dist / (w * 1.8), 2.0))
					if wet_amt > wetness[gi]:
						wetness[gi] = wet_amt
		river["widths"] = widths

	for i in carve.size():
		if carve[i] > 0.0:
			heights[i] = maxf(heights[i] - carve[i], -20.0)

	# 2. a river surface must always fall towards its mouth: force a monotonic
	#    profile from source to sea, then guarantee the bed sits under the water.
	for river in list:
		var pts: PackedVector3Array = river["points"]
		var widths: PackedFloat32Array = river["widths"]
		var n := pts.size()
		var water := PackedFloat32Array()
		water.resize(n)
		for i in n:
			var p := pts[i]
			water[i] = sample_height_raw(p.x, p.z) + 1.1
		# smooth the water profile so the ribbon does not step at every sample
		for pass_i in 2:
			for i in range(1, n - 1):
				water[i] = water[i] * 0.6 + (water[i - 1] + water[i + 1]) * 0.2
		for i in n:
			var target_bed: float = water[i] - 1.1
			var p := pts[i]
			var cx := int(round((p.x + half) / cell))
			var cz := int(round((p.z + half) / cell))
			var inner := maxi(1, int(ceil(widths[i] * 0.5 / cell)))
			for dz in range(-inner, inner + 1):
				var gz: int = cz + dz
				if gz < 0 or gz >= res:
					continue
				for dx in range(-inner, inner + 1):
					var gx: int = cx + int(dx)
					if gx < 0 or gx >= res:
						continue
					var gi := gz * res + gx
					heights[gi] = minf(heights[gi], target_bed)
		for i in n:
			var p := pts[i]
			pts[i] = Vector3(p.x, sample_height_raw(p.x, p.z), p.z)
		river["points"] = pts
		river["water"] = water


# ------------------------------------------------------------------ ponds

## Finds hollows in the finished terrain, scoops a bowl in each and gives it a water
## surface. A pond only goes where the ground around it is genuinely higher, so water
## never hangs on a hillside.
func _carve_ponds() -> void:
	ponds.clear()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value * 6151 + 29
	var wanted := 7
	var tries := 0

	while ponds.size() < wanted and tries < 500:
		tries += 1
		var angle: float = rng.randf() * TAU
		var dist: float = half * (0.10 + rng.randf() * 0.66)
		var wx: float = cos(angle) * dist
		var wz: float = sin(angle) * dist
		var h: float = sample_height_raw(wx, wz)
		if h < 3.5 or h > 150.0:
			continue
		# away from the rivers, the sea and the other ponds
		if wetness_at(wx, wz) > 0.04:
			continue
		var too_close := false
		for p in ponds:
			var pc: Vector3 = p["centre"]
			if Vector2(wx - pc.x, wz - pc.z).length() < 110.0:
				too_close = true
				break
		if too_close:
			continue

		# ponds belong on flat ground, otherwise the surface cuts into the bank
		if slope_at(wx, wz) > 0.10:
			continue

		# is this actually a hollow? compare against a ring around it
		var ring_sum := 0.0
		var ring_n := 10
		var ring_r: float = 30.0
		for i in ring_n:
			var a: float = TAU * float(i) / float(ring_n)
			ring_sum += sample_height_raw(wx + cos(a) * ring_r, wz + sin(a) * ring_r)
		var ring_avg: float = ring_sum / float(ring_n)
		if ring_avg < h + 1.6:
			continue

		var pond_r: float = rng.randf_range(16.0, 33.0)
		var depth: float = rng.randf_range(2.2, 5.0)
		var cx := int(round((wx + half) / cell))
		var cz := int(round((wz + half) / cell))
		var reach := int(ceil(pond_r * 1.8 / cell))

		for dz in range(-reach, reach + 1):
			var gz: int = cz + dz
			if gz < 0 or gz >= res:
				continue
			for dx in range(-reach, reach + 1):
				var gx: int = cx + int(dx)
				if gx < 0 or gx >= res:
					continue
				var d: float = Vector2(float(dx), float(dz)).length() * cell
				var falloff: float = exp(-pow(d / pond_r, 2.0))
				if falloff < 0.02:
					continue
				var gi := gz * res + gx
				heights[gi] -= depth * falloff
				# damp margin around the water
				var wet_amt: float = clampf(falloff * 1.4, 0.0, 1.0)
				if wet_amt > wetness[gi]:
					wetness[gi] = wet_amt

		# flatten the floor so the pond is a bowl with a level bottom, then take the
		# water level from the bed that actually exists rather than from a prediction
		var bed: float = sample_height_raw(wx, wz)
		var flat_reach := int(ceil(pond_r * 0.5 / cell))
		for dz2 in range(-flat_reach, flat_reach + 1):
			var gz2: int = cz + dz2
			if gz2 < 0 or gz2 >= res:
				continue
			for dx2 in range(-flat_reach, flat_reach + 1):
				var gx2: int = cx + int(dx2)
				if gx2 < 0 or gx2 >= res:
					continue
				if Vector2(float(dx2), float(dz2)).length() * cell > pond_r * 0.5:
					continue
				var gi2 := gz2 * res + gx2
				heights[gi2] = minf(heights[gi2], bed)

		var water_y: float = bed + depth * 0.52
		ponds.append({
			"centre": Vector3(wx, water_y, wz),
			"radius": pond_r * 0.86,
			"water_y": water_y,
			"depth": depth,
		})


func _finalize_stats() -> void:
	var lo := INF
	var hi := -INF
	for h in heights:
		if h < lo:
			lo = h
		if h > hi:
			hi = h
	min_height = lo
	max_height = hi


# ------------------------------------------------------------------ queries

func world_to_cell(wx: float, wz: float) -> Vector2i:
	return Vector2i(
		clampi(int(round((wx + half) / cell)), 0, res - 1),
		clampi(int(round((wz + half) / cell)), 0, res - 1)
	)


## Nearest sample height (no interpolation). Fast, used during generation.
func sample_height_raw(wx: float, wz: float) -> float:
	var c := world_to_cell(wx, wz)
	return heights[c.y * res + c.x]


## Bilinear height — what the player stands on.
func height_at(wx: float, wz: float) -> float:
	var fx := (wx + half) / cell
	var fz := (wz + half) / cell
	var x0 := clampi(int(floorf(fx)), 0, res - 1)
	var z0 := clampi(int(floorf(fz)), 0, res - 1)
	var x1 := mini(x0 + 1, res - 1)
	var z1 := mini(z0 + 1, res - 1)
	var tx := clampf(fx - float(x0), 0.0, 1.0)
	var tz := clampf(fz - float(z0), 0.0, 1.0)
	var h00: float = heights[z0 * res + x0]
	var h10: float = heights[z0 * res + x1]
	var h01: float = heights[z1 * res + x0]
	var h11: float = heights[z1 * res + x1]
	return lerpf(lerpf(h00, h10, tx), lerpf(h01, h11, tx), tz)


## Raw forest density noise, -1..1. Above ~-0.1 is forest, below is open ground.
func canopy_at(wx: float, wz: float) -> float:
	return _n_canopy.get_noise_2d(wx, wz)


## 0..1 forest cover, for the terrain shader's forest floor.
func canopy_cover_at(wx: float, wz: float) -> float:
	return clampf(canopy_at(wx, wz) * 0.5 + 0.5, 0.0, 1.0)


## Bilinear river wetness, 0..1.
func wetness_at(wx: float, wz: float) -> float:
	var fx := (wx + half) / cell
	var fz := (wz + half) / cell
	var x0 := clampi(int(floorf(fx)), 0, res - 1)
	var z0 := clampi(int(floorf(fz)), 0, res - 1)
	var x1 := mini(x0 + 1, res - 1)
	var z1 := mini(z0 + 1, res - 1)
	var tx := clampf(fx - float(x0), 0.0, 1.0)
	var tz := clampf(fz - float(z0), 0.0, 1.0)
	var w00: float = wetness[z0 * res + x0]
	var w10: float = wetness[z0 * res + x1]
	var w01: float = wetness[z1 * res + x0]
	var w11: float = wetness[z1 * res + x1]
	return lerpf(lerpf(w00, w10, tx), lerpf(w01, w11, tx), tz)


func normal_at(wx: float, wz: float) -> Vector3:
	var e := cell
	var hl := height_at(wx - e, wz)
	var hr := height_at(wx + e, wz)
	var hd := height_at(wx, wz - e)
	var hu := height_at(wx, wz + e)
	return Vector3(hl - hr, 2.0 * e, hd - hu).normalized()


## Cheap slope straight off the height grid — four array reads instead of sixteen.
## Used by the scatterer, which tests hundreds of thousands of candidate positions.
func slope_fast(wx: float, wz: float) -> float:
	var c := world_to_cell(wx, wz)
	if c.x < 1 or c.y < 1 or c.x >= res - 1 or c.y >= res - 1:
		return 0.0
	var i := c.y * res + c.x
	var dx: float = heights[i - 1] - heights[i + 1]
	var dz: float = heights[i - res] - heights[i + res]
	var nx: float = dx / (2.0 * cell)
	var nz: float = dz / (2.0 * cell)
	return clampf(1.0 - 1.0 / sqrt(1.0 + nx * nx + nz * nz), 0.0, 1.0)


## 0 = flat ground, 1 = vertical wall.
func slope_at(wx: float, wz: float) -> float:
	return clampf(1.0 - normal_at(wx, wz).y, 0.0, 1.0)


func is_underwater(wx: float, wz: float) -> bool:
	return water_level_at(wx, wz) > -INF


## Surface height of any standing water at a position: the sea, a pond, or -INF on dry
## land. Rivers are separate — they are ribbons, not a field.
func water_level_at(wx: float, wz: float) -> float:
	if height_at(wx, wz) < SEA_LEVEL:
		return SEA_LEVEL
	for p in ponds:
		var c: Vector3 = p["centre"]
		var r: float = p["radius"]
		if Vector2(wx - c.x, wz - c.z).length() <= r:
			return float(p["water_y"])
	return -INF


## A good place to start the player: dry, fairly flat, in the plains, near the middle.
func find_spawn_point() -> Vector3:
	var best := Vector3(0.0, 0.0, 0.0)
	var best_score := -INF
	for zi in range(int(res * 0.28), int(res * 0.74), 4):
		for xi in range(int(res * 0.28), int(res * 0.74), 4):
			var wx := -half + float(xi) * cell
			var wz := -half + float(zi) * cell
			var h: float = heights[zi * res + xi]
			if h < 5.0 or h > 45.0:
				continue
			var sl := slope_at(wx, wz)
			if sl > 0.12:
				continue
			if wetness_at(wx, wz) > 0.15:
				continue
			if water_level_at(wx, wz) > -INF:
				continue
			var score: float = -Vector2(wx, wz).length() * 0.02 - sl * 30.0
			if score > best_score:
				best_score = score
				best = Vector3(wx, h, wz)
	if best_score == -INF:
		best = Vector3(0.0, height_at(0.0, 0.0), 0.0)
	return best
