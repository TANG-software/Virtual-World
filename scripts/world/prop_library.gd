class_name PropLibrary
extends RefCounted
## Builds and owns every mesh and material used by the world's vegetation and
## rocks: three tree species (with a cheap far-distance variant), shrubs,
## rocks, grass tufts, flowers, herbs and reeds.
##
## Everything is generated in code from primitives, so the project ships with
## no imported art and every mesh can be tweaked from one place. Meshes carry
## their own materials, which means a chunk just instantiates them.

const SPECIES_BROADLEAF := 0
const SPECIES_CONIFER := 1
const SPECIES_BIRCH := 2
const SPECIES_COUNT := 3

var bark_material: StandardMaterial3D
var bark_light_material: StandardMaterial3D
var rock_material: StandardMaterial3D
## One foliage material per species (same shader, different tints).
var foliage_materials: Array = []

var grass_material: ShaderMaterial
var flower_material: ShaderMaterial
var herb_material: ShaderMaterial
var reed_material: ShaderMaterial

## Indexed by species; used when a tree is close to the camera.
var tree_near: Array = []
## One cheap mesh shared by every species at distance.
var tree_far: ArrayMesh
var shrub_mesh: ArrayMesh
var rock_mesh: ArrayMesh
var grass_tuft: ArrayMesh
var flower_mesh: ArrayMesh
var herb_mesh: ArrayMesh
var reed_mesh: ArrayMesh


func build() -> void:
	_build_materials()

	tree_near = [
		_make_broadleaf(true),
		_make_conifer(true),
		_make_birch(true),
	]
	tree_far = _make_simple_tree()
	shrub_mesh = _make_shrub()
	rock_mesh = _make_rock()
	grass_tuft = _make_grass_tuft(5, 2)
	flower_mesh = _make_flower()
	herb_mesh = _make_herb()
	reed_mesh = _make_reeds()


## Called when the animation settings change so wind speed follows them.
func set_anim_speed(speed: float) -> void:
	for m in foliage_materials:
		(m as ShaderMaterial).set_shader_parameter("anim_speed", speed)
	for m in [grass_material, flower_material, herb_material, reed_material]:
		if m:
			(m as ShaderMaterial).set_shader_parameter("anim_speed", speed)


# ── Materials ───────────────────────────────────────────────────────────────

func _build_materials() -> void:
	bark_material = StandardMaterial3D.new()
	bark_material.albedo_color = Color(0.21, 0.15, 0.11)
	bark_material.roughness = 0.95
	bark_material.metallic_specular = 0.1

	bark_light_material = StandardMaterial3D.new()
	bark_light_material.albedo_color = Color(0.72, 0.70, 0.62)
	bark_light_material.roughness = 0.85

	rock_material = StandardMaterial3D.new()
	rock_material.albedo_color = Color(0.42, 0.41, 0.39)
	rock_material.roughness = 0.92
	rock_material.metallic_specular = 0.12

	foliage_materials = [
		_make_foliage(Color(0.15, 0.29, 0.11), Color(0.31, 0.46, 0.17), 0.26),
		_make_foliage(Color(0.07, 0.18, 0.10), Color(0.17, 0.31, 0.14), 0.18),
		_make_foliage(Color(0.25, 0.39, 0.14), Color(0.45, 0.56, 0.22), 0.30),
	]

	grass_material = _make_plant_material("res://shaders/grass.gdshader", Color(0.11, 0.22, 0.07), Color(0.40, 0.57, 0.20), 0.16)
	herb_material = _make_plant_material("res://shaders/grass.gdshader", Color(0.13, 0.26, 0.09), Color(0.44, 0.58, 0.24), 0.12)
	flower_material = _make_flower_material()
	reed_material = _make_plant_material("res://shaders/grass.gdshader", Color(0.22, 0.28, 0.12), Color(0.58, 0.58, 0.30), 0.22)


func _make_foliage(base: Color, tip: Color, sway: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = preload("res://shaders/foliage.gdshader")
	m.set_shader_parameter("base_color", base)
	m.set_shader_parameter("tip_color", tip)
	m.set_shader_parameter("sway_strength", sway)
	m.set_shader_parameter("anim_speed", GameSettings.anim_factor())
	return m


func _make_plant_material(path: String, base: Color, tip: Color, sway: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(path)
	m.set_shader_parameter("base_color", base)
	m.set_shader_parameter("tip_color", tip)
	m.set_shader_parameter("sway_strength", sway)
	m.set_shader_parameter("anim_speed", GameSettings.anim_factor())
	return m


func _make_flower_material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = preload("res://shaders/flower.gdshader")
	m.set_shader_parameter("anim_speed", GameSettings.anim_factor())
	return m


# ── Trees ───────────────────────────────────────────────────────────────────

func _make_broadleaf(detail: bool) -> ArrayMesh:
	var st := SurfaceTool.new()

	# Surface 0 — trunk and two branches.
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.19
	trunk.bottom_radius = 0.44
	trunk.height = 4.4
	trunk.radial_segments = 8 if detail else 5
	trunk.rings = 1
	trunk.cap_top = false
	trunk.cap_bottom = true
	st.append_from(trunk, 0, Transform3D(Basis(), Vector3(0.0, 2.2, 0.0)))

	var branch := CylinderMesh.new()
	branch.top_radius = 0.05
	branch.bottom_radius = 0.17
	branch.height = 2.4
	branch.radial_segments = 4
	branch.rings = 1
	branch.cap_top = false
	branch.cap_bottom = false
	st.append_from(branch, 0, Transform3D(Basis(Vector3(0, 0, 1), deg_to_rad(38.0)), Vector3(0.42, 3.1, 0.18)))
	st.append_from(branch, 0, Transform3D(Basis(Vector3(1, 0, 0), deg_to_rad(-42.0)), Vector3(-0.3, 3.3, -0.35)))
	var mesh := st.commit()

	# Surface 1 — canopy: overlapping squashed spheres.
	st.clear()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var leaf := SphereMesh.new()
	leaf.radial_segments = 9 if detail else 5
	leaf.rings = 6 if detail else 3
	leaf.radius = 2.0
	leaf.height = 2.9
	var blobs: Array = [
		[Vector3(0.0, 5.7, 0.0), 1.0],
		[Vector3(1.35, 4.9, 0.55), 0.70],
		[Vector3(-1.25, 5.15, -0.45), 0.64],
		[Vector3(0.15, 6.6, -0.95), 0.58],
		[Vector3(-0.5, 6.2, 1.05), 0.52],
	]
	if not detail:
		blobs = [blobs[0], blobs[1], blobs[3]]
	for b in blobs:
		var pos: Vector3 = b[0]
		var s: float = b[1]
		st.append_from(leaf, 0, Transform3D(Basis().scaled(Vector3(s, s * 0.88, s)), pos))
	st.commit(mesh)

	mesh.surface_set_material(0, bark_material)
	mesh.surface_set_material(1, foliage_materials[SPECIES_BROADLEAF])
	return mesh


func _make_conifer(detail: bool) -> ArrayMesh:
	var st := SurfaceTool.new()

	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.10
	trunk.bottom_radius = 0.30
	trunk.height = 3.6
	trunk.radial_segments = 6 if detail else 4
	trunk.rings = 1
	trunk.cap_top = false
	trunk.cap_bottom = true
	st.append_from(trunk, 0, Transform3D(Basis(), Vector3(0.0, 1.8, 0.0)))
	var mesh := st.commit()

	st.clear()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = 1.0
	cone.height = 1.0
	cone.radial_segments = 9 if detail else 5
	cone.rings = 1
	cone.cap_top = false
	cone.cap_bottom = true
	# Stacked skirts, widest at the bottom.
	var tiers: Array = [
		[2.35, 2.55, 2.9],
		[3.95, 2.05, 2.7],
		[5.35, 1.55, 2.5],
		[6.60, 1.05, 2.2],
		[7.65, 0.62, 1.8],
	]
	if not detail:
		tiers = [tiers[0], tiers[1], tiers[3]]
	for t in tiers:
		var y: float = t[0]
		var r: float = t[1]
		var hh: float = t[2]
		st.append_from(cone, 0, Transform3D(Basis().scaled(Vector3(r, hh, r)), Vector3(0.0, y, 0.0)))
	st.commit(mesh)

	mesh.surface_set_material(0, bark_material)
	mesh.surface_set_material(1, foliage_materials[SPECIES_CONIFER])
	return mesh


func _make_birch(detail: bool) -> ArrayMesh:
	var st := SurfaceTool.new()

	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.07
	trunk.bottom_radius = 0.16
	trunk.height = 6.4
	trunk.radial_segments = 6 if detail else 4
	trunk.rings = 1
	trunk.cap_top = false
	trunk.cap_bottom = true
	st.append_from(trunk, 0, Transform3D(Basis(Vector3(0, 0, 1), deg_to_rad(3.0)), Vector3(0.0, 3.2, 0.0)))
	var mesh := st.commit()

	st.clear()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var leaf := SphereMesh.new()
	leaf.radial_segments = 8 if detail else 5
	leaf.rings = 5 if detail else 3
	leaf.radius = 1.25
	leaf.height = 1.9
	var blobs: Array = [
		[Vector3(0.0, 6.5, 0.0), 1.0],
		[Vector3(0.75, 5.7, 0.35), 0.66],
		[Vector3(-0.6, 6.0, -0.5), 0.60],
		[Vector3(0.1, 7.3, 0.2), 0.52],
	]
	if not detail:
		blobs = [blobs[0], blobs[1]]
	for b in blobs:
		var pos: Vector3 = b[0]
		var s: float = b[1]
		st.append_from(leaf, 0, Transform3D(Basis().scaled(Vector3(s, s * 1.15, s)), pos))
	st.commit(mesh)

	mesh.surface_set_material(0, bark_light_material)
	mesh.surface_set_material(1, foliage_materials[SPECIES_BIRCH])
	return mesh


## Very cheap tree used past ~140 m, where detail is invisible anyway.
func _make_simple_tree() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.14
	trunk.bottom_radius = 0.34
	trunk.height = 3.4
	trunk.radial_segments = 3
	trunk.rings = 1
	trunk.cap_top = false
	trunk.cap_bottom = false
	st.append_from(trunk, 0, Transform3D(Basis(), Vector3(0.0, 1.7, 0.0)))
	var mesh := st.commit()

	st.clear()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var leaf := SphereMesh.new()
	leaf.radial_segments = 5
	leaf.rings = 3
	leaf.radius = 2.0
	leaf.height = 3.4
	st.append_from(leaf, 0, Transform3D(Basis(), Vector3(0.0, 5.2, 0.0)))
	st.append_from(leaf, 0, Transform3D(Basis().scaled(Vector3(0.6, 0.6, 0.6)), Vector3(0.9, 6.4, 0.2)))
	st.commit(mesh)

	mesh.surface_set_material(0, bark_material)
	mesh.surface_set_material(1, foliage_materials[SPECIES_BROADLEAF])
	return mesh


# ── Shrubs, rocks, ground cover ─────────────────────────────────────────────

func _make_shrub() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var leaf := SphereMesh.new()
	leaf.radial_segments = 6
	leaf.rings = 4
	leaf.radius = 0.75
	leaf.height = 1.0
	var blobs: Array = [
		[Vector3(0.0, 0.55, 0.0), 1.0],
		[Vector3(0.5, 0.42, 0.3), 0.66],
		[Vector3(-0.45, 0.48, -0.35), 0.60],
		[Vector3(0.1, 0.85, -0.2), 0.50],
	]
	for b in blobs:
		var pos: Vector3 = b[0]
		var s: float = b[1]
		st.append_from(leaf, 0, Transform3D(Basis().scaled(Vector3(s, s * 0.8, s)), pos))
	var mesh := st.commit()
	mesh.surface_set_material(0, foliage_materials[SPECIES_BROADLEAF])
	return mesh


func _make_rock() -> ArrayMesh:
	var sphere := SphereMesh.new()
	sphere.radius = 1.0
	sphere.height = 1.5
	sphere.radial_segments = 7
	sphere.rings = 4
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.append_from(sphere, 0, Transform3D.IDENTITY)
	var arrays := st.commit_to_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var rng := RandomNumberGenerator.new()
	rng.seed = 991
	for i in range(verts.size()):
		var v := verts[i]
		var jitter := 0.82 + rng.randf() * 0.36
		verts[i] = Vector3(v.x * jitter, v.y * (0.75 + rng.randf() * 0.4), v.z * jitter)
	arrays[Mesh.ARRAY_VERTEX] = verts
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, rock_material)
	return mesh


## A tuft of narrow blades, each one bent over slightly. Built by hand so the
## blades taper and curve instead of looking like flat cards.
func _make_grass_tuft(blades: int, segments: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	for b in range(blades):
		var ang: float = TAU * float(b) / float(blades) + rng.randf_range(-0.5, 0.5)
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var side := Vector3(-dir.z, 0.0, dir.x)
		var lean: Vector3 = dir * rng.randf_range(0.08, 0.30)
		var height: float = rng.randf_range(0.38, 0.75)
		var width: float = rng.randf_range(0.035, 0.065)
		var base := Vector3(rng.randf_range(-0.12, 0.12), 0.0, rng.randf_range(-0.12, 0.12))

		var prev_l := Vector3.ZERO
		var prev_r := Vector3.ZERO
		for s in range(segments + 1):
			var t: float = float(s) / float(segments)
			var centre: Vector3 = base + Vector3(0.0, height * t, 0.0) + lean * (t * t)
			var half_w: float = width * (1.0 - t * 0.85) * 0.5
			var left: Vector3 = centre - side * half_w
			var right: Vector3 = centre + side * half_w
			if s > 0:
				_add_tri(st, prev_l, prev_r, right)
				_add_tri(st, prev_l, right, left)
			prev_l = left
			prev_r = right
	var mesh := st.commit()
	mesh.surface_set_material(0, grass_material)
	return mesh


func _make_flower() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	# Stem.
	var h: float = rng.randf_range(0.26, 0.44)
	_add_quad(st, Vector3.ZERO, Vector3(0.012, 0.0, 0.0), Vector3(0.0, h, 0.0), Vector3(0.012, h, 0.0))
	# Head: two crossed quads, so it reads as a bloom from any angle.
	var head := Vector3(0.0, h, 0.0)
	var r: float = rng.randf_range(0.065, 0.105)
	_add_quad(st, head + Vector3(-r, 0.0, 0.0), head + Vector3(r, 0.0, 0.0), head + Vector3(r, r * 1.4, 0.0), head + Vector3(-r, r * 1.4, 0.0))
	_add_quad(st, head + Vector3(0.0, 0.0, -r), head + Vector3(0.0, 0.0, r), head + Vector3(0.0, r * 1.4, r), head + Vector3(0.0, r * 1.4, -r))
	var mesh := st.commit()
	mesh.surface_set_material(0, flower_material)
	return mesh


func _make_herb() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 555
	for i in range(3):
		var ang: float = TAU * float(i) / 3.0
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var side := Vector3(-dir.z, 0.0, dir.x)
		var tip: Vector3 = dir * rng.randf_range(0.10, 0.20) + Vector3(0.0, rng.randf_range(0.26, 0.42), 0.0)
		_add_tri(st, -side * 0.035, side * 0.035, tip)
	var mesh := st.commit()
	mesh.surface_set_material(0, herb_material)
	return mesh


func _make_reeds() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 808
	for b in range(5):
		var ang: float = TAU * float(b) / 5.0 + rng.randf_range(-0.4, 0.4)
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var side := Vector3(-dir.z, 0.0, dir.x)
		var lean: Vector3 = dir * rng.randf_range(0.05, 0.18)
		var height: float = rng.randf_range(0.85, 1.35)
		var width: float = rng.randf_range(0.02, 0.035)
		var base := Vector3(rng.randf_range(-0.09, 0.09), 0.0, rng.randf_range(-0.09, 0.09))
		var prev_l := Vector3.ZERO
		var prev_r := Vector3.ZERO
		for s in range(3):
			var t: float = float(s) / 2.0
			var centre: Vector3 = base + Vector3(0.0, height * t, 0.0) + lean * (t * t)
			var half_w: float = width * (1.0 - t * 0.7) * 0.5
			var left: Vector3 = centre - side * half_w
			var right: Vector3 = centre + side * half_w
			if s > 0:
				_add_tri(st, prev_l, prev_r, right)
				_add_tri(st, prev_l, right, left)
			prev_l = left
			prev_r = right
	var mesh := st.commit()
	mesh.surface_set_material(0, reed_material)
	return mesh


# ── Low level helpers ───────────────────────────────────────────────────────

## Adds a triangle with an upward normal, which makes thin foliage catch the
## light like the ground around it instead of going black.
func _add_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3) -> void:
	var n := Vector3.UP
	for v in [a, b, c]:
		st.set_normal(n)
		st.add_vertex(v)


func _add_quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	_add_tri(st, a, b, c)
	_add_tri(st, a, c, d)
