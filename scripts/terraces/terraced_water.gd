class_name TerracedWater
extends Node3D
## Rivers (ribbon meshes that follow the carved channels) and lakes (radial
## discs). Built once from `TerracedField.rivers` / `TerracedField.lakes`.

## Fraction of the carved channel width the water surface actually covers.
const RIVER_WIDTH_SCALE := 0.44
const WATER_OFFSET := 0.55
const LAKE_SEGMENTS := 64
const LAKE_RINGS := 10
const POND_SEGMENTS := 40
const POND_RINGS := 6

var material: ShaderMaterial
var _root: Node3D


func build(field: TerracedField) -> void:
	if _root != null:
		_root.queue_free()
	_root = Node3D.new()
	_root.name = "WaterMeshes"
	add_child(_root)

	material = _make_material()

	for river in field.rivers:
		_build_river(river)
	for lake in field.lakes:
		_build_basin(lake, field, LAKE_SEGMENTS, LAKE_RINGS, "Lake")
	for pond in field.ponds:
		_build_basin(pond, field, POND_SEGMENTS, POND_RINGS, "Pond")

	if not TS.has_listener(_apply_settings):
		TS.add_listener(_apply_settings)
	_apply_settings()


func _apply_settings() -> void:
	if material == null:
		return
	material.set_shader_parameter("anim", 1.0 if TS.animations_enabled else 0.0)


# ---------------------------------------------------------------------------

func _build_river(nodes: Array) -> void:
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
		var half_w: float = float(node.width) * RIVER_WIDTH_SCALE

		var prev_p: Vector2 = (nodes[maxi(i - 1, 0)] as Dictionary).pos
		var next_p: Vector2 = (nodes[mini(i + 1, n - 1)] as Dictionary).pos
		var tangent := (next_p - prev_p)
		if tangent.length_squared() < 0.0001:
			tangent = Vector2(0.0, 1.0)
		tangent = tangent.normalized()
		var perp := Vector2(-tangent.y, tangent.x)

		if i > 0:
			dist += p.distance_to(prev)
		prev = p

		var y := bed + WATER_OFFSET
		verts.append(Vector3(p.x + perp.x * half_w, y, p.y + perp.y * half_w))
		verts.append(Vector3(p.x - perp.x * half_w, y, p.y - perp.y * half_w))
		normals.append(Vector3.UP)
		normals.append(Vector3.UP)

		var v := dist / 9.0
		uvs.append(Vector2(0.0, v))
		uvs.append(Vector2(1.0, v))

	for i in range(n - 1):
		var i0 := i * 2
		var i1 := i0 + 1
		var i2 := i0 + 2
		var i3 := i0 + 3
		# Godot front faces are clockwise as seen from the front (verified
		# against PlaneMesh), so the up-facing order is A, B, A'.
		indices.append(i0)
		indices.append(i1)
		indices.append(i2)
		indices.append(i1)
		indices.append(i3)
		indices.append(i2)

	_add_surface("River_%d" % _root.get_child_count(), verts, normals, uvs, indices)


func _build_basin(lake: Dictionary, field: TerracedField, segments: int,
		rings: int, label: String) -> void:
	var center: Vector2 = lake.center
	var level: float = lake.level + WATER_OFFSET * 0.5
	# The shoreline follows the same wobble the carve field used, so the water
	# always fits its basin instead of sitting in a perfect circle.
	var rim: Array[float] = []
	for s in range(segments):
		var a := float(s) / float(segments) * TAU
		rim.append(field.lake_radius_at(lake, a) * 1.18)

	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()

	# Centre vertex.
	verts.append(Vector3(center.x, level, center.y))
	normals.append(Vector3.UP)
	uvs.append(Vector2(0.5, 0.5))

	# Ring vertices.
	for r in range(1, rings + 1):
		var frac := float(r) / float(rings)
		for s in range(segments):
			var a := float(s) / float(segments) * TAU
			var rr: float = rim[s] * frac
			verts.append(Vector3(center.x + cos(a) * rr, level, center.y + sin(a) * rr))
			normals.append(Vector3.UP)
			uvs.append(Vector2(0.5 + 0.5 * frac, rr * 0.12))

	# Fan from the centre to ring 1.
	for s in range(segments):
		var a := 1 + s
		var b := 1 + (s + 1) % segments
		indices.append(0)
		indices.append(a)
		indices.append(b)

	# Quad rings.
	for r in range(rings - 1):
		var ring0 := 1 + r * segments
		var ring1 := ring0 + segments
		for s in range(segments):
			var s1 := (s + 1) % segments
			var a := ring0 + s
			var b := ring0 + s1
			var c := ring1 + s
			var d := ring1 + s1
			indices.append(a)
			indices.append(c)
			indices.append(b)
			indices.append(b)
			indices.append(c)
			indices.append(d)

	_add_surface("%s_%d" % [label, _root.get_child_count()], verts, normals, uvs, indices)


func _add_surface(name: String, verts: PackedVector3Array, normals: PackedVector3Array,
		uvs: PackedVector2Array, indices: PackedInt32Array) -> void:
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
	mi.name = name
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_root.add_child(mi)


func _make_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/terraced_water.gdshader")

	var noise := FastNoiseLite.new()
	noise.seed = 991
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.012
	noise.fractal_octaves = 4
	noise.fractal_gain = 0.55

	var tex := NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.noise = noise
	mat.set_shader_parameter("wave_noise", tex)
	return mat
