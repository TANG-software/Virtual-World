## BaseWorldWater — the sea, the river ribbons and the ponds where rivers end.
##
## Owner: agent-world-base.
##
## One shader drives all of it (res://shaders/water.gdshader). Rivers get their own
## material instance only so the flow direction can differ per river.
class_name BaseWorldWater
extends Node3D

const WATER_SHADER := "res://shaders/baseworld_water.gdshader"

var data: BaseWorldTerrainData
var sea_material: ShaderMaterial

var _sea: MeshInstance3D
var _river_root: Node3D
var _river_materials: Array[ShaderMaterial] = []
var _sea_y: float = 0.0


func _ready() -> void:
	_river_root = Node3D.new()
	_river_root.name = "Rivers"
	add_child(_river_root)
	BaseWorldSettings.add_listener(self)


func build(p_data: BaseWorldTerrainData) -> void:
	data = p_data
	_sea_y = BaseWorldTerrainData.SEA_LEVEL
	_build_sea()
	_build_rivers()
	apply_preset()


func _base_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load(WATER_SHADER)
	mat.set_shader_parameter("animated", BaseWorldSettings.animations_enabled)
	return mat


func _build_sea() -> void:
	if _sea != null:
		_sea.queue_free()
	var plane := PlaneMesh.new()
	plane.size = Vector2(data.size * 2.4, data.size * 2.4)
	plane.subdivide_width = 48
	plane.subdivide_depth = 48

	sea_material = _base_material()
	sea_material.set_shader_parameter("shallow_color", Color(0.176, 0.494, 0.478))
	sea_material.set_shader_parameter("deep_color", Color(0.016, 0.086, 0.137))
	sea_material.set_shader_parameter("depth_fade", 9.0)
	sea_material.set_shader_parameter("wave_height", 0.28)
	sea_material.set_shader_parameter("wave_speed", 0.85)
	sea_material.set_shader_parameter("wave_scale", 0.75)
	sea_material.set_shader_parameter("flow_direction", Vector2(1.0, 0.25))
	sea_material.set_shader_parameter("flow_speed", 0.22)
	sea_material.set_shader_parameter("foam_amount", 1.0)
	sea_material.set_shader_parameter("normal_strength", 1.0)

	_sea = MeshInstance3D.new()
	_sea.name = "Sea"
	_sea.mesh = plane
	_sea.material_override = sea_material
	_sea.position = Vector3(0.0, _sea_y, 0.0)
	_sea.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_sea.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(_sea)


func _build_rivers() -> void:
	for child in _river_root.get_children():
		_river_root.remove_child(child)
		child.queue_free()
	_river_materials.clear()

	for river in data.rivers:
		var mesh := _build_river_mesh(river)
		if mesh == null:
			continue
		var mat := _base_material()
		mat.set_shader_parameter("shallow_color", Color(0.227, 0.541, 0.514))
		mat.set_shader_parameter("deep_color", Color(0.043, 0.145, 0.176))
		mat.set_shader_parameter("depth_fade", 2.6)
		mat.set_shader_parameter("wave_height", 0.05)
		mat.set_shader_parameter("wave_speed", 1.4)
		mat.set_shader_parameter("wave_scale", 2.4)
		mat.set_shader_parameter("flow_speed", 0.9)
		mat.set_shader_parameter("foam_amount", 0.55)
		mat.set_shader_parameter("clarity", 0.6)
		var dir := _river_direction(river)
		mat.set_shader_parameter("flow_direction", Vector2(dir.x, dir.z))
		_river_materials.append(mat)

		var mi := MeshInstance3D.new()
		mi.name = "River"
		mi.mesh = mesh
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		_river_root.add_child(mi)


func _river_direction(river: Dictionary) -> Vector3:
	var pts: PackedVector3Array = river["points"]
	if pts.size() < 2:
		return Vector3.RIGHT
	var d := pts[pts.size() - 1] - pts[0]
	d.y = 0.0
	return d.normalized() if d.length() > 0.001 else Vector3.RIGHT


## Ribbon that follows the channel, plus a pond at the end when the river dies inland.
func _build_river_mesh(river: Dictionary) -> ArrayMesh:
	var pts: PackedVector3Array = river["points"]
	var water: PackedFloat32Array = river["water"]
	var widths: PackedFloat32Array = river["widths"]
	var n := pts.size()
	if n < 3:
		return null

	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()

	var travelled := 0.0
	for i in n:
		var p := pts[i]
		var prev := pts[maxi(i - 1, 0)]
		var next := pts[mini(i + 1, n - 1)]
		var dir := Vector3(next.x - prev.x, 0.0, next.z - prev.z)
		if dir.length() < 0.001:
			dir = Vector3.RIGHT
		dir = dir.normalized()
		var side := Vector3(-dir.z, 0.0, dir.x)
		var half_w: float = widths[i] * 0.82
		var y: float = water[i] + 0.05
		if i > 0:
			travelled += Vector2(p.x - pts[i - 1].x, p.z - pts[i - 1].z).length()

		verts.append(Vector3(p.x + side.x * half_w, y, p.z + side.z * half_w))
		verts.append(Vector3(p.x - side.x * half_w, y, p.z - side.z * half_w))
		normals.append(Vector3.UP)
		normals.append(Vector3.UP)
		uvs.append(Vector2(0.0, travelled * 0.05))
		uvs.append(Vector2(1.0, travelled * 0.05))

	for i in n - 1:
		var a: int = i * 2
		var b: int = a + 1
		var c: int = a + 2
		var d: int = a + 3
		indices.append(a)
		indices.append(c)
		indices.append(b)
		indices.append(b)
		indices.append(c)
		indices.append(d)

	# pond where the river ends on land
	var last_y: float = water[n - 1]
	if last_y > BaseWorldTerrainData.SEA_LEVEL + 1.2:
		var centre := Vector3(pts[n - 1].x, last_y + 0.05, pts[n - 1].z)
		var radius: float = maxf(widths[n - 1] * 2.4, 10.0)
		var segments := 18
		var base := verts.size()
		verts.append(centre)
		normals.append(Vector3.UP)
		uvs.append(Vector2(0.5, 0.5))
		for s in segments + 1:
			var ang: float = TAU * float(s) / float(segments)
			verts.append(centre + Vector3(cos(ang) * radius, 0.0, sin(ang) * radius))
			normals.append(Vector3.UP)
			uvs.append(Vector2(0.5 + cos(ang) * 0.5, 0.5 + sin(ang) * 0.5))
		for s in segments:
			indices.append(base)
			indices.append(base + 1 + s)
			indices.append(base + 2 + s)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


# ------------------------------------------------------------------ settings

func apply_preset() -> void:
	var animated := BaseWorldSettings.animations_enabled
	var detail: float = BaseWorldSettings.preset_value("water_detail", 0.85)
	var refraction := bool(BaseWorldSettings.preset_value("water_refraction", true))
	for mat in _all_materials():
		mat.set_shader_parameter("animated", animated)
		mat.set_shader_parameter("detail", detail)
		mat.set_shader_parameter("use_refraction", refraction and not BaseWorldSettings.is_low_feature_renderer())
		mat.set_shader_parameter("normal_strength", 0.5 + 0.7 * detail)


func _all_materials() -> Array[ShaderMaterial]:
	var out: Array[ShaderMaterial] = []
	if sea_material != null:
		out.append(sea_material)
	for m in _river_materials:
		out.append(m)
	return out


func _on_animations_changed(enabled: bool) -> void:
	for mat in _all_materials():
		mat.set_shader_parameter("animated", enabled)


func _on_quality_changed(_preset: int) -> void:
	apply_preset()


## Water surface height at a world position, so the player can swim instead of falling.
func surface_height_at(wx: float, wz: float) -> float:
	if data == null:
		return _sea_y
	var ground := data.height_at(wx, wz)
	if ground < BaseWorldTerrainData.SEA_LEVEL:
		return _sea_y
	# rivers: nearest channel within its width
	var best := -INF
	for river in data.rivers:
		var pts: PackedVector3Array = river["points"]
		var water: PackedFloat32Array = river["water"]
		var widths: PackedFloat32Array = river["widths"]
		var step := maxi(1, int(pts.size() / 120))
		for i in range(0, pts.size(), step):
			var p := pts[i]
			var d := Vector2(p.x - wx, p.z - wz).length()
			if d < widths[i]:
				best = maxf(best, water[i])
	if best > -INF:
		return best
	return -INF

## Reactions to the shared options (see BaseWorldSettings.add_listener).
func on_baseworld_settings(kind: String) -> void:
	match kind:
		"quality":
			_on_quality_changed(BaseWorldSettings.quality)
		"animations":
			_on_animations_changed(BaseWorldSettings.animations_enabled)
