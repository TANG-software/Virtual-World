class_name TerrainGenerator
extends RefCounted
## Procedural height field and scatter for World A.
##
## The world is a temperate river valley: rolling forested hills, a meandering
## river with gravel bars, occasional rock outcrops and open meadows. Heights,
## ground cover and species choice are all pure functions of (x, z) and the
## seed, so chunk seams match exactly and the player can be grounded
## analytically without a collision mesh.
##
## An instance owns its own FastNoiseLite objects, so one instance per worker
## thread is completely safe.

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
var _n_meadow: FastNoiseLite
var _n_rock: FastNoiseLite
var _n_lake: FastNoiseLite
var _n_pond: FastNoiseLite


func setup(p: TerrainParams) -> void:
	params = p
	var s := p.world_seed
	# Amplitude x frequency is the slope budget: keeping it low for the fine
	# octaves is what stops the ground from turning into a field of spikes.
	_n_continent = _noise(s + 1, 0.0013, 3, 0.50)
	_n_hills = _noise(s + 2, 0.0062, 3, 0.45)
	_n_detail = _noise(s + 3, 0.030, 2, 0.50)
	_n_mountain_mask = _noise(s + 4, 0.00060, 2, 0.50)
	_n_ridge = _noise(s + 5, 0.0021, 3, 0.42)
	_n_ridge2 = _noise(s + 6, 0.0065, 2, 0.40)
	_n_plateau_mask = _noise(s + 7, 0.0010, 2, 0.50)
	_n_plateau = _noise(s + 8, 0.0032, 2, 0.50)
	_n_river = _noise(s + 9, 0.0019, 2, 0.50, 0.60)
	_n_river2 = _noise(s + 10, 0.0058, 2, 0.50, 0.35)
	_n_forest = _noise(s + 11, 0.0042, 3, 0.55)
	_n_meadow = _noise(s + 12, 0.0030, 2, 0.50)
	_n_rock = _noise(s + 13, 0.018, 2, 0.50)
	_n_lake = _noise(s + 14, 0.0013, 2, 0.50)
	_n_pond = _noise(s + 15, 0.0075, 2, 0.50)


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
	var base: float = _n_continent.get_noise_2d(x, z) * 34.0 + 21.0

	# 2 ── Rolling hills and fine ground detail.
	var hills: float = _n_hills.get_noise_2d(x, z) * 7.5
	var fine: float = _n_detail.get_noise_2d(x, z) * 1.2
	var h: float = base + hills + fine

	# 3 ── Mountain ranges. A large-scale mask decides where a range lives,
	#      ridged noise gives it sharp crests and deep cirques.
	var mmask: float = smoothstep(0.40, 0.86, _n_mountain_mask.get_noise_2d(x, z) * 0.5 + 0.5)
	if mmask > 0.001:
		var r1: float = 1.0 - absf(_n_ridge.get_noise_2d(x, z))
		r1 = pow(clampf(r1, 0.0, 1.0), 1.7)
		var r2: float = 1.0 - absf(_n_ridge2.get_noise_2d(x * 1.7, z * 1.7))
		r2 = pow(clampf(r2, 0.0, 1.0), 2.2)
		h += (r1 * 0.88 + r2 * 0.16) * p.mountain_height * mmask
		h += _n_detail.get_noise_2d(x * 1.8, z * 1.8) * 2.2 * mmask

	# 4 ── Plateaus and mesas: terraced heights give flat tops with cliff edges.
	# Plateaus are a rare landform: only the strongest part of the mask gets
	# one, otherwise the whole map turns into a staircase of cliffs.
	var pmask: float = smoothstep(0.66, 0.90, _n_plateau_mask.get_noise_2d(x, z) * 0.5 + 0.5)
	pmask *= (1.0 - mmask) * 0.8
	if pmask > 0.001:
		var src: float = base * 1.1 + hills * 0.55 + _n_plateau.get_noise_2d(x, z) * 16.0 + 38.0
		var stepped: float = _terrace(src, p.plateau_step)
		h = lerpf(h, stepped, pmask)

	# 5 ── River: a flat floodplain shelf (the gravel bars) with the channel
	#      cut into it. The shelf is what makes a river read as a river rather
	#      than a crack in the ground.
	var river_d: float = absf(_n_river.get_noise_2d(x, z))
	var width: float = p.river_width
	if h < TerrainParams.SEA_LEVEL + 34.0:
		# Wide and smooth: the banks fall away over tens of metres, which is
		# what gives the valley floor its gravel bars and gentle slopes.
		var flood: float = 1.0 - smoothstep(width * 1.0, width * 5.5, river_d)
		if flood > 0.001:
			h = lerpf(h, TerrainParams.SEA_LEVEL + 1.2, flood * 0.88)
		var trib_d: float = absf(_n_river2.get_noise_2d(x, z))
		var trib: float = (1.0 - smoothstep(width * 0.8, width * 5.0, trib_d)) * 0.6
		if trib > 0.001:
			h = lerpf(h, TerrainParams.SEA_LEVEL + 1.8, trib * 0.75)

	# 5b ── The channel itself, cut below the water line.
	var channel: float = 1.0 - smoothstep(0.0, width, river_d)
	channel = pow(channel, 1.25)
	var bed: float = TerrainParams.SEA_LEVEL - 2.6
	if channel > 0.001 and h > bed:
		h = lerpf(h, bed, channel * 0.97)

	# 6 ── Lakes: broad shallow basins in the lowlands.
	var lake: float = smoothstep(0.60, 0.86, _n_lake.get_noise_2d(x, z) * 0.5 + 0.5)
	if lake > 0.001 and h < TerrainParams.SEA_LEVEL + 20.0 and h > bed:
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


## Distance (noise space) to the nearest river centre line.
func river_distance(x: float, z: float) -> float:
	return absf(_n_river.get_noise_2d(x, z))


## 0..1 — how much this point belongs to the river's gravel floodplain.
func river_factor(x: float, z: float) -> float:
	var d: float = river_distance(x, z)
	var w: float = params.river_width
	return 1.0 - smoothstep(w * 0.9, w * 3.4, d)


## 0..1 — canopy closure. Most of the world is closed forest with clearings.
func forest_density(x: float, z: float) -> float:
	var f: float = _n_forest.get_noise_2d(x, z) * 0.5 + 0.5
	var meadow: float = _n_meadow.get_noise_2d(x, z) * 0.5 + 0.5
	# A meadow mask carves real clearings out of the forest.
	var clearing: float = smoothstep(0.62, 0.82, meadow)
	return clampf(smoothstep(0.26, 0.52, f) * (1.0 - clearing * 0.95), 0.0, 1.0)


## How much of each kind of ground cover belongs at this point.
## Returns (grass, flowers, shrubs, herbs), each 0..1.
## slope is a gradient: 0 flat, 1 = 45 degrees.
func ground_cover(x: float, z: float, h: float, slope: float) -> Vector4:
	if h < TerrainParams.SEA_LEVEL + 0.6:
		return Vector4.ZERO
	var forest: float = forest_density(x, z)
	var meadow: float = 1.0 - forest
	var alt: float = clampf((h - TerrainParams.SEA_LEVEL) / 120.0, 0.0, 1.0)
	var flat: float = 1.0 - smoothstep(0.14, 0.55, slope)

	# Under a closed canopy the ground is ferns and litter, not lawn: less
	# grass, more shade-tolerant herbs and shrubs.
	var grass: float = flat * (1.0 - alt * 0.7) * (0.35 + meadow * 0.65)
	var flowers: float = flat * meadow * (1.0 - alt * 0.8) * 0.95
	var shrubs: float = flat * (0.25 + forest * 0.75) * (1.0 - alt * 0.8)
	var herbs: float = flat * (0.4 + forest * 0.6) * (1.0 - alt * 0.7)
	return Vector4(grass, flowers, shrubs, herbs)


## 0..1 — how much fern cover this point gets (damp, shaded forest floor).
func fern_density(x: float, z: float, h: float, slope: float) -> float:
	if h < TerrainParams.SEA_LEVEL + 1.0:
		return 0.0
	var forest: float = forest_density(x, z)
	var flat: float = 1.0 - smoothstep(0.18, 0.62, slope)
	var alt: float = clampf((h - TerrainParams.SEA_LEVEL) / 110.0, 0.0, 1.0)
	return clampf(flat * (0.15 + forest * 0.95) * (1.0 - alt * 0.85), 0.0, 1.0)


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
	var uv2s := PackedVector2Array()
	verts.resize(count)
	normals.resize(count)
	uvs.resize(count)
	uv2s.resize(count)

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
			# Second channel drives the shader: gravel bars and forest floor.
			uv2s[idx] = Vector2(river_factor(wx, wz), forest_density(wx, wz))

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
		"uv2s": uv2s,
		"indices": indices,
		"heights": heights,
		"min_height": min_h,
		"max_height": max_h,
		"trees": props["trees"],
		"ferns": props["ferns"],
		"bushes": props["bushes"],
		"saplings": props["saplings"],
		"logs": props["logs"],
		"rocks": props["rocks"],
	}


# ── Prop scattering ─────────────────────────────────────────────────────────

func _scatter_props(cx: int, cz: int, heights: PackedFloat32Array, res: int,
		spacing: float, origin_x: float, origin_z: float) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(params.world_seed) + cx * 73856093 + cz * 19349663

	var trees: Array = []
	var ferns: Array = []
	var bushes: Array = []
	var saplings: Array = []
	var logs: Array = []
	var rocks: Array = []
	var n: int = res + 2
	var density: float = params.tree_density
	var scatter: float = params.scatter_density

	# ── Trees: a closed canopy, thinning on cliffs, peaks and river bars.
	var tree_attempts: int = int(700.0 * density)
	for _i in range(tree_attempts):
		var lx: float = rng.randf() * TerrainParams.CHUNK_SIZE
		var lz: float = rng.randf() * TerrainParams.CHUNK_SIZE
		var gi: int = clampi(int(lx / spacing), 0, res - 1)
		var gj: int = clampi(int(lz / spacing), 0, res - 1)
		var hi: int = (gj + 1) * n + (gi + 1)
		var h: float = heights[hi]
		if h < TerrainParams.SEA_LEVEL + 1.0 or h > 150.0:
			continue
		var dhx: float = heights[hi + 2] - heights[hi - 2]
		var dhz: float = heights[hi + 2 * n] - heights[hi - 2 * n]
		var slope: float = sqrt(dhx * dhx + dhz * dhz) / (4.0 * spacing)
		# Trees hold on to steep hillsides; only true cliffs stay bare.
		if slope > 1.15:
			continue
		var wx: float = origin_x + lx
		var wz: float = origin_z + lz
		# Keep the channel and its bars clear — that is what makes the river
		# visible from inside the forest.
		if river_distance(wx, wz) < params.river_width * 1.5:
			continue
		var forest: float = forest_density(wx, wz)
		if rng.randf() > forest * 1.25:
			continue
		# Trees thin out towards the tree line.
		if h > 110.0 and rng.randf() < (h - 110.0) / 45.0:
			continue
		var scale: float = rng.randf_range(0.78, 1.35)
		var basis := Basis()
		basis = basis.rotated(Vector3.UP, rng.randf() * TAU)
		basis = basis.scaled(Vector3(scale, scale * rng.randf_range(0.92, 1.18), scale))
		trees.append({
			"transform": Transform3D(basis, Vector3(wx, h - 0.2, wz)),
			"species": _pick_species(rng, h, forest),
		})

	# ── Ferns: the signature understory of this forest.
	var fern_attempts: int = int(340.0 * scatter)
	for _i in range(fern_attempts):
		var lx: float = rng.randf() * TerrainParams.CHUNK_SIZE
		var lz: float = rng.randf() * TerrainParams.CHUNK_SIZE
		var gi: int = clampi(int(lx / spacing), 0, res - 1)
		var gj: int = clampi(int(lz / spacing), 0, res - 1)
		var hi: int = (gj + 1) * n + (gi + 1)
		var h: float = heights[hi]
		if h < TerrainParams.SEA_LEVEL + 1.2 or h > 120.0:
			continue
		var dhx: float = heights[hi + 2] - heights[hi - 2]
		var dhz: float = heights[hi + 2 * n] - heights[hi - 2 * n]
		var slope: float = sqrt(dhx * dhx + dhz * dhz) / (4.0 * spacing)
		# Trees hold on to steep hillsides; only true cliffs stay bare.
		if slope > 1.15:
			continue
		var wx: float = origin_x + lx
		var wz: float = origin_z + lz
		if rng.randf() > fern_density(wx, wz, h, slope) * 1.15:
			continue
		var s: float = rng.randf_range(0.65, 1.45)
		var basis := Basis()
		basis = basis.rotated(Vector3.UP, rng.randf() * TAU)
		basis = basis.scaled(Vector3(s, s * rng.randf_range(0.85, 1.25), s))
		ferns.append({"transform": Transform3D(basis, Vector3(wx, h - 0.05, wz))})

	# ── Bushes and saplings: the mid layer between ferns and trees.
	var bush_attempts: int = int(110.0 * scatter)
	for _i in range(bush_attempts):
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
		if slope > 0.6:
			continue
		var wx: float = origin_x + lx
		var wz: float = origin_z + lz
		var cover: Vector4 = ground_cover(wx, wz, h, slope)
		if rng.randf() > cover.z * 0.85 + 0.03:
			continue
		var s: float = rng.randf_range(0.6, 1.6)
		var basis := Basis()
		basis = basis.rotated(Vector3.UP, rng.randf() * TAU)
		basis = basis.scaled(Vector3(s, s * rng.randf_range(0.8, 1.3), s))
		if rng.randf() < 0.3:
			saplings.append({"transform": Transform3D(basis, Vector3(wx, h - 0.05, wz))})
		else:
			bushes.append({"transform": Transform3D(basis, Vector3(wx, h - 0.1, wz))})

	# ── Fallen logs: rare, on the flat forest floor.
	var log_attempts: int = int(16.0 * scatter)
	for _i in range(log_attempts):
		var lx: float = rng.randf() * TerrainParams.CHUNK_SIZE
		var lz: float = rng.randf() * TerrainParams.CHUNK_SIZE
		var gi: int = clampi(int(lx / spacing), 0, res - 1)
		var gj: int = clampi(int(lz / spacing), 0, res - 1)
		var hi: int = (gj + 1) * n + (gi + 1)
		var h: float = heights[hi]
		if h < TerrainParams.SEA_LEVEL + 2.0 or h > 90.0:
			continue
		var dhx: float = heights[hi + 2] - heights[hi - 2]
		var dhz: float = heights[hi + 2 * n] - heights[hi - 2 * n]
		var slope: float = sqrt(dhx * dhx + dhz * dhz) / (4.0 * spacing)
		if slope > 0.35:
			continue
		var wx: float = origin_x + lx
		var wz: float = origin_z + lz
		if rng.randf() > 0.45:
			continue
		var s: float = rng.randf_range(0.7, 1.3)
		var basis := Basis()
		basis = basis.rotated(Vector3.UP, rng.randf() * TAU)
		basis = basis.scaled(Vector3(s, s, s))
		logs.append({"transform": Transform3D(basis, Vector3(wx, h - 0.05, wz))})

	# ── Rocks and boulders: banks, slopes and outcrops.
	var rock_attempts: int = int(55.0 * scatter)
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
		var wx: float = origin_x + lx
		var wz: float = origin_z + lz
		var near_river: bool = river_distance(wx, wz) < params.river_width * 4.0
		if not near_river and slope < 0.2 and rng.randf() > 0.3:
			continue
		var s: float = rng.randf_range(0.35, 2.2) * (0.6 if near_river else 1.0)
		var basis := Basis()
		basis = basis.rotated(Vector3.UP, rng.randf() * TAU)
		basis = basis.scaled(Vector3(s * rng.randf_range(0.8, 1.4), s * rng.randf_range(0.45, 0.95), s * rng.randf_range(0.8, 1.4)))
		rocks.append({"transform": Transform3D(basis, Vector3(wx, h - s * 0.3, wz))})

	return {
		"trees": trees,
		"ferns": ferns,
		"bushes": bushes,
		"saplings": saplings,
		"logs": logs,
		"rocks": rocks,
	}


## Spruce and pine dominate the hills, birch fills the damp mid slopes and oak
## takes the richer lowland soil.
func _pick_species(rng: RandomNumberGenerator, h: float, forest: float) -> int:
	var alt: float = clampf((h - TerrainParams.SEA_LEVEL) / 130.0, 0.0, 1.0)
	var conifer: float = clampf(0.30 + alt * 1.1, 0.0, 1.0)
	var r: float = rng.randf()
	if r < conifer * 0.72:
		return 0  # spruce
	if r < conifer * 0.92:
		return 1  # pine
	if r < conifer * 0.92 + (1.0 - conifer) * 0.45:
		return 2  # birch
	return 3      # oak
