extends Node3D
class_name PropScatterer
##
## VIRTUAL WORLD - vegetation and rock scatterer.
## -----------------------------------------------------------------------------
## Fills the terrain with trees, boulders and grass using MultiMeshInstance3D,
## which draws thousands of copies in a single draw call. Nothing is imported:
## every mesh (tree, rock, grass tuft) is generated in code, so the repository
## stays free of binary assets and the whole world downloads in a few hundred KB.
##
## Placement is a pure function of a grid cell + the world seed, so walking away
## and coming back produces the exact same forest instead of a reshuffle.
##
## SCATTERING IS FRAME BUDGETED. Populating a 470 m radius costs about 600 ms of
## noise sampling, which would be a visible freeze if it happened in one frame.
## Instead `scatter()` starts a job and `_process()` walks the candidate cells a
## few milliseconds at a time: trees first (most visible), then rocks, then
## grass. The game keeps rendering at full frame rate while the world fills in.
##
## Normals are written explicitly and the materials are double sided, which makes
## the generated geometry immune to triangle-winding differences between the
## Forward+ and Mobile renderers.
##
## PUBLIC API:
##   setup(terrain, atmosphere)          -> wire up
##   scatter(center)                     -> start populating around a point
##   set_quality(tier, animations, dens) -> graphics tier + density scale
##   set_animations_enabled(bool)        -> freeze grass wind
##   is_populating()                     -> true while the job is still running
## -----------------------------------------------------------------------------

@export_group("Extent")
## Radius of the populated area around the scatter centre, in metres.
@export var scatter_radius: float = 470.0
## Grass only needs to exist close to the player.
@export var grass_radius: float = 165.0

@export_group("Density")
@export var tree_count: int = 1600
@export var rock_count: int = 850
@export var grass_count: int = 16000
## Global multiplier driven by the graphics setting.
@export var density_scale: float = 1.0

@export_group("Placement")
## Above this altitude trees give way to bare rock.
@export var tree_line: float = 138.0
## Steeper than this and nothing grows.
@export var max_tree_slope: float = 0.42
@export var max_grass_slope: float = 0.55
## Keep props this far above the water line.
@export var shore_margin: float = 1.6

@export_group("Performance")
## Milliseconds of cell processing allowed per frame.
@export var frame_budget_ms: float = 4.5
## How far the player must move before the props are rebuilt.
@export var refresh_distance: float = 320.0

const STAGE_TREES := 0
const STAGE_ROCKS := 1
const STAGE_GRASS := 2
const STAGE_DONE := 3

var _terrain: TerrainSystem
var _atmosphere: AtmosphereSystem
var _last_center := Vector3(1e12, 0.0, 1e12)

var _trees: MultiMeshInstance3D
var _rocks: MultiMeshInstance3D
var _grass: MultiMeshInstance3D
var _tree_mesh: ArrayMesh
var _rock_mesh: ArrayMesh
var _grass_mesh: ArrayMesh
var _grass_material: ShaderMaterial

var _quality_tier: int = 2
var _animations: bool = true
var _trees_on: bool = true
var _rocks_on: bool = true
var _grass_on: bool = true

# --- active job state ---------------------------------------------------------
var _stage: int = STAGE_DONE
var _cell: float = 9.0
var _bounds: Rect2i = Rect2i()
var _cursor: Vector2i = Vector2i.ZERO
var _placed: int = 0
var _budget: int = 0
var _center: Vector3 = Vector3.ZERO
var _mm: MultiMesh


func setup(p_terrain: TerrainSystem, p_atmosphere: AtmosphereSystem = null) -> void:
	_terrain = p_terrain
	_atmosphere = p_atmosphere
	_build_meshes()


func _process(_delta: float) -> void:
	if _stage >= STAGE_DONE:
		return
	var t0 := Time.get_ticks_usec()
	var budget_us := int(frame_budget_ms * 1000.0)
	while _stage < STAGE_DONE and Time.get_ticks_usec() - t0 < budget_us:
		_step_cell()


func is_populating() -> bool:
	return _stage < STAGE_DONE


## Run the pending scatter job to completion right now. Only for tools and tests:
## the game itself always lets the job spread across frames.
func flush_scatter() -> void:
	var guard := 0
	while _stage < STAGE_DONE and guard < 4000000:
		_step_cell()
		guard += 1


# -----------------------------------------------------------------------------
# MESH GENERATION (all procedural, no assets)
# -----------------------------------------------------------------------------
func _build_meshes() -> void:
	_tree_mesh = _make_tree_mesh()
	_rock_mesh = _make_rock_mesh()
	_grass_mesh = _make_grass_mesh()


## A conifer: tapered trunk plus three stacked foliage cones.
func _make_tree_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var trunk_col := Color(0.235, 0.176, 0.129)
	var bark_light := Color(0.310, 0.239, 0.180)
	var needle_dark := Color(0.106, 0.216, 0.129)
	var needle_mid := Color(0.157, 0.302, 0.169)
	var needle_light := Color(0.216, 0.376, 0.196)

	# Trunk
	_add_tube(st, 0.0, 0.16, 0.11, 2.5, 7, trunk_col, bark_light)

	# Three foliage tiers, each smaller and lighter than the one below.
	_add_cone(st, 1.55, 1.28, 2.05, 8, needle_dark, needle_mid)
	_add_cone(st, 2.85, 0.98, 1.75, 8, needle_mid, needle_light)
	_add_cone(st, 3.95, 0.66, 1.45, 8, needle_light, needle_light)

	return st.commit()


## An irregular boulder: a low-poly sphere pushed around by noise.
func _make_rock_mesh() -> ArrayMesh:
	var sphere := SphereMesh.new()
	sphere.radius = 1.0
	sphere.height = 1.35
	sphere.radial_segments = 9
	sphere.rings = 5
	var src := sphere.get_mesh_arrays()

	var verts: PackedVector3Array = src[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = src[Mesh.ARRAY_TEX_UV]
	var idx: PackedInt32Array = src[Mesh.ARRAY_INDEX]

	var noise := FastNoiseLite.new()
	noise.seed = _terrain.world_seed + 777
	noise.frequency = 0.9
	noise.fractal_octaves = 3

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var rock_a := Color(0.302, 0.286, 0.271)
	var rock_b := Color(0.443, 0.420, 0.396)

	for i in idx.size():
		var vi := idx[i]
		var v := verts[vi]
		var n := noise.get_noise_3d(v.x * 1.7, v.y * 1.7, v.z * 1.7)
		var push := 1.0 + n * 0.34
		# Flatten the bottom so boulders sit on the ground instead of rolling.
		var p := v * push
		if p.y < 0.0:
			p.y *= 0.55
		var outward := p.normalized()
		var shade := rock_a.lerp(rock_b, clampf(n * 0.5 + 0.5, 0.0, 1.0))
		# Slightly darker underneath - cheap baked ambient occlusion.
		shade = shade.darkened(clampf(-outward.y, 0.0, 0.6) * 0.5)
		st.set_color(shade)
		st.set_normal(outward)
		st.set_uv(uvs[vi] if uvs.size() > vi else Vector2.ZERO)
		st.add_vertex(p)

	return st.commit()


## A tuft of three crossed blades. The grass shader bends them in the wind.
func _make_grass_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var blades := 3
	var width := 0.34
	var height := 1.0

	for b in range(blades):
		var ang := PI * float(b) / float(blades)
		var dir := Vector3(cos(ang), 0.0, sin(ang)) * (width * 0.5)
		# Slight lean so the tuft is not perfectly symmetric.
		var lean := Vector3(sin(ang * 2.0), 0.0, cos(ang * 2.0)) * 0.06

		var p0 := -dir
		var p1 := dir
		var p2 := dir * 0.35 + Vector3(0.0, height, 0.0) + lean
		var p3 := -dir * 0.35 + Vector3(0.0, height, 0.0) + lean

		var white := Color(1, 1, 1)

		st.set_color(white)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.0, 0.0))
		st.add_vertex(p0)
		st.set_color(white)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(1.0, 0.0))
		st.add_vertex(p1)
		st.set_color(white)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(1.0, 1.0))
		st.add_vertex(p2)

		st.set_color(white)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.0, 0.0))
		st.add_vertex(p0)
		st.set_color(white)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(1.0, 1.0))
		st.add_vertex(p2)
		st.set_color(white)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.0, 1.0))
		st.add_vertex(p3)

	return st.commit()


## Vertical tapered tube with a colour gradient. Normals point outward.
func _add_tube(st: SurfaceTool, base_y: float, r_bottom: float, r_top: float,
		height: float, segs: int, col_bottom: Color, col_top: Color) -> void:
	for i in range(segs):
		var a0 := TAU * float(i) / float(segs)
		var a1 := TAU * float(i + 1) / float(segs)
		var c0 := Vector3(cos(a0), 0.0, sin(a0))
		var c1 := Vector3(cos(a1), 0.0, sin(a1))

		var b0 := c0 * r_bottom + Vector3(0.0, base_y, 0.0)
		var b1 := c1 * r_bottom + Vector3(0.0, base_y, 0.0)
		var t0 := c0 * r_top + Vector3(0.0, base_y + height, 0.0)
		var t1 := c1 * r_top + Vector3(0.0, base_y + height, 0.0)

		st.set_color(col_bottom)
		st.set_normal(c0)
		st.set_uv(Vector2(0, 0))
		st.add_vertex(b0)
		st.set_color(col_bottom)
		st.set_normal(c1)
		st.set_uv(Vector2(1, 0))
		st.add_vertex(b1)
		st.set_color(col_top)
		st.set_normal(c1)
		st.set_uv(Vector2(1, 1))
		st.add_vertex(t1)

		st.set_color(col_bottom)
		st.set_normal(c0)
		st.set_uv(Vector2(0, 0))
		st.add_vertex(b0)
		st.set_color(col_top)
		st.set_normal(c1)
		st.set_uv(Vector2(1, 1))
		st.add_vertex(t1)
		st.set_color(col_top)
		st.set_normal(c0)
		st.set_uv(Vector2(0, 1))
		st.add_vertex(t0)


## Cone with a colour gradient from base to tip. Normals tilt outward + up.
func _add_cone(st: SurfaceTool, base_y: float, radius: float, height: float,
		segs: int, col_base: Color, col_tip: Color) -> void:
	var tip := Vector3(0.0, base_y + height, 0.0)
	var slope := radius / maxf(height, 0.001)

	for i in range(segs):
		var a0 := TAU * float(i) / float(segs)
		var a1 := TAU * float(i + 1) / float(segs)
		var c0 := Vector3(cos(a0), 0.0, sin(a0))
		var c1 := Vector3(cos(a1), 0.0, sin(a1))
		var p0 := c0 * radius + Vector3(0.0, base_y, 0.0)
		var p1 := c1 * radius + Vector3(0.0, base_y, 0.0)

		var n0 := Vector3(c0.x, slope, c0.z).normalized()
		var n1 := Vector3(c1.x, slope, c1.z).normalized()

		st.set_color(col_base)
		st.set_normal(n0)
		st.set_uv(Vector2(0, 0))
		st.add_vertex(p0)
		st.set_color(col_base)
		st.set_normal(n1)
		st.set_uv(Vector2(1, 0))
		st.add_vertex(p1)
		st.set_color(col_tip)
		st.set_normal((n0 + n1).normalized())
		st.set_uv(Vector2(0.5, 1))
		st.add_vertex(tip)


# -----------------------------------------------------------------------------
# MATERIALS
# -----------------------------------------------------------------------------
func _prop_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = false
	m.roughness = 0.88
	m.metallic = 0.0
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
	return m


func _make_grass_material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	var sh: Shader = load("res://shaders/pillar_grass.gdshader")
	if sh == null:
		return null
	m.shader = sh
	if _atmosphere != null:
		m.set_shader_parameter("wind_dir", _atmosphere.get_wind_direction())
		m.set_shader_parameter("wind_strength", 0.42 * _atmosphere.get_wind_strength())
	m.set_shader_parameter("blade_height", 1.0)
	m.set_shader_parameter("sway", 1.0 if _animations else 0.0)
	return m


# -----------------------------------------------------------------------------
# SCATTER JOB
# -----------------------------------------------------------------------------
## Start (or restart) populating around `center`. Returns immediately; the work
## is spread over the following frames by `_process`.
func scatter(center: Vector3) -> void:
	if _terrain == null:
		return
	# `_last_center` is stamped the moment a job starts, so this one test covers
	# three cases: job still running, job finished here, and nothing placed at all.
	if center.distance_to(_last_center) < refresh_distance:
		return
	_last_center = center
	_center = center
	_clear()
	_begin_stage(STAGE_TREES)


func _clear() -> void:
	_stage = STAGE_DONE
	_mm = null
	for node in [_trees, _rocks, _grass]:
		if node != null:
			node.queue_free()
	_trees = null
	_rocks = null
	_grass = null


func _begin_stage(from_stage: int) -> void:
	var s := from_stage
	while s <= STAGE_GRASS:
		if _setup_stage(s):
			return
		s += 1
	_stage = STAGE_DONE
	_mm = null


## Returns true when the stage has work to do.
func _setup_stage(stage: int) -> bool:
	_stage = stage
	_placed = 0
	_mm = null
	_budget = 0

	match stage:
		STAGE_TREES:
			if not _trees_on:
				return false
			_cell = 9.0
			_budget = int(float(tree_count) * density_scale)
			_mm = _new_multimesh(_tree_mesh, true, false, _budget)
		STAGE_ROCKS:
			if not _rocks_on:
				return false
			_cell = 12.0
			_budget = int(float(rock_count) * density_scale)
			_mm = _new_multimesh(_rock_mesh, true, false, _budget)
		STAGE_GRASS:
			if not _grass_on:
				return false
			_cell = 2.0
			_budget = int(float(grass_count) * density_scale)
			if _grass_material == null:
				_grass_material = _make_grass_material()
			if _grass_material == null:
				return false
			_mm = _new_multimesh(_grass_mesh, false, true, _budget)

	if _budget <= 0 or _mm == null:
		return false

	var radius: float = grass_radius if stage == STAGE_GRASS else scatter_radius
	var c0 := int(floor((_center.x - radius) / _cell))
	var c1 := int(ceil((_center.x + radius) / _cell))
	var r0 := int(floor((_center.z - radius) / _cell))
	var r1 := int(ceil((_center.z + radius) / _cell))
	_bounds = Rect2i(c0, r0, c1 - c0, r1 - r0)
	_cursor = Vector2i(c0, r0)
	return true


func _new_multimesh(mesh: Mesh, colors: bool, custom: bool, count: int) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = colors
	mm.use_custom_data = custom
	mm.mesh = mesh
	mm.instance_count = count
	return mm


## Process exactly one candidate cell, then advance the cursor.
func _step_cell() -> void:
	if _placed >= _budget:
		_finish_stage()
		return

	var cx := _cursor.x
	var cz := _cursor.y
	match _stage:
		STAGE_TREES:
			_cell_tree(cx, cz)
		STAGE_ROCKS:
			_cell_rock(cx, cz)
		STAGE_GRASS:
			_cell_grass(cx, cz)

	_cursor.x += 1
	if _cursor.x >= _bounds.position.x + _bounds.size.x:
		_cursor.x = _bounds.position.x
		_cursor.y += 1
		if _cursor.y >= _bounds.position.y + _bounds.size.y:
			_finish_stage()


func _finish_stage() -> void:
	var finished := _stage
	if _mm != null and _placed > 0:
		_mm.instance_count = _placed
		var node := MultiMeshInstance3D.new()
		node.multimesh = _mm
		node.extra_cull_margin = 4.0
		match finished:
			STAGE_TREES:
				node.name = "Trees"
				node.material_override = _prop_material()
				node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
				_trees = node
			STAGE_ROCKS:
				node.name = "Rocks"
				node.material_override = _prop_material()
				node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
				_rocks = node
			STAGE_GRASS:
				node.name = "Grass"
				node.material_override = _grass_material
				node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				node.extra_cull_margin = 2.0
				_grass = node
		add_child(node)
	_mm = null
	_begin_stage(finished + 1)


# -----------------------------------------------------------------------------
# PER-CELL PLACEMENT
# -----------------------------------------------------------------------------
func _cell_tree(cx: int, cz: int) -> void:
	# Only a third of cells grow a tree - forests have gaps.
	if _hash_cell(cx, cz, 17) > 0.34:
		return
	var x := (float(cx) + _hash_cell(cx, cz, 3)) * _cell
	var z := (float(cz) + _hash_cell(cx, cz, 5)) * _cell
	if Vector2(x - _center.x, z - _center.z).length() > scatter_radius:
		return

	var col := _terrain.sample_column(x, z)
	var y := col.x
	if y < _terrain.sea_level + shore_margin or y > tree_line:
		return
	if col.w > 0.12:
		return    # river bank
	if _slope_at(x, z) > max_tree_slope:
		return
	# Thin out as we approach the tree line.
	var alt := clampf((y - (tree_line - 45.0)) / 45.0, 0.0, 1.0)
	if _hash_cell(cx, cz, 29) < alt * 0.8:
		return

	var s := lerpf(0.62, 1.55, _hash_cell(cx, cz, 7))
	var xform := Transform3D()
	xform = xform.scaled(Vector3(s, s * lerpf(0.85, 1.2, _hash_cell(cx, cz, 11)), s))
	xform = xform.rotated(Vector3.UP, _hash_cell(cx, cz, 13) * TAU)
	xform.origin = Vector3(x, y - 0.15, z)

	_mm.set_instance_transform(_placed, xform)
	# Slight per-tree colour shift keeps a forest from looking cloned.
	var tint := lerpf(0.82, 1.15, _hash_cell(cx, cz, 23))
	_mm.set_instance_color(_placed, Color(tint * 0.96, tint, tint * 0.9, 1.0))
	_placed += 1


func _cell_rock(cx: int, cz: int) -> void:
	if _hash_cell(cx, cz, 41) > 0.30:
		return
	var x := (float(cx) + _hash_cell(cx, cz, 43)) * _cell
	var z := (float(cz) + _hash_cell(cx, cz, 47)) * _cell
	if Vector2(x - _center.x, z - _center.z).length() > scatter_radius:
		return

	var col := _terrain.sample_column(x, z)
	var y := col.x
	if y < _terrain.sea_level - 2.0:
		return

	# Rocks love slopes and altitude; they are rare on flat meadow.
	var chance := 0.35 + _slope_at(x, z) * 1.4 + col.y * 0.5
	if _hash_cell(cx, cz, 53) > chance:
		return

	var s := lerpf(0.4, 2.3, pow(_hash_cell(cx, cz, 59), 2.0))
	var xform := Transform3D()
	xform = xform.scaled(Vector3(
			s * lerpf(0.8, 1.3, _hash_cell(cx, cz, 61)),
			s * lerpf(0.55, 1.0, _hash_cell(cx, cz, 67)),
			s * lerpf(0.8, 1.3, _hash_cell(cx, cz, 71))))
	xform = xform.rotated(Vector3.UP, _hash_cell(cx, cz, 73) * TAU)
	xform.origin = Vector3(x, y - s * 0.22, z)

	_mm.set_instance_transform(_placed, xform)
	var g := lerpf(0.75, 1.2, _hash_cell(cx, cz, 79))
	_mm.set_instance_color(_placed, Color(g, g * 0.98, g * 0.95, 1.0))
	_placed += 1


func _cell_grass(cx: int, cz: int) -> void:
	if _hash_cell(cx, cz, 83) > 0.72:
		return
	var x := (float(cx) + _hash_cell(cx, cz, 89)) * _cell
	var z := (float(cz) + _hash_cell(cx, cz, 97)) * _cell
	if Vector2(x - _center.x, z - _center.z).length() > grass_radius:
		return

	var col := _terrain.sample_column(x, z)
	var y := col.x
	if y < _terrain.sea_level + 0.8:
		return
	if col.w > 0.18:
		return
	if y > tree_line + 20.0:
		return
	if _slope_at(x, z) > max_grass_slope:
		return

	var s := lerpf(0.55, 1.35, _hash_cell(cx, cz, 101))
	var xform := Transform3D()
	xform = xform.scaled(Vector3(s, s * lerpf(0.7, 1.4, _hash_cell(cx, cz, 103)), s))
	xform = xform.rotated(Vector3.UP, _hash_cell(cx, cz, 107) * TAU)
	xform.origin = Vector3(x, y - 0.05, z)

	_mm.set_instance_transform(_placed, xform)
	_mm.set_instance_custom_data(_placed, Color(
			_hash_cell(cx, cz, 109),                      # wind phase
			lerpf(0.7, 1.5, _hash_cell(cx, cz, 113)),     # height scale
			_hash_cell(cx, cz, 127),                      # dry tint
			0.0))
	_placed += 1


# -----------------------------------------------------------------------------
# QUALITY
# -----------------------------------------------------------------------------
func set_quality(tier: int, animations: bool, p_density_scale: float = 1.0) -> void:
	_quality_tier = clampi(tier, 0, 3)
	_animations = animations
	density_scale = clampf(p_density_scale, 0.0, 2.0)

	_grass_on = _quality_tier >= 1
	_trees_on = true
	_rocks_on = true

	match _quality_tier:
		0:
			density_scale *= 0.45
		1:
			density_scale *= 0.75
		2:
			pass
		_:
			density_scale *= 1.15

	if _grass_material != null:
		_grass_material.set_shader_parameter("sway", 1.0 if _animations else 0.0)

	# Force a rebuild so the new density takes effect.
	_last_center = Vector3(1e12, 0.0, 1e12)


func set_animations_enabled(enabled: bool) -> void:
	_animations = enabled
	if _grass_material != null:
		_grass_material.set_shader_parameter("sway", 1.0 if enabled else 0.0)


func get_instance_counts() -> Dictionary:
	return {
		"trees": _trees.multimesh.instance_count if _trees != null else 0,
		"rocks": _rocks.multimesh.instance_count if _rocks != null else 0,
		"grass": _grass.multimesh.instance_count if _grass != null else 0,
	}


# -----------------------------------------------------------------------------
# HELPERS
# -----------------------------------------------------------------------------
## Cheap slope estimate: two extra height samples instead of four. Scattering
## touches tens of thousands of candidate points, so this halves the cost.
func _slope_at(x: float, z: float) -> float:
	var e := 2.0
	var h0 := _terrain.get_height(x, z)
	var hx := _terrain.get_height(x + e, z)
	var hz := _terrain.get_height(x, z + e)
	var n := Vector3(-(hx - h0), e, -(hz - h0)).normalized()
	return clampf(1.0 - n.y, 0.0, 1.0)


## Deterministic per-cell random in 0..1. Same cell + same salt = same value,
## on every run and every device, which keeps the forest stable.
func _hash_cell(cx: int, cz: int, salt: int) -> float:
	var h: int = cx * 73856093 ^ cz * 19349663 ^ salt * 83492791 ^ _terrain.world_seed
	h = (h ^ (h >> 13)) * 1274126177
	h = h ^ (h >> 16)
	return float(h & 0xFFFFFF) / float(0xFFFFFF)
