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
var _n_pond: FastNoiseLite
var _n_meadow: FastNoiseLite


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
	_n_pond = _noise(s + 14, 0.0075, 2, 0.50)
	_n_meadow = _noise(s + 15, 0.0035, 2, 0.50)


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

	# 6b ── Ponds: small round hollows dotted across the flat lowlands.
	var pond: float = smoothstep(0.60, 0.88, _n_pond.get_noise_2d(x, z) * 0.5 + 0.5)
	if pond > 0.001 and h < TerrainParams.SEA_LEVEL + 12.0 and h > TerrainParams.SEA_LEVEL - 0.5:
		h = lerpf(h, TerrainParams.SEA_LEVEL - 2.2, pond * 0.95)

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
		"shrubs": props["shrubs"],
		"rocks": props["rocks"],
	}


# ── Biome / ground cover ────────────────────────────────────────────────────

## How much of each kind of ground cover belongs at this point.
## Returns (grass, flowers, shrubs, herbs), each 0..1.
## slope is a gradient: 0 flat, 1 = 45 degrees.
func ground_cover(x: float, z: float, h: float, slope: float) -> Vector4:
	if h < TerrainParams.SEA_LEVEL + 0.6:
		return Vector4.ZERO
	var moist: float = _n_forest.get_noise_2d(x, z) * 0.5 + 0.5
	var meadow: float = smoothstep(0.38, 0.66, _n_meadow.get_noise_2d(x, z) * 0.5 + 0.5)
	var alt: float = clampf((h - TerrainParams.SEA_LEVEL) / 120.0, 0.0, 1.0)
	var flat: float = 1.0 - smoothstep(0.12, 0.52, slope)

	var grass: float = flat * (1.0 - alt * 0.72)
	var flowers: float = grass * meadow * (0.55 + moist * 0.45)
	var shrubs: float = flat * smoothstep(0.32, 0.78, moist) * (1.0 - alt * 0.8) * 0.9
	var herbs: float = grass * (0.35 + moist * 0.5)
	return Vector4(grass, flowers, shrubs, herbs)


## Forest density 0..1 at this point (used for tree clustering).
func forest_density(x: float, z: float) -> float:
	return clampf(_n_forest.get_noise_2d(x, z) * 0.5 + 0.5, 0.0, 1.0)


# ── Prop scattering ─────────────────────────────────────────────────────────

func _scatter_props(cx: int, cz: int, heights: PackedFloat32Array, res: int,
		spacing: float, origin_x: float, origin_z: float) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(params.world_seed) + cx * 73856093 + cz * 19349663

	var trees: Array = []
	var shrubs: Array = []
	var rocks: Array = []
	var n: int = res + 2
	var density: float = params.tree_density

	# ── Trees: clustered groves, kept off cliffs, peaks, beaches and rivers.
	var tree_attempts: int = int(430.0 * density)
	for _i in range(tree_attempts):
		var lx: float = rng.randf() * TerrainParams.CHUNK_SIZE
		var lz: float = rng.randf() * TerrainParams.CHUNK_SIZE
		var gi: int = clampi(int(lx / spacing), 0, res - 1)
		var gj: int = clampi(int(lz / spacing), 0, res - 1)
		var hi: int = (gj + 1) * n + (gi + 1)
		var h: float = heights[hi]
		if h < TerrainParams.SEA_LEVEL + 2.0 or h > 158.0:
			continue
		var dhx: float = heights[hi + 2] - heights[hi - 2]
		var dhz: float = heights[hi + 2 * n] - heights[hi - 2 * n]
		var slope: float = sqrt(dhx * dhx + dhz * dhz) / (4.0 * spacing)
		if slope > 0.55:
			continue
		var wx: float = origin_x + lx
		var wz: float = origin_z + lz
		if river_distance(wx, wz) < params.river_width * 2.2:
			continue
		# Forest mask: dense groves, open meadows between them.
		var forest: float = forest_density(wx, wz)
		if rng.randf() > forest * 1.95:
			continue
		# Trees get thinner towards the tree line.
		if h > 120.0 and rng.randf() < (h - 120.0) / 60.0:
			continue
		var scale: float = rng.randf_range(0.75, 1.55)
		var basis := Basis()
		basis = basis.rotated(Vector3.UP, rng.randf() * TAU)
		basis = basis.scaled(Vector3(scale, scale * rng.randf_range(0.92, 1.22), scale))
		trees.append({
			"transform": Transform3D(basis, Vector3(wx, h - 0.25, wz)),
			"species": _pick_species(rng, h, forest),
		})

	# ── Shrubs and bushes: forest edges, meadows, river banks.
	var shrub_attempts: int = int(160.0 * density)
	for _i in range(shrub_attempts):
		var lx: float = rng.randf() * TerrainParams.CHUNK_SIZE
		var lz: float = rng.randf() * TerrainParams.CHUNK_SIZE
		var gi: int = clampi(int(lx / spacing), 0, res - 1)
		var gj: int = clampi(int(lz / spacing), 0, res - 1)
		var hi: int = (gj + 1) * n + (gi + 1)
		var h: float = heights[hi]
		if h < TerrainParams.SEA_LEVEL + 1.0 or h > 130.0:
			continue
		var dhx: float = heights[hi + 2] - heights[hi - 2]
		var dhz: float = heights[hi + 2 * n] - heights[hi - 2 * n]
		var slope: float = sqrt(dhx * dhx + dhz * dhz) / (4.0 * spacing)
		if slope > 0.5:
			continue
		var wx: float = origin_x + lx
		var wz: float = origin_z + lz
		var cover: Vector4 = ground_cover(wx, wz, h, slope)
		if rng.randf() > cover.z * 0.75 + 0.05:
			continue
		var s: float = rng.randf_range(0.55, 1.5)
		var basis := Basis()
		basis = basis.rotated(Vector3.UP, rng.randf() * TAU)
		basis = basis.scaled(Vector3(s, s * rng.randf_range(0.8, 1.25), s))
		shrubs.append({"transform": Transform3D(basis, Vector3(wx, h - 0.12, wz))})

	# ── Rocks: prefer steeper, higher, rockier ground.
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
		rocks.append({"transform": Transform3D(basis, Vector3(wx, h - s * 0.35, wz))})

	return {"trees": trees, "shrubs": shrubs, "rocks": rocks}


## Conifers take over on high, moist ground; birch likes the mid slopes;
## broadleaf trees fill the lowland forests.
func _pick_species(rng: RandomNumberGenerator, h: float, moist: float) -> int:
	var alt: float = clampf((h - TerrainParams.SEA_LEVEL) / 140.0, 0.0, 1.0)
	var conifer: float = clampf(alt * 1.7 + (moist - 0.5) * 0.5, 0.0, 1.0)
	if rng.randf() < conifer * 0.9:
		return 1  # PropLibrary.SPECIES_CONIFER
	if rng.randf() < 0.16 + (1.0 - alt) * 0.12:
		return 2  # PropLibrary.SPECIES_BIRCH
	return 0      # PropLibrary.SPECIES_BROADLEAF
