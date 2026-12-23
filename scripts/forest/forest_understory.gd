class_name ForestUnderstory
extends Node3D
## Everything that grows below the canopy in World G: sword ferns, grass tufts,
## salal bushes, saplings, fallen logs, stumps, mossy stones — and the pebbles
## that cover the gravel bars, which is what makes a river bank read as real.
##
## Understory is only built within `UNDERSTORY_RANGE` metres: grass and ferns are
## invisible past that in a forest, and skipping them is the cheapest frame time
## in the whole project.

const UNDERSTORY_RANGE := 55.0

var field: ForestField

var fern_mesh: ArrayMesh
var grass_mesh: ArrayMesh
var bush_mesh: ArrayMesh
var sapling_mesh: ArrayMesh
var log_mesh: ArrayMesh
var stump_mesh: ArrayMesh
var rock_mesh: ArrayMesh
var pebble_mesh: ArrayMesh

var fern_mat: ShaderMaterial
var grass_mat: ShaderMaterial
var bush_mat: ShaderMaterial
var rock_mat: ShaderMaterial
var bark_mat: ShaderMaterial

var _preset: Dictionary = {}


func setup(p_field: ForestField) -> void:
	field = p_field
	_preset = FC.get_preset()
	_build_materials()
	_build_meshes()
	if not FC.has_listener(_apply_settings):
		FC.add_listener(_apply_settings)


func _apply_settings() -> void:
	_preset = FC.get_preset()
	var anim := 1.0 if FC.animations_enabled else 0.0
	for m in [fern_mat, grass_mat, bush_mat]:
		if m != null:
			m.set_shader_parameter("anim", anim)


# ---------------------------------------------------------------------------

func populate(coord: Vector2i, heights: PackedFloat32Array, grid_n: int, chunk_size: float,
		_field: ForestField, dist: float, _trunks: PackedFloat32Array,
		owner_node: Node3D = null) -> Array:
	if dist > UNDERSTORY_RANGE + chunk_size:
		return []

	var root := Node3D.new()
	root.name = "Under_%d_%d" % [coord.x, coord.y]
	# Owned by the chunk, so it is freed when the chunk streams out.
	if owner_node != null:
		owner_node.add_child(root)
	else:
		add_child(root)

	var ox := -ForestField.HALF_SIZE + float(coord.x) * chunk_size
	var oz := -ForestField.HALF_SIZE + float(coord.y) * chunk_size
	var step := chunk_size / float(maxi(grid_n - 3, 1))

	var rng := RandomNumberGenerator.new()
	rng.seed = int(field.seed_value) + coord.x * 83492791 + coord.y * 2971215073

	var items: Array = []
	var ctx := {
		"root": root, "rng": rng, "heights": heights, "grid_n": grid_n, "step": step,
		"ox": ox, "oz": oz, "size": chunk_size,
	}

	_spawn_ground(ctx, items)
	_spawn_pebbles(ctx, items)
	_spawn_wood(ctx, items)
	_spawn_stones(ctx, items)
	return items


func _spawn_ground(ctx: Dictionary, items: Array) -> void:
	var fern_t: Array[Transform3D] = []
	var fern_c: Array[Color] = []
	var grass_t: Array[Transform3D] = []
	var grass_c: Array[Color] = []
	var bush_t: Array[Transform3D] = []
	var bush_c: Array[Color] = []
	var sap_t: Array[Transform3D] = []
	var sap_c: Array[Color] = []

	var fern_target: int = int(_preset.get("ferns_per_chunk", 95))
	var grass_target: int = int(_preset.get("grass_per_chunk", 720))
	var bush_target: int = int(_preset.get("bushes_per_chunk", 26))
	var sap_target: int = int(_preset.get("saplings_per_chunk", 14))

	var rng: RandomNumberGenerator = ctx.rng
	var attempts := int(float(fern_target + grass_target + bush_target + sap_target) * 1.8)

	for i in range(attempts):
		var x: float = ctx.ox + rng.randf() * ctx.size
		var z: float = ctx.oz + rng.randf() * ctx.size
		var s := _sample_grid(ctx.heights, ctx.grid_n, ctx.step, ctx.ox, ctx.oz, x, z)
		var h: float = s.x
		var slope: float = s.y
		if slope > 0.55:
			continue
		var gravel := field.gravel_at(x, z)
		if gravel > 0.55:
			continue                       # the bars stay bare, as in the photos
		if field.is_underwater(x, z, 0.05):
			continue
		var patch := field.sample_patch(x, z)

		# Ferns: the dominant forest-floor plant, in shade and near the water.
		if fern_t.size() < fern_target and slope < 0.48 and patch > 0.28:
			var sf := 0.75 + rng.randf() * 0.7
			var b := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sf, sf * (0.8 + rng.randf() * 0.5), sf))
			fern_t.append(Transform3D(b, Vector3(x, h - 0.03, z)))
			fern_c.append(Color(rng.randf(), rng.randf(), 0.0, 1.0))
			continue

		if grass_t.size() < grass_target and slope < 0.38 and patch > 0.20:
			var sg := 0.7 + rng.randf() * 0.8
			var bg := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sg, sg * (0.8 + rng.randf() * 0.7), sg))
			grass_t.append(Transform3D(bg, Vector3(x, h - 0.03, z)))
			grass_c.append(Color(rng.randf(), rng.randf(), 0.0, 1.0))
			continue

		if bush_t.size() < bush_target and slope < 0.50 and patch > 0.35:
			var sb := 0.55 + rng.randf() * 0.75
			var bb := Basis(Vector3.UP, rng.randf() * TAU) * Basis(Vector3.RIGHT, rng.randf_range(-0.08, 0.08))
			bb = bb.scaled(Vector3(sb, sb * (0.7 + rng.randf() * 0.5), sb))
			bush_t.append(Transform3D(bb, Vector3(x, h - 0.05, z)))
			bush_c.append(Color(rng.randf(), 0.0, 0.0, 1.0))
			continue

		if sap_t.size() < sap_target and slope < 0.42 and patch > 0.42:
			var ss := 0.5 + rng.randf() * 0.5
			var bs := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(ss, ss, ss))
			sap_t.append(Transform3D(bs, Vector3(x, h - 0.05, z)))
			sap_c.append(Color(rng.randf(), 0.0, 0.0, 1.0))

	_emit(ctx, "Ferns", fern_mesh, fern_t, fern_c, fern_mat, 4.0, items)
	_emit(ctx, "Grass", grass_mesh, grass_t, grass_c, grass_mat, 3.0, items)
	_emit(ctx, "Bushes", bush_mesh, bush_t, bush_c, bush_mat, 5.0, items)
	_emit(ctx, "Saplings", sapling_mesh, sap_t, sap_c, bush_mat, 5.0, items)


## The detail that sells a gravel bar: hundreds of small stones on the silt.
func _spawn_pebbles(ctx: Dictionary, items: Array) -> void:
	var target: int = int(_preset.get("pebbles_per_chunk", 120))
	if target <= 0:
		return
	var t: Array[Transform3D] = []
	var c: Array[Color] = []
	var rng: RandomNumberGenerator = ctx.rng

	for i in range(target * 5):
		if t.size() >= target:
			break
		var x: float = ctx.ox + rng.randf() * ctx.size
		var z: float = ctx.oz + rng.randf() * ctx.size
		var gravel := field.gravel_at(x, z)
		if gravel < 0.25:
			continue
		var s := _sample_grid(ctx.heights, ctx.grid_n, ctx.step, ctx.ox, ctx.oz, x, z)
		if s.y > 0.6:
			continue
		var sc := 0.10 + rng.randf() * 0.26
		var b := Basis(Vector3.UP, rng.randf() * TAU) * Basis(Vector3.RIGHT, rng.randf() * 0.6)
		b = b.scaled(Vector3(sc, sc * (0.4 + rng.randf() * 0.4), sc))
		var wet := 1.0 if field.is_underwater(x, z, 0.15) else 0.0
		t.append(Transform3D(b, Vector3(x, s.x - sc * 0.15, z)))
		c.append(Color(rng.randf(), rng.randf(), wet, 1.0))

	_emit(ctx, "Pebbles", pebble_mesh, t, c, rock_mat, 2.0, items)


func _spawn_wood(ctx: Dictionary, items: Array) -> void:
	var log_target: int = int(_preset.get("logs_per_chunk", 1))
	var rng: RandomNumberGenerator = ctx.rng

	var log_t: Array[Transform3D] = []
	var log_c: Array[Color] = []
	var stump_t: Array[Transform3D] = []
	var stump_c: Array[Color] = []

	for i in range((log_target + 2) * 8):
		var x: float = ctx.ox + rng.randf() * ctx.size
		var z: float = ctx.oz + rng.randf() * ctx.size
		var s := _sample_grid(ctx.heights, ctx.grid_n, ctx.step, ctx.ox, ctx.oz, x, z)
		if s.y > 0.32 or field.is_underwater(x, z, 0.2):
			continue
		if field.gravel_at(x, z) > 0.4:
			continue

		if log_t.size() < log_target and rng.randf() < 0.55:
			var sl := 0.8 + rng.randf() * 0.6
			var b := Basis(Vector3.UP, rng.randf() * TAU) \
				* Basis(Vector3.RIGHT, PI * 0.5 + rng.randf_range(-0.08, 0.08)) \
				* Basis(Vector3.FORWARD, rng.randf_range(-0.10, 0.10))
			b = b.scaled(Vector3(sl, sl, sl))
			log_t.append(Transform3D(b, Vector3(x, s.x + 0.16 * sl, z)))
			log_c.append(Color(rng.randf(), 0.0, rng.randf(), 1.0))
		elif stump_t.size() < 3:
			var ss := 0.7 + rng.randf() * 0.6
			var bs := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(ss, ss * (0.6 + rng.randf() * 0.5), ss))
			stump_t.append(Transform3D(bs, Vector3(x, s.x - 0.06, z)))
			stump_c.append(Color(rng.randf(), 0.0, rng.randf(), 1.0))

	_emit(ctx, "Logs", log_mesh, log_t, log_c, bark_mat, 4.0, items)
	_emit(ctx, "Stumps", stump_mesh, stump_t, stump_c, bark_mat, 4.0, items)


func _spawn_stones(ctx: Dictionary, items: Array) -> void:
	var target: int = int(_preset.get("rocks_per_chunk", 12))
	if target <= 0:
		return
	var t: Array[Transform3D] = []
	var c: Array[Color] = []
	var rng: RandomNumberGenerator = ctx.rng

	for i in range(target * 5):
		if t.size() >= target:
			break
		var x: float = ctx.ox + rng.randf() * ctx.size
		var z: float = ctx.oz + rng.randf() * ctx.size
		var s := _sample_grid(ctx.heights, ctx.grid_n, ctx.step, ctx.ox, ctx.oz, x, z)
		var near_water := field.gravel_at(x, z) > 0.05
		if s.y < 0.12 and not near_water and rng.randf() > 0.25:
			continue
		var sc := 0.22 + rng.randf() * 0.85
		if near_water:
			sc *= 1.2
		var b := Basis(Vector3.UP, rng.randf() * TAU) * Basis(Vector3.RIGHT, rng.randf() * 0.5)
		b = b.scaled(Vector3(sc, sc * (0.55 + rng.randf() * 0.5), sc))
		var wet := 1.0 if field.is_underwater(x, z, 0.2) else 0.0
		t.append(Transform3D(b, Vector3(x, s.x - sc * 0.20, z)))
		c.append(Color(rng.randf(), rng.randf(), wet, 1.0))

	_emit(ctx, "Stones", rock_mesh, t, c, rock_mat, 4.0, items)


# ---------------------------------------------------------------------------

func _emit(ctx: Dictionary, node_name: String, mesh: Mesh, transforms: Array[Transform3D],
		customs: Array[Color], mat: Material, margin: float, items: Array) -> void:
	if transforms.is_empty() or mesh == null:
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	for i in range(transforms.size()):
		mm.set_instance_transform(i, transforms[i])
		mm.set_instance_custom_data(i, customs[i])

	var mi := MultiMeshInstance3D.new()
	mi.name = node_name
	mi.multimesh = mm
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = margin
	ctx.root.add_child(mi)
	items.append(mi)


func _sample_grid(heights: PackedFloat32Array, grid_n: int, step: float,
		ox: float, oz: float, x: float, z: float) -> Vector2:
	var fx := (x - ox) / step + 1.0
	var fz := (z - oz) / step + 1.0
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
	var h := lerpf(lerpf(h00, h10, tx), lerpf(h01, h11, tx), tz)
	var dx := (h10 - h00) / step
	var dz := (h01 - h00) / step
	var n := Vector3(-dx, 1.0, -dz).normalized()
	return Vector2(h, 1.0 - n.y)


# ---------------------------------------------------------------------------
# Materials and meshes
# ---------------------------------------------------------------------------

func _build_materials() -> void:
	var grain := _noise_texture(63, 0.10, 4)

	fern_mat = _undergrowth_mat(
		Color(0.086, 0.196, 0.062), Color(0.310, 0.478, 0.157), 0.55, 0.075, 1.25)
	grass_mat = _undergrowth_mat(
		Color(0.118, 0.208, 0.070), Color(0.396, 0.490, 0.196), 0.55, 0.09, 1.4)
	bush_mat = _undergrowth_mat(
		Color(0.075, 0.169, 0.055), Color(0.271, 0.420, 0.137), 0.42, 0.06, 1.1)

	rock_mat = ShaderMaterial.new()
	rock_mat.shader = load("res://shaders/forest_rock.gdshader")
	rock_mat.set_shader_parameter("grain", grain)
	rock_mat.set_shader_parameter("grain_scale", 5.0)
	rock_mat.set_shader_parameter("moss_amount", 0.7)

	bark_mat = ShaderMaterial.new()
	bark_mat.shader = load("res://shaders/forest_bark.gdshader")
	bark_mat.set_shader_parameter("bark_noise", grain)
	bark_mat.set_shader_parameter("furrow_scale", 5.0)


func _undergrowth_mat(base: Color, tip: Color, backlight: float, wind: float, height: float) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/forest_undergrowth.gdshader")
	mat.set_shader_parameter("base_color", base)
	mat.set_shader_parameter("tip_color", tip)
	mat.set_shader_parameter("backlight_amount", backlight)
	mat.set_shader_parameter("wind_strength", wind)
	mat.set_shader_parameter("blade_height", height)
	return mat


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


func _build_meshes() -> void:
	fern_mesh = _make_fern()
	grass_mesh = _make_grass()
	bush_mesh = _make_bush()
	sapling_mesh = _make_sapling()
	log_mesh = _make_log()
	stump_mesh = _make_stump()
	rock_mesh = _make_rock(1.0, 7, 4, 0.18)
	pebble_mesh = _make_rock(0.5, 4, 2, 0.26)


## Sword fern: eight fronds, each a three-segment strip that arches out and down.
func _make_fern() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var fronds := 8
	for k in range(fronds):
		var a := float(k) / float(fronds) * TAU + 0.35
		var dir := Vector3(cos(a), 0.0, sin(a))
		var side := Vector3(-dir.z, 0.0, dir.x)
		var len := 0.95 + 0.22 * sin(float(k) * 1.9)
		var rise := 0.62 + 0.16 * cos(float(k) * 1.3)

		var p0 := Vector3(0.0, 0.05, 0.0)
		var p1 := dir * (len * 0.34) + Vector3(0.0, rise * 0.85, 0.0)
		var p2 := dir * (len * 0.72) + Vector3(0.0, rise, 0.0)
		var p3 := dir * len + Vector3(0.0, rise * 0.55, 0.0)

		var w0 := 0.035
		var w1 := 0.075
		var w2 := 0.060
		var w3 := 0.012

		# three tapering quads
		st.add_vertex(p0 - side * w0)
		st.add_vertex(p0 + side * w0)
		st.add_vertex(p1 + side * w1)
		st.add_vertex(p0 - side * w0)
		st.add_vertex(p1 + side * w1)
		st.add_vertex(p1 - side * w1)

		st.add_vertex(p1 - side * w1)
		st.add_vertex(p1 + side * w1)
		st.add_vertex(p2 + side * w2)
		st.add_vertex(p1 - side * w1)
		st.add_vertex(p2 + side * w2)
		st.add_vertex(p2 - side * w2)

		st.add_vertex(p2 - side * w2)
		st.add_vertex(p2 + side * w2)
		st.add_vertex(p3 + side * w3)
		st.add_vertex(p2 - side * w2)
		st.add_vertex(p3 + side * w3)
		st.add_vertex(p3 - side * w3)
	st.generate_normals()
	return st.commit()


func _make_grass() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in range(6):
		var rot := Basis(Vector3.UP, float(k) * PI / 3.0)
		var h := 1.0 - 0.13 * float(k % 3)
		var w := 0.032
		var base_l := rot * Vector3(-w, 0.0, 0.0)
		var base_r := rot * Vector3(w, 0.0, 0.0)
		var mid_l := rot * Vector3(-w * 0.7, h * 0.55, 0.03)
		var mid_r := rot * Vector3(w * 0.7, h * 0.55, 0.03)
		var tip := rot * Vector3(0.05, h, 0.09)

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


## Salal: a low mound of overlapping leaf clusters.
func _make_bush() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var clumps := [
		{"p": Vector3(0.0, 0.42, 0.0), "s": 0.62},
		{"p": Vector3(0.40, 0.30, 0.14), "s": 0.46},
		{"p": Vector3(-0.34, 0.28, -0.24), "s": 0.42},
	]
	for i in range(clumps.size()):
		var ball := SphereMesh.new()
		ball.radius = 1.0
		ball.height = 1.4
		ball.radial_segments = 6
		ball.rings = 3
		var blob := _jitter(ball, 0.24, 0.55, i * 19)
		var s: float = clumps[i].s
		st.append_from(blob, 0, Transform3D(Basis().scaled(Vector3(s, s, s)), clumps[i].p))
	st.generate_normals()
	return st.commit()


func _make_sapling() -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.02
	trunk.bottom_radius = 0.05
	trunk.height = 1.1
	trunk.radial_segments = 4
	trunk.rings = 1
	trunk.cap_top = false
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.append_from(_jitter(trunk, 0.06, 1.0, 3), 0, Transform3D(Basis(), Vector3(0.0, 0.55, 0.0)))
	mesh = st.commit(mesh)

	var st2 := SurfaceTool.new()
	st2.begin(Mesh.PRIMITIVE_TRIANGLES)
	var ball := SphereMesh.new()
	ball.radius = 0.42
	ball.height = 0.62
	ball.radial_segments = 5
	ball.rings = 2
	st2.append_from(_jitter(ball, 0.22, 0.8, 7), 0, Transform3D(Basis(), Vector3(0.0, 1.25, 0.0)))
	mesh = st2.commit(mesh)
	mesh.surface_set_material(0, bark_mat)
	mesh.surface_set_material(1, bush_mat)
	return mesh


func _make_log() -> ArrayMesh:
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.13
	trunk.bottom_radius = 0.24
	trunk.height = 3.0
	trunk.radial_segments = 6
	trunk.rings = 2
	trunk.cap_top = true
	trunk.cap_bottom = true
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.append_from(_jitter(trunk, 0.10, 1.0, 41), 0, Transform3D(Basis(), Vector3.ZERO))
	return st.commit()


func _make_stump() -> ArrayMesh:
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.30
	cyl.bottom_radius = 0.36
	cyl.height = 0.7
	cyl.radial_segments = 7
	cyl.rings = 1
	cyl.cap_top = true
	cyl.cap_bottom = false
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.append_from(_jitter(cyl, 0.08, 1.0, 43), 0, Transform3D(Basis(), Vector3(0.0, 0.35, 0.0)))
	# root flares
	for k in range(4):
		var a := float(k) / 4.0 * TAU + 0.4
		var dir := Vector3(cos(a), 0.0, sin(a))
		var side := Vector3(-dir.z, 0.0, dir.x)
		st.add_vertex(dir * 0.34 - side * 0.10 + Vector3(0.0, 0.02, 0.0))
		st.add_vertex(dir * 0.34 + side * 0.10 + Vector3(0.0, 0.02, 0.0))
		st.add_vertex(dir * 0.60 + Vector3(0.0, -0.04, 0.0))
	return st.commit()


func _make_rock(radius: float, segments: int, rings: int, jitter_amt: float) -> ArrayMesh:
	var sphere := SphereMesh.new()
	sphere.radius = radius
	sphere.height = radius * 1.5
	sphere.radial_segments = segments
	sphere.rings = rings
	return _jitter(sphere, jitter_amt, 0.72, 0)


func _jitter(prim: PrimitiveMesh, radius_jitter: float, y_scale: float, salt: int) -> ArrayMesh:
	var arrays: Array = prim.get_mesh_arrays()
	if arrays.is_empty() or arrays[Mesh.ARRAY_VERTEX] == null:
		return ArrayMesh.new()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for i in range(verts.size()):
		var v := verts[i]
		var n := sin(v.x * 12.9898 + v.y * 78.233 + v.z * 37.719 + float(salt) * 0.731)
		var k := n * 43758.5453
		var j := 1.0 + (k - floorf(k) - 0.5) * 2.0 * radius_jitter
		v.x *= j
		v.z *= j
		v.y *= y_scale
		verts[i] = v
	arrays[Mesh.ARRAY_VERTEX] = verts

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.create_from_arrays(arrays, Mesh.PRIMITIVE_TRIANGLES)
	st.generate_normals()
	return st.commit()
