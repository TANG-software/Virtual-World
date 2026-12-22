## BaseWorldVegetation — grass, trees and boulders scattered over the finished terrain.
##
## Owner: agent-world-base.
##
## Everything is instanced with MultiMesh, one pair of meshes per 128 m chunk, so the
## renderer culls whole chunks and the wind shader animates thousands of plants in a
## single draw call. Density comes from the quality preset; at Low there is no grass
## at all, which is what keeps a low-end phone playable.
class_name BaseWorldVegetation
extends Node3D

const CHUNK_SIZE := 128.0

var data: BaseWorldTerrainData
var grass_material: ShaderMaterial
var canopy_material: ShaderMaterial
var rock_material: StandardMaterial3D

var _chunk_root: Node3D
var _grass_mesh: ArrayMesh
var _trunk_mesh: ArrayMesh
var _canopy_mesh: ArrayMesh
var _rock_mesh: ArrayMesh
var _forest_noise: FastNoiseLite
var _built := false


func _ready() -> void:
	_chunk_root = Node3D.new()
	_chunk_root.name = "Chunks"
	add_child(_chunk_root)
	BaseWorldSettings.add_listener(self)


## Coroutine: yields every few chunks so the loading screen keeps animating.
func build_async(p_data: BaseWorldTerrainData) -> void:
	data = p_data
	_forest_noise = FastNoiseLite.new()
	_forest_noise.seed = data.seed_value + 991
	_forest_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_forest_noise.frequency = 0.0055
	_forest_noise.fractal_octaves = 3

	_make_materials()
	_grass_mesh = _build_grass_blade()
	_trunk_mesh = _build_trunk()
	_canopy_mesh = _build_canopy()
	_rock_mesh = _build_rock()
	await _scatter_all()
	_built = true


func _make_materials() -> void:
	grass_material = ShaderMaterial.new()
	grass_material.shader = load("res://shaders/baseworld_foliage.gdshader")
	grass_material.set_shader_parameter("base_color", Color(0.098, 0.204, 0.078))
	grass_material.set_shader_parameter("tip_color", Color(0.412, 0.541, 0.220))
	grass_material.set_shader_parameter("backlight_color", Color(0.612, 0.702, 0.318))
	grass_material.set_shader_parameter("blade_height", 0.85)
	grass_material.set_shader_parameter("wind_strength", 0.32)
	grass_material.set_shader_parameter("wind_speed", 1.2)
	grass_material.set_shader_parameter("animated", BaseWorldSettings.animations_enabled)

	canopy_material = ShaderMaterial.new()
	canopy_material.shader = load("res://shaders/baseworld_foliage.gdshader")
	canopy_material.set_shader_parameter("base_color", Color(0.078, 0.157, 0.078))
	canopy_material.set_shader_parameter("tip_color", Color(0.235, 0.361, 0.157))
	canopy_material.set_shader_parameter("backlight_color", Color(0.353, 0.478, 0.196))
	canopy_material.set_shader_parameter("blade_height", 6.0)
	canopy_material.set_shader_parameter("wind_strength", 0.14)
	canopy_material.set_shader_parameter("wind_speed", 0.7)
	canopy_material.set_shader_parameter("roughness_value", 0.9)
	canopy_material.set_shader_parameter("translucency", 0.35)
	canopy_material.set_shader_parameter("animated", BaseWorldSettings.animations_enabled)

	rock_material = StandardMaterial3D.new()
	rock_material.albedo_color = Color(0.298, 0.286, 0.267)
	rock_material.roughness = 0.92
	rock_material.metallic = 0.0


# ------------------------------------------------------------------ meshes

## A curved, tapered blade. Six triangles, no texture, reads well at any distance.
func _build_grass_blade() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var segments := 3
	var height := 0.85
	var width := 0.045
	for s in segments:
		var t0: float = float(s) / float(segments)
		var t1: float = float(s + 1) / float(segments)
		var y0: float = height * t0
		var y1: float = height * t1
		var w0: float = width * (1.0 - t0 * 0.85)
		var w1: float = width * (1.0 - t1 * 0.85)
		var bend0: float = 0.10 * t0 * t0
		var bend1: float = 0.10 * t1 * t1
		var a := Vector3(-w0, y0, bend0)
		var b := Vector3(w0, y0, bend0)
		var c := Vector3(-w1, y1, bend1)
		var d := Vector3(w1, y1, bend1)
		st.set_normal(Vector3(0, 0.3, 1).normalized())
		st.add_vertex(a)
		st.add_vertex(c)
		st.add_vertex(b)
		st.set_normal(Vector3(0, 0.3, 1).normalized())
		st.add_vertex(b)
		st.add_vertex(c)
		st.add_vertex(d)
	return st.commit()


func _build_trunk() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.10
	cyl.bottom_radius = 0.24
	cyl.height = 3.2
	cyl.radial_segments = 6
	cyl.rings = 1
	st.append_from(cyl, 0, Transform3D(Basis(), Vector3(0, 1.6, 0)))
	st.generate_normals()
	var mesh := st.commit()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.192, 0.153, 0.110)
	mat.roughness = 0.95
	mesh.surface_set_material(0, mat)
	return mesh


func _build_canopy() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var layers := [
		{"r": 1.9, "h": 2.6, "y": 2.9},
		{"r": 1.5, "h": 2.4, "y": 4.4},
		{"r": 1.0, "h": 2.0, "y": 5.9},
	]
	for layer in layers:
		var cone := CylinderMesh.new()
		cone.top_radius = 0.06
		cone.bottom_radius = float(layer["r"])
		cone.height = float(layer["h"])
		cone.radial_segments = 7
		cone.rings = 1
		st.append_from(cone, 0, Transform3D(Basis(), Vector3(0, float(layer["y"]), 0)))
	st.generate_normals()
	return st.commit()


func _build_rock() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sphere := SphereMesh.new()
	sphere.radius = 1.0
	sphere.height = 1.4
	sphere.radial_segments = 7
	sphere.rings = 4
	st.append_from(sphere, 0, Transform3D(Basis(), Vector3.ZERO))
	# rough the sphere up so it reads as a boulder rather than a ball
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	var arrays := st.commit_to_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for i in verts.size():
		var v := verts[i]
		var jitter := 0.16
		v += Vector3(rng.randf_range(-jitter, jitter), rng.randf_range(-jitter, jitter) * 0.6,
			rng.randf_range(-jitter, jitter))
		verts[i] = v
	arrays[Mesh.ARRAY_VERTEX] = verts
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, rock_material)
	return mesh


# ------------------------------------------------------------------ scatter

func _scatter_all() -> void:
	for child in _chunk_root.get_children():
		_chunk_root.remove_child(child)
		child.queue_free()
	if data == null:
		return

	var grass_density: float = BaseWorldSettings.preset_value("grass_density", 0.8)
	var tree_density: float = BaseWorldSettings.preset_value("tree_density", 1.0)
	var rock_density: float = BaseWorldSettings.preset_value("rock_density", 1.0)

	var chunks := int(round(data.size / CHUNK_SIZE))
	var done := 0
	for cz in chunks:
		for cx in chunks:
			var rng := RandomNumberGenerator.new()
			rng.seed = data.seed_value * 131 + cx * 7919 + cz * 104729
			_scatter_chunk(cx, cz, rng, grass_density, tree_density, rock_density)
			done += 1
			if done % 6 == 0:
				await get_tree().process_frame


func _scatter_chunk(
	cx: int, cz: int, rng: RandomNumberGenerator,
	grass_density: float, tree_density: float, rock_density: float
) -> void:
	var ox := -data.half + float(cx) * CHUNK_SIZE
	var oz := -data.half + float(cz) * CHUNK_SIZE
	var snow_line: float = clampf(data.max_height * 0.58, 150.0, 320.0)

	var grass_xforms: Array[Transform3D] = []
	var grass_custom: Array[Color] = []
	var tree_xforms: Array[Transform3D] = []
	var tree_custom: Array[Color] = []
	var rock_xforms: Array[Transform3D] = []
	var rock_custom: Array[Color] = []

	# ---- grass: many cheap candidates, only the good ones survive
	if grass_density > 0.01:
		var grass_tries := int(400.0 * grass_density)
		for i in grass_tries:
			var wx := ox + rng.randf() * CHUNK_SIZE
			var wz := oz + rng.randf() * CHUNK_SIZE
			var h: float = data.height_at(wx, wz)
			if h < BaseWorldTerrainData.SEA_LEVEL + 1.0 or h > snow_line * 0.95:
				continue
			if data.slope_at(wx, wz) > 0.36:
				continue
			if data.wetness_at(wx, wz) > 0.55:
				continue
			var scale_v := rng.randf_range(0.75, 1.5)
			var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(
				Vector3(rng.randf_range(0.85, 1.25), scale_v, rng.randf_range(0.85, 1.25))
			)
			grass_xforms.append(Transform3D(basis, Vector3(wx, h - 0.05, wz)))
			grass_custom.append(Color(rng.randf(), scale_v, rng.randf(), 1.0))

	# ---- trees: clustered by a forest noise, never on cliffs or high ground
	if tree_density > 0.01:
		var tree_tries := int(95.0 * tree_density)
		for i in tree_tries:
			var wx := ox + rng.randf() * CHUNK_SIZE
			var wz := oz + rng.randf() * CHUNK_SIZE
			var forest: float = _forest_noise.get_noise_2d(wx, wz)
			if forest < -0.05:
				continue
			var h: float = data.height_at(wx, wz)
			if h < BaseWorldTerrainData.SEA_LEVEL + 2.0 or h > snow_line * 0.78:
				continue
			if data.slope_at(wx, wz) > 0.34:
				continue
			if data.wetness_at(wx, wz) > 0.35:
				continue
			var scale_v := rng.randf_range(0.7, 1.35)
			var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(
				Vector3(scale_v * rng.randf_range(0.85, 1.15), scale_v, scale_v * rng.randf_range(0.85, 1.15))
			)
			tree_xforms.append(Transform3D(basis, Vector3(wx, h - 0.1, wz)))
			tree_custom.append(Color(rng.randf(), scale_v, rng.randf(), 1.0))

	# ---- boulders: happy on slopes, where nothing else grows
	if rock_density > 0.01:
		var rock_tries := int(34.0 * rock_density)
		for i in rock_tries:
			var wx := ox + rng.randf() * CHUNK_SIZE
			var wz := oz + rng.randf() * CHUNK_SIZE
			var h: float = data.height_at(wx, wz)
			if h < BaseWorldTerrainData.SEA_LEVEL + 0.5:
				continue
			var slope: float = data.slope_at(wx, wz)
			if slope < 0.18 and rng.randf() > 0.25:
				continue
			var scale_v := rng.randf_range(0.35, 1.5)
			var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(
				Vector3(scale_v * rng.randf_range(0.8, 1.4), scale_v * rng.randf_range(0.6, 1.1), scale_v * rng.randf_range(0.8, 1.4))
			)
			rock_xforms.append(Transform3D(basis, Vector3(wx, h - 0.15, wz)))
			rock_custom.append(Color(rng.randf(), scale_v, rng.randf(), 1.0))

	if not grass_xforms.is_empty():
		_add_multimesh("Grass_%d_%d" % [cx, cz], _grass_mesh, grass_material, grass_xforms, grass_custom, 140.0, false)
	if not tree_xforms.is_empty():
		_add_multimesh("Trunks_%d_%d" % [cx, cz], _trunk_mesh, null, tree_xforms, tree_custom, 900.0, true)
		_add_multimesh("Canopy_%d_%d" % [cx, cz], _canopy_mesh, canopy_material, tree_xforms, tree_custom, 900.0, true)
	if not rock_xforms.is_empty():
		_add_multimesh("Rocks_%d_%d" % [cx, cz], _rock_mesh, null, rock_xforms, rock_custom, 500.0, true)


func _add_multimesh(
	node_name: String, mesh: ArrayMesh, mat: Material,
	xforms: Array[Transform3D], customs: Array[Color],
	view_distance: float, cast_shadow: bool
) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for i in xforms.size():
		mm.set_instance_transform(i, xforms[i])
		mm.set_instance_custom_data(i, customs[i])

	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	if mat != null:
		mmi.material_override = mat
	mmi.cast_shadow = (
		GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadow
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	)
	mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	mmi.visibility_range_end = view_distance
	mmi.visibility_range_end_margin = view_distance * 0.15
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	_chunk_root.add_child(mmi)


# ------------------------------------------------------------------ settings

func _on_animations_changed(enabled: bool) -> void:
	if grass_material != null:
		grass_material.set_shader_parameter("animated", enabled)
	if canopy_material != null:
		canopy_material.set_shader_parameter("animated", enabled)


func _on_quality_changed(_preset: int) -> void:
	if not _built:
		return
	_scatter_all()

## Reactions to the shared options (see BaseWorldSettings.add_listener).
func on_baseworld_settings(kind: String) -> void:
	match kind:
		"quality":
			_on_quality_changed(BaseWorldSettings.quality)
		"animations":
			_on_animations_changed(BaseWorldSettings.animations_enabled)
