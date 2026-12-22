class_name TerracedScatter
extends Node3D
## Per-chunk vegetation and rocks, drawn with MultiMesh instances.
##
## TerracedTerrain asks for a chunk's scatter when it builds the chunk and frees it when
## the chunk streams out, so memory stays flat no matter how far you walk.
## Density comes from the quality preset, so Low on a phone is genuinely light.
##
## Meshes are generated in code (no art assets): a 3-blade grass tuft, two tree
## species and a jittered boulder. Materials are the project's procedural
## shaders, which carry the wind animation and honour the animations toggle.

const GRASS_MAX_SLOPE := 0.30
const TREE_MAX_SLOPE := 0.20
const ROCK_MIN_SLOPE := 0.10

var field: TerracedField

var grass_mesh: ArrayMesh
var pine_mesh: ArrayMesh
var broadleaf_mesh: ArrayMesh
var rock_mesh: ArrayMesh

var grass_mat: ShaderMaterial
var foliage_mat: ShaderMaterial
var bark_mat: ShaderMaterial
var rock_mat: ShaderMaterial

var _preset: Dictionary = {}


func setup(p_field: TerracedField) -> void:
	field = p_field
	_preset = TS.get_preset()

	grass_mesh = _make_grass_mesh()
	pine_mesh = _make_pine_mesh()
	broadleaf_mesh = _make_broadleaf_mesh()
	rock_mesh = _make_rock_mesh()

	_build_materials()
	if not TS.has_listener(_apply_settings):
		TS.add_listener(_apply_settings)


func _apply_settings() -> void:
	_preset = TS.get_preset()
	var anim := 1.0 if TS.animations_enabled else 0.0
	if grass_mat != null:
		grass_mat.set_shader_parameter("anim", anim)
	if foliage_mat != null:
		foliage_mat.set_shader_parameter("anim", anim)


# ---------------------------------------------------------------------------
# Chunk API (called by TerracedTerrain)
# ---------------------------------------------------------------------------

## `heights` is the (grid_n × grid_n) sample grid TerracedTerrain already built for this
## chunk: sample (i, j) sits at world (ox + (i-1)*step, oz + (j-1)*step) with
## step = chunk_size / (grid_n - 3).
func build_chunk(coord: Vector2i, heights: PackedFloat32Array, grid_n: int,
		chunk_size: float, _field: TerracedField) -> Dictionary:
	var root := Node3D.new()
	root.name = "Scatter_%d_%d" % [coord.x, coord.y]
	add_child(root)

	var ox := -TerracedField.HALF_SIZE + float(coord.x) * chunk_size
	var oz := -TerracedField.HALF_SIZE + float(coord.y) * chunk_size
	var step := chunk_size / float(maxi(grid_n - 3, 1))

	var rng := RandomNumberGenerator.new()
	rng.seed = int(field.seed_value) + coord.x * 73856093 + coord.y * 19349663

	var result := {"node": root, "coord": coord, "items": []}

	var grass_count: int = int(_preset.grass_per_chunk)
	var tree_count: int = int(_preset.trees_per_chunk)
	var rock_count: int = int(_preset.rocks_per_chunk)

	if grass_count > 0:
		_spawn_grass(root, rng, heights, grid_n, step, ox, oz, chunk_size, grass_count, result)
	if tree_count > 0:
		_spawn_trees(root, rng, heights, grid_n, step, ox, oz, chunk_size, tree_count, result)
	if rock_count > 0:
		_spawn_rocks(root, rng, heights, grid_n, step, ox, oz, chunk_size, rock_count, result)

	return result


func free_chunk(data: Dictionary) -> void:
	if data == null:
		return
	var node: Variant = data.get("node")
	if node != null and is_instance_valid(node):
		node.queue_free()


# ---------------------------------------------------------------------------
# Spawning
# ---------------------------------------------------------------------------

func _spawn_grass(root: Node3D, rng: RandomNumberGenerator, heights: PackedFloat32Array,
		grid_n: int, step: float, ox: float, oz: float, chunk_size: float,
		target: int, result: Dictionary) -> void:
	var transforms: Array[Transform3D] = []
	var customs: Array[Color] = []
	var attempts := target * 3

	for i in range(attempts):
		if transforms.size() >= target:
			break
		var x := ox + rng.randf() * chunk_size
		var z := oz + rng.randf() * chunk_size
		var sample := _sample_grid(heights, grid_n, step, ox, oz, x, z)
		var h: float = sample.x
		var slope: float = sample.y
		if slope > GRASS_MAX_SLOPE or h < 11.0 or h > 360.0:
			continue
		if _is_wet(x, z, h):
			continue
		if field.sample_patch(x, z) < 0.34:
			continue

		var s := 0.75 + rng.randf() * 0.85
		var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(
			Vector3(s * (0.8 + rng.randf() * 0.5), s, s * (0.8 + rng.randf() * 0.5)))
		transforms.append(Transform3D(basis, Vector3(x, h - 0.04, z)))
		customs.append(Color(rng.randf(), rng.randf(), 0.0, 1.0))

	if transforms.is_empty():
		return
	var mm := _multimesh(grass_mesh, transforms, customs)
	var mi := MultiMeshInstance3D.new()
	mi.name = "Grass"
	mi.multimesh = mm
	mi.material_override = grass_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 4.0
	root.add_child(mi)
	result.items.append(mi)


func _spawn_trees(root: Node3D, rng: RandomNumberGenerator, heights: PackedFloat32Array,
		grid_n: int, step: float, ox: float, oz: float, chunk_size: float,
		target: int, result: Dictionary) -> void:
	var pine_t: Array[Transform3D] = []
	var pine_c: Array[Color] = []
	var leaf_t: Array[Transform3D] = []
	var leaf_c: Array[Color] = []
	var attempts := target * 5

	for i in range(attempts):
		if pine_t.size() + leaf_t.size() >= target:
			break
		var x := ox + rng.randf() * chunk_size
		var z := oz + rng.randf() * chunk_size
		var sample := _sample_grid(heights, grid_n, step, ox, oz, x, z)
		var h: float = sample.x
		var slope: float = sample.y
		if slope > TREE_MAX_SLOPE or h < 12.0 or h > 300.0:
			continue
		if _is_wet(x, z, h):
			continue
		# Forests cluster: patch noise acts as a stand mask.
		if field.sample_patch(x, z) < 0.42:
			continue

		var s := 0.7 + rng.randf() * 0.8
		var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(s, s * (0.85 + rng.randf() * 0.4), s))
		var t := Transform3D(basis, Vector3(x, h - 0.15, z))
		# Conifers higher up, broadleaf lower down.
		if h > 120.0 or rng.randf() < 0.55:
			pine_t.append(t)
			pine_c.append(Color(rng.randf(), 0.0, 0.0, 1.0))
		else:
			leaf_t.append(t)
			leaf_c.append(Color(rng.randf(), 0.0, 0.0, 1.0))

	if not pine_t.is_empty():
		var mi := MultiMeshInstance3D.new()
		mi.name = "Pines"
		mi.multimesh = _multimesh(pine_mesh, pine_t, pine_c)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		mi.extra_cull_margin = 8.0
		root.add_child(mi)
		result.items.append(mi)

	if not leaf_t.is_empty():
		var mi2 := MultiMeshInstance3D.new()
		mi2.name = "Broadleaf"
		mi2.multimesh = _multimesh(broadleaf_mesh, leaf_t, leaf_c)
		mi2.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		mi2.extra_cull_margin = 8.0
		root.add_child(mi2)
		result.items.append(mi2)


func _spawn_rocks(root: Node3D, rng: RandomNumberGenerator, heights: PackedFloat32Array,
		grid_n: int, step: float, ox: float, oz: float, chunk_size: float,
		target: int, result: Dictionary) -> void:
	var transforms: Array[Transform3D] = []
	var customs: Array[Color] = []
	var attempts := target * 4

	for i in range(attempts):
		if transforms.size() >= target:
			break
		var x := ox + rng.randf() * chunk_size
		var z := oz + rng.randf() * chunk_size
		var sample := _sample_grid(heights, grid_n, step, ox, oz, x, z)
		var h: float = sample.x
		var slope: float = sample.y
		if h < 10.0:
			continue
		# Boulders gather on broken ground and high slopes.
		var accept := slope > ROCK_MIN_SLOPE or (h > 150.0 and rng.randf() < 0.4)
		if not accept:
			continue
		if _is_wet(x, z, h):
			continue

		var s := 0.35 + rng.randf() * 1.5
		if h > 200.0:
			s *= 1.4
		var basis := Basis(Vector3.UP, rng.randf() * TAU) * Basis(Vector3.RIGHT, rng.randf() * 0.5)
		basis = basis.scaled(Vector3(s, s * (0.6 + rng.randf() * 0.5), s))
		transforms.append(Transform3D(basis, Vector3(x, h - s * 0.22, z)))
		customs.append(Color(rng.randf(), rng.randf(), rng.randf(), 1.0))

	if transforms.is_empty():
		return
	var mi := MultiMeshInstance3D.new()
	mi.name = "Rocks"
	mi.multimesh = _multimesh(rock_mesh, transforms, customs)
	mi.material_override = rock_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	mi.extra_cull_margin = 6.0
	root.add_child(mi)
	result.items.append(mi)


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _multimesh(mesh: Mesh, transforms: Array[Transform3D], customs: Array[Color]) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	for i in range(transforms.size()):
		mm.set_instance_transform(i, transforms[i])
		mm.set_instance_custom_data(i, customs[i])
	return mm


func _is_wet(x: float, z: float, h: float) -> bool:
	if field == null:
		return false
	var carve := field.carve_sample(x, z)
	return carve.y > 0.12 and h < carve.x + 1.4


## Bilinear sample of the chunk height grid. Returns (height, slope).
func _sample_grid(heights: PackedFloat32Array, grid_n: int, step: float,
		ox: float, oz: float, x: float, z: float) -> Vector2:
	var fx := (x - ox) / step + 1.0
	var fz := (z - oz) / step + 1.0
	var h := _bilinear(heights, grid_n, fx, fz)

	var hl := _bilinear(heights, grid_n, fx - 1.0, fz)
	var hr := _bilinear(heights, grid_n, fx + 1.0, fz)
	var hd := _bilinear(heights, grid_n, fx, fz - 1.0)
	var hu := _bilinear(heights, grid_n, fx, fz + 1.0)

	var dx := (hr - hl) / (2.0 * step)
	var dz := (hu - hd) / (2.0 * step)
	var n := Vector3(-dx, 1.0, -dz).normalized()
	return Vector2(h, 1.0 - n.y)


func _bilinear(heights: PackedFloat32Array, grid_n: int, fx: float, fz: float) -> float:
	var i0 := int(floor(fx))
	var j0 := int(floor(fz))
	var tx := fx - float(i0)
	var tz := fz - float(j0)
	var i1 := clampi(i0 + 1, 0, grid_n - 1)
	var j1 := clampi(j0 + 1, 0, grid_n - 1)
	i0 = clampi(i0, 0, grid_n - 1)
	j0 = clampi(j0, 0, grid_n - 1)
	var h00 := heights[j0 * grid_n + i0]
	var h10 := heights[j0 * grid_n + i1]
	var h01 := heights[j1 * grid_n + i0]
	var h11 := heights[j1 * grid_n + i1]
	var a := lerpf(h00, h10, tx)
	var b := lerpf(h01, h11, tx)
	return lerpf(a, b, tz)


# ---------------------------------------------------------------------------
# Materials
# ---------------------------------------------------------------------------

func _build_materials() -> void:
	var grass_noise := _noise_texture(31, 0.05, 4)
	var rock_noise := _noise_texture(57, 0.08, 5)

	grass_mat = ShaderMaterial.new()
	grass_mat.shader = load("res://shaders/terraced_grass.gdshader")

	foliage_mat = ShaderMaterial.new()
	foliage_mat.shader = load("res://shaders/terraced_foliage.gdshader")

	rock_mat = ShaderMaterial.new()
	rock_mat.shader = load("res://shaders/terraced_rock.gdshader")
	rock_mat.set_shader_parameter("grain", rock_noise)
	rock_mat.set_shader_parameter("color_a", Color(0.235, 0.227, 0.212))
	rock_mat.set_shader_parameter("color_b", Color(0.415, 0.400, 0.372))
	rock_mat.set_shader_parameter("moss_amount", 0.5)

	bark_mat = ShaderMaterial.new()
	bark_mat.shader = load("res://shaders/terraced_rock.gdshader")
	bark_mat.set_shader_parameter("grain", grass_noise)
	bark_mat.set_shader_parameter("color_a", Color(0.145, 0.110, 0.078))
	bark_mat.set_shader_parameter("color_b", Color(0.255, 0.196, 0.137))
	bark_mat.set_shader_parameter("moss_amount", 0.35)
	bark_mat.set_shader_parameter("grain_scale", 4.5)
	bark_mat.set_shader_parameter("roughness_value", 0.92)

	if pine_mesh != null:
		pine_mesh.surface_set_material(0, bark_mat)
		pine_mesh.surface_set_material(1, foliage_mat)
	if broadleaf_mesh != null:
		broadleaf_mesh.surface_set_material(0, bark_mat)
		broadleaf_mesh.surface_set_material(1, foliage_mat)


func _noise_texture(p_seed: int, freq: float, octaves: int) -> NoiseTexture2D:
	var noise := FastNoiseLite.new()
	noise.seed = p_seed
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = freq
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = octaves
	noise.fractal_gain = 0.5

	var tex := NoiseTexture2D.new()
	tex.width = 256
	tex.height = 256
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.noise = noise
	return tex


# ---------------------------------------------------------------------------
# Procedural meshes
# ---------------------------------------------------------------------------

func _make_grass_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in range(3):
		var rot := Basis(Vector3.UP, float(k) * PI / 3.0)
		var h := 1.0 - 0.16 * float(k)
		var w := 0.052
		var base_l := rot * Vector3(-w, 0.0, 0.0)
		var base_r := rot * Vector3(w, 0.0, 0.0)
		var mid_l := rot * Vector3(-w * 0.62, h * 0.58, 0.02)
		var mid_r := rot * Vector3(w * 0.62, h * 0.58, 0.02)
		var tip := rot * Vector3(0.035, h, 0.055)

		st.add_vertex(base_l)
		st.add_vertex(base_r)
		st.add_vertex(mid_r)
		st.add_vertex(base_l)
		st.add_vertex(mid_r)
		st.add_vertex(mid_l)
		st.add_vertex(mid_l)
		st.add_vertex(mid_r)
		st.add_vertex(tip)
	st.generate_normals()
	return st.commit()


func _make_pine_mesh() -> ArrayMesh:
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.10
	trunk.bottom_radius = 0.24
	trunk.height = 3.6
	trunk.radial_segments = 6
	trunk.rings = 1
	trunk.cap_top = false
	trunk.cap_bottom = true

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.append_from(trunk, 0, Transform3D(Basis(), Vector3(0.0, 1.8, 0.0)))
	var mesh := st.commit()

	var levels := [
		Vector3(2.1, 1.85, 2.7),
		Vector3(3.65, 1.35, 2.5),
		Vector3(5.05, 0.88, 2.1),
	]
	var st2 := SurfaceTool.new()
	st2.begin(Mesh.PRIMITIVE_TRIANGLES)
	for lv in levels:
		var cone := CylinderMesh.new()
		cone.top_radius = 0.02
		cone.bottom_radius = lv.y
		cone.height = lv.z
		cone.radial_segments = 8
		cone.rings = 1
		cone.cap_top = false
		cone.cap_bottom = true
		st2.append_from(cone, 0, Transform3D(Basis(), Vector3(0.0, lv.x, 0.0)))
	mesh = st2.commit(mesh)
	return mesh


func _make_broadleaf_mesh() -> ArrayMesh:
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.13
	trunk.bottom_radius = 0.28
	trunk.height = 3.2
	trunk.radial_segments = 6
	trunk.rings = 1
	trunk.cap_top = false
	trunk.cap_bottom = true

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.append_from(trunk, 0, Transform3D(Basis(), Vector3(0.0, 1.6, 0.0)))
	var mesh := st.commit()

	var st2 := SurfaceTool.new()
	st2.begin(Mesh.PRIMITIVE_TRIANGLES)
	var blobs := [
		{"p": Vector3(0.0, 4.05, 0.0), "s": Vector3(1.55, 1.35, 1.55)},
		{"p": Vector3(0.85, 3.45, 0.35), "s": Vector3(1.05, 0.95, 1.05)},
		{"p": Vector3(-0.75, 3.55, -0.45), "s": Vector3(1.15, 1.0, 1.15)},
		{"p": Vector3(0.10, 3.30, 0.85), "s": Vector3(0.95, 0.85, 0.95)},
	]
	for b in blobs:
		var ball := SphereMesh.new()
		ball.radius = 1.0
		ball.height = 2.0
		ball.radial_segments = 9
		ball.rings = 6
		var t := Transform3D(Basis().scaled(b.s), b.p)
		st2.append_from(ball, 0, t)
	mesh = st2.commit(mesh)
	return mesh


func _make_rock_mesh() -> ArrayMesh:
	var sphere := SphereMesh.new()
	sphere.radius = 1.0
	sphere.height = 1.45
	sphere.radial_segments = 9
	sphere.rings = 6

	var arrays: Array = sphere.get_mesh_arrays()
	if arrays.is_empty() or arrays[Mesh.ARRAY_VERTEX] == null:
		return ArrayMesh.new()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for i in range(verts.size()):
		var v := verts[i]
		# Deterministic per-position jitter so seam vertices stay welded.
		var n := sin(v.x * 12.9898 + v.y * 78.233 + v.z * 37.719) * 43758.5453
		var j := 0.84 + 0.32 * absf(n - floorf(n))
		v *= j
		v.y *= 0.78
		verts[i] = v
	arrays[Mesh.ARRAY_VERTEX] = verts

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.create_from_arrays(arrays, Mesh.PRIMITIVE_TRIANGLES)
	st.generate_normals()
	return st.commit()
