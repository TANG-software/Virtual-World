extends Node3D
class_name FloraSystem
##
## VIRTUAL WORLD — patch-streamed forest.
## -----------------------------------------------------------------------------
## The world is culled at 100 m (the render distance the project settled on), so
## the only way to look like a real forest is to spend the whole budget on the
## near field. This system does that by streaming the vegetation in patches:
##
##   * the world is cut into 32 m patches
##   * a patch is generated when it comes within view_distance of the player,
##     and freed when it falls out of range again
##   * every patch is built deterministically from its coordinate and the world
##     seed, so walking away and back reproduces exactly the same forest
##   * two detail levels per species: full inside `lod_near`, about a third of
##     the triangles beyond it
##   * generation is spread over frames by a millisecond budget, nearest first,
##     so moving never stalls the frame rate
##
## Because only ~40 patches exist at once instead of the whole map, each patch
## can afford to be genuinely dense — which is what the reference photographs
## show. A sparse world seen far away never looks like a forest; a dense world
## seen 100 m deep does.
##
## SPECIES (matched to the photographs)
##   conifer     tall, bare mossy trunk, stacked drooping needle whorls
##   birch       slim pale trunk with dark lenticels, light airy crown
##   broadleaf   multi-stem arching understory tree, bright green
##   fern        sword fern, arching fronds, the dominant understory plant
##   shrub       salal-like low evergreen
##   grass       meadow tuft
##   flower      wildflower, colour per instance
##   log         mossy fallen log
##   boulder     mossy rock
##   reed        river margin
##   lily pad    pond surface
##
## REUSE. `setup()` accepts any object implementing:
##   sea_level : float, world_seed : int
##   sample_column(x, z) -> Vector4(height, mountain, plateau, river_bank)
##   get_height(x, z) -> float
## and an optional water provider with `get_ponds()`.
## -----------------------------------------------------------------------------

signal patch_built(coord: Vector2i)

# --- species --------------------------------------------------------------
const SP_CONIFER := 0
const SP_BIRCH := 1
const SP_BROADLEAF := 2
const SP_FERN := 3
const SP_SHRUB := 4
const SP_GRASS := 5
const SP_FLOWER := 6
const SP_LOG := 7
const SP_BOULDER := 8
const SP_REED := 9
const SP_LILY := 10
const SPECIES_COUNT := 11

# =============================================================================
# EXPORTS
# =============================================================================
@export_group("Streaming")
## Edge length of one vegetation patch, in metres.
@export var patch_size: float = 32.0
## Nothing is drawn past this distance. This is the project-wide render limit.
@export var view_distance: float = 100.0
## Full-detail geometry inside this radius, reduced detail beyond it.
@export var lod_near: float = 40.0
## Patches are freed a little beyond the view distance so they do not thrash.
@export var free_margin: float = 1.35
## Milliseconds of patch generation allowed per frame.
@export var frame_budget_ms: float = 4.0
## Multiplier driven by the graphics setting.
@export var density_scale: float = 1.0

@export_group("Ecology")
## Trees stop above this altitude.
@export var tree_line: float = 150.0
@export var shore_margin: float = 1.2
## River-bank factor above which trees and shrubs refuse to grow.
@export var bank_veto: float = 0.14

@export_group("Density per patch")
## Candidate spacing for each layer, in metres. Smaller = denser = slower.
@export var tree_spacing: float = 2.4
@export var understory_spacing: float = 1.35
@export var ground_spacing: float = 1.25
## Probability multipliers, so one quality slider scales the whole forest.
@export var tree_fill: float = 1.0
@export var understory_fill: float = 0.78
@export var ground_fill: float = 0.70
@export var log_chance: float = 0.60
@export var boulder_chance: float = 0.90

@export_group("Look")
@export var cast_shadows: bool = true

# =============================================================================
# INTERNALS
# =============================================================================
class Species:
	var id: int = 0
	var label: String = ""
	var mesh_near: ArrayMesh
	var mesh_far: ArrayMesh
	var material: ShaderMaterial
	var use_colors: bool = true
	var scale_min: float = 0.8
	var scale_max: float = 1.2
	var palette: Array = []
	var bend: float = 0.2
	var shadows: bool = true
	var is_flower: bool = false
	var sink: float = 0.0        # negative = base buried below the surface
	var tilt: float = 0.0          # 0 = grows straight up, 1 = lies on the slope
	var layer: int = 2             # 0 tree, 1 understory, 2 ground, 3 prop

class Patch:
	var coord: Vector2i
	var node: Node3D
	var detail: int = -1
	var center: Vector3 = Vector3.ZERO
	var distance: float = 0.0

var _terrain: Node
var _atmosphere: Node
var _water: Node
var _species: Dictionary = {}
var _patches: Dictionary = {}
var _queue: Array = []
var _seed: int = 1
var _sea: float = 0.0

var _forest: FastNoiseLite
var _meadow: FastNoiseLite
var _moisture: FastNoiseLite

var _quality_tier: int = 2
var _animations: bool = true
var _last_focus := Vector3(1e12, 0.0, 1e12)

var _lily_node: Node3D
var _lily_center := Vector3(1e12, 0.0, 1e12)

# Audit counters, read by tools/pillar_diagnose.gd.
var audit_plants: int = 0
var audit_underwater: int = 0
var audit_floating: int = 0

# =============================================================================
# SETUP
# =============================================================================
func setup(p_terrain: Node, p_atmosphere: Node = null, p_water: Node = null) -> void:
	_terrain = p_terrain
	_atmosphere = p_atmosphere
	_water = p_water
	if _terrain == null:
		push_error("FloraSystem.setup(): terrain source is null")
		return
	_seed = int(_terrain.get("world_seed")) if _terrain.get("world_seed") != null else 1
	_sea = float(_terrain.get("sea_level")) if _terrain.get("sea_level") != null else 0.0

	_forest = _noise(_seed + 811, 0.0075, 3)
	_meadow = _noise(_seed + 823, 0.0105, 2)
	_moisture = _noise(_seed + 837, 0.0140, 2)

	_build_species()
	_refresh_wind()


func _noise(s: int, freq: float, octaves: int) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.seed = s
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = freq
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = octaves
	return n


func _foliage_material(bend: float, translucency: float, flat: bool) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	var sh: Shader = load("res://shaders/flora_foliage.gdshader")
	if sh != null:
		m.shader = sh
	m.set_shader_parameter("bend_amount", bend)
	m.set_shader_parameter("translucency", translucency)
	m.set_shader_parameter("water_flat", 1.0 if flat else 0.0)
	m.set_shader_parameter("sway", 1.0 if _animations else 0.0)
	return m


func _flower_material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	var sh: Shader = load("res://shaders/flora_flower.gdshader")
	if sh != null:
		m.shader = sh
	m.set_shader_parameter("sway", 1.0 if _animations else 0.0)
	return m


# =============================================================================
# SPECIES CATALOG
# =============================================================================
func _build_species() -> void:
	_species.clear()

	# ---- conifer: the dominant tree, tall and dark -----------------------
	var con_a := Color(0.055, 0.135, 0.085)
	var con_b := Color(0.125, 0.235, 0.130)
	_add(SP_CONIFER, "conifer",
			FloraMeshes.build_conifer(_seed + 1, 24.0, 2.9, 0,
					Color(0.200, 0.150, 0.115), Color(0.300, 0.225, 0.170),
					Color(0.230, 0.330, 0.150), con_a, con_b),
			FloraMeshes.build_conifer(_seed + 1, 24.0, 2.9, 1,
					Color(0.200, 0.150, 0.115), Color(0.300, 0.225, 0.170),
					Color(0.230, 0.330, 0.150), con_a, con_b),
			_foliage_material(0.055, 0.30, false), 0.70, 1.30,
			[Color(0.86, 0.94, 0.88), Color(0.78, 0.90, 0.80), Color(0.96, 1.0, 0.92),
			 Color(0.70, 0.84, 0.76)], 0.055, -0.30, 0.0, 0)

	# ---- birch: pale trunk, light crown -----------------------------------
	var birch_a := Color(0.300, 0.430, 0.175)
	var birch_b := Color(0.460, 0.560, 0.230)
	_add(SP_BIRCH, "birch",
			FloraMeshes.build_birch(_seed + 2, 15.0, 2.2, 0,
					Color(0.855, 0.845, 0.795), Color(0.215, 0.205, 0.180),
					birch_a, birch_b),
			FloraMeshes.build_birch(_seed + 2, 15.0, 2.2, 1,
					Color(0.855, 0.845, 0.795), Color(0.215, 0.205, 0.180),
					birch_a, birch_b),
			_foliage_material(0.10, 0.55, false), 0.72, 1.32,
			[Color(1.0, 1.0, 0.90), Color(0.94, 1.0, 0.84), Color(1.0, 0.98, 0.80)], 0.10, -0.25, 0.0, 0)

	# ---- broadleaf understory ---------------------------------------------
	var bl_a := Color(0.150, 0.290, 0.110)
	var bl_b := Color(0.310, 0.450, 0.170)
	_add(SP_BROADLEAF, "broadleaf",
			FloraMeshes.build_broadleaf(_seed + 3, 6.5, 2.2, 0,
					Color(0.240, 0.200, 0.150), Color(0.330, 0.280, 0.200), bl_a, bl_b),
			FloraMeshes.build_broadleaf(_seed + 3, 6.5, 2.2, 1,
					Color(0.240, 0.200, 0.150), Color(0.330, 0.280, 0.200), bl_a, bl_b),
			_foliage_material(0.14, 0.52, false), 0.72, 1.35,
			[Color(0.94, 1.0, 0.86), Color(1.0, 0.98, 0.82), Color(0.86, 0.96, 0.84)], 0.14, -0.22, 0.0, 1)

	# ---- sword fern: the understory that defines the look -----------------
	_add(SP_FERN, "fern",
			FloraMeshes.build_fern(_seed + 4, 1.05, 1.15, 0,
					Color(0.140, 0.230, 0.090), Color(0.115, 0.260, 0.100),
					Color(0.235, 0.390, 0.145)),
			FloraMeshes.build_fern(_seed + 4, 1.05, 1.15, 1,
					Color(0.140, 0.230, 0.090), Color(0.115, 0.260, 0.100),
					Color(0.235, 0.390, 0.145)),
			_foliage_material(0.30, 0.58, false), 0.70, 1.45,
			[Color(0.92, 1.0, 0.88), Color(0.84, 0.96, 0.84), Color(1.0, 1.0, 0.92)], 0.30, -0.16, 0.55, 1)

	# ---- salal shrub ------------------------------------------------------
	_add(SP_SHRUB, "shrub",
			FloraMeshes.build_shrub(_seed + 5, 1.15, 1.0, 0,
					Color(0.235, 0.195, 0.135), Color(0.130, 0.270, 0.115),
					Color(0.260, 0.400, 0.165)),
			FloraMeshes.build_shrub(_seed + 5, 1.15, 1.0, 1,
					Color(0.235, 0.195, 0.135), Color(0.130, 0.270, 0.115),
					Color(0.260, 0.400, 0.165)),
			_foliage_material(0.20, 0.52, false), 0.72, 1.40,
			[Color(0.94, 1.0, 0.88), Color(1.0, 0.96, 0.82), Color(0.86, 0.98, 0.84)], 0.20, -0.16, 0.45, 1)

	# ---- meadow grass -----------------------------------------------------
	_add(SP_GRASS, "grass",
			FloraMeshes.build_grass(_seed + 6, 0.55, 7, 0.050,
					Color(0.105, 0.190, 0.080), Color(0.330, 0.430, 0.150)),
			FloraMeshes.build_grass(_seed + 6, 0.55, 4, 0.050,
					Color(0.105, 0.190, 0.080), Color(0.330, 0.430, 0.150)),
			_foliage_material(0.55, 0.60, false), 0.65, 1.50,
			[Color(0.94, 1.0, 0.82), Color(1.0, 0.96, 0.74), Color(0.86, 0.98, 0.86)], 0.55, -0.12, 0.60, 2)

	# ---- wildflower -------------------------------------------------------
	var flower := _add(SP_FLOWER, "wildflower",
			FloraMeshes.build_flower(_seed + 7, 0.36, 0.080, 6,
					Color(0.170, 0.300, 0.120), Color(0.200, 0.340, 0.140)),
			FloraMeshes.build_flower(_seed + 7, 0.36, 0.080, 4,
					Color(0.170, 0.300, 0.120), Color(0.200, 0.340, 0.140)),
			_flower_material(), 0.70, 1.45,
			[Color(0.96, 0.96, 0.94), Color(0.86, 0.16, 0.13), Color(0.98, 0.78, 0.16),
			 Color(0.36, 0.46, 0.90), Color(0.62, 0.34, 0.82), Color(0.94, 0.52, 0.72)],
			0.55, -0.10, 0.55, 2)
	flower.is_flower = true

	# ---- fallen log -------------------------------------------------------
	_add(SP_LOG, "log",
			FloraMeshes.build_log(_seed + 8, 7.0, 0.42, 0,
					Color(0.240, 0.185, 0.135), Color(0.330, 0.265, 0.190),
					Color(0.200, 0.330, 0.140)),
			FloraMeshes.build_log(_seed + 8, 7.0, 0.42, 1,
					Color(0.240, 0.185, 0.135), Color(0.330, 0.265, 0.190),
					Color(0.200, 0.330, 0.140)),
			_foliage_material(0.0, 0.0, false), 0.75, 1.35,
			[Color(0.92, 1.0, 0.90), Color(1.0, 0.98, 0.86), Color(0.86, 0.96, 0.86)],
			0.0, -0.16, 0.0, 3)

	# ---- mossy boulder ----------------------------------------------------
	_add(SP_BOULDER, "boulder",
			FloraMeshes.build_boulder(_seed + 9, 0.9, 0,
					Color(0.300, 0.290, 0.275), Color(0.440, 0.425, 0.400),
					Color(0.205, 0.330, 0.145)),
			FloraMeshes.build_boulder(_seed + 9, 0.9, 1,
					Color(0.300, 0.290, 0.275), Color(0.440, 0.425, 0.400),
					Color(0.205, 0.330, 0.145)),
			_foliage_material(0.0, 0.0, false), 0.55, 1.60,
			[Color(0.94, 1.0, 0.94), Color(1.0, 1.0, 0.92), Color(0.86, 0.94, 0.88)],
			0.0, -0.28, 0.0, 3)

	# ---- reed -------------------------------------------------------------
	_add(SP_REED, "reed",
			FloraMeshes.build_reed(_seed + 10, 1.35,
					Color(0.180, 0.250, 0.110), Color(0.330, 0.400, 0.170),
					Color(0.340, 0.240, 0.150)),
			FloraMeshes.build_reed(_seed + 10, 1.35,
					Color(0.180, 0.250, 0.110), Color(0.330, 0.400, 0.170),
					Color(0.340, 0.240, 0.150)),
			_foliage_material(0.42, 0.58, false), 0.70, 1.35,
			[Color(1.0, 0.98, 0.84), Color(0.94, 1.0, 0.86), Color(1.0, 0.92, 0.76)], 0.42, -0.14, 0.45, 1)

	# ---- lily pad ---------------------------------------------------------
	_add(SP_LILY, "lily pad",
			FloraMeshes.build_lily_pad(_seed + 11, 0.34,
					Color(0.100, 0.240, 0.110), Color(0.220, 0.380, 0.150)),
			FloraMeshes.build_lily_pad(_seed + 11, 0.34,
					Color(0.100, 0.240, 0.110), Color(0.220, 0.380, 0.150)),
			_foliage_material(0.0, 0.30, true), 0.70, 1.30,
			[Color(0.92, 1.0, 0.86), Color(1.0, 0.98, 0.82), Color(0.86, 0.96, 0.84)],
			0.0, -0.02, 0.0, 3)


func _add(id: int, label: String, near_mesh: ArrayMesh, far_mesh: ArrayMesh,
		material: ShaderMaterial, scale_min: float, scale_max: float,
		palette: Array, bend: float, sink: float, tilt: float, layer: int) -> Species:
	var s := Species.new()
	s.id = id
	s.label = label
	s.mesh_near = near_mesh
	s.mesh_far = far_mesh if far_mesh != null else near_mesh
	s.material = material
	s.scale_min = scale_min
	s.scale_max = scale_max
	s.palette = palette
	s.bend = bend
	s.sink = sink
	s.tilt = tilt
	s.layer = layer
	s.use_colors = not (id == SP_FLOWER)
	s.shadows = cast_shadows and layer <= 1
	_species[id] = s
	return s


func _refresh_wind() -> void:
	var dir := Vector2(0.92, 0.39)
	var strength := 0.45
	if _atmosphere != null:
		if _atmosphere.has_method("get_wind_direction"):
			dir = _atmosphere.call("get_wind_direction")
		if _atmosphere.has_method("get_wind_strength"):
			strength = 0.45 * float(_atmosphere.call("get_wind_strength"))
	for id in _species:
		var s: Species = _species[id]
		if s.material == null:
			continue
		s.material.set_shader_parameter("wind_dir", dir)
		s.material.set_shader_parameter("wind_strength", strength)
		s.material.set_shader_parameter("sway", 1.0 if _animations else 0.0)


# =============================================================================
# PUBLIC API
# =============================================================================
## Call every frame with the player position. Cheap: it only manages patches.
func populate(focus: Vector3) -> void:
	if _terrain == null:
		return
	_last_focus = focus
	var centre := _patch_of(focus)
	var reach := int(ceil(view_distance / patch_size)) + 1

	# 1) Queue missing patches and retire distant ones.
	for dz in range(-reach, reach + 1):
		for dx in range(-reach, reach + 1):
			var coord := Vector2i(centre.x + dx, centre.y + dz)
			var pc := _patch_center(coord)
			var dist := Vector2(pc.x - focus.x, pc.z - focus.z).length()
			var exists: bool = _patches.has(coord)

			if dist <= view_distance + patch_size * 0.6:
				var want := 0 if dist <= lod_near else 1
				if not exists:
					_queue.append(coord)
				elif _patches[coord].detail != want:
					# Rebuild only when it has clearly crossed the band, so a
					# player standing on the threshold does not thrash.
					var band := lod_near if _patches[coord].detail == 0 else lod_near + 8.0
					if absf(dist - band) < 3.0 or (want == 0 and dist < lod_near - 4.0) \
							or (want == 1 and dist > lod_near + 8.0):
						_free_patch(coord)
						_queue.append(coord)
			elif exists and dist > view_distance * free_margin:
				_free_patch(coord)

	# 2) Build within the frame budget, nearest first.
	_process_queue(focus)
	_update_lilies(focus)


func is_populating() -> bool:
	return not _queue.is_empty()


## Build every queued patch right now. Tools and tests only.
func flush_all(focus: Vector3) -> void:
	var guard := 0
	while guard < 400:
		guard += 1
		populate(focus)
		if _queue.is_empty():
			break
		var t0 := Time.get_ticks_usec()
		while not _queue.is_empty() and Time.get_ticks_usec() - t0 < 200000:
			_build_one(focus)


func set_quality(tier: int, animations: bool, p_density: float = 1.0) -> void:
	_quality_tier = clampi(tier, 0, 3)
	_animations = animations
	density_scale = clampf(p_density, 0.0, 2.0)

	match _quality_tier:
		0:
			density_scale *= 0.40
		1:
			density_scale *= 0.70
		2:
			pass
		_:
			density_scale *= 1.15

	_refresh_wind()
	# Rebuild everything so the new density applies.
	_clear_all()


func set_animations_enabled(enabled: bool) -> void:
	_animations = enabled
	_refresh_wind()


func set_view_distance(d: float) -> void:
	view_distance = clampf(d, 40.0, 300.0)
	_clear_all()


func get_stats() -> Dictionary:
	var counts := {}
	var total := 0
	var nodes := 0
	for coord in _patches:
		var p: Patch = _patches[coord]
		if p.node == null:
			continue
		for child in p.node.get_children():
			var mm := child as MultiMeshInstance3D
			if mm == null or mm.multimesh == null:
				continue
			nodes += 1
			var n := mm.multimesh.instance_count
			total += n
			var key := str(mm.get_meta("species", "?"))
			counts[key] = int(counts.get(key, 0)) + n
	counts["total"] = total
	counts["patches"] = _patches.size()
	counts["draw_nodes"] = nodes
	counts["queued"] = _queue.size()
	counts["audit_underwater"] = audit_underwater
	counts["audit_floating"] = audit_floating
	return counts


func get_mesh_stats() -> Dictionary:
	var out := {}
	for id in _species:
		var sp: Species = _species[id]
		out[sp.label] = [_tri_count(sp.mesh_near), _tri_count(sp.mesh_far)]
	return out


func _tri_count(mesh: Mesh) -> int:
	if mesh == null:
		return 0
	var tris := 0
	var surfaces := mesh.get_surface_count()
	for i in range(surfaces):
		var arrays: Array = mesh.surface_get_arrays(i)
		if arrays == null or arrays.size() <= Mesh.ARRAY_VERTEX:
			continue
		var idx: Variant = arrays[Mesh.ARRAY_INDEX]
		var verts: Variant = arrays[Mesh.ARRAY_VERTEX]
		if idx is PackedInt32Array and (idx as PackedInt32Array).size() > 0:
			tris += (idx as PackedInt32Array).size() / 3
		elif verts is PackedVector3Array:
			tris += (verts as PackedVector3Array).size() / 3
	return tris


# =============================================================================
# PATCH MANAGEMENT
# =============================================================================
func _patch_of(pos: Vector3) -> Vector2i:
	return Vector2i(int(floor(pos.x / patch_size)), int(floor(pos.z / patch_size)))


func _patch_center(coord: Vector2i) -> Vector3:
	return Vector3((float(coord.x) + 0.5) * patch_size, 0.0,
			(float(coord.y) + 0.5) * patch_size)


func _clear_all() -> void:
	for coord in _patches:
		_free_patch(coord)
	_patches.clear()
	_queue.clear()
	if _lily_node != null:
		_lily_node.queue_free()
		_lily_node = null


func _free_patch(coord: Vector2i) -> void:
	if not _patches.has(coord):
		return
	var p: Patch = _patches[coord]
	if p.node != null:
		p.node.queue_free()
	_patches.erase(coord)


func _process_queue(focus: Vector3) -> void:
	if _queue.is_empty():
		return
	# Nearest first, so the world fills in around the player rather than at random.
	_queue.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return _patch_center(a).distance_squared_to(focus) \
				< _patch_center(b).distance_squared_to(focus))
	var t0 := Time.get_ticks_usec()
	var budget := int(frame_budget_ms * 1000.0)
	while not _queue.is_empty() and Time.get_ticks_usec() - t0 < budget:
		_build_one(focus)


func _build_one(focus: Vector3) -> void:
	if _queue.is_empty():
		return
	var coord: Vector2i = _queue.pop_front()
	if _patches.has(coord):
		return
	var centre := _patch_center(coord)
	var dist := Vector2(centre.x - focus.x, centre.z - focus.z).length()
	if dist > view_distance * free_margin:
		return
	_build_patch(coord, 0 if dist <= lod_near else 1)
	patch_built.emit(coord)


## Build one patch: sample the ground once, then place every layer from it.
func _build_patch(coord: Vector2i, detail: int) -> void:
	var t0 := Time.get_ticks_usec()
	var origin := Vector3(float(coord.x) * patch_size, 0.0, float(coord.y) * patch_size)

	# --- ground sample grid ------------------------------------------------
	# 3 m spacing plus curvature-driven re-sampling follows terrace steps and
	# river banks closely enough that plants sit on the surface, not above it.
	var cells := int(ceil(patch_size / 3.0)) + 1
	var grid := PackedFloat32Array()
	var bank := PackedFloat32Array()
	grid.resize(cells * cells)
	bank.resize(cells * cells)
	var step := patch_size / float(cells - 1)
	for j in range(cells):
		for i in range(cells):
			var wx := origin.x + float(i) * step
			var wz := origin.z + float(j) * step
			var col: Vector4 = _terrain.call("sample_column", wx, wz)
			grid[j * cells + i] = col.x
			bank[j * cells + i] = col.w

	# Gradient grid: slope is needed for every candidate, so derive it once per
	# grid point instead of four interpolated height reads per plant.
	var gx := PackedFloat32Array()
	var gz := PackedFloat32Array()
	gx.resize(cells * cells)
	gz.resize(cells * cells)
	for j in range(cells):
		for i in range(cells):
			var i0 := maxi(i - 1, 0)
			var i1 := mini(i + 1, cells - 1)
			var j0 := maxi(j - 1, 0)
			var j1 := mini(j + 1, cells - 1)
			gx[j * cells + i] = (grid[j * cells + i1] - grid[j * cells + i0]) \
					/ (float(i1 - i0) * step)
			gz[j * cells + i] = (grid[j1 * cells + i] - grid[j0 * cells + i]) \
					/ (float(j1 - j0) * step)

	var rng := Rand.new(int(coord.x) * 73856093 ^ int(coord.y) * 19349663 ^ _seed)
	# Far patches are behind ~70% fog, so they carry 55% of the density. This is
	# where most of the frame budget is won back.
	var far := 1.0 if detail == 0 else 0.55
	# Far patches also use a coarser candidate grid: at 60 m the eye cannot tell
	# a 2.4 m grid from a 3.4 m one through the fog, but the frame time can.
	var grid_scale := 1.0 if detail == 0 else 1.4
	var node := Node3D.new()
	node.name = "Patch_%d_%d" % [coord.x, coord.y]
	node.position = Vector3.ZERO
	var buckets := {}

	# --- trees --------------------------------------------------------------
	var tree_n := maxi(1, int(patch_size / (tree_spacing * grid_scale)))
	var tree_step := patch_size / float(tree_n)
	for j in range(tree_n):
		for i in range(tree_n):
			var x := origin.x + (float(i) + rng.next()) * tree_step
			var z := origin.z + (float(j) + rng.next()) * tree_step
			_try_tree(x, z, grid, gx, gz, bank, cells, step, origin, rng, buckets, detail, far)

	# --- understory: ferns, shrubs, reeds ------------------------------------
	var und_n := maxi(1, int(patch_size / (understory_spacing * grid_scale)))
	var und_step := patch_size / float(und_n)
	for j in range(und_n):
		for i in range(und_n):
			var x := origin.x + (float(i) + rng.next()) * und_step
			var z := origin.z + (float(j) + rng.next()) * und_step
			_try_understory(x, z, grid, gx, gz, bank, cells, step, origin, rng, buckets, detail, far)

	# --- ground cover: grass, flowers ---------------------------------------
	var gnd_n := maxi(1, int(patch_size / (ground_spacing * grid_scale)))
	var gnd_step := patch_size / float(gnd_n)
	for j in range(gnd_n):
		for i in range(gnd_n):
			var x := origin.x + (float(i) + rng.next()) * gnd_step
			var z := origin.z + (float(j) + rng.next()) * gnd_step
			_try_ground(x, z, grid, gx, gz, bank, cells, step, origin, rng, buckets, detail, far)

	# --- props: logs and boulders -------------------------------------------
	if rng.next() < log_chance:
		var lx := origin.x + rng.next() * patch_size
		var lz := origin.z + rng.next() * patch_size
		_try_log(lx, lz, grid, gx, gz, bank, cells, step, origin, rng, buckets, detail)
	if rng.next() < boulder_chance:
		var bx := origin.x + rng.next() * patch_size
		var bz := origin.z + rng.next() * patch_size
		_try_boulder(bx, bz, grid, gx, gz, bank, cells, step, origin, rng, buckets, detail)

	# --- commit -------------------------------------------------------------
	for id in buckets:
		_make_node(node, id, buckets[id], detail)

	if node.get_child_count() == 0:
		node.queue_free()
		return

	var p := Patch.new()
	p.coord = coord
	p.node = node
	p.detail = detail
	p.center = _patch_center(coord)
	add_child(node)
	_patches[coord] = p
	patch_built.emit(coord)


func _make_node(parent: Node3D, id: int, entries: Array, detail: int) -> void:
	var spec: Species = _species[id]
	if spec == null or entries.size() < 2:
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = spec.use_colors
	mm.use_custom_data = true
	mm.mesh = spec.mesh_near if detail == 0 else spec.mesh_far
	mm.instance_count = entries.size()
	for i in range(entries.size()):
		var e: Array = entries[i]
		mm.set_instance_transform(i, e[0])
		if spec.use_colors:
			mm.set_instance_color(i, e[1])
		mm.set_instance_custom_data(i, e[2])

	var node := MultiMeshInstance3D.new()
	node.name = spec.label.replace(" ", "_")
	node.multimesh = mm
	node.material_override = spec.material
	node.cast_shadow = (GeometryInstance3D.SHADOW_CASTING_SETTING_ON if spec.shadows
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	node.extra_cull_margin = 2.0
	node.set_meta("species", spec.label)
	parent.add_child(node)


# =============================================================================
# PLACEMENT HELPERS
# =============================================================================
## Bilinear height lookup in the patch grid.
func _h(grid: PackedFloat32Array, cells: int, step: float, origin: Vector3,
		x: float, z: float) -> float:
	var fx := clampf((x - origin.x) / step, 0.0, float(cells - 1) - 0.001)
	var fz := clampf((z - origin.z) / step, 0.0, float(cells - 1) - 0.001)
	var i := int(fx)
	var j := int(fz)
	var tx := fx - float(i)
	var tz := fz - float(j)
	var h00 := grid[j * cells + i]
	var h10 := grid[j * cells + i + 1]
	var h01 := grid[(j + 1) * cells + i]
	var h11 := grid[(j + 1) * cells + i + 1]
	return lerpf(lerpf(h00, h10, tx), lerpf(h01, h11, tx), tz)


func _b(bank: PackedFloat32Array, cells: int, step: float, origin: Vector3,
		x: float, z: float) -> float:
	var fx := clampf((x - origin.x) / step, 0.0, float(cells - 1) - 0.001)
	var fz := clampf((z - origin.z) / step, 0.0, float(cells - 1) - 0.001)
	var i := int(fx)
	var j := int(fz)
	var tx := fx - float(i)
	var tz := fz - float(j)
	var b00 := bank[j * cells + i]
	var b10 := bank[j * cells + i + 1]
	var b01 := bank[(j + 1) * cells + i]
	var b11 := bank[(j + 1) * cells + i + 1]
	return lerpf(lerpf(b00, b10, tx), lerpf(b01, b11, tx), tz)


## Second difference of the grid around a point. Where the ground is smooth the
## bilinear height is already exact; where it is not (terrace steps, river banks)
## this is large and the caller should sample the real surface instead.
func _curvature(grid: PackedFloat32Array, cells: int, step: float, origin: Vector3,
		x: float, z: float) -> float:
	var fx := clampf((x - origin.x) / step, 1.0, float(cells - 2) - 0.001)
	var fz := clampf((z - origin.z) / step, 1.0, float(cells - 2) - 0.001)
	var i := int(fx)
	var j := int(fz)
	var c := grid[j * cells + i]
	var dx := absf(grid[j * cells + i - 1] - 2.0 * c + grid[j * cells + i + 1])
	var dz := absf(grid[(j - 1) * cells + i] - 2.0 * c + grid[(j + 1) * cells + i])
	return dx + dz


## Surface normal interpolated from the precomputed gradient grid.
func _normal_g(gx: PackedFloat32Array, gz: PackedFloat32Array, cells: int,
		step: float, origin: Vector3, x: float, z: float) -> Vector3:
	var fx := clampf((x - origin.x) / step, 0.0, float(cells - 1) - 0.001)
	var fz := clampf((z - origin.z) / step, 0.0, float(cells - 1) - 0.001)
	var i := int(fx)
	var j := int(fz)
	var tx := fx - float(i)
	var tz := fz - float(j)
	var a := j * cells + i
	var dx := lerpf(lerpf(gx[a], gx[a + 1], tx), lerpf(gx[a + cells], gx[a + cells + 1], tx), tz)
	var dz := lerpf(lerpf(gz[a], gz[a + 1], tx), lerpf(gz[a + cells], gz[a + cells + 1], tx), tz)
	return Vector3(-dx, 1.0, -dz).normalized()


func _try_tree(x: float, z: float, grid: PackedFloat32Array,
		gx: PackedFloat32Array, gz: PackedFloat32Array, bank: PackedFloat32Array,
		cells: int, step: float, origin: Vector3, rng: Rand, buckets: Dictionary,
		detail: int, far: float) -> void:
	var y := _h(grid, cells, step, origin, x, z)
	if y < _sea + shore_margin + 1.4:
		return
	if _b(bank, cells, step, origin, x, z) > bank_veto:
		return
	var n := _normal_g(gx, gz, cells, step, origin, x, z)
	if 1.0 - n.y > 0.46:
		return

	# Forest density: stands with clearings, not confetti.
	var forest := _forest.get_noise_2d(x, z) * 0.5 + 0.5
	forest = _smoothstep(forest, 0.34, 0.62)
	if rng.next() > (0.12 + forest * 0.88 * tree_fill * density_scale) * far:
		return

	# Species by altitude and moisture: conifers dominate, birches take the
	# damp middle, broadleaf fills the understory band.
	var sid: int
	var r := rng.next()
	var moist := _moisture.get_noise_2d(x, z) * 0.5 + 0.5
	if y > tree_line - 30.0:
		if y > tree_line:
			return
		sid = SP_CONIFER
	elif y > 62.0:
		sid = SP_CONIFER if r < 0.72 else (SP_BIRCH if moist > 0.48 else SP_BROADLEAF)
	else:
		sid = SP_CONIFER if r < 0.42 else (SP_BIRCH if r < 0.74 else SP_BROADLEAF)

	_emit(buckets, sid, x, y, z, rng, Vector3.UP, detail,
			_curvature(grid, cells, step, origin, x, z) > 0.60)


func _try_understory(x: float, z: float, grid: PackedFloat32Array,
		gx: PackedFloat32Array, gz: PackedFloat32Array, bank: PackedFloat32Array, cells: int, step: float, origin: Vector3,
		rng: Rand, buckets: Dictionary, detail: int, far: float) -> void:
	var y := _h(grid, cells, step, origin, x, z)
	if y < _sea + shore_margin:
		return
	var b := _b(bank, cells, step, origin, x, z)
	var n := _normal_g(gx, gz, cells, step, origin, x, z)
	if 1.0 - n.y > 0.62:
		return

	# Reeds own the wet margin.
	if b > 0.13:
		if rng.next() < 0.55 * density_scale:
			_emit(buckets, SP_REED, x, y, z, rng, n, detail,
					_curvature(grid, cells, step, origin, x, z) > 0.60)
		return

	var forest := _forest.get_noise_2d(x, z) * 0.5 + 0.5
	var r := rng.next()
	# Ferns are the dominant understory plant in the photographs, and they
	# thicken where the canopy closes.
	var fern_chance := (0.28 + forest * 0.55) * understory_fill * density_scale * far
	var curved := _curvature(grid, cells, step, origin, x, z) > 0.60
	if r < fern_chance:
		_emit(buckets, SP_FERN, x, y, z, rng, n, detail, curved)
	elif r < fern_chance + 0.22 * understory_fill * density_scale:
		_emit(buckets, SP_SHRUB, x, y, z, rng, n, detail, curved)


func _try_ground(x: float, z: float, grid: PackedFloat32Array,
		gx: PackedFloat32Array, gz: PackedFloat32Array, bank: PackedFloat32Array,
		cells: int, step: float, origin: Vector3, rng: Rand, buckets: Dictionary,
		detail: int, far: float) -> void:
	var y := _h(grid, cells, step, origin, x, z)
	if y < _sea + shore_margin:
		return
	var n := _normal_g(gx, gz, cells, step, origin, x, z)
	if 1.0 - n.y > 0.66:
		return
	if _b(bank, cells, step, origin, x, z) > 0.20:
		return

	var meadow := _meadow.get_noise_2d(x, z) * 0.5 + 0.5
	var forest := _forest.get_noise_2d(x, z) * 0.5 + 0.5
	var r := rng.next()

	# Flowers bloom in the open; grass covers everything.
	var flower_chance := (0.05 + meadow * 0.40) * (1.0 - forest * 0.7) * density_scale * far
	var curved := _curvature(grid, cells, step, origin, x, z) > 0.60
	if r < flower_chance:
		_emit(buckets, SP_FLOWER, x, y, z, rng, n, detail, curved)
	elif r < flower_chance + ground_fill * density_scale * far:
		_emit(buckets, SP_GRASS, x, y, z, rng, n, detail, curved)


func _try_log(x: float, z: float, grid: PackedFloat32Array,
		gx: PackedFloat32Array, gz: PackedFloat32Array, bank: PackedFloat32Array,
		cells: int, step: float, origin: Vector3, rng: Rand, buckets: Dictionary,
		detail: int) -> void:
	var y := _h(grid, cells, step, origin, x, z)
	if y < _sea + shore_margin + 0.6:
		return
	if _b(bank, cells, step, origin, x, z) > 0.22:
		return
	var n := _normal_g(gx, gz, cells, step, origin, x, z)
	if 1.0 - n.y > 0.40:
		return
	_emit(buckets, SP_LOG, x, y, z, rng, n, detail, true)


func _try_boulder(x: float, z: float, grid: PackedFloat32Array,
		gx: PackedFloat32Array, gz: PackedFloat32Array, bank: PackedFloat32Array, cells: int, step: float, origin: Vector3,
		rng: Rand, buckets: Dictionary, detail: int) -> void:
	var y := _h(grid, cells, step, origin, x, z)
	if y < _sea - 1.0:
		return
	_emit(buckets, SP_BOULDER, x, y, z, rng, Vector3.UP, detail,
			_curvature(grid, cells, step, origin, x, z) > 0.60)


## Push one instance into the bucket for its species.
func _emit(buckets: Dictionary, sid: int, x: float, y: float, z: float,
		rng: Rand, normal: Vector3, detail: int, curved: bool = false) -> void:
	var spec: Species = _species.get(sid)
	if spec == null:
		return

	# On curved ground the interpolated height can be off by a lot, so pay for a
	# real terrain sample. This is what keeps every plant exactly on the surface.
	if curved and _terrain != null:
		y = float(_terrain.call("get_height", x, z))

	audit_plants += 1
	if y < _sea + shore_margin - 0.001:
		audit_underwater += 1
	# Height comes from a bilinear grid, so it can drift from the true surface.
	# Sinking below the ground is invisible; hovering above it is a bug, so that
	# is what gets counted.
	if audit_plants % 16 == 0 and _terrain != null:
		var true_y := float(_terrain.call("get_height", x, z))
		if true_y < y + spec.sink - 0.12:
			audit_floating += 1

	var s := lerpf(spec.scale_min, spec.scale_max, rng.next())
	var basis := Basis().rotated(Vector3.UP, rng.next() * TAU)

	# Understory lies along the slope so nothing looks pasted on.
	if spec.tilt > 0.001 and normal.y < 0.999:
		var axis := Vector3.UP.cross(normal)
		if axis.length() > 0.001:
			var angle := Vector3.UP.angle_to(normal) * spec.tilt
			basis = Basis(axis.normalized(), angle) * basis

	basis = basis.scaled(Vector3(s, s * lerpf(0.88, 1.16, rng.next()), s))

	var xform := Transform3D(basis, Vector3(x, y + spec.sink, z))

	var tint := Color(1, 1, 1, 1)
	if not spec.palette.is_empty():
		var idx := int(rng.next() * float(spec.palette.size())) % spec.palette.size()
		var base: Color = spec.palette[idx]
		var j := lerpf(0.86, 1.14, rng.next())
		tint = Color(base.r * j, base.g * j, base.b * j, 1.0)

	var custom: Color
	if spec.is_flower:
		custom = Color(tint.r, tint.g, tint.b, rng.next())
	else:
		custom = Color(rng.next(), 0.0, 0.0, 0.0)

	if not buckets.has(sid):
		buckets[sid] = []
	buckets[sid].append([xform, tint, custom])


# =============================================================================
# LILY PADS
# =============================================================================
func _update_lilies(focus: Vector3) -> void:
	if _water == null or not _water.has_method("get_ponds"):
		return
	if focus.distance_to(_lily_center) < 30.0 and _lily_node != null:
		return
	_lily_center = focus
	if _lily_node != null:
		_lily_node.queue_free()
		_lily_node = null

	var ponds: Array = _water.call("get_ponds")
	if ponds.is_empty():
		return

	var spec: Species = _species.get(SP_LILY)
	if spec == null:
		return

	var entries: Array = []
	var rng := Rand.new(_seed + 7717)
	for pond in ponds:
		var centre: Vector3 = pond["center"]
		var radius: float = pond["radius"]
		if Vector2(centre.x - focus.x, centre.z - focus.z).length() > view_distance:
			continue
		var count := int(18.0 * clampf(density_scale, 0.3, 1.5))
		for i in range(count):
			var ang := rng.next() * TAU
			var rad := sqrt(rng.next()) * radius * 0.80
			var px := centre.x + cos(ang) * rad
			var pz := centre.z + sin(ang) * rad
			var s := lerpf(0.7, 1.35, rng.next())
			var basis := Basis().rotated(Vector3.UP, rng.next() * TAU) \
					.scaled(Vector3(s, 1.0, s))
			var tint := Color(1, 1, 1, 1)
			if not spec.palette.is_empty():
				var idx := int(rng.next() * float(spec.palette.size())) % spec.palette.size()
				tint = spec.palette[idx]
			entries.append([Transform3D(basis, Vector3(px, centre.y + 0.03, pz)),
					tint, Color(rng.next(), 0.0, 0.0, 0.0)])

	if entries.is_empty():
		return
	_lily_node = Node3D.new()
	_lily_node.name = "Lilies"
	add_child(_lily_node)
	_make_node(_lily_node, SP_LILY, entries, 0)


# =============================================================================
# MATH
# =============================================================================
static func _smoothstep(v: float, a: float, b: float) -> float:
	var t: float = (v - a) / maxf(b - a, 0.00001)
	t = clampf(t, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


## Deterministic little LCG, shared by every patch.
class Rand:
	var state: int = 1

	func _init(seed_value: int) -> void:
		state = (seed_value * 2654435761) & 0x7FFFFFFF
		if state == 0:
			state = 12345

	func next() -> float:
		state = (state * 1103515245 + 12345) & 0x7FFFFFFF
		return float(state) / float(0x7FFFFFFF)
