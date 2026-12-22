class_name WaterPlane
extends MeshInstance3D
## One endless water surface at sea level that follows the camera.
## Rivers, lakes and the ocean are all carved below this plane, so the same
## mesh fills every one of them.

const SIZE := 2600.0

var material: ShaderMaterial
var _mesh: PlaneMesh


func _ready() -> void:
	material = ShaderMaterial.new()
	material.shader = preload("res://shaders/water.gdshader")
	material.set_shader_parameter("anim_speed", GameSettings.anim_factor())
	material.set_shader_parameter("detail", GameSettings.water_detail)

	_mesh = PlaneMesh.new()
	_mesh.size = Vector2(SIZE, SIZE)
	_rebuild_subdivisions()

	mesh = _mesh
	material_override = material
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	position = Vector3(0.0, TerrainParams.SEA_LEVEL, 0.0)

	GameSettings.settings_changed.connect(_on_settings_changed)


func _rebuild_subdivisions() -> void:
	var sub := 128 if GameSettings.quality >= 2 else (64 if GameSettings.quality == 1 else 24)
	_mesh.subdivide_width = sub
	_mesh.subdivide_depth = sub


func _on_settings_changed(_section: String) -> void:
	if material:
		material.set_shader_parameter("anim_speed", GameSettings.anim_factor())
		material.set_shader_parameter("detail", GameSettings.water_detail)
	_rebuild_subdivisions()


func _process(_delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var p := cam.global_position
	# Snap to a 20 m grid so the swell does not crawl as the camera moves.
	position = Vector3(snappedf(p.x, 20.0), TerrainParams.SEA_LEVEL, snappedf(p.z, 20.0))
