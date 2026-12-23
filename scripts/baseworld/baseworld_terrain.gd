## BaseWorldTerrain — turns BaseWorldTerrainData into geometry, collision and material.
##
## Owner: agent-world-base.
##
## The world is split into square chunks so the renderer can frustum cull and so the
## build can be spread over several frames (no freeze on a phone). Chunk resolution
## comes from the quality preset, which means switching quality rebuilds the meshes
## while the height field and the collision stay untouched.
##
## Collision is a single HeightMapShape3D: constant time queries, tiny memory, no
## trimesh cooking — this is what makes the terrain walkable on mobile.
class_name BaseWorldTerrain
extends Node3D

signal build_progress(fraction: float, label: String)
signal build_finished()

const CHUNK_SIZE := 128.0

@export var world_seed: int = 12345

var data: BaseWorldTerrainData
var material: ShaderMaterial
var body: StaticBody3D

var _chunk_root: Node3D
var _chunks: Array[MeshInstance3D] = []
var far_mesh_instance: MeshInstance3D
var far_material: ShaderMaterial
var _chunks_per_side: int = 8
var _segments: int = 48
var _build_queue: Array[Vector2i] = []
var _building := false
var _build_total := 0


func _ready() -> void:
	_chunk_root = Node3D.new()
	_chunk_root.name = "Chunks"
	add_child(_chunk_root)
	if material == null:
		material = _create_material()
	BaseWorldSettings.add_listener(self)


func _create_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/baseworld_terrain.gdshader")
	mat.set_shader_parameter("snow_line", 235.0)
	mat.set_shader_parameter("snow_blend", 55.0)
	mat.set_shader_parameter("detail_distance", 320.0)
	mat.set_shader_parameter("use_detail", true)
	mat.set_shader_parameter("bump_strength", 0.75)
	return mat


# ------------------------------------------------------------------ build

## Generates the height field (if it was not handed in) and builds the world.
## Await this from a coroutine: it yields once per chunk batch.
func build_async(p_data: BaseWorldTerrainData) -> void:
	data = p_data
	world_seed = data.seed_value
	_apply_material_tuning()
	_build_collision()
	await rebuild_chunks_async()
	_build_far_mesh()
	build_finished.emit()


func _apply_material_tuning() -> void:
	if material == null:
		return
	# Snow starts a little above the treeline and covers the very top.
	var snow_line: float = clampf(data.max_height * 0.58, 150.0, 320.0)
	material.set_shader_parameter("snow_line", snow_line)
	material.set_shader_parameter("snow_blend", 60.0)
	material.set_shader_parameter("beach_height", 2.4)
	material.set_shader_parameter("wet_height", 1.5)


func _build_collision() -> void:
	if body != null:
		body.queue_free()
	body = StaticBody3D.new()
	body.name = "TerrainBody"
	add_child(body)

	var shape := HeightMapShape3D.new()
	shape.map_width = data.res
	shape.map_depth = data.res
	shape.map_data = data.heights
	# Godot 4.4 gives one unit per height sample, so the collision shape is scaled by
	# the sample spacing. (4.5+ has HeightMapShape3D.map_scale for the same thing.)
	var cs := CollisionShape3D.new()
	cs.name = "HeightMap"
	cs.shape = shape
	cs.scale = Vector3(data.cell, 1.0, data.cell)
	body.add_child(cs)


## Rebuilds every chunk mesh, spreading the work over frames.
func rebuild_chunks_async() -> void:
	if data == null:
		return
	for c in _chunks:
		c.queue_free()
	_chunks.clear()
	# queue_free is deferred; detach now so names do not collide
	for child in _chunk_root.get_children():
		_chunk_root.remove_child(child)
		child.queue_free()

	_segments = int(BaseWorldSettings.preset_value("terrain_chunk_res", 48))
	_chunks_per_side = int(round(data.size / CHUNK_SIZE))
	_build_queue.clear()
	for cz in _chunks_per_side:
		for cx in _chunks_per_side:
			_build_queue.append(Vector2i(cx, cz))
	_build_total = _build_queue.size()
	_building = true

	var built := 0
	while not _build_queue.is_empty():
		var cell: Vector2i = _build_queue.pop_front()
		_build_chunk(cell.x, cell.y)
		built += 1
		build_progress.emit(float(built) / float(maxi(1, _build_total)), "Raising terrain")
		# a handful of chunks per frame keeps the loading screen alive
		if built % 2 == 0:
			await get_tree().process_frame
	_building = false
	build_progress.emit(1.0, "Terrain ready")


func _build_chunk(cx: int, cz: int) -> void:
	var seg := _segments
	var verts_per_side := seg + 1
	var step := CHUNK_SIZE / float(seg)
	var ox := -data.half + float(cx) * CHUNK_SIZE
	var oz := -data.half + float(cz) * CHUNK_SIZE

	var count := verts_per_side * verts_per_side
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var uvs := PackedVector2Array()
	verts.resize(count)
	normals.resize(count)
	colors.resize(count)
	uvs.resize(count)

	var i := 0
	for j in verts_per_side:
		var wz := oz + float(j) * step
		for k in verts_per_side:
			var wx := ox + float(k) * step
			var h: float = data.height_at(wx, wz)
			verts[i] = Vector3(wx, h, wz)
			normals[i] = data.normal_at(wx, wz)
			var wet: float = data.wetness_at(wx, wz)
			# G carries the forest cover so the shader can paint a dark forest floor
			# exactly where the vegetation scatters trunks
			var canopy: float = data.canopy_cover_at(wx, wz)
			colors[i] = Color(wet, canopy, 0.0, 1.0)
			uvs[i] = Vector2(wx, wz)
			i += 1

	var indices := PackedInt32Array()
	indices.resize(seg * seg * 6)
	var t := 0
	for j in seg:
		for k in seg:
			var a: int = j * verts_per_side + k
			var b: int = a + 1
			var c: int = a + verts_per_side
			var d: int = c + 1
			# counter clockwise seen from above (+Y)
			indices[t] = a
			indices[t + 1] = c
			indices[t + 2] = b
			indices[t + 3] = b
			indices[t + 4] = c
			indices[t + 5] = d
			t += 6

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)

	var mi := MeshInstance3D.new()
	mi.name = "Chunk_%d_%d" % [cx, cz]
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	# nothing beyond the draw distance is rendered at all
	mi.visibility_range_end = _draw_distance() + CHUNK_SIZE * 0.5
	mi.visibility_range_end_margin = 8.0
	mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	_chunk_root.add_child(mi)
	_chunks.append(mi)


func _draw_distance() -> float:
	return BaseWorldSettings.render_distance()


## A single coarse mesh for everything past the draw distance.
##
## Without it the detailed chunks end in mid air and you would see the void from a
## hilltop. One 96x96 mesh over the whole world costs about 18k triangles, draws only
## where the chunks are not, and the fog has already eaten it by the time it appears.
func _build_far_mesh() -> void:
	if far_mesh_instance != null:
		far_mesh_instance.queue_free()
		far_mesh_instance = null
	if data == null:
		return

	var seg := 96
	var step := data.size / float(seg)
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	var side := seg + 1
	verts.resize(side * side)
	normals.resize(side * side)
	colors.resize(side * side)
	uvs.resize(side * side)

	var i := 0
	for j in side:
		var wz := -data.half + float(j) * step
		for k in side:
			var wx := -data.half + float(k) * step
			verts[i] = Vector3(wx, data.height_at(wx, wz), wz)
			normals[i] = data.normal_at(wx, wz)
			colors[i] = Color(data.wetness_at(wx, wz), data.canopy_cover_at(wx, wz), 1.0, 1.0)
			uvs[i] = Vector2(wx, wz)
			i += 1
	for j in seg:
		for k in seg:
			var a: int = j * side + k
			var b: int = a + 1
			var c: int = a + side
			var d: int = c + 1
			indices.append(a)
			indices.append(c)
			indices.append(b)
			indices.append(b)
			indices.append(c)
			indices.append(d)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	if far_material == null:
		far_material = _create_material()
		far_material.set_shader_parameter("use_detail", false)
		far_material.set_shader_parameter("bump_strength", 0.0)
		far_material.set_shader_parameter("detail_distance", 1.0)
		far_material.set_shader_parameter("roughness_bias", 0.05)
	mesh.surface_set_material(0, far_material)

	far_mesh_instance = MeshInstance3D.new()
	far_mesh_instance.name = "FarTerrain"
	far_mesh_instance.mesh = mesh
	far_mesh_instance.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	far_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	far_mesh_instance.visibility_range_begin = _draw_distance() * 0.85
	far_mesh_instance.visibility_range_begin_margin = _draw_distance() * 0.15
	_chunk_root.add_child(far_mesh_instance)
	_apply_far_ranges()


func _apply_far_ranges() -> void:
	var rd := _draw_distance()
	if far_mesh_instance != null:
		far_mesh_instance.visibility_range_begin = rd * 0.85
		far_mesh_instance.visibility_range_begin_margin = rd * 0.15
	for c in _chunks:
		c.visibility_range_end = rd + CHUNK_SIZE * 0.5
		c.visibility_range_end_margin = 8.0


func _on_quality_changed(_preset: int) -> void:
	if data == null or _building:
		return
	# Resolution changed: rebuild in the background of the next frames.
	var new_seg := int(BaseWorldSettings.preset_value("terrain_chunk_res", 48))
	if new_seg != _segments:
		rebuild_chunks_async()
		_apply_material_tuning()
	if material != null:
		material.set_shader_parameter("use_detail", BaseWorldSettings.quality >= BaseWorldSettings.Quality.MEDIUM)
	_apply_far_ranges()


# ------------------------------------------------------------------ queries for other systems

func height_at(wx: float, wz: float) -> float:
	if data == null:
		return 0.0
	return data.height_at(wx, wz)


func normal_at(wx: float, wz: float) -> Vector3:
	if data == null:
		return Vector3.UP
	return data.normal_at(wx, wz)


func slope_at(wx: float, wz: float) -> float:
	if data == null:
		return 0.0
	return data.slope_at(wx, wz)


func is_underwater(wx: float, wz: float) -> bool:
	return data != null and data.height_at(wx, wz) < BaseWorldTerrainData.SEA_LEVEL


## Highest point of the world, used to place the sun's shadow frustum.
func max_height() -> float:
	return data.max_height if data != null else 100.0

## Reactions to the shared options (see BaseWorldSettings.add_listener).
func on_baseworld_settings(kind: String) -> void:
	match kind:
		"quality":
			_on_quality_changed(BaseWorldSettings.quality)
