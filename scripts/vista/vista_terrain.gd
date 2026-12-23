class_name VistaTerrain
extends Node3D
## Procedural terrain: mountains, plateaus and plains in one continuous
## heightfield, meshed as LOD chunks with skirts, plus a single heightmap
## collider.
##
## Build order (driven by WorldRoot):
##   1. prepare()             configure sizes + noise for the quality tier
##   2. build_heightmap()     fill `hm` with the base landform
##   3. Hydrology.carve()     lowers `hm` along river beds (mutates hm)
##   4. build_meshes()        create LOD chunk meshes
##   5. build_collision()     one HeightMapShape3D for the whole world
##
## `hm` is a square grid of samples, index = z * hm_n + x, spacing `cell`
## metres, centred on the origin. That ordering matches Godot's
## HeightMapShape3D exactly, so the collider needs no remapping.

const CHUNK_SIZE := 160.0

signal chunk_built(index: int, total: int)

var grid: int = 10                 ## chunks per world side
var quads: int = 64                ## LOD0 quads per chunk edge
var lod_count: int = 3
var world_size: float = 1600.0
var half: float = 800.0
var cell: float = 2.5              ## metres between height samples
var hm_n: int = 641                ## samples per side

var hm := PackedFloat32Array()
var min_h: float = 0.0
var max_h: float = 0.0
var snow_line: float = 300.0
var tree_line: float = 240.0

var material: ShaderMaterial
var collision_body: StaticBody3D

var _seed: int = 0
## --- contract for scripts/flora/ (the shared vegetation module) -----------
## FloraSystem reads `world_seed`, `sea_level`, `sample_column()` and
## `get_height()`. These exist so World D can use the shared flora without
## touching the flora module itself.
var world_seed: int = 0
## World D has no ocean, so this sits below the lowest ground: nothing counts
## as "underwater" and the river-bank term does the water gating instead.
var sea_level: float = 0.0
## Set by VistaWorld once hydrology exists, so sample_column() can report how
## wet a spot is without the terrain depending on hydrology.
var water_lookup: VistaHydrology = null
var _noise := {}
var _chunk_root: Node3D
var _built: Array[MeshInstance3D] = []

# ---------------------------------------------------------------- setup -----

func prepare(seed_value: int) -> void:
	_seed = seed_value
	world_seed = seed_value
	var t: Dictionary = VistaSettings.tier()
	grid = int(t["grid"])
	quads = int(t["quads"])
	lod_count = int(t["lods"])
	world_size = float(grid) * CHUNK_SIZE
	half = world_size * 0.5
	cell = CHUNK_SIZE / float(quads)
	hm_n = grid * quads + 1
	_setup_noise()

func _setup_noise() -> void:
	_noise["warp_a"] = _make_noise(11, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 1.0 / 700.0, 2, 0.5, 2.0, false)
	_noise["warp_b"] = _make_noise(29, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 1.0 / 700.0, 2, 0.5, 2.0, false)
	_noise["mask"] = _make_noise(3, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 1.0 / 1150.0, 3, 0.45, 2.1, false)
	_noise["base"] = _make_noise(7, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 1.0 / 430.0, 4, 0.5, 2.0, false)
	_noise["ridge"] = _make_noise(13, FastNoiseLite.TYPE_SIMPLEX, 1.0 / 330.0, 5, 0.5, 2.05, true)
	_noise["mesa"] = _make_noise(19, FastNoiseLite.TYPE_CELLULAR, 1.0 / 620.0, 1, 0.5, 2.0, false)
	_noise["detail"] = _make_noise(23, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 1.0 / 88.0, 3, 0.5, 2.0, false)
	_noise["fine"] = _make_noise(31, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 1.0 / 26.0, 2, 0.5, 2.0, false)
	_noise["forest"] = _make_noise(37, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 1.0 / 240.0, 3, 0.55, 2.0, false)
	(_noise["mesa"] as FastNoiseLite).cellular_return_type = FastNoiseLite.RETURN_DISTANCE
	(_noise["mesa"] as FastNoiseLite).cellular_jitter = 0.85

func _make_noise(sd: int, type: int, freq: float, octaves: int, gain: float, lac: float, ridged: bool) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.noise_type = type
	n.seed = sd + _seed
	n.frequency = freq
	n.fractal_octaves = octaves
	n.fractal_gain = gain
	n.fractal_lacunarity = lac
	n.fractal_type = FastNoiseLite.FRACTAL_RIDGED if ridged else FastNoiseLite.FRACTAL_FBM
	return n

# ------------------------------------------------------------- landform -----

## Height of the pristine landform at a world position (metres).
##
## A single large-scale elevation field decides the region — plains, plateau or
## mountain — and each region gets its own shaping noise. Keeping the regions
## driven by one low-frequency field is what makes whole ranges and whole
## tablelands appear instead of uniformly mottled bumps.
func sample_landform(x: float, z: float) -> float:
	var wa: FastNoiseLite = _noise["warp_a"]
	var wb: FastNoiseLite = _noise["warp_b"]
	var wx: float = x + 105.0 * wa.get_noise_2d(x, z)
	var wz: float = z + 105.0 * wb.get_noise_2d(x, z)

	# 1. Region field: large, contiguous, roughly uniform over 0..1.
	var n_large: float = (_noise["mask"] as FastNoiseLite).get_noise_2d(wx * 0.62, wz * 0.62)
	var base: float = smoothstep(-0.40, 0.40, n_large)
	var plateau_w: float = smoothstep(0.30, 0.58, base)
	var mountain_w: float = smoothstep(0.64, 0.86, base)

	# 2. Per-region shaping.
	var roll: float = (_noise["base"] as FastNoiseLite).get_noise_2d(wx, wz)
	var h_plain: float = 16.0 + roll * 9.5

	var mesa: float = (_noise["mesa"] as FastNoiseLite).get_noise_2d(wx, wz) * 0.5 + 0.5
	var ter: float = terrace(mesa, 5.0, 0.26)
	var h_plateau: float = 92.0 + ter * 122.0 + roll * 6.0

	var ridge: float = (_noise["ridge"] as FastNoiseLite).get_noise_2d(wx, wz) * 0.5 + 0.5
	ridge = pow(clampf(ridge, 0.0, 1.0), 1.45)
	var h_mount: float = 132.0 + ridge * 392.0

	# 3. Blend, mountain last so ranges always sit above their foothills.
	var h: float = lerpf(h_plain, h_plateau, plateau_w)
	h = lerpf(h, h_mount, mountain_w)

	# 4. Detail and gully erosion, strongest on the peaks.
	var detail: float = (_noise["detail"] as FastNoiseLite).get_noise_2d(x, z)
	h += detail * (2.0 + 17.0 * mountain_w)
	var fine: float = (_noise["fine"] as FastNoiseLite).get_noise_2d(x, z)
	h -= absf(fine) * 5.0 * mountain_w
	# Terraced cliffs read better with a hard shoulder at the plateau lip.
	h += (ter - 0.5) * 5.0 * plateau_w * (1.0 - mountain_w)
	return h

## Rounded staircase used for mesas / plateau steps. v and result are 0..1.
static func terrace(v: float, steps: float, sharp: float) -> float:
	var s: float = v * steps
	var f: float = floorf(s)
	var frac: float = s - f
	var e: float = smoothstep(0.5 - sharp, 0.5 + sharp, frac)
	return (f + e) / steps

# ------------------------------------------------------------ heightmap -----

## Builds the base heightmap. `progress` is Callable(float 0..1, String label).
func build_heightmap(progress: Callable) -> void:
	hm.resize(hm_n * hm_n)
	var rows_per_slice: int = maxi(8, hm_n / 24)
	var k: int = 0
	for j in range(hm_n):
		var z: float = -half + float(j) * cell
		for i in range(hm_n):
			hm[k] = sample_landform(-half + float(i) * cell, z)
			k += 1
		if (j % rows_per_slice) == 0:
			progress.call(0.05 + 0.35 * float(j) / float(hm_n), "Sculpting mountains, plateaus and plains")
			await get_tree().process_frame
	_recompute_bounds()
	progress.call(0.40, "Landform complete")

func _recompute_bounds() -> void:
	min_h = INF
	max_h = -INF
	for v in hm:
		if v < min_h:
			min_h = v
		if v > max_h:
			max_h = v
	var span: float = maxf(max_h - min_h, 1.0)
	snow_line = min_h + span * 0.62
	tree_line = min_h + span * 0.40

## Light blur used before tracing rivers so single-cell pits do not trap them.
func smoothed_copy(passes: int = 2) -> PackedFloat32Array:
	var src := hm.duplicate()
	var dst := hm.duplicate()
	for _p in range(passes):
		for j in range(1, hm_n - 1):
			var row: int = j * hm_n
			for i in range(1, hm_n - 1):
				var k: int = row + i
				dst[k] = (src[k] * 4.0 + src[k - 1] + src[k + 1] + src[k - hm_n] + src[k + hm_n]) / 8.0
		var tmp := src
		src = dst
		dst = tmp
	return src

## 0..1 forest coverage used by Vegetation to cluster trees naturally.
func sample_forest_mask(x: float, z: float) -> float:
	var f: float = (_noise["forest"] as FastNoiseLite).get_noise_2d(x, z) * 0.5 + 0.5
	return clampf(smoothstep(0.28, 0.72, f), 0.0, 1.0)

# ------------------------------------------------------------- sampling -----

func height_at(x: float, z: float) -> float:
	var fx: float = (x + half) / cell
	var fz: float = (z + half) / cell
	var i: int = int(floorf(fx))
	var j: int = int(floorf(fz))
	if i < 0 or j < 0 or i >= hm_n - 1 or j >= hm_n - 1:
		i = clampi(i, 0, hm_n - 2)
		j = clampi(j, 0, hm_n - 2)
	var tx: float = clampf(fx - float(i), 0.0, 1.0)
	var tz: float = clampf(fz - float(j), 0.0, 1.0)
	var k: int = j * hm_n + i
	var h00: float = hm[k]
	var h10: float = hm[k + 1]
	var h01: float = hm[k + hm_n]
	var h11: float = hm[k + hm_n + 1]
	return lerpf(lerpf(h00, h10, tx), lerpf(h01, h11, tx), tz)

## Height using the same triangulation as the chunk mesh and the
## HeightMapShape3D collider (both split cells on the p10-p01 diagonal).
## height_at() is bilinear and smoother; this one is exact.
func height_at_tri(x: float, z: float) -> float:
	var fx: float = (x + half) / cell
	var fz: float = (z + half) / cell
	var i: int = clampi(int(floorf(fx)), 0, hm_n - 2)
	var j: int = clampi(int(floorf(fz)), 0, hm_n - 2)
	var u: float = clampf(fx - float(i), 0.0, 1.0)
	var v: float = clampf(fz - float(j), 0.0, 1.0)
	var k: int = j * hm_n + i
	var h00: float = hm[k]
	var h10: float = hm[k + 1]
	var h01: float = hm[k + hm_n]
	var h11: float = hm[k + hm_n + 1]
	if u + v <= 1.0:
		return h00 + u * (h10 - h00) + v * (h01 - h00)
	return h11 + (1.0 - u) * (h01 - h11) + (1.0 - v) * (h10 - h11)

## Vector4(height, mountain, plateau, river_bank) — the column contract that
## FloraSystem.sample_column() expects. Only .x and .w are read by the flora
## placement code today, but the other two are filled honestly.
func sample_column(x: float, z: float) -> Vector4:
	var h: float = height_at(x, z)
	var span: float = maxf(max_h - min_h, 1.0)
	var rel: float = (h - min_h) / span
	var e: float = cell
	var gx: float = (height_at(x + e, z) - h) / e
	var gz: float = (height_at(x, z + e) - h) / e
	var grad: float = sqrt(gx * gx + gz * gz)
	var flat: float = clampf(1.0 - grad * 1.7, 0.0, 1.0)
	var mountain: float = clampf((rel - 0.42) / 0.42, 0.0, 1.0)
	var plateau: float = clampf((rel - 0.10) / 0.55, 0.0, 1.0) * flat
	var bank: float = 0.0
	if water_lookup != null:
		# Sharpen the moisture field: FloraSystem vetoes trees above 0.12, and a
		# soft falloff would carve a 30 m treeless band along every river.
		bank = smoothstep(0.58, 0.96, water_lookup.moisture_at(x, z))
	return Vector4(h, mountain, plateau, bank)

func get_height(x: float, z: float) -> float:
	return height_at(x, z)

func normal_at(x: float, z: float) -> Vector3:
	var d: float = cell
	var hl: float = height_at(x - d, z)
	var hr: float = height_at(x + d, z)
	var hd: float = height_at(x, z - d)
	var hu: float = height_at(x, z + d)
	return Vector3(hl - hr, 2.0 * d, hd - hu).normalized()

## 0 = flat, 1 = vertical wall.
func slope_at(x: float, z: float) -> float:
	return clampf(1.0 - normal_at(x, z).y, 0.0, 1.0)

func in_bounds(x: float, z: float, margin: float = 0.0) -> bool:
	var lim: float = half - margin
	return x > -lim and x < lim and z > -lim and z < lim

func sample_index(x: float, z: float) -> int:
	var i: int = clampi(int(roundf((x + half) / cell)), 0, hm_n - 1)
	var j: int = clampi(int(roundf((z + half) / cell)), 0, hm_n - 1)
	return j * hm_n + i

# ------------------------------------------------------------- carving ------

## Lowers the heightfield along a river bed. Cells inside `radius` are pushed to
## `bed_y`; beyond that the bank rises with `bank_slope` until it meets the
## original ground, which gives a natural V valley.
func carve_waterway(x: float, z: float, radius: float, bed_y: float, bank_slope: float) -> void:
	var reach: float = radius + (maxf(hm[clampi(sample_index(x, z), 0, hm.size() - 1)] - bed_y, 0.0) / maxf(bank_slope, 0.05))
	reach = minf(reach, radius + 45.0)
	var i0: int = clampi(int(floorf((x - reach + half) / cell)), 0, hm_n - 1)
	var i1: int = clampi(int(ceilf((x + reach + half) / cell)), 0, hm_n - 1)
	var j0: int = clampi(int(floorf((z - reach + half) / cell)), 0, hm_n - 1)
	var j1: int = clampi(int(ceilf((z + reach + half) / cell)), 0, hm_n - 1)
	var r2: float = reach * reach
	for j in range(j0, j1 + 1):
		var dz: float = -half + float(j) * cell - z
		var row: int = j * hm_n
		for i in range(i0, i1 + 1):
			var dx: float = -half + float(i) * cell - x
			var d2: float = dx * dx + dz * dz
			if d2 > r2:
				continue
			var d: float = sqrt(d2)
			var target: float = bed_y + maxf(0.0, d - radius) * bank_slope
			var k: int = row + i
			if target < hm[k]:
				hm[k] = target

## Flattens a disc of ground — used for the spawn clearing.
func flatten(x: float, z: float, radius: float, strength: float = 1.0) -> void:
	var target: float = height_at(x, z)
	var i0: int = clampi(int((x - radius + half) / cell), 0, hm_n - 1)
	var i1: int = clampi(int((x + radius + half) / cell), 0, hm_n - 1)
	var j0: int = clampi(int((z - radius + half) / cell), 0, hm_n - 1)
	var j1: int = clampi(int((z + radius + half) / cell), 0, hm_n - 1)
	for j in range(j0, j1 + 1):
		var dz: float = -half + float(j) * cell - z
		for i in range(i0, i1 + 1):
			var dx: float = -half + float(i) * cell - x
			var d: float = sqrt(dx * dx + dz * dz)
			if d > radius:
				continue
			var t: float = (1.0 - smoothstep(radius * 0.35, radius, d)) * strength
			var k: int = j * hm_n + i
			hm[k] = lerpf(hm[k], target, t)

# --------------------------------------------------------------- meshes -----

func _ensure_material() -> void:
	if material != null:
		return
	material = ShaderMaterial.new()
	var sh: Shader = load("res://shaders/vista_terrain.gdshader")
	material.shader = sh
	material.set_shader_parameter("snow_line", snow_line)
	material.set_shader_parameter("tree_line", tree_line)
	material.set_shader_parameter("world_half", half)
	material.set_shader_parameter("low_level", min_h + 3.0)
	material.set_shader_parameter("detail_scale", 1.0 / 26.0)
	material.set_shader_parameter("macro_scale", 1.0 / 340.0)

	var n1 := FastNoiseLite.new()
	n1.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n1.seed = 101
	n1.frequency = 0.035
	n1.fractal_octaves = 4
	var tex := NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.noise = n1
	material.set_shader_parameter("detail_tex", tex)

	var n2 := FastNoiseLite.new()
	n2.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n2.seed = 202
	n2.frequency = 0.055
	n2.fractal_octaves = 3
	var nmap := NoiseTexture2D.new()
	nmap.width = 512
	nmap.height = 512
	nmap.seamless = true
	nmap.as_normal_map = true
	nmap.bump_strength = 6.0
	nmap.generate_mipmaps = true
	nmap.noise = n2
	material.set_shader_parameter("detail_normal", nmap)

func build_meshes(progress: Callable) -> void:
	_ensure_material()
	if _chunk_root != null:
		_chunk_root.queue_free()
	_chunk_root = Node3D.new()
	_chunk_root.name = "Chunks"
	add_child(_chunk_root)
	_built.clear()

	var total: int = grid * grid * lod_count
	var done: int = 0
	var t: Dictionary = VistaSettings.tier()
	var base_range: float = float(t["lod_range"])

	for cj in range(grid):
		for ci in range(grid):
			for lod in range(lod_count):
				var mi := _build_chunk(ci, cj, lod, base_range)
				_chunk_root.add_child(mi)
				_built.append(mi)
				done += 1
			progress.call(0.42 + 0.42 * float(done) / float(total),
					"Meshing terrain %d%%" % int(100.0 * float(done) / float(total)))
			if (cj * grid + ci) % 2 == 0:
				await get_tree().process_frame
	progress.call(0.84, "VistaTerrain meshed")

func _build_chunk(ci: int, cj: int, lod: int, base_range: float) -> MeshInstance3D:
	var step: int = 1 << lod
	var n: int = quads / step + 1
	var origin_x: float = -half + float(ci) * CHUNK_SIZE
	var origin_z: float = -half + float(cj) * CHUNK_SIZE
	var span: float = CHUNK_SIZE
	var vcount: int = n * n
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	var tans := PackedFloat32Array()
	verts.resize(vcount)
	norms.resize(vcount)
	uvs.resize(vcount)
	uv2s.resize(vcount)
	tans.resize(vcount * 4)

	var i0: int = ci * quads
	var j0: int = cj * quads
	var dscale: float = 1.0 / (2.0 * cell)

	var vi: int = 0
	for b in range(n):
		var sj: int = j0 + b * step
		var row: int = sj * hm_n
		var lz: float = float(b) * span / float(n - 1)
		for a in range(n):
			var si: int = i0 + a * step
			var k: int = row + si
			var h: float = hm[k]
			var lx: float = float(a) * span / float(n - 1)

			# Normal from central differences on the heightmap (clamped edges).
			var kl: int = k - step if si - step >= 0 else k
			var kr: int = k + step if si + step < hm_n else k
			var kd: int = k - step * hm_n if sj - step >= 0 else k
			var ku: int = k + step * hm_n if sj + step < hm_n else k
			var nx: float = (hm[kl] - hm[kr]) * dscale
			var nz: float = (hm[kd] - hm[ku]) * dscale
			var nrm := Vector3(nx, 1.0, nz).normalized()

			# Curvature ambient occlusion: concave ground darkens.
			var avg: float = (hm[kl] + hm[kr] + hm[kd] + hm[ku]) * 0.25
			var ao: float = clampf(1.0 - (avg - h) * 0.030, 0.42, 1.0)
			var vary: float = clampf(0.5 + (hm[kr] - hm[kl]) * 0.02, 0.0, 1.0)

			verts[vi] = Vector3(lx, h, lz)
			norms[vi] = nrm
			uvs[vi] = Vector2(origin_x + lx, origin_z + lz)
			uv2s[vi] = Vector2(ao, vary)
			tans[vi * 4] = 1.0
			tans[vi * 4 + 1] = 0.0
			tans[vi * 4 + 2] = 0.0
			tans[vi * 4 + 3] = 1.0
			vi += 1

	# Index buffer (Godot front faces wind so that cross(b-a, c-a) points away
	# from the viewer; for an upward face that is -Y).
	var idx := PackedInt32Array()
	var tri_count: int = (n - 1) * (n - 1) * 2
	idx.resize(tri_count * 3)
	var ii: int = 0
	for b in range(n - 1):
		for a in range(n - 1):
			var p00: int = b * n + a
			var p10: int = p00 + 1
			var p01: int = p00 + n
			var p11: int = p01 + 1
			idx[ii] = p00
			idx[ii + 1] = p10
			idx[ii + 2] = p01
			idx[ii + 3] = p10
			idx[ii + 4] = p11
			idx[ii + 5] = p01
			ii += 6

	# Skirt: hides the cracks where two LODs meet.
	var skirt_depth: float = maxf(3.0, span * 0.06)
	var borders: Array[PackedInt32Array] = [
		PackedInt32Array(), PackedInt32Array(), PackedInt32Array(), PackedInt32Array()
	]
	for a in range(n):
		borders[0].append(a)                          # b = 0
		borders[2].append((n - 1) * n + a)            # b = n-1
	for b in range(n):
		borders[1].append(b * n + (n - 1))            # a = n-1
		borders[3].append(b * n)                      # a = 0

	var extra_v: int = 0
	for side in range(4):
		extra_v += borders[side].size()
	verts.resize(vcount + extra_v)
	norms.resize(vcount + extra_v)
	uvs.resize(vcount + extra_v)
	uv2s.resize(vcount + extra_v)
	tans.resize((vcount + extra_v) * 4)

	var skirt_idx := PackedInt32Array()
	skirt_idx.resize(extra_v)
	var cursor: int = vcount
	for side in range(4):
		var bl: PackedInt32Array = borders[side]
		for t in range(bl.size()):
			var src: int = bl[t]
			var sv := verts[src]
			sv.y -= skirt_depth
			verts[cursor] = sv
			norms[cursor] = norms[src]
			uvs[cursor] = uvs[src]
			uv2s[cursor] = uv2s[src]
			tans[cursor * 4] = tans[src * 4]
			tans[cursor * 4 + 1] = tans[src * 4 + 1]
			tans[cursor * 4 + 2] = tans[src * 4 + 2]
			tans[cursor * 4 + 3] = tans[src * 4 + 3]
			skirt_idx[cursor - vcount] = cursor
			cursor += 1
	var skirt_base: int = vcount
	var sidx := PackedInt32Array()
	sidx.resize(4 * (n - 1) * 6)
	var si2: int = 0
	cursor = skirt_base
	for side in range(4):
		for t in range(n - 1):
			var top_a: int = borders[side][t]
			var top_b: int = borders[side][t + 1]
			var bot_a: int = skirt_idx[cursor - skirt_base + t]
			var bot_b: int = skirt_idx[cursor - skirt_base + t + 1]
			sidx[si2] = top_a
			sidx[si2 + 1] = top_b
			sidx[si2 + 2] = bot_a
			sidx[si2 + 3] = top_b
			sidx[si2 + 4] = bot_b
			sidx[si2 + 5] = bot_a
			si2 += 6
		cursor += n
	var all_idx := PackedInt32Array()
	all_idx.append_array(idx)
	all_idx.append_array(sidx)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = uv2s
	arrays[Mesh.ARRAY_TANGENT] = tans
	arrays[Mesh.ARRAY_INDEX] = all_idx

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	var mi := MeshInstance3D.new()
	mi.name = "C%d_%d_L%d" % [ci, cj, lod]
	mi.mesh = mesh
	mi.material_override = material
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	mi.gi_mode = GeometryInstance3D.GI_MODE_STATIC
	mi.position = Vector3(origin_x, 0.0, origin_z)
	# Distance bands: each LOD owns a ring, with overlap so no ring is empty.
	var lo: float = 0.0 if lod == 0 else base_range * pow(2.6, lod - 1) * 0.92
	# The coarsest level owns everything to the far plane, otherwise the world
	# ends in mid-air when you look across it from a peak.
	var hi: float = 20000.0 if lod == lod_count - 1 else base_range * pow(2.6, lod)
	mi.visibility_range_begin = lo
	mi.visibility_range_end = hi
	mi.visibility_range_begin_margin = 12.0
	mi.visibility_range_end_margin = 24.0
	mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	return mi

# ------------------------------------------------------------ collision -----

func build_collision() -> void:
	if collision_body != null:
		collision_body.queue_free()
	var shape := HeightMapShape3D.new()
	shape.map_width = hm_n
	shape.map_depth = hm_n
	shape.map_data = hm
	var cs := CollisionShape3D.new()
	cs.shape = shape
	# HeightMapShape3D cells are 1 unit; scale them to our sample spacing.
	cs.scale = Vector3(cell, 1.0, cell)
	collision_body = StaticBody3D.new()
	collision_body.name = "TerrainCollision"
	collision_body.collision_layer = 1
	collision_body.collision_mask = 0
	collision_body.add_child(cs)
	add_child(collision_body)

# ------------------------------------------------------------ utilities -----

func stats() -> String:
	return "%d x %d samples @ %.2fm  world %.0fm  height %.0f..%.0f" % [
		hm_n, hm_n, cell, world_size, min_h, max_h
	]
