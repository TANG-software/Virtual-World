class_name TerrainGenerator
extends RefCounted
## Procedural height field generator.
##
## Everything the world is made of comes from here:
##   • plains / basins   — low frequency continental noise
##   • mountain ranges   — masked ridged multifractal noise (sharp peaks)
##   • plateaus & mesas  — terraced noise: flat tops, cliff edges
##   • rivers            — meandering carved channels down to the water table
##
## An instance owns its own FastNoiseLite objects, so one instance per worker
## thread is completely safe. Height queries are pure functions of (x, z),
## which means chunk seams match perfectly and the player can be grounded
## analytically without any collision mesh.

var params: TerrainParams

var _n_continent: FastNoiseLite
var _n_hills: FastNoiseLite
var _n_detail: FastNoiseLite
var _n_mountain_mask: FastNoiseLite
var _n_ridge: FastNoiseLite
var _n_ridge2: FastNoiseLite
var _n_plateau_mask: FastNoiseLite
var _n_plateau: FastNoiseLite
var _n_river: FastNoiseLite
var _n_river2: FastNoiseLite
var _n_forest: FastNoiseLite
var _n_rock: FastNoiseLite
var _n_lake: FastNoiseLite


func setup(p: TerrainParams) -> void:
	params = p
	var s := p.world_seed
	# x, z are in metres; frequency is per metre.
	# Amplitude x frequency is the slope budget: keeping it low for the fine
	# octaves is what stops the ground from turning into a field of spikes.
	_n_continent = _noise(s + 1, 0.0011, 3, 0.50)
	_n_hills = _noise(s + 2, 0.0055, 3, 0.45)
	_n_detail = _noise(s + 3, 0.028, 2, 0.50)
	_n_mountain_mask = _noise(s + 4, 0.00055, 2, 0.50)
	_n_ridge = _noise(s + 5, 0.0019, 3, 0.42)
	_n_ridge2 = _noise(s + 6, 0.0060, 2, 0.40)
	_n_plateau_mask = _noise(s + 7, 0.0009, 2, 0.50)
	_n_plateau = _noise(s + 8, 0.0030, 2, 0.50)
	_n_river = _noise(s + 9, 0.0021, 2, 0.50, 0.55)
	_n_river2 = _noise(s + 10, 0.0062, 2, 0.50, 0.35)
	_n_forest = _noise(s + 11, 0.0055, 3, 0.55)
	_n_rock = _noise(s + 12, 0.02, 2, 0.50)
	_n_lake = _noise(s + 13, 0.0013, 2, 0.50)


func _noise(seed_value: int, frequency: float, octaves: int, gain: float, warp := 0.0) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.seed = seed_value
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = frequency
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = octaves
	n.fractal_lacunarity = 2.02
	n.fractal_gain = gain
	if warp > 0.0:
		n.domain_warp_enabled = true
		n.domain_warp_type = FastNoiseLite.DOMAIN_WARP_SIMPLEX
		n.domain_warp_amplitude = warp * 220.0
		n.domain_warp_frequency = frequency * 0.65
		n.domain_warp_fractal_octaves = 2
	return n


# ── Height field ────────────────────────────────────────────────────────────

## World height in metres at a world-space (x, z).
func sample_height(x: float, z: float) -> float:
	var p := params

	# 1 ── Continental base: broad rolling land, plains and shallow basins.
	var base: float = _n_continent.get_noise_2d(x, z) * 34.0 + 10.0

	# 2 ── Rolling hills and fine ground detail.
	var hills: float = _n_hills.get_noise_2d(x, z) * 8.0
	var fine: float = _n_detail.get_noise_2d(x, z) * 1.1
	var h: float = base + hills + fine

	# 3 ── Mountain ranges. A large-scale mask decides where a range lives,
	#      ridged noise gives it sharp crests and deep cirques.
	var mmask: float = smoothstep(0.34, 0.82, _n_mountain_mask.get_noise_2d(x, z) * 0.5 + 0.5)
	if mmask > 0.001:
		var r1: float = 1.0 - absf(_n_ridge.get_noise_2d(x, z))
		r1 = pow(clampf(r1, 0.0, 1.0), 1.7)
		var r2: float = 1.0 - absf(_n_ridge2.get_noise_2d(x * 1.7, z * 1.7))
		r2 = pow(clampf(r2, 0.0, 1.0), 2.2)
		h += (r1 * 0.88 + r2 * 0.16) * p.mountain_height * mmask
		# Craggy spur detail, only inside a range.
		h += _n_detail.get_noise_2d(x * 1.8, z * 1.8) * 2.2 * mmask

	# 4 ── Plateaus and mesas: terraced heights give flat tops with cliff edges.
	var pmask: float = smoothstep(0.38, 0.74, _n_plateau_mask.get_noise_2d(x, z) * 0.5 + 0.5)
	pmask *= (1.0 - mmask) * 0.9
	if pmask > 0.001:
		var src: float = base * 1.1 + hills * 0.55 + _n_plateau.get_noise_2d(x, z) * 18.0 + 42.0
		var stepped: float = _terrace(src, p.plateau_step)
		h = lerpf(h, stepped, pmask)

	# 5 ── Rivers. abs() of warped noise is near zero along meandering lines,
	#      so carving towards the water table cuts a channel exactly there.
	var river: float = absf(_n_river.get_noise_2d(x, z))
	var channel: float = 1.0 - smoothstep(0.0, p.river_width, river)
	channel = pow(channel, 1.5)
	var trib: float = absf(_n_river2.get_noise_2d(x, z))
	var trib_channel: float = (1.0 - smoothstep(0.0, p.river_width * 0.5, trib)) * 0.5
	var carve: float = clampf(maxf(channel, trib_channel), 0.0, 1.0)
	# Rivers do not cut through high peaks — they become valleys below ~120 m.
	carve *= 1.0 - smoothstep(90.0, 210.0, h)
	var bed: float = TerrainParams.SEA_LEVEL - 7.0
	if carve > 0.001 and h > bed:
		h = lerpf(h, bed, carve * 0.95)

	# 6 ── Lakes: broad shallow basins in the lowlands. The same water plane
	#      fills them, so they need no extra geometry at all.
	var lake: float = smoothstep(0.58, 0.84, _n_lake.get_noise_2d(x, z) * 0.5 + 0.5)
	if lake > 0.001 and h < TerrainParams.SEA_LEVEL + 22.0 and h > bed:
		h = lerpf(h, TerrainParams.SEA_LEVEL - 3.0, lake * 0.92)

	# 7 ── Soft sea floor so the ocean has a real bottom.
	var floor_y: float = TerrainParams.SEA_LEVEL - 26.0
	if h < floor_y:
		h = floor_y + (h - floor_y) * 0.35

	return h


## Flat top over most of each step, steep cliff over the rest.
func _terrace(v: float, step: float) -> float:
	var k: float = v / step
	var f: float = floorf(k)
	var t: float = k - f
	t = smoothstep(0.55, 1.0, t)
	return (f + t) * step


## Surface normal from finite differences of the height field.
func sample_normal(x: float, z: float, d := 1.5) -> Vector3:
	var hl := sample_height(x - d, z)
	var hr := sample_height(x + d, z)
	var hb := sample_height(x, z - d)
	var hf := sample_height(x, z + d)
	return Vector3(hl - hr, 2.0 * d, hb - hf).normalized()


## Steepness 0 (flat) .. 1 (vertical).
func sample_slope(x: float, z: float) -> float:
	return 1.0 - clampf(sample_normal(x, z).y, 0.0, 1.0)


## Distance (noise space) to the nearest river centre line — used to keep
## props out of the water.
func river_distance(x: float, z: float) -> float:
	return absf(_n_river.get_noise_2d(x, z))


# ── Chunk data (runs on a worker thread) ────────────────────────────────────

## Builds every vertex array plus the scattered props for one chunk.
## Returns a Dictionary of Packed arrays — no scene-tree objects are touched
## here, which is what makes it safe to run off the main thread.
func build_chunk_data(cx: int, cz: int) -> Dictionary:
	var res: int = params.resolution
	var spacing: float = params.spacing()
	var origin_x: float = float(cx) * TerrainParams.CHUNK_SIZE
	var origin_z: float = float(cz) * TerrainParams.CHUNK_SIZE

	# Sample with a one-vertex ring around the chunk so normals are continuous
	# across chunk borders (no visible lighting seams).
	var n: int = res + 2
	var heights := PackedFloat32Array()
	heights.resize(n * n)
	var min_h := INF
	var max_h := -INF
	for j in range(n):
		var wz: float = origin_z + float(j - 1) * spacing
		var row: int = j * n
		for i in range(n):
			var wx: float = origin_x + float(i - 1) * spacing
			var h: float = sample_height(wx, wz)
			heights[row + i] = h
			if j > 0 and j <= res and i > 0 and i <= res:
				min_h = minf(min_h, h)
				max_h = maxf(max_h, h)

	var count: int = res * res
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	verts.resize(count)
	normals.resize(count)
	uvs.resize(count)

	var inv_span: float = 1.0 / (TerrainParams.CHUNK_SIZE * 4.0)
	for j in range(res):
		var row: int = j * res
		var hrow: int = (j + 1) * n
		for i in range(res):
			var idx: int = row + i
			var h: float = heights[hrow + i + 1]
			var wx: float = origin_x + float(i) * spacing
			var wz: float = origin_z + float(j) * spacing
			verts[idx] = Vector3(float(i) * spacing, h, float(j) * spacing)
			var hl: float = heights[hrow + i]
			var hr: float = heights[hrow + i + 2]
			var hb: float = heights[hrow - n + i + 1]
			var hf: float = heights[hrow + n + i + 1]
			normals[idx] = Vector3(hl - hr, 2.0 * spacing, hb - hf).normalized()
			# Large world-space UVs keep detail noise seamless between chunks.
			uvs[idx] = Vector2(wx, wz) * inv_span

	# Indices — two triangles per quad.
	var quads: int = res - 1
	var indices := PackedInt32Array()
	indices.resize(quads * quads * 6)
	var w: int = 0
	for j in range(quads):
		for i in range(quads):
			var a: int = j * res + i
			var b: int = a + 1
			var c: int = a + res + 1
			var d: int = a + res
			indices[w] = a
			indices[w + 1] = b
			indices[w + 2] = c
			indices[w + 3] = a
			indices[w + 4] = c
			indices[w + 5] = d
			w += 6

	var props: Dictionary = _scatter_props(cx, cz, heights, res, spacing, origin_x, origin_z)

	return {
		"verts": verts,
		"normals": normals,
		"uvs": uvs,
		"indices": indices,
		"heights": heights,
		"min_height": min_h,
		"max_height": max_h,
		"trees": props["trees"],
		"rocks": props["rocks"],
	}


# ── Prop scattering ─────────────────────────────────────────────────────────

func _scatter_props(cx: int, cz: int, heights: PackedFloat32Array, res: int,
		spacing: float, origin_x: float, origin_z: float) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(params.world_seed) + cx * 73856093 + cz * 19349663

	var trees: Array = []
	var rocks: Array = []
	var n: int = res + 2
	var density: float = params.tree_density

	# Trees: clustered by a forest mask, kept off cliffs, peaks, beaches, rivers.
	var tree_attempts: int = int(150.0 * density)
	for _i in range(tree_attempts):
		var lx: float = rng.randf() * TerrainParams.CHUNK_SIZE
		var lz: float = rng.randf() * TerrainParams.CHUNK_SIZE
		var gi: int = clampi(int(lx / spacing), 0, res - 1)
		var gj: int = clampi(int(lz / spacing), 0, res - 1)
		var hi: int = (gj + 1) * n + (gi + 1)
		var h: float = heights[hi]
		if h < TerrainParams.SEA_LEVEL + 2.0 or h > 155.0:
			continue
		var dhx: float = heights[hi + 2] - heights[hi - 2]
		var dhz: float = heights[hi + 2 * n] - heights[hi - 2 * n]
		var slope: float = sqrt(dhx * dhx + dhz * dhz) / (4.0 * spacing)
		if slope > 0.62:
			continue
		var wx: float = origin_x + lx
		var wz: float = origin_z + lz
		if river_distance(wx, wz) < params.river_width * 2.2:
			continue
		# Forest mask: dense groves, open meadows between them.
		var forest: float = _n_forest.get_noise_2d(wx, wz) * 0.5 + 0.5
		if rng.randf() > forest * 1.55:
			continue
		var scale: float = rng.randf_range(0.7, 1.5)
		var basis := Basis()
		basis = basis.rotated(Vector3.UP, rng.randf() * TAU)
		basis = basis.scaled(Vector3(scale, scale * rng.randf_range(0.9, 1.25), scale))
		var pos := Vector3(wx, h - 0.25, wz)
		trees.append({
			"transform": Transform3D(basis, pos),
			"color": _tree_tint(rng, h),
		})

	# Rocks: prefer steeper, higher, rockier ground.
	var rock_attempts: int = int(34.0 * density)
	for _i in range(rock_attempts):
		var lx: float = rng.randf() * TerrainParams.CHUNK_SIZE
		var lz: float = rng.randf() * TerrainParams.CHUNK_SIZE
		var gi: int = clampi(int(lx / spacing), 0, res - 1)
		var gj: int = clampi(int(lz / spacing), 0, res - 1)
		var hi: int = (gj + 1) * n + (gi + 1)
		var h: float = heights[hi]
		if h < TerrainParams.SEA_LEVEL - 2.0:
			continue
		var dhx: float = heights[hi + 2] - heights[hi - 2]
		var dhz: float = heights[hi + 2 * n] - heights[hi - 2 * n]
		var slope: float = sqrt(dhx * dhx + dhz * dhz) / (4.0 * spacing)
		if slope < 0.18 and rng.randf() > 0.25:
			continue
		var wx: float = origin_x + lx
		var wz: float = origin_z + lz
		if river_distance(wx, wz) < params.river_width * 1.6:
			continue
		var s: float = rng.randf_range(0.6, 2.6)
		var basis := Basis()
		basis = basis.rotated(Vector3.UP, rng.randf() * TAU)
		basis = basis.scaled(Vector3(s * rng.randf_range(0.8, 1.4), s * rng.randf_range(0.5, 1.0), s * rng.randf_range(0.8, 1.4)))
		rocks.append({
			"transform": Transform3D(basis, Vector3(wx, h - s * 0.35, wz)),
			"color": Color(1, 1, 1).lerp(Color(0.82, 0.80, 0.76), rng.randf()),
		})

	return {"trees": trees, "rocks": rocks}


func _tree_tint(rng: RandomNumberGenerator, h: float) -> Color:
	# Cooler, darker greens in the lowlands; drier olive tones higher up.
	var t: float = clampf((h - TerrainParams.SEA_LEVEL) / 130.0, 0.0, 1.0)
	var low := Color(0.16, 0.34, 0.16).lerp(Color(0.26, 0.45, 0.20), rng.randf())
	var high := Color(0.36, 0.42, 0.22).lerp(Color(0.46, 0.44, 0.26), rng.randf())
	return low.lerp(high, t)
