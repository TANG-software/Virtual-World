extends Node3D
class_name FloraSystem
##
## VIRTUAL WORLD — living vegetation layer.
## -----------------------------------------------------------------------------
## Populates the world with real, distinct plants instead of three blobs of
## "trees, rocks, grass":
##
##   TREES     spruce, pine, oak, birch          — forked branch skeletons
##   SHRUBS    round hazel bush, low sprawling bush
##   HERBS     leafy rosettes, ferns
##   FLOWERS   daisies, poppies, buttercups, cornflowers, lupines (one mesh,
##             coloured per instance, so a mixed meadow is a single draw call)
##   GRASS     short meadow tuft, tall meadow grass
##   WETLAND   reeds along river banks, lily pads on ponds
##
## WHERE things grow is decided by real ecology, not a random number:
##
##   * a low-frequency FOREST noise makes woodland arrive in stands with
##     clearings between them, instead of trees sprinkled like confetti
##   * a MEADOW noise drives where flowers bloom — meadows, not forests
##   * altitude selects the species: conifers climb, oaks stay low, birches
##     favour the damp middle ground
##   * slope, the river-bank factor from the terrain and the water level all
##     veto placement, so nothing grows in a cliff, a channel or a lake
##   * shrubs cluster at the forest edge, where real shrub layers live
##   * reeds follow the bank factor; lily pads are placed on pond surfaces
##
## COST. Populating is frame budgeted exactly like the terrain: the job walks
## candidate cells a few milliseconds at a time, so the world fills in without
## ever dropping a frame. Geometry is split into spatial regions so the frustum
## culls whole stands at once rather than drawing every plant always.
##
## REUSE. `setup()` accepts any object that implements this interface, so the
## other worlds in this repository can adopt the flora without changes:
##
##   sea_level : float
##   world_seed : int
##   sample_column(x, z) -> Vector4(height, mountain, plateau, river_bank)
##   get_height(x, z) -> float
##   get_slope(x, z) -> float            (optional)
##
## and an optional water provider with `get_ponds() -> Array[Dictionary]` where
## each entry is {"center": Vector3, "radius": float}.
## -----------------------------------------------------------------------------

signal population_started
signal population_finished

# --- species ids --------------------------------------------------------------
const SP_SPRUCE := 0
const SP_PINE := 1
const SP_OAK := 2
const SP_BIRCH := 3
const SP_BUSH := 4
const SP_LOWBUSH := 5
const SP_GRASS_SHORT := 6
const SP_GRASS_TALL := 7
const SP_FERN := 8
const SP_HERB := 9
const SP_FLOWER := 10
const SP_REED := 11
const SP_LILY := 12
const SPECIES_COUNT := 13

# --- stages -------------------------------------------------------------------
const STAGE_TREES := 0
const STAGE_SHRUBS := 1
const STAGE_GROUND := 2
const STAGE_DONE := 3

# =============================================================================
# EXPORTS
# =============================================================================
@export_group("Extent")
## Radius of the wooded area around the player, in metres.
@export var tree_radius: float = 420.0
## Ground cover only needs to exist near the camera.
@export var ground_radius: float = 145.0
## How far the player must move before the vegetation is rebuilt.
@export var refresh_distance: float = 300.0

@export_group("Density")
@export var tree_budget: int = 5000
@export var shrub_budget: int = 1400
@export var ground_budget: int = 34000
@export var lily_budget: int = 420
## Multiplier driven by the graphics setting.
@export var density_scale: float = 1.0

@export_group("Ecology")
## Trees stop above this altitude; conifers get a little further up.
@export var tree_line: float = 140.0
@export var max_tree_slope: float = 0.42
@export var max_shrub_slope: float = 0.50
@export var max_ground_slope: float = 0.58
## Nothing grows this close to the water line.
@export var shore_margin: float = 1.2
## River banks above this factor are too wet for trees and shrubs.
@export var bank_veto: float = 0.12
## Bank factor above which reeds appear.
@export var bank_reed: float = 0.16

@export_group("Performance")
@export var frame_budget_ms: float = 4.0
## Spatial buckets per axis for trees/shrubs (3 => 9 buckets) and ground (2 => 4).
@export var tree_buckets: int = 3
@export var ground_buckets: int = 2
@export var cast_shadows: bool = true

# =============================================================================
# INTERNALS
# =============================================================================
class Species:
	var id: int = 0
	var label: String = ""
	var mesh: ArrayMesh
	var material: ShaderMaterial
	var use_colors: bool = true
	var use_custom: bool = true
	var scale_min: float = 0.8
	var scale_max: float = 1.2
	var palette: Array = []
	var bend: float = 0.2
	var shadows: bool = true
	var is_flower: bool = false

var _terrain: Node
var _atmosphere: Node
var _water: Node
var _species: Dictionary = {}          # id -> Species
var _materials: Dictionary = {}        # shader kind -> ShaderMaterial

var _forest: FastNoiseLite
var _meadow: FastNoiseLite
var _moisture: FastNoiseLite
var _seed: int = 1
var _sea: float = 0.0

var _last_center := Vector3(1e12, 0.0, 1e12)
var _quality_tier: int = 2
var _animations: bool = true
var _trees_on: bool = true
var _shrubs_on: bool = true
var _ground_on: bool = true
var _flowers_on: bool = true

# --- job state ----------------------------------------------------------------
var _stage: int = STAGE_DONE
var _cell: float = 10.0
var _radius: float = 420.0
var _bounds: Rect2i = Rect2i()
var _cursor: Vector2i = Vector2i.ZERO
var _placed: int = 0
var _budget: int = 0
var _center: Vector3 = Vector3.ZERO
var _buffer: Dictionary = {}          # species id -> Array of [Transform3D, Color, Color]

# Placement audit. Every emitted plant is checked against the rules it was
# supposed to obey, so a regression shows up as a number instead of a surprise
# in the renderer. Read by tools/pillar_diagnose.gd.
var audit_plants: int = 0
var audit_underwater: int = 0
var audit_on_cliff: int = 0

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

	_forest = _make_noise(_seed + 811, 0.0042, 3)
	_meadow = _make_noise(_seed + 823, 0.0061, 2)
	_moisture = _make_noise(_seed + 837, 0.0090, 2)

	_build_species()
	_apply_material_wind()


func _make_noise(s: int, freq: float, octaves: int) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.seed = s
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = freq
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = octaves
	return n


func _foliage_material(bend: float, translucency: float, water_flat: bool) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	var sh: Shader = load("res://shaders/flora_foliage.gdshader")
	if sh != null:
		m.shader = sh
	m.set_shader_parameter("bend_amount", bend)
	m.set_shader_parameter("translucency", translucency)
	m.set_shader_parameter("water_flat", 1.0 if water_flat else 0.0)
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

	# ---- trees -----------------------------------------------------------
	_add_species(SP_SPRUCE, "spruce", FloraMeshes.build_conifer(_seed + 1, 11.0, 2.1,
			Color(0.22, 0.16, 0.12), Color(0.30, 0.23, 0.17),
			Color(0.055, 0.150, 0.095), Color(0.115, 0.245, 0.130)),
			_foliage_material(0.10, 0.38, false), 0.75, 1.35,
			[Color(0.86, 0.94, 0.90), Color(0.78, 0.90, 0.82), Color(0.94, 1.0, 0.92)], 0.10)

	_add_species(SP_PINE, "pine", FloraMeshes.build_conifer(_seed + 2, 13.5, 2.9,
			Color(0.32, 0.20, 0.13), Color(0.42, 0.29, 0.19),
			Color(0.090, 0.190, 0.105), Color(0.170, 0.300, 0.150)),
			_foliage_material(0.11, 0.40, false), 0.75, 1.30,
			[Color(0.92, 0.98, 0.90), Color(1.0, 1.0, 0.94), Color(0.84, 0.94, 0.86)], 0.11)

	_add_species(SP_OAK, "oak", FloraMeshes.build_broadleaf(_seed + 3, 9.5, 3.1,
			Color(0.26, 0.19, 0.14), Color(0.36, 0.27, 0.19),
			Color(0.115, 0.235, 0.105), Color(0.235, 0.360, 0.150)),
			_foliage_material(0.13, 0.48, false), 0.80, 1.45,
			[Color(0.92, 1.0, 0.86), Color(1.0, 0.98, 0.84), Color(0.84, 0.96, 0.82)], 0.13)

	_add_species(SP_BIRCH, "birch", FloraMeshes.build_birch(_seed + 4, 10.5, 2.4,
			Color(0.86, 0.84, 0.78), Color(0.20, 0.19, 0.17),
			Color(0.290, 0.430, 0.170), Color(0.430, 0.560, 0.220)),
			_foliage_material(0.14, 0.55, false), 0.80, 1.35,
			[Color(1.0, 1.0, 0.90), Color(0.94, 1.0, 0.84), Color(1.0, 0.98, 0.80)], 0.14)

	# ---- shrubs ----------------------------------------------------------
	_add_species(SP_BUSH, "hazel bush", FloraMeshes.build_shrub(_seed + 5, 1.5, 0.9,
			Color(0.24, 0.19, 0.13), Color(0.33, 0.26, 0.18),
			Color(0.130, 0.270, 0.115), Color(0.260, 0.400, 0.165)),
			_foliage_material(0.22, 0.50, false), 0.75, 1.40,
			[Color(0.94, 1.0, 0.88), Color(1.0, 0.96, 0.82), Color(0.86, 0.98, 0.84)], 0.22)

	_add_species(SP_LOWBUSH, "low bush", FloraMeshes.build_shrub(_seed + 6, 0.75, 0.85,
			Color(0.22, 0.20, 0.14), Color(0.30, 0.28, 0.19),
			Color(0.150, 0.240, 0.105), Color(0.290, 0.330, 0.150)),
			_foliage_material(0.26, 0.52, false), 0.70, 1.35,
			[Color(1.0, 0.98, 0.86), Color(0.90, 0.98, 0.86), Color(0.98, 0.94, 0.78)], 0.26)

	# ---- ground cover ----------------------------------------------------
	_add_species(SP_GRASS_SHORT, "meadow grass", FloraMeshes.build_grass(_seed + 7, 0.42, 6,
			0.045, Color(0.105, 0.190, 0.080), Color(0.330, 0.420, 0.150)),
			_foliage_material(0.55, 0.60, false), 0.65, 1.45,
			[Color(0.94, 1.0, 0.82), Color(1.0, 0.96, 0.74), Color(0.86, 0.98, 0.86)], 0.55)

	_add_species(SP_GRASS_TALL, "tall grass", FloraMeshes.build_grass(_seed + 8, 0.85, 7,
			0.055, Color(0.120, 0.200, 0.075), Color(0.430, 0.470, 0.180)),
			_foliage_material(0.62, 0.62, false), 0.65, 1.40,
			[Color(1.0, 0.96, 0.76), Color(0.94, 1.0, 0.82), Color(1.0, 0.90, 0.70)], 0.62)

	_add_species(SP_FERN, "fern", FloraMeshes.build_fern(_seed + 9, 0.75, 0.95,
			Color(0.140, 0.230, 0.090), Color(0.120, 0.250, 0.100), Color(0.230, 0.380, 0.140)),
			_foliage_material(0.34, 0.55, false), 0.65, 1.45,
			[Color(0.92, 1.0, 0.88), Color(0.84, 0.96, 0.84), Color(1.0, 1.0, 0.92)], 0.34)

	_add_species(SP_HERB, "leafy herb", FloraMeshes.build_herb(_seed + 10, 0.30, 0.22,
			Color(0.160, 0.240, 0.100), Color(0.140, 0.280, 0.110), Color(0.280, 0.400, 0.150)),
			_foliage_material(0.30, 0.55, false), 0.70, 1.50,
			[Color(0.94, 1.0, 0.86), Color(1.0, 0.98, 0.84), Color(0.86, 0.96, 0.88)], 0.30)

	# One flower mesh; the shader colours the petals per instance, so the palette
	# below is what makes daisies, poppies, buttercups and cornflowers different.
	var flower := _add_species(SP_FLOWER, "wildflower",
			FloraMeshes.build_flower(_seed + 11, 0.34, 0.075, 6,
					Color(0.170, 0.300, 0.120), Color(0.200, 0.340, 0.140)),
			_flower_material(), 0.70, 1.45,
			[Color(0.96, 0.96, 0.94),      # daisy white
			 Color(0.86, 0.16, 0.13),      # poppy red
			 Color(0.98, 0.78, 0.16),      # buttercup yellow
			 Color(0.36, 0.46, 0.90),      # cornflower blue
			 Color(0.62, 0.34, 0.82),      # lupine violet
			 Color(0.94, 0.52, 0.72)],     # campion pink
			0.55)
	flower.is_flower = true

	_add_species(SP_REED, "reed", FloraMeshes.build_reed(_seed + 12, 1.35,
			Color(0.180, 0.250, 0.110), Color(0.330, 0.400, 0.170),
			Color(0.340, 0.240, 0.150)),
			_foliage_material(0.42, 0.58, false), 0.70, 1.35,
			[Color(1.0, 0.98, 0.84), Color(0.94, 1.0, 0.86), Color(1.0, 0.92, 0.76)], 0.42)

	_add_species(SP_LILY, "lily pad", FloraMeshes.build_lily_pad(_seed + 13, 0.34,
			Color(0.100, 0.240, 0.110), Color(0.220, 0.380, 0.150)),
			_foliage_material(0.0, 0.30, true), 0.70, 1.30,
			[Color(0.92, 1.0, 0.86), Color(1.0, 0.98, 0.82), Color(0.86, 0.96, 0.84)], 0.0)


func _add_species(id: int, label: String, mesh: ArrayMesh, material: ShaderMaterial,
		scale_min: float, scale_max: float, palette: Array, bend: float) -> Species:
	var s := Species.new()
	s.id = id
	s.label = label
	s.mesh = mesh
	s.material = material
	s.scale_min = scale_min
	s.scale_max = scale_max
	s.palette = palette
	s.bend = bend
	s.use_colors = not (id == SP_FLOWER)
	s.use_custom = true
	s.shadows = id < SP_GRASS_SHORT and cast_shadows
	_species[id] = s
	return s


func _apply_material_wind() -> void:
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
## Start (or restart) populating around `center`. Returns immediately.
func populate(center: Vector3) -> void:
	if _terrain == null:
		return
	if center.distance_to(_last_center) < refresh_distance:
		return
	_last_center = center
	_center = center
	_clear()
	_buffer.clear()
	audit_plants = 0
	audit_underwater = 0
	audit_on_cliff = 0
	_begin_stage(STAGE_TREES)
	population_started.emit()


func is_populating() -> bool:
	return _stage < STAGE_DONE


## Run the pending job to completion now. Tools and tests only.
func flush() -> void:
	var guard := 0
	while _stage < STAGE_DONE and guard < 8000000:
		_step_cell()
		guard += 1


func set_quality(tier: int, animations: bool, p_density: float = 1.0) -> void:
	_quality_tier = clampi(tier, 0, 3)
	_animations = animations
	density_scale = clampf(p_density, 0.0, 2.0)

	_trees_on = true
	_shrubs_on = _quality_tier >= 1
	_ground_on = _quality_tier >= 1
	_flowers_on = _quality_tier >= 1

	match _quality_tier:
		0:
			density_scale *= 0.35
		1:
			density_scale *= 0.65
		2:
			pass
		_:
			density_scale *= 1.15

	_apply_material_wind()
	# Force a rebuild so the new density takes effect.
	_last_center = Vector3(1e12, 0.0, 1e12)


func set_animations_enabled(enabled: bool) -> void:
	_animations = enabled
	_apply_material_wind()


## Triangle count per species. Density decisions should be made against this.
func get_mesh_stats() -> Dictionary:
	var out := {}
	for id in _species:
		var sp: Species = _species[id]
		if sp.mesh == null:
			continue
		var tris := 0
		var surfaces := sp.mesh.get_surface_count()
		for i in range(surfaces):
			var arrays: Array = sp.mesh.surface_get_arrays(i)
			if arrays == null or arrays.size() <= Mesh.ARRAY_VERTEX:
				continue
			var idx: Variant = arrays[Mesh.ARRAY_INDEX]
			var verts: Variant = arrays[Mesh.ARRAY_VERTEX]
			if idx is PackedInt32Array and (idx as PackedInt32Array).size() > 0:
				tris += (idx as PackedInt32Array).size() / 3
			elif verts is PackedVector3Array:
				tris += (verts as PackedVector3Array).size() / 3
		if surfaces > 0:
			out[sp.label] = tris
	return out


func get_stats() -> Dictionary:
	var counts := {}
	var total := 0
	for child in get_children():
		var mm := child as MultiMeshInstance3D
		if mm == null or mm.multimesh == null:
			continue
		var n := mm.multimesh.instance_count
		total += n
		var key := str(mm.get_meta("species", "?"))
		counts[key] = int(counts.get(key, 0)) + n
	counts["total"] = total
	counts["populating"] = is_populating()
	counts["audit_underwater"] = audit_underwater
	counts["audit_on_cliff"] = audit_on_cliff
	return counts


# =============================================================================
# JOB
# =============================================================================
func _process(_delta: float) -> void:
	if _stage >= STAGE_DONE:
		return
	var t0 := Time.get_ticks_usec()
	var budget_us := int(frame_budget_ms * 1000.0)
	while _stage < STAGE_DONE and Time.get_ticks_usec() - t0 < budget_us:
		_step_cell()


func _clear() -> void:
	_stage = STAGE_DONE
	for child in get_children():
		child.queue_free()


func _begin_stage(from_stage: int) -> void:
	var s := from_stage
	while s <= STAGE_GROUND:
		if _setup_stage(s):
			return
		s += 1
	_stage = STAGE_DONE
	population_finished.emit()


func _setup_stage(stage: int) -> bool:
	_stage = stage
	_placed = 0
	_budget = 0

	match stage:
		STAGE_TREES:
			if not _trees_on:
				return false
			_cell = 7.5
			_radius = tree_radius
			_budget = int(float(tree_budget) * density_scale)
		STAGE_SHRUBS:
			if not _shrubs_on:
				return false
			_cell = 6.0
			_radius = tree_radius * 0.85
			_budget = int(float(shrub_budget) * density_scale)
		STAGE_GROUND:
			if not _ground_on:
				return false
			_cell = 1.4
			_radius = ground_radius
			_budget = int(float(ground_budget) * density_scale)

	if _budget <= 0:
		return false

	var c0 := int(floor((_center.x - _radius) / _cell))
	var c1 := int(ceil((_center.x + _radius) / _cell))
	var r0 := int(floor((_center.z - _radius) / _cell))
	var r1 := int(ceil((_center.z + _radius) / _cell))
	_bounds = Rect2i(c0, r0, c1 - c0, r1 - r0)
	_cursor = Vector2i(c0, r0)
	_buffer.clear()

	# Ponds are only relevant to the ground stage (lily pads and reeds).
	if stage == STAGE_GROUND:
		_place_lilies()
	return true


func _step_cell() -> void:
	if _placed >= _budget:
		_finish_stage()
		return

	var cx := _cursor.x
	var cz := _cursor.y
	match _stage:
		STAGE_TREES:
			_cell_tree(cx, cz)
		STAGE_SHRUBS:
			_cell_shrub(cx, cz)
		STAGE_GROUND:
			_cell_ground(cx, cz)

	_cursor.x += 1
	if _cursor.x >= _bounds.position.x + _bounds.size.x:
		_cursor.x = _bounds.position.x
		_cursor.y += 1
		if _cursor.y >= _bounds.position.y + _bounds.size.y:
			_finish_stage()


func _finish_stage() -> void:
	var finished := _stage
	_commit_buffer(finished)
	_begin_stage(finished + 1)


## Turn the accumulated instances into region-bucketed MultiMeshes.
func _commit_buffer(stage: int) -> void:
	if _buffer.is_empty():
		return

	var buckets_axis := ground_buckets if stage == STAGE_GROUND else tree_buckets
	var span := _radius * 2.0

	for id in _buffer:
		var entries: Array = _buffer[id]
		if entries.is_empty():
			continue
		var spec: Species = _species.get(id)
		if spec == null:
			continue

		var by_region := {}
		for e in entries:
			var xf: Transform3D = e[0]
			var gx := int(clampf((xf.origin.x - (_center.x - _radius)) / span, 0.0, 0.999))
			var gz := int(clampf((xf.origin.z - (_center.z - _radius)) / span, 0.0, 0.999))
			var region := gz * buckets_axis + gx
			if not by_region.has(region):
				by_region[region] = []
			by_region[region].append(e)

		for region in by_region:
			_make_multimesh(spec, by_region[region])

	_buffer.clear()


func _make_multimesh(spec: Species, entries: Array) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = spec.use_colors
	mm.use_custom_data = spec.use_custom
	mm.mesh = spec.mesh
	mm.instance_count = entries.size()

	for i in range(entries.size()):
		var e: Array = entries[i]
		mm.set_instance_transform(i, e[0])
		if spec.use_colors:
			mm.set_instance_color(i, e[1])
		if spec.use_custom:
			mm.set_instance_custom_data(i, e[2])

	var node := MultiMeshInstance3D.new()
	node.name = spec.label.replace(" ", "_")
	node.multimesh = mm
	node.material_override = spec.material
	node.cast_shadow = (GeometryInstance3D.SHADOW_CASTING_SETTING_ON if spec.shadows
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	node.extra_cull_margin = 3.0
	node.set_meta("species", spec.label)
	add_child(node)


# =============================================================================
# PLACEMENT
# =============================================================================
func _cell_tree(cx: int, cz: int) -> void:
	# Only a third of cells are candidates; the forest noise then decides density.
	if _hash(cx, cz, 11) > 0.55:
		return
	var x := (float(cx) + _hash(cx, cz, 13)) * _cell
	var z := (float(cz) + _hash(cx, cz, 17)) * _cell
	if Vector2(x - _center.x, z - _center.z).length() > _radius:
		return

	var col := _terrain.call("sample_column", x, z) as Vector4
	var y := col.x
	if y < _sea + shore_margin + 1.2:
		return
	if col.w > bank_veto:
		return
	if _slope(x, z, y) > max_tree_slope:
		return

	# Forests arrive in stands with clearings between them.
	var forest := _forest.get_noise_2d(x, z) * 0.5 + 0.5
	forest = _smoothstep(forest, 0.42, 0.62)
	if _hash(cx, cz, 19) > 0.15 + forest * 0.85:
		return

	# Species by altitude: conifers climb, oaks stay low, birches like the middle.
	var sid: int
	if y > tree_line - 22.0:
		if y > tree_line:
			if _hash(cx, cz, 23) > 0.35:
				return    # only the hardiest conifers get this high
		sid = SP_SPRUCE
	elif y > 58.0:
		sid = SP_SPRUCE if _hash(cx, cz, 23) < 0.60 else SP_PINE
	else:
		sid = SP_OAK if _hash(cx, cz, 23) < 0.58 else SP_BIRCH

	_emit(sid, x, y, z, cx, cz, 29, -0.15)


func _cell_shrub(cx: int, cz: int) -> void:
	if _hash(cx, cz, 31) > 0.30:
		return
	var x := (float(cx) + _hash(cx, cz, 33)) * _cell
	var z := (float(cz) + _hash(cx, cz, 37)) * _cell
	if Vector2(x - _center.x, z - _center.z).length() > _radius:
		return

	var col := _terrain.call("sample_column", x, z) as Vector4
	var y := col.x
	if y < _sea + shore_margin or y > tree_line + 12.0:
		return
	if col.w > bank_veto:
		return
	if _slope(x, z, y) > max_shrub_slope:
		return

	# Shrubs live at the forest edge: the band where the forest noise is mid.
	var forest := _forest.get_noise_2d(x, z) * 0.5 + 0.5
	var edge := 1.0 - absf(forest - 0.50) * 2.6
	edge = clampf(edge, 0.0, 1.0)
	if _hash(cx, cz, 41) > 0.12 + edge * 0.80:
		return

	var sid := SP_BUSH if _hash(cx, cz, 43) < 0.55 else SP_LOWBUSH
	_emit(sid, x, y, z, cx, cz, 47, -0.08)


func _cell_ground(cx: int, cz: int) -> void:
	if _hash(cx, cz, 51) > 0.88:
		return
	var x := (float(cx) + _hash(cx, cz, 53)) * _cell
	var z := (float(cz) + _hash(cx, cz, 57)) * _cell
	if Vector2(x - _center.x, z - _center.z).length() > _radius:
		return

	var col := _terrain.call("sample_column", x, z) as Vector4
	var y := col.x
	if y < _sea + shore_margin:
		return
	if _slope(x, z, y) > max_ground_slope:
		return

	var forest := _forest.get_noise_2d(x, z) * 0.5 + 0.5
	var meadow := _meadow.get_noise_2d(x, z) * 0.5 + 0.5
	var moist := _moisture.get_noise_2d(x, z) * 0.5 + 0.5
	var bank: float = col.w
	var r := _hash(cx, cz, 59)

	# 1) Wetland first: reeds follow the river bank and damp ground.
	if bank > bank_reed or (moist > 0.78 and y < _sea + 6.0):
		if r < 0.55:
			_emit(SP_REED, x, y, z, cx, cz, 61, -0.05)
			return

	# 2) Meadow flowers: open ground, brighter where it is damp.
	var flower_chance := 0.10 + meadow * 0.55 + moist * 0.12
	if _flowers_on and r < flower_chance and y < tree_line:
		_emit(SP_FLOWER, x, y, z, cx, cz, 67, 0.0)
		return

	# 3) Forest floor: ferns and leafy herbs under the canopy.
	if forest > 0.55:
		if r < 0.45:
			_emit(SP_FERN, x, y, z, cx, cz, 71, -0.03)
			return
		if r < 0.68:
			_emit(SP_HERB, x, y, z, cx, cz, 73, -0.03)
			return

	# 4) Everything else is grass; taller grass in the wetter, shadier places.
	if y > tree_line:
		return
	if r < 0.62:
		_emit(SP_GRASS_TALL if moist > 0.52 else SP_GRASS_SHORT, x, y, z, cx, cz, 79, -0.04)
	else:
		_emit(SP_GRASS_SHORT, x, y, z, cx, cz, 83, -0.04)


## Push one instance into the buffer for its species.
func _emit(sid: int, x: float, y: float, z: float, cx: int, cz: int,
		salt: int, sink: float) -> void:
	var spec: Species = _species.get(sid)
	if spec == null:
		return

	# Audit: nothing may be planted in the water or on a cliff face.
	audit_plants += 1
	if y < _sea + shore_margin - 0.001:
		audit_underwater += 1
	if sid != SP_REED and sid != SP_LILY and _slope(x, z, y) > 0.66:
		audit_on_cliff += 1

	var s := lerpf(spec.scale_min, spec.scale_max, _hash(cx, cz, salt))
	var xform := Transform3D()
	xform = xform.scaled(Vector3(s, s * lerpf(0.86, 1.18, _hash(cx, cz, salt + 1)), s))
	xform = xform.rotated(Vector3.UP, _hash(cx, cz, salt + 2) * TAU)
	xform.origin = Vector3(x, y + sink, z)

	var tint := Color(1, 1, 1, 1)
	if not spec.palette.is_empty():
		var idx := int(_hash(cx, cz, salt + 3) * float(spec.palette.size())) % spec.palette.size()
		var base: Color = spec.palette[idx]
		var jitter := lerpf(0.88, 1.12, _hash(cx, cz, salt + 4))
		tint = Color(base.r * jitter, base.g * jitter, base.b * jitter, 1.0)

	# For flowers the custom colour is the bloom; for foliage it is only the
	# wind phase, so a mixed meadow of six colours is still one draw call.
	var custom: Color
	if spec.is_flower:
		custom = Color(tint.r, tint.g, tint.b, _hash(cx, cz, salt + 5))
	else:
		custom = Color(_hash(cx, cz, salt + 5), 0.0, 0.0, 0.0)

	if not _buffer.has(sid):
		_buffer[sid] = []
	_buffer[sid].append([xform, tint, custom])
	_placed += 1


## Lily pads float on the ponds, so they are placed from pond data, not the grid.
func _place_lilies() -> void:
	if _water == null or not _water.has_method("get_ponds"):
		return
	var ponds: Array = _water.call("get_ponds")
	if ponds.is_empty():
		return

	var spec: Species = _species.get(SP_LILY)
	if spec == null:
		return

	var budget := int(float(lily_budget) * density_scale)
	var placed := 0
	for pond in ponds:
		if placed >= budget:
			break
		var centre: Vector3 = pond["center"]
		var radius: float = pond["radius"]
		if Vector2(centre.x - _center.x, centre.z - _center.z).length() > _radius + radius:
			continue
		var count := mini(24, budget - placed)
		for i in range(count):
			var ang := _hash(i, pond.size(), 91) * TAU
			var rad := sqrt(_hash(i, pond.size(), 93)) * radius * 0.78
			var px := centre.x + cos(ang) * rad
			var pz := centre.z + sin(ang) * rad
			var s := lerpf(0.7, 1.35, _hash(i, pond.size(), 97))
			var xform := Transform3D()
			xform = xform.scaled(Vector3(s, 1.0, s))
			xform = xform.rotated(Vector3.UP, _hash(i, pond.size(), 99) * TAU)
			xform.origin = Vector3(px, centre.y + 0.03, pz)

			var tint := Color(1, 1, 1, 1)
			if not spec.palette.is_empty():
				var idx := int(_hash(i, pond.size(), 101) * float(spec.palette.size())) \
						% spec.palette.size()
				tint = spec.palette[idx]
			if not _buffer.has(SP_LILY):
				_buffer[SP_LILY] = []
			_buffer[SP_LILY].append([xform, tint, Color(_hash(i, 1, 103), 0.0, 0.0, 0.0)])
			placed += 1


# =============================================================================
# MATH HELPERS
# =============================================================================
## Slope from the height we already sampled plus two neighbours: three noise
## evaluations per candidate instead of five.
func _slope(x: float, z: float, h0: float) -> float:
	var e := 2.0
	var hx := float(_terrain.call("get_height", x + e, z))
	var hz := float(_terrain.call("get_height", x, z + e))
	var n := Vector3(-(hx - h0), e, -(hz - h0)).normalized()
	return clampf(1.0 - n.y, 0.0, 1.0)


## Deterministic per-cell random in 0..1, identical on every device and run.
func _hash(cx: int, cz: int, salt: int) -> float:
	var h: int = cx * 73856093 ^ cz * 19349663 ^ salt * 83492791 ^ _seed
	h = (h ^ (h >> 13)) * 1274126177
	h = h ^ (h >> 16)
	return float(h & 0xFFFFFF) / float(0xFFFFFF)


static func _smoothstep(v: float, a: float, b: float) -> float:
	var t: float = (v - a) / maxf(b - a, 0.00001)
	t = clampf(t, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)
