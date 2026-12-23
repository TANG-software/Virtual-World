class_name ForestWater
extends Node3D
## The river for World G: one ribbon that follows the carved channel, with the
## surface a little under the bank tops so the gravel bars read as bars.

## The mesh is deliberately wider than the waterline (~1.24 w), so its edge
## finishes under the bank instead of hanging in the air.
const HALF_WIDTH_SCALE := 1.38
const SURFACE_OFFSET := 1.05

var material: ShaderMaterial
var _root: Node3D


func build(field: ForestField) -> void:
	if _root != null:
		_root.queue_free()
	_root = Node3D.new()
	_root.name = "RiverMesh"
	add_child(_root)

	material = _make_material()
	_build_river(field)

	if not FC.has_listener(_apply_settings):
		FC.add_listener(_apply_settings)
	_apply_settings()


func _apply_settings() -> void:
	if material != null:
		material.set_shader_parameter("anim", 1.0 if FC.animations_enabled else 0.0)


func _build_river(field: ForestField) -> void:
	var nodes: Array = field.river
	var n := nodes.size()
	if n < 3:
		return

	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()

	var dist := 0.0
	var prev := Vector2.ZERO

	for i in range(n):
		var node: Dictionary = nodes[i]
		var p: Vector2 = node.pos
		var bed: float = node.bed
		var half_w: float = float(node.width) * HALF_WIDTH_SCALE

		var prev_p: Vector2 = (nodes[maxi(i - 1, 0)] as Dictionary).pos
		var next_p: Vector2 = (nodes[mini(i + 1, n - 1)] as Dictionary).pos
		var tangent := next_p - prev_p
		if tangent.length_squared() < 0.0001:
			tangent = Vector2(0.0, 1.0)
		tangent = tangent.normalized()
		var perp := Vector2(-tangent.y, tangent.x)

		if i > 0:
			dist += p.distance_to(prev)
		prev = p

		var y := bed + SURFACE_OFFSET
		verts.append(Vector3(p.x + perp.x * half_w, y, p.y + perp.y * half_w))
		verts.append(Vector3(p.x - perp.x * half_w, y, p.y - perp.y * half_w))
		normals.append(Vector3.UP)
		normals.append(Vector3.UP)
		var v := dist / 12.0
		uvs.append(Vector2(0.0, v))
		uvs.append(Vector2(1.0, v))

	for i in range(n - 1):
		var i0 := i * 2
		var i1 := i0 + 1
		var i2 := i0 + 2
		var i3 := i0 + 3
		indices.append(i0)
		indices.append(i1)
		indices.append(i2)
		indices.append(i1)
		indices.append(i3)
		indices.append(i2)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)

	var mi := MeshInstance3D.new()
	mi.name = "River"
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_root.add_child(mi)


func _make_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/forest_water.gdshader")

	var noise := FastNoiseLite.new()
	noise.seed = 7331
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.02
	noise.fractal_octaves = 4
	noise.fractal_gain = 0.55

	var tex := NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.noise = noise
	mat.set_shader_parameter("ripple_noise", tex)
	return mat
