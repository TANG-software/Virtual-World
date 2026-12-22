class_name HighlandWaterSurface
extends Node3D
## Ocean + river water. Two meshes, one shader.
##
## OWNER: pillar 1 (World / Terrain).
##
## There is no depth texture anywhere in here, on purpose. Shoreline foam and
## the shallow-to-deep colour ramp come from a per-vertex "depth" value baked
## into the mesh at build time: for every water vertex we look up the terrain
## underneath it and store how much water is above it. That works identically
## on the Forward+ and Mobile renderers, which is what makes the same shader
## ship to desktop and phone without a branch.

const OCEAN_EXTENT := 14000.0
const OCEAN_SEGMENTS_HIGH := 224
const OCEAN_SEGMENTS_LOW := 112

var ocean: MeshInstance3D
var river_root: Node3D
var pond_root: Node3D

var _material: ShaderMaterial
var _gen: HighlandTerrainGenerator


func build(gen: HighlandTerrainGenerator, material: ShaderMaterial) -> void:
	_gen = gen
	_material = material
	_build_ocean()
	_build_rivers()
	_build_ponds()


func _build_ocean() -> void:
	var seg := OCEAN_SEGMENTS_HIGH
	if int(HighlandConfig.q("water_quality", 2)) <= 0:
		seg = OCEAN_SEGMENTS_LOW

	var step := OCEAN_EXTENT / float(seg)
	var side := seg + 1
	var count := side * side
	var half := OCEAN_EXTENT * 0.5

	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var tangents := PackedFloat32Array()
	var colors := PackedColorArray()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()

	verts.resize(count)
	normals.resize(count)
	tangents.resize(count * 4)
	colors.resize(count)
	uvs.resize(count)

	for j in side:
		var z := -half + float(j) * step
		var row := j * side
		for i in side:
			var x := -half + float(i) * step
			var k := row + i
			verts[k] = Vector3(x, HighlandTerrainGenerator.SEA_LEVEL, z)
			normals[k] = Vector3.UP
			tangents[k * 4] = 1.0
			tangents[k * 4 + 1] = 0.0
			tangents[k * 4 + 2] = 0.0
			tangents[k * 4 + 3] = 1.0
			uvs[k] = Vector2(x, z) * 0.01
			# Depth under this vertex, normalised. Off-map reads as deep ocean.
			var ground := _gen.height_at(x, z)
			var depth := clampf((HighlandTerrainGenerator.SEA_LEVEL - ground) / 26.0, 0.0, 1.0)
			colors[k] = Color(depth, depth, depth, 1.0)

	indices.resize(seg * seg * 6)
	var ptr := 0
	for j in seg:
		var row := j * side
		var next := (j + 1) * side
		for i in seg:
			var a := row + i
			var b := a + 1
			var c := next + i
			var d := c + 1
			indices[ptr] = a
			indices[ptr + 1] = c
			indices[ptr + 2] = b
			indices[ptr + 3] = b
			indices[ptr + 4] = c
			indices[ptr + 5] = d
			ptr += 6

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TANGENT] = tangents
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	ocean = MeshInstance3D.new()
	ocean.name = "Ocean"
	ocean.mesh = mesh
	ocean.material_override = _material
	ocean.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ocean.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	ocean.custom_aabb = AABB(Vector3(-half, -60.0, -half), Vector3(OCEAN_EXTENT, 120.0, OCEAN_EXTENT))
	add_child(ocean)


func _build_rivers() -> void:
	river_root = Node3D.new()
	river_root.name = "Rivers"
	add_child(river_root)

	for r in _gen.rivers.size():
		var path: PackedVector3Array = _gen.rivers[r]
		var base_w: float = _gen.river_widths[r]
		if path.size() < 3:
			continue
		var mesh := _river_ribbon(path, base_w)
		if mesh == null:
			continue
		var mi := MeshInstance3D.new()
		mi.name = "River_%d" % r
		mi.mesh = mesh
		mi.material_override = _material
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		river_root.add_child(mi)


func _river_ribbon(path: PackedVector3Array, base_w: float) -> ArrayMesh:
	var n := path.size()
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var tangents := PackedFloat32Array()
	var colors := PackedColorArray()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()

	verts.resize(n * 2)
	normals.resize(n * 2)
	tangents.resize(n * 2 * 4)
	colors.resize(n * 2)
	uvs.resize(n * 2)

	var run := 0.0
	for i in n:
		var p := path[i]
		var prev := path[maxi(i - 1, 0)]
		var next := path[mini(i + 1, n - 1)]
		var dir := Vector2(next.x - prev.x, next.z - prev.z)
		if dir.length_squared() < 0.0001:
			dir = Vector2(1.0, 0.0)
		dir = dir.normalized()
		var perp := Vector2(-dir.y, dir.x)

		if i > 0:
			run += Vector2(p.x - path[i - 1].x, p.z - path[i - 1].z).length()

		var t := float(i) / maxf(float(n - 1), 1.0)
		var half_w := base_w * lerpf(0.55, 1.4, t) * 0.62
		# Water sits just under the carved shoulder so it never z-fights.
		var y := p.y - 0.45
		var depth := clampf((p.y - _gen.height_at(p.x, p.z)) / 6.0, 0.06, 1.0)

		for s in 2:
			var side_sign := -1.0 if s == 0 else 1.0
			var k := i * 2 + s
			verts[k] = Vector3(p.x + perp.x * half_w * side_sign, y, p.z + perp.y * half_w * side_sign)
			normals[k] = Vector3.UP
			tangents[k * 4] = dir.x
			tangents[k * 4 + 1] = 0.0
			tangents[k * 4 + 2] = dir.y
			tangents[k * 4 + 3] = 1.0
			colors[k] = Color(depth, depth, depth, 1.0)
			uvs[k] = Vector2(float(s), run * 0.05)

	indices.resize((n - 1) * 6)
	var ptr := 0
	for i in n - 1:
		var a := i * 2
		var b := a + 1
		var c := a + 2
		var d := a + 3
		indices[ptr] = a
		indices[ptr + 1] = c
		indices[ptr + 2] = b
		indices[ptr + 3] = b
		indices[ptr + 4] = c
		indices[ptr + 5] = d
		ptr += 6

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TANGENT] = tangents
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## Standing water. Each pond is a flat, finely tessellated disc at the spill
## level the depression fill found; the terrain hides everything outside the
## basin, so the shoreline is wherever the ground crosses the water plane —
## which is how a real pond edge works, and why it never looks like a circle.
func _build_ponds() -> void:
	pond_root = Node3D.new()
	pond_root.name = "Ponds"
	add_child(pond_root)
	if _gen.ponds.is_empty():
		return

	# Still water: barely any swell, but the same colour ramp and foam.
	var pond_mat := _material.duplicate() as ShaderMaterial
	if pond_mat:
		pond_mat.set_shader_parameter("wave_height", 0.045)
		pond_mat.set_shader_parameter("wave_scale", 0.13)
		pond_mat.set_shader_parameter("clarity", 1.0)
		pond_mat.set_shader_parameter("foam_amount", 0.55)
		pond_mat.set_shader_parameter("deep_color", Color(0.03, 0.11, 0.10))
		pond_mat.set_shader_parameter("shallow_color", Color(0.16, 0.38, 0.30))

	for i in _gen.ponds.size():
		var pond: Dictionary = _gen.ponds[i]
		var mesh := _pond_disc(pond)
		if mesh == null:
			continue
		var mi := MeshInstance3D.new()
		mi.name = "Pond_%d" % i
		mi.mesh = mesh
		mi.material_override = pond_mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		pond_root.add_child(mi)


func _pond_disc(pond: Dictionary) -> ArrayMesh:
	var level: float = pond["level"]
	var radius: float = pond["radius"]
	var cx: float = pond["x"]
	var cz: float = pond["z"]
	if radius < 1.0:
		return null

	const RINGS := 6
	const SEGMENTS := 22
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var tangents := PackedFloat32Array()
	var colors := PackedColorArray()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()

	# centre vertex first, then concentric rings
	verts.append(Vector3(cx, level, cz))
	var d0 := clampf((level - _gen.height_at(cx, cz)) / 4.0, 0.02, 1.0)
	colors.append(Color(d0, d0, d0, 1.0))

	for r in range(1, RINGS + 1):
		var rr := radius * float(r) / float(RINGS)
		for s in SEGMENTS:
			var a := TAU * float(s) / float(SEGMENTS)
			var x := cx + cos(a) * rr
			var z := cz + sin(a) * rr
			verts.append(Vector3(x, level, z))
			var depth := clampf((level - _gen.height_at(x, z)) / 4.0, 0.0, 1.0)
			colors.append(Color(depth, depth, depth, 1.0))

	var count := verts.size()
	normals.resize(count)
	tangents.resize(count * 4)
	uvs.resize(count)
	for i in count:
		normals[i] = Vector3.UP
		tangents[i * 4] = 1.0
		tangents[i * 4 + 3] = 1.0
		uvs[i] = Vector2(verts[i].x, verts[i].z) * 0.05

	# fan from the centre to ring 1
	for s in SEGMENTS:
		var s2 := (s + 1) % SEGMENTS
		indices.append(0)
		indices.append(1 + s2)
		indices.append(1 + s)
	# quad strips between rings
	for r in range(0, RINGS - 1):
		var base0 := 1 + r * SEGMENTS
		var base1 := 1 + (r + 1) * SEGMENTS
		for s in SEGMENTS:
			var s2 := (s + 1) % SEGMENTS
			var a0 := base0 + s
			var a1 := base0 + s2
			var b0 := base1 + s
			var b1 := base1 + s2
			indices.append(a0)
			indices.append(b1)
			indices.append(a1)
			indices.append(a0)
			indices.append(b0)
			indices.append(b1)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TANGENT] = tangents
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func set_animated(value: float) -> void:
	if _material:
		_material.set_shader_parameter("animated", value)
