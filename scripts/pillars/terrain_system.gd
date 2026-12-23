extends Node3D
class_name TerrainSystem
##
## PILLAR 1 of 4 — VIRTUAL WORLD
## -----------------------------------------------------------------------------
## Procedural, streamed, chunked-LOD heightfield terrain for Godot 4.3+.
##
## Produces three distinct macro-biomes in a single deterministic height function:
##   * MOUNTAINS  - ridged fractal noise, sharp peaks, snow line, steep rock faces
##   * PLATEAUS   - terraced (stair-stepped) noise, flat tops, cliff bands, strata
##   * PLAINS     - low-amplitude rolling ground that meets the coastline
##
## Everything is a pure function of (x, z) + seed, so:
##   * collision, visual mesh, prop scattering and river carving all agree exactly
##   * any LOD level samples the identical surface (no LOD cracks / popping heights)
##   * the world can be rebuilt from a seed alone, and later streamed from disk
##
## The class owns NO shader logic - see shaders/terrain.gdshader.
## It owns NO water - see hydrology_system.gd (which writes into `push_carve`).
## It owns NO sky/fog - see atmosphere_system.gd.
##
## PUBLIC API (other pillars + other agents rely on this; keep it stable):
##   setup(seed)                     -> build the noise stack
##   get_height(x, z)                -> final height incl. river carving
##   get_base_height(x, z)           -> height before river carving (hydrology uses this)
##   get_normal(x, z)                -> analytic surface normal
##   get_biome(x, z)                 -> Vector3(mountain, plateau, plains) weights
##   get_slope(x, z)                 -> 0 = flat, 1 = vertical
##   push_carve(x, z, radius, depth) -> punch a river channel into the terrain
##   begin_streaming()               -> start per-frame chunk LOD streaming
##   set_quality(...)                -> runtime quality knobs from GameShell
##   find_spawn_point()              -> a safe, flat, scenic starting position
## -----------------------------------------------------------------------------

signal terrain_ready
signal chunk_lod_changed(coord: Vector2i, lod: int)

## Bump this when the height function changes so cached data can be invalidated.
const TERRAIN_VERSION := 1

# ----------------------------------------------------------------------------- 
# TUNABLES
# -----------------------------------------------------------------------------
@export_group("World Layout")
## Total edge length of the square world, in metres.
@export var world_size: float = 1024.0
## Chunks per edge. Chunk edge = world_size / chunks_per_side.
@export var chunks_per_side: int = 16
## World height that counts as "sea level". Water planes sit here.
@export var sea_level: float = 0.0
## Everything below this is ocean floor.
@export var ocean_floor: float = -46.0
## Master seed. Same seed + same TERRAIN_VERSION = identical world.
@export var world_seed: int = 20261222

@export_group("Macro Shape")
## Peak height of the tallest mountains (metres above sea level).
@export var mountain_height: float = 355.0
## Top of the plateau terraces.
@export var plateau_height: float = 186.0
## Bottom of the plateau terraces.
@export var plateau_base: float = 26.0
## How many terraces (strata steps) a plateau gets.
@export var plateau_steps: float = 5.0
## Sharpness of the terrace edges: 0.05 = near-vertical cliffs, 0.9 = soft.
@export var plateau_sharpness: float = 0.30
## Rolling amplitude of the plains.
@export var plains_amplitude: float = 9.0
## Base lift of the plains above sea level.
@export var plains_base: float = 6.0
## Radius (as a fraction of half-world) where land starts falling into ocean.
@export var coast_start: float = 0.62
## Radius (fraction of half-world) where it is fully ocean.
@export var coast_end: float = 0.99

@export_group("Detail & Streaming")
## Vertex counts per chunk edge for LOD 0, 1, 2, 3. Must be descending.
@export var lod_resolutions: PackedInt32Array = PackedInt32Array([33, 17, 9, 5])
## Distance in metres at which each LOD hands over to the next.
@export var lod_distances: PackedFloat32Array = PackedFloat32Array([42.0, 68.0, 92.0, 118.0])
## Multiplier on every LOD distance. <1 = less detail sooner (faster), >1 = sharper.
@export var lod_bias: float = 1.0
## Hard cut-off; chunks past this are hidden entirely. The project render
## distance is 100 m: the forest fills the view, so nothing is gained by drawing
## further and everything is lost in frame time.
@export var view_distance: float = 100.0
## Chunks closer than this get a physics body.
@export var collision_radius: float = 120.0
## Milliseconds of chunk building allowed per frame (keeps mobile at 60 fps).
@export var build_budget_ms: float = 4.0
## Set false to freeze streaming (used by screenshots / tests).
@export var streaming_enabled: bool = true

@export_group("Surface")
## Material used for every chunk. Falls back to a generated one if unset.
@export var terrain_material: Material

# ----------------------------------------------------------------------------- 
# INTERNALS
# -----------------------------------------------------------------------------
class Chunk:
	var coord: Vector2i
	var node: Node3D
	var mesh_instance: MeshInstance3D
	var body: StaticBody3D
	var lod: int = -1
	var has_collision: bool = false
	var distance: float = 0.0

var chunk_size: float = 64.0
var half_world: float = 512.0

var _chunks: Dictionary = {}          # Vector2i -> Chunk
var _streaming: bool = false
var _ready_flag: bool = false
var _material: Material
var _collision_res: int = 33

# Noise stack (all FastNoiseLite, configured in setup()).
var _n_mask: FastNoiseLite
var _n_plateau_mask: FastNoiseLite
var _n_ridge: FastNoiseLite
var _n_ridge_fine: FastNoiseLite
var _n_plateau: FastNoiseLite
var _n_plateau_fine: FastNoiseLite
var _n_hills: FastNoiseLite
var _n_detail: FastNoiseLite
var _n_warp: FastNoiseLite

## River carving. Spatial hash of channel discs so height lookups stay O(1).
const CARVE_CELL := 12.0
const CARVE_REACH := 2                # check +-2 cells => covers radius <= 30 m
var _carve_cells: Dictionary = {}     # Vector2i -> Array[PackedFloat32Array]
var _carve_count: int = 0

## Single-entry scratch buffer so height sampling allocates nothing.
## Layout: [0]=height [1]=mountain weight [2]=plateau weight [3]=river bank [4]=plains
var _s: PackedFloat32Array = PackedFloat32Array()

# ----------------------------------------------------------------------------- 
# LIFECYCLE
# -----------------------------------------------------------------------------
func _init() -> void:
	_s.resize(5)
	_recompute_layout()


func _recompute_layout() -> void:
	chunks_per_side = maxi(chunks_per_side, 2)
	chunk_size = world_size / float(chunks_per_side)
	half_world = world_size * 0.5
	# Collision mesh resolution always matches LOD 0 so feet never float or sink.
	_collision_res = lod_resolutions[0]


func _ready() -> void:
	if _n_mask == null:
		setup(world_seed)


func _process(_delta: float) -> void:
	if _streaming and streaming_enabled:
		_stream(_focus_position())


# ----------------------------------------------------------------------------- 
# SETUP
# -----------------------------------------------------------------------------
## Build the noise stack. Safe to call again to regenerate with a new seed.
func setup(p_seed: int = -1) -> void:
	if p_seed >= 0:
		world_seed = p_seed
	_recompute_layout()

	_n_mask = _mk_noise(world_seed + 11, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.00105,
			FastNoiseLite.FRACTAL_FBM, 3, 2.0, 0.5)

	_n_plateau_mask = _mk_noise(world_seed + 23, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.00092,
			FastNoiseLite.FRACTAL_FBM, 3, 2.0, 0.5)

	# Ridged multifractal gives the sharp crest lines real mountains have.
	_n_ridge = _mk_noise(world_seed + 37, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.0034,
			FastNoiseLite.FRACTAL_RIDGED, 7, 2.05, 0.52)
	_n_ridge.domain_warp_enabled = true
	_n_ridge.domain_warp_amplitude = 26.0
	_n_ridge.domain_warp_frequency = 0.006
	_n_ridge.domain_warp_fractal_octaves = 2

	# A second, finer ridge pass adds crags and secondary summits.
	_n_ridge_fine = _mk_noise(world_seed + 41, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.0125,
			FastNoiseLite.FRACTAL_RIDGED, 4, 2.1, 0.5)

	_n_plateau = _mk_noise(world_seed + 53, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.0016,
			FastNoiseLite.FRACTAL_FBM, 4, 2.0, 0.5)
	_n_plateau_fine = _mk_noise(world_seed + 59, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.0075,
			FastNoiseLite.FRACTAL_FBM, 3, 2.0, 0.5)

	_n_hills = _mk_noise(world_seed + 67, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.0042,
			FastNoiseLite.FRACTAL_FBM, 4, 2.0, 0.48)

	_n_detail = _mk_noise(world_seed + 71, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.031,
			FastNoiseLite.FRACTAL_FBM, 3, 2.0, 0.5)

	_n_warp = _mk_noise(world_seed + 83, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.0021,
			FastNoiseLite.FRACTAL_FBM, 2, 2.0, 0.5)

	_ready_flag = true


func _mk_noise(p_seed: int, p_type: int, p_freq: float, p_frac: int,
		p_oct: int, p_lac: float, p_gain: float) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.seed = p_seed
	n.noise_type = p_type
	n.frequency = p_freq
	n.fractal_type = p_frac
	n.fractal_octaves = p_oct
	n.fractal_lacunarity = p_lac
	n.fractal_gain = p_gain
	return n


func is_ready_to_sample() -> bool:
	return _ready_flag


# ----------------------------------------------------------------------------- 
# THE HEIGHT FUNCTION  (the heart of the world)
# -----------------------------------------------------------------------------
## Final surface height in metres, including river carving. Allocates nothing.
func get_height(x: float, z: float) -> float:
	if not _ready_flag:
		return sea_level
	_sample(x, z)
	return _s[0]


## Height before river carving. Hydrology must use this to trace flow downhill,
## otherwise rivers would read their own carved channel and never move.
func get_base_height(x: float, z: float) -> float:
	if not _ready_flag:
		return sea_level
	return _sample_base(x, z, false)


func _sample_base(x: float, z: float, p_carve: bool) -> float:
	# ---- Domain warp: bends every layer together so nothing looks "noisey" ----
	var wx := x + _n_warp.get_noise_2d(x, z) * 22.0
	var wz := z + _n_warp.get_noise_2d(x + 5173.0, z - 3117.0) * 22.0

	# ---- Biome masks -------------------------------------------------------
	var nm := _n_mask.get_noise_2d(wx, wz) * 0.5 + 0.5
	var m_mask := _sstep(nm, 0.34, 0.76)
	var np := _n_plateau_mask.get_noise_2d(wx, wz) * 0.5 + 0.5
	var p_mask := _sstep(np, 0.40, 0.74) * (1.0 - m_mask)
	var l_mask := maxf(1.0 - m_mask - p_mask, 0.0)
	var tot := m_mask + p_mask + l_mask
	if tot > 0.0001:
		m_mask /= tot
		p_mask /= tot
		l_mask /= tot

	# ---- MOUNTAINS: ridged multifractal, sharpened, with fine crags ---------
	var r := _n_ridge.get_noise_2d(wx, wz) * 0.5 + 0.5
	r = pow(clampf(r, 0.0, 1.0), 1.45)
	var rf := _n_ridge_fine.get_noise_2d(wx, wz) * 0.5 + 0.5
	rf = pow(clampf(rf, 0.0, 1.0), 2.0)
	var h_m := (r * 0.86 + rf * 0.14) * mountain_height
	# Erosion-ish: gullies bite deeper the higher we are.
	h_m -= r * r * 14.0

	# ---- PLATEAUS: terraced staircases with cliff bands --------------------
	var pv := _n_plateau.get_noise_2d(wx, wz) * 0.5 + 0.5
	var terrace := _terrace(pv, plateau_steps, plateau_sharpness)
	var h_p := lerpf(plateau_base, plateau_height, terrace)
	# Fine undulation on the flat tops so they are not billiard tables.
	h_p += _n_plateau_fine.get_noise_2d(wx, wz) * 3.2
	# Micro strata: small stepped ledges on the cliff faces.
	h_p += _terrace(_n_detail.get_noise_2d(wx, wz) * 0.5 + 0.5, 9.0, 0.55) * 1.8

	# ---- PLAINS: gentle rolling ground ------------------------------------
	var hv := _n_hills.get_noise_2d(wx, wz)
	var h_l := plains_base + hv * plains_amplitude
	# Broad shallow swales where water will gather.
	h_l -= _sstep(_n_plateau_fine.get_noise_2d(wx * 0.6, wz * 0.6) * 0.5 + 0.5, 0.0, 0.55) * 3.5

	var h := h_m * m_mask + h_p * p_mask + h_l * l_mask

	# ---- Fine detail everywhere -------------------------------------------
	var d := _n_detail.get_noise_2d(wx, wz)
	h += d * (0.55 + 1.35 * m_mask)

	# ---- Coastline: land sinks into ocean at the world edge ----------------
	var edge := maxf(absf(x), absf(z)) / half_world
	var coast := 1.0 - _sstep(edge, coast_start, coast_end)
	h = lerpf(ocean_floor, h, coast)

	# ---- Ocean basin: keep the outer ring genuinely deep -------------------
	if coast < 0.35:
		h = lerpf(ocean_floor, h, coast / 0.35)

	# ---- Rivers ------------------------------------------------------------
	if p_carve:
		h -= _carve_amount(x, z)

	return h


## Full column sample -> _s = [height, mountain, plateau, bank, plains]
func _sample(x: float, z: float) -> void:
	var wx := x + _n_warp.get_noise_2d(x, z) * 22.0
	var wz := z + _n_warp.get_noise_2d(x + 5173.0, z - 3117.0) * 22.0

	var nm := _n_mask.get_noise_2d(wx, wz) * 0.5 + 0.5
	var m_mask := _sstep(nm, 0.34, 0.76)
	var np := _n_plateau_mask.get_noise_2d(wx, wz) * 0.5 + 0.5
	var p_mask := _sstep(np, 0.40, 0.74) * (1.0 - m_mask)
	var l_mask := maxf(1.0 - m_mask - p_mask, 0.0)
	var tot := m_mask + p_mask + l_mask
	if tot > 0.0001:
		m_mask /= tot
		p_mask /= tot
		l_mask /= tot

	var r := _n_ridge.get_noise_2d(wx, wz) * 0.5 + 0.5
	r = pow(clampf(r, 0.0, 1.0), 1.45)
	var rf := _n_ridge_fine.get_noise_2d(wx, wz) * 0.5 + 0.5
	rf = pow(clampf(rf, 0.0, 1.0), 2.0)
	var h_m := (r * 0.86 + rf * 0.14) * mountain_height - r * r * 14.0

	var pv := _n_plateau.get_noise_2d(wx, wz) * 0.5 + 0.5
	var h_p := lerpf(plateau_base, plateau_height, _terrace(pv, plateau_steps, plateau_sharpness))
	h_p += _n_plateau_fine.get_noise_2d(wx, wz) * 3.2
	h_p += _terrace(_n_detail.get_noise_2d(wx, wz) * 0.5 + 0.5, 9.0, 0.55) * 1.8

	var hv := _n_hills.get_noise_2d(wx, wz)
	var h_l := plains_base + hv * plains_amplitude
	h_l -= _sstep(_n_plateau_fine.get_noise_2d(wx * 0.6, wz * 0.6) * 0.5 + 0.5, 0.0, 0.55) * 3.5

	var h := h_m * m_mask + h_p * p_mask + h_l * l_mask
	h += _n_detail.get_noise_2d(wx, wz) * (0.55 + 1.35 * m_mask)

	var edge := maxf(absf(x), absf(z)) / half_world
	var coast := 1.0 - _sstep(edge, coast_start, coast_end)
	h = lerpf(ocean_floor, h, coast)
	if coast < 0.35:
		h = lerpf(ocean_floor, h, coast / 0.35)

	var carve := _carve_amount(x, z)
	h -= carve

	_s[0] = h
	_s[1] = m_mask
	_s[2] = p_mask
	_s[3] = clampf(carve * 0.55, 0.0, 1.0)
	_s[4] = l_mask


## Full column sample in one pass: Vector4(height, mountain, plateau, river_bank).
## Prop scattering uses this so a whole decision costs a single noise evaluation.
func sample_column(x: float, z: float) -> Vector4:
	if not _ready_flag:
		return Vector4(sea_level, 0.0, 0.0, 0.0)
	_sample(x, z)
	return Vector4(_s[0], _s[1], _s[2], _s[3])


## Vector3(mountain, plateau, plains) weights at a world position.
func get_biome(x: float, z: float) -> Vector3:
	if not _ready_flag:
		return Vector3(0.0, 0.0, 1.0)
	_sample(x, z)
	return Vector3(_s[1], _s[2], _s[4])


## 0.0 = perfectly flat, 1.0 = vertical wall.
func get_slope(x: float, z: float) -> float:
	var n := get_normal(x, z)
	return clampf(1.0 - n.y, 0.0, 1.0)


## Analytic surface normal (central difference on the exact height function).
func get_normal(x: float, z: float) -> Vector3:
	var e := 1.0
	var hl := get_height(x - e, z)
	var hr := get_height(x + e, z)
	var hb := get_height(x, z - e)
	var hf := get_height(x, z + e)
	return Vector3(hl - hr, 2.0 * e, hb - hf).normalized()


# ----------------------------------------------------------------------------- 
# RIVER CARVING
# -----------------------------------------------------------------------------
## Punch a smooth channel into the terrain. Called by HydrologySystem.
func push_carve(x: float, z: float, radius: float, depth: float) -> void:
	var key := Vector2i(int(floor(x / CARVE_CELL)), int(floor(z / CARVE_CELL)))
	var bucket: Array = _carve_cells.get(key, [])
	bucket.append(PackedFloat32Array([x, z, maxf(radius, 0.5), maxf(depth, 0.0)]))
	_carve_cells[key] = bucket
	_carve_count += 1


## Drop every channel. Call before hydrology re-traces.
func clear_carves() -> void:
	_carve_cells.clear()
	_carve_count = 0


func get_carve_count() -> int:
	return _carve_count


func _carve_amount(x: float, z: float) -> float:
	if _carve_count == 0:
		return 0.0
	var cx := int(floor(x / CARVE_CELL))
	var cz := int(floor(z / CARVE_CELL))
	var total := 0.0
	for dz in range(-CARVE_REACH, CARVE_REACH + 1):
		for dx in range(-CARVE_REACH, CARVE_REACH + 1):
			var bucket: Array = _carve_cells.get(Vector2i(cx + dx, cz + dz), [])
			for c in bucket:
				var ox: float = c[0]
				var oz: float = c[1]
				var r: float = c[2]
				var dxw := x - ox
				var dzw := z - oz
				var d2 := dxw * dxw + dzw * dzw
				if d2 < r * r:
					var t := 1.0 - sqrt(d2) / r
					total += c[3] * t * t * (3.0 - 2.0 * t)
	# Cap so overlapping channels cannot dig a bottomless pit, but keep it high
	# enough that a river cutting through rising ground still gets its bed dug out.
	return minf(total, 90.0)


# ----------------------------------------------------------------------------- 
# CHUNK STREAMING
# -----------------------------------------------------------------------------
func begin_streaming() -> void:
	if not _ready_flag:
		setup(world_seed)
	if _material == null:
		_material = terrain_material
		if _material == null:
			_material = _fallback_material()
	_streaming = true
	# Build everything around the spawn in one synchronous burst so the player is
	# never dropped into a patchy world, then fall back to the per-frame budget.
	var focus := _focus_position()
	var normal_budget := build_budget_ms
	build_budget_ms = 600.0
	_stream(focus, true)
	build_budget_ms = normal_budget
	prewarm_collision(focus, 9)
	terrain_ready.emit()


func _fallback_material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	var sh: Shader = load("res://shaders/pillar_terrain.gdshader")
	if sh != null:
		m.shader = sh
	return m


func set_material(mat: Material) -> void:
	_material = mat
	for key in _chunks:
		var c: Chunk = _chunks[key]
		if c.mesh_instance != null:
			c.mesh_instance.material_override = mat


func world_to_chunk(pos: Vector3) -> Vector2i:
	return Vector2i(int(floor(pos.x / chunk_size)), int(floor(pos.z / chunk_size)))


func chunk_origin(coord: Vector2i) -> Vector3:
	return Vector3(float(coord.x) * chunk_size, 0.0, float(coord.y) * chunk_size)


## Optional streaming focus, used by tools and tests that have no camera.
var focus_override: Vector3 = Vector3(INF, 0.0, 0.0)


func set_focus(pos: Vector3) -> void:
	focus_override = pos


func _focus_position() -> Vector3:
	if is_finite(focus_override.x):
		return focus_override
	var cam := get_viewport().get_camera_3d()
	if cam != null:
		return cam.global_position
	return Vector3.ZERO


func _stream(focus: Vector3, force: bool = false) -> void:
	if _chunks.is_empty():
		_create_chunk_nodes()

	var t0 := Time.get_ticks_usec()
	var budget_us := int(build_budget_ms * 1000.0)

	var centre := world_to_chunk(focus)
	var reach := int(ceil(view_distance / chunk_size)) + 1

	# 1) Score every chunk: desired LOD, distance, visibility.
	var pending: Array = []
	for key in _chunks:
		var c: Chunk = _chunks[key]
		var mid := chunk_origin(c.coord) + Vector3(chunk_size * 0.5, 0.0, chunk_size * 0.5)
		var d := Vector2(mid.x - focus.x, mid.z - focus.z).length()
		c.distance = d

		var want := _lod_for_distance(d)
		var want_visible := d <= view_distance

		if c.node.visible != want_visible:
			c.node.visible = want_visible
		if not want_visible:
			if c.has_collision:
				_drop_collision(c)
			continue

		if c.lod != want or (force and c.lod < 0):
			pending.append(c)

	# 2) Build within the frame budget, nearest first.
	if not pending.is_empty():
		pending.sort_custom(func(a, b): return a.distance < b.distance)
		for c in pending:
			if Time.get_ticks_usec() - t0 > budget_us:
				break
			_build_chunk(c, _lod_for_distance(c.distance))

	# 3) Collision follows the player, one chunk per frame.
	_update_collision(focus)


func _lod_for_distance(d: float) -> int:
	var n := mini(lod_distances.size(), lod_resolutions.size())
	for i in range(n):
		if d <= lod_distances[i] * lod_bias:
			return i
	return lod_resolutions.size() - 1


func _create_chunk_nodes() -> void:
	# The height function is centred on the origin (the coast falloff uses
	# max(|x|,|z|)), so the chunk grid must be centred too. It used to run
	# 0..chunks_per_side, which silently left the whole -X/-Z half of the world
	# with no geometry at all.
	var half_chunks := chunks_per_side / 2
	for cz in range(-half_chunks, half_chunks):
		for cx in range(-half_chunks, half_chunks):
			var coord := Vector2i(cx, cz)
			var c := Chunk.new()
			c.coord = coord
			c.node = Node3D.new()
			c.node.name = "Chunk_%d_%d" % [cx, cz]
			c.node.position = chunk_origin(coord)
			c.node.visible = false
			add_child(c.node)

			c.mesh_instance = MeshInstance3D.new()
			c.mesh_instance.name = "Mesh"
			c.mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			c.mesh_instance.material_override = _material
			c.node.add_child(c.mesh_instance)

			_chunks[coord] = c


func _build_chunk(c: Chunk, lod: int) -> void:
	c.lod = lod
	var res: int = lod_resolutions[lod]
	c.mesh_instance.mesh = _build_mesh(c.coord, res)
	c.node.visible = true
	chunk_lod_changed.emit(c.coord, lod)


## Builds the visual mesh for one chunk. Samples a 1-vertex-padded grid so the
## normals at the chunk border match the neighbour chunk exactly (no seams).
func _build_mesh(coord: Vector2i, res: int) -> ArrayMesh:
	var origin := chunk_origin(coord)
	var stride := chunk_size / float(res - 1)
	var pad := res + 2

	var heights := PackedFloat32Array()
	var mountains := PackedFloat32Array()
	var plateaus := PackedFloat32Array()
	var banks := PackedFloat32Array()
	heights.resize(pad * pad)
	mountains.resize(pad * pad)
	plateaus.resize(pad * pad)
	banks.resize(pad * pad)

	for j in range(-1, res + 1):
		for i in range(-1, res + 1):
			var wx := origin.x + float(i) * stride
			var wz := origin.z + float(j) * stride
			_sample(wx, wz)
			var idx := (j + 1) * pad + (i + 1)
			heights[idx] = _s[0]
			mountains[idx] = _s[1]
			plateaus[idx] = _s[2]
			banks[idx] = _s[3]

	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var count := res * res
	verts.resize(count)
	normals.resize(count)
	uvs.resize(count)
	colors.resize(count)

	for j in range(res):
		for i in range(res):
			var idx := j * res + i
			var pidx := (j + 1) * pad + (i + 1)
			var px := float(i) * stride
			var pz := float(j) * stride
			var py := heights[pidx]

			verts[idx] = Vector3(px, py, pz)

			var hl := heights[pidx - 1]
			var hr := heights[pidx + 1]
			var hb := heights[pidx - pad]
			var hf := heights[pidx + pad]
			normals[idx] = Vector3(hl - hr, 2.0 * stride, hb - hf).normalized()

			uvs[idx] = Vector2(origin.x + px, origin.z + pz) * 0.02

			# Vertex colour carries biome data into the shader:
			#   r = river bank / wet channel, g = plateau weight, b = mountain weight
			colors[idx] = Color(banks[pidx], plateaus[pidx], mountains[pidx], 1.0)

	var indices := PackedInt32Array()
	indices.resize((res - 1) * (res - 1) * 6)
	var k := 0
	for j in range(res - 1):
		for i in range(res - 1):
			var a := j * res + i
			var b := j * res + i + 1
			var cc := (j + 1) * res + i
			var d := (j + 1) * res + i + 1
			# Godot treats clockwise-wound triangles (viewed from the front) as
			# front faces, so a->b->c with +Y up is the correct order here.
			indices[k] = a
			indices[k + 1] = b
			indices[k + 2] = cc
			k += 3
			indices[k] = b
			indices[k + 1] = d
			indices[k + 2] = cc
			k += 3

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, _material)
	return mesh


# ----------------------------------------------------------------------------- 
# COLLISION
# -----------------------------------------------------------------------------
func _update_collision(focus: Vector3) -> void:
	var best: Chunk = null
	var best_d := INF
	for key in _chunks:
		var c: Chunk = _chunks[key]
		if not c.node.visible:
			continue
		if c.has_collision:
			if c.distance > collision_radius * 1.6:
				_drop_collision(c)
			continue
		if c.distance <= collision_radius and c.distance < best_d:
			best_d = c.distance
			best = c
	if best != null:
		_add_collision(best)


func _add_collision(c: Chunk) -> void:
	if c.body == null:
		c.body = StaticBody3D.new()
		c.body.name = "Body"
		c.node.add_child(c.body)
	var cs := CollisionShape3D.new()
	cs.shape = _build_collision_shape(c.coord)
	c.body.add_child(cs)
	c.has_collision = true


func _drop_collision(c: Chunk) -> void:
	if c.body != null:
		for child in c.body.get_children():
			child.queue_free()
	c.has_collision = false


## Concave trimesh sampled at LOD 0 resolution -> pixel-accurate ground.
func _build_collision_shape(coord: Vector2i) -> ConcavePolygonShape3D:
	var res := _collision_res
	var origin := chunk_origin(coord)
	var stride := chunk_size / float(res - 1)

	var heights := PackedFloat32Array()
	heights.resize(res * res)
	for j in range(res):
		for i in range(res):
			heights[j * res + i] = get_height(origin.x + float(i) * stride,
					origin.z + float(j) * stride)

	var faces := PackedVector3Array()
	faces.resize((res - 1) * (res - 1) * 6)
	var k := 0
	for j in range(res - 1):
		var z0 := float(j) * stride
		var z1 := float(j + 1) * stride
		for i in range(res - 1):
			var x0 := float(i) * stride
			var x1 := float(i + 1) * stride
			var a := Vector3(x0, heights[j * res + i], z0)
			var b := Vector3(x1, heights[j * res + i + 1], z0)
			var cc := Vector3(x0, heights[(j + 1) * res + i], z1)
			var d := Vector3(x1, heights[(j + 1) * res + i + 1], z1)
			faces[k] = a
			faces[k + 1] = b
			faces[k + 2] = cc
			k += 3
			faces[k] = b
			faces[k + 1] = d
			faces[k + 2] = cc
			k += 3

	var shape := ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(faces)
	return shape


# ----------------------------------------------------------------------------- 
# QUALITY / SPAWN HELPERS
# -----------------------------------------------------------------------------
## Build collision for the chunks nearest `center` right now, so the player has
## solid ground on the very first frame instead of falling through the world.
func prewarm_collision(center: Vector3, max_chunks: int = 9) -> void:
	var list: Array = []
	for key in _chunks:
		var c: Chunk = _chunks[key]
		if not c.node.visible:
			continue
		var mid := chunk_origin(c.coord) + Vector3(chunk_size * 0.5, 0.0, chunk_size * 0.5)
		list.append([Vector2(mid.x - center.x, mid.z - center.z).length(), c])
	list.sort_custom(func(a, b): return a[0] < b[0])
	var built := 0
	for entry in list:
		if built >= max_chunks:
			break
		var c: Chunk = entry[1]
		if not c.has_collision:
			_add_collision(c)
		built += 1


## Called by GameShell when the player changes quality settings.
func set_quality(p_view_distance: float, p_lod_bias: float, p_collision_radius: float,
		p_build_budget_ms: float) -> void:
	view_distance = maxf(p_view_distance, 128.0)
	lod_bias = clampf(p_lod_bias, 0.25, 3.0)
	collision_radius = maxf(p_collision_radius, chunk_size)
	build_budget_ms = clampf(p_build_budget_ms, 0.5, 20.0)


## Prefers flat, dry, low-altitude ground near the middle of the world.
func find_spawn_point() -> Vector3:
	var best := Vector3(0.0, 0.0, 0.0)
	var best_score := -INF
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed
	for attempt in range(220):
		var x := rng.randf_range(-half_world * 0.55, half_world * 0.55)
		var z := rng.randf_range(-half_world * 0.55, half_world * 0.55)
		var h := get_height(x, z)
		if h < sea_level + 3.0 or h > 95.0:
			continue
		var slope := get_slope(x, z)
		if slope > 0.22:
			continue
		# Prefer near the middle, gently varied ground, some biome variety nearby.
		var centre_bias := 1.0 - Vector2(x, z).length() / (half_world * 0.8)
		var score := centre_bias * 2.0 - slope * 3.0 + rng.randf() * 0.4
		if score > best_score:
			best_score = score
			best = Vector3(x, h, z)
	if best_score == -INF:
		best = Vector3(0.0, get_height(0.0, 0.0), 0.0)
	return best


## True if this world position is under a water surface (rivers / ocean).
func is_underwater(x: float, z: float, p_water_level: float = 0.0) -> bool:
	return get_height(x, z) < p_water_level


# ----------------------------------------------------------------------------- 
# MATH HELPERS
# -----------------------------------------------------------------------------
static func _sstep(v: float, a: float, b: float) -> float:
	var t: float = (v - a) / maxf(b - a, 0.00001)
	t = clampf(t, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


## Flat-topped staircase with controllable cliff sharpness.
static func _terrace(v: float, steps: float, sharpness: float) -> float:
	var s: float = v * steps
	var base: float = floor(s)
	var frac: float = s - base
	var k: float = clampf((frac - 0.5) / maxf(sharpness, 0.001) + 0.5, 0.0, 1.0)
	var eased: float = k * k * (3.0 - 2.0 * k)
	return (base + eased) / steps


# ----------------------------------------------------------------------------- 
# DIAGNOSTICS
# -----------------------------------------------------------------------------
func get_stats() -> Dictionary:
	var visible := 0
	var colliders := 0
	for key in _chunks:
		var c: Chunk = _chunks[key]
		if c.node.visible:
			visible += 1
		if c.has_collision:
			colliders += 1
	return {
		"chunks": _chunks.size(),
		"visible": visible,
		"colliders": colliders,
		"carves": _carve_count,
		"seed": world_seed,
		"chunk_size": chunk_size,
	}
