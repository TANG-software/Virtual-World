class_name PropLibrary
extends RefCounted
## Every mesh and material in World A, generated in code — no imported art.
##
## Species are built to match the reference photographs of a temperate river
## forest: tall spruce and pine with bare lower trunks, white birch, broad oak,
## and a fern/bush understory. Each tree has a detailed mesh for the near field
## and a cheap one for distance, switched by visibility ranges in TerrainChunk.

const SPECIES_SPRUCE := 0
const SPECIES_PINE := 1
const SPECIES_BIRCH := 2
const SPECIES_OAK := 3
const SPECIES_COUNT := 4

var bark_material: StandardMaterial3D
var bark_birch_material: StandardMaterial3D
var bark_pine_material: StandardMaterial3D
var rock_material: StandardMaterial3D
var log_material: StandardMaterial3D
## One foliage material per species (same shader, different tints).
var foliage_materials: Array = []

var grass_material: ShaderMaterial
var flower_material: ShaderMaterial
var herb_material: ShaderMaterial
var reed_material: ShaderMaterial
var fern_material: ShaderMaterial

## Indexed by species; used when a tree is close to the camera.
var tree_near: Array = []
## Indexed by species; used past the near distance.
var tree_far: Array = []

var fern_mesh: ArrayMesh
var bush_mesh: ArrayMesh
var sapling_mesh: ArrayMesh
var log_mesh: ArrayMesh
var rock_mesh: ArrayMesh
var grass_tuft: ArrayMesh
var flower_mesh: ArrayMesh
var herb_mesh: ArrayMesh
var reed_mesh: ArrayMesh


func build() -> void:
	_build_materials()

	tree_near = [
		_make_spruce(true),
		_make_pine(true),
		_make_birch(true),
		_make_oak(true),
	]
	tree_far = [
		_make_spruce(false),
		_make_pine(false),
		_make_birch(false),
		_make_oak(false),
	]

	fern_mesh = _make_fern()
	bush_mesh = _make_bush()
	sapling_mesh = _make_sapling()
	log_mesh = _make_log()
	rock_mesh = _make_rock()
	grass_tuft = _make_grass_tuft(5, 2)
	flower_mesh = _make_flower()
	herb_mesh = _make_herb()
	reed_mesh = _make_reeds()


## Called when the animation settings change so wind speed follows them.
func set_anim_speed(speed: float) -> void:
	for m in foliage_materials:
		(m as ShaderMaterial).set_shader_parameter("anim_speed", speed)
	for m in [grass_material, flower_material, herb_material, reed_material, fern_material]:
		if m:
			(m as ShaderMaterial).set_shader_parameter("anim_speed", speed)


# ── Materials ───────────────────────────────────────────────────────────────

func _build_materials() -> void:
	bark_material = StandardMaterial3D.new()
	bark_material.albedo_color = Color(0.17, 0.13, 0.10)
	bark_material.roughness = 0.97
	bark_material.metallic_specular = 0.08

	bark_birch_material = StandardMaterial3D.new()
	bark_birch_material.albedo_color = Color(0.78, 0.76, 0.70)
	bark_birch_material.roughness = 0.88

	bark_pine_material = StandardMaterial3D.new()
	bark_pine_material.albedo_color = Color(0.34, 0.21, 0.14)
	bark_pine_material.roughness = 0.95

	rock_material = StandardMaterial3D.new()
	rock_material.albedo_color = Color(0.36, 0.37, 0.33)
	rock_material.roughness = 0.95
	rock_material.metallic_specular = 0.1

	log_material = StandardMaterial3D.new()
	log_material.albedo_color = Color(0.24, 0.19, 0.13)
	log_material.roughness = 0.98

	# Dark blue-green spruce, mid pine, airy yellow-green birch, warm oak.
	foliage_materials = [
		_make_foliage(Color(0.055, 0.145, 0.085), Color(0.115, 0.255, 0.135), 0.16),
		_make_foliage(Color(0.085, 0.180, 0.090), Color(0.175, 0.320, 0.140), 0.18),
		_make_foliage(Color(0.185, 0.300, 0.115), Color(0.360, 0.500, 0.185), 0.26),
		_make_foliage(Color(0.115, 0.235, 0.095), Color(0.255, 0.410, 0.150), 0.22),
	]

	grass_material = _make_plant_material("res://shaders/grass.gdshader", Color(0.105, 0.215, 0.065), Color(0.380, 0.545, 0.185), 0.15)
	herb_material = _make_plant_material("res://shaders/grass.gdshader", Color(0.125, 0.250, 0.085), Color(0.420, 0.560, 0.230), 0.12)
	reed_material = _make_plant_material("res://shaders/grass.gdshader", Color(0.200, 0.265, 0.110), Color(0.545, 0.545, 0.280), 0.20)
	fern_material = _make_plant_material("res://shaders/grass.gdshader", Color(0.085, 0.200, 0.075), Color(0.245, 0.430, 0.145), 0.10)
	flower_material = _make_flower_material()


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

## Spruce: tall, narrow, dark, with tiers that droop further down the trunk.
## The lower trunk stays bare, which is what makes a spruce forest readable.
func _make_spruce(detail: bool) -> ArrayMesh:
	var st := SurfaceTool.new()

	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.09
	trunk.bottom_radius = 0.34
	trunk.height = 15.0
	trunk.radial_segments = 7 if detail else 4
	trunk.rings = 1
	trunk.cap_top = false
	trunk.cap_bottom = true
	st.append_from(trunk, 0, Transform3D(Basis(), Vector3(0.0, 7.5, 0.0)))
	var mesh := st.commit()

	st.clear()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = 1.0
	cone.height = 1.0
	cone.radial_segments = 10 if detail else 5
	cone.rings = 1
	cone.cap_top = false
	cone.cap_bottom = true
	# (height, radius, skirt height) — narrow crown, widest about a third up.
	var tiers: Array = [
		[3.6, 2.55, 4.2],
		[5.9, 2.30, 4.0],
		[7.9, 2.00, 3.7],
		[9.6, 1.68, 3.4],
		[11.1, 1.34, 3.0],
		[12.4, 1.00, 2.6],
		[13.5, 0.66, 2.2],
		[14.4, 0.34, 1.6],
	]
	if not detail:
		tiers = [tiers[0], tiers[2], tiers[4], tiers[6]]
	for t in tiers:
		var y: float = t[0]
		var r: float = t[1]
		var hh: float = t[2]
		st.append_from(cone, 0, Transform3D(Basis().scaled(Vector3(r, hh, r)), Vector3(0.0, y, 0.0)))
	st.commit(mesh)

	mesh.surface_set_material(0, bark_material)
	mesh.surface_set_material(1, foliage_materials[SPECIES_SPRUCE])
	return mesh


## Pine: a long bare trunk with a cluster of flat tiers right at the top.
func _make_pine(detail: bool) -> ArrayMesh:
	var st := SurfaceTool.new()

	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.11
	trunk.bottom_radius = 0.30
	trunk.height = 16.0
	trunk.radial_segments = 7 if detail else 4
	trunk.rings = 1
	trunk.cap_top = false
	trunk.cap_bottom = true
	st.append_from(trunk, 0, Transform3D(Basis(), Vector3(0.0, 8.0, 0.0)))
	var mesh := st.commit()

	st.clear()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = 1.0
	cone.height = 1.0
	cone.radial_segments = 10 if detail else 5
	cone.rings = 1
	cone.cap_top = false
	cone.cap_bottom = true
	var tiers: Array = [
		[11.2, 2.30, 2.2],
		[12.6, 2.00, 2.1],
		[13.9, 1.62, 1.9],
		[15.0, 1.20, 1.7],
		[15.9, 0.72, 1.3],
	]
	if not detail:
		tiers = [tiers[0], tiers[2], tiers[4]]
	for t in tiers:
		var y: float = t[0]
		var r: float = t[1]
		var hh: float = t[2]
		st.append_from(cone, 0, Transform3D(Basis().scaled(Vector3(r, hh, r)), Vector3(0.0, y, 0.0)))
	st.commit(mesh)

	mesh.surface_set_material(0, bark_pine_material)
	mesh.surface_set_material(1, foliage_materials[SPECIES_PINE])
	return mesh


## Birch: slim white trunk, airy crown of small blobs.
func _make_birch(detail: bool) -> ArrayMesh:
	var st := SurfaceTool.new()

	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.06
	trunk.bottom_radius = 0.15
	trunk.height = 13.0
	trunk.radial_segments = 6 if detail else 4
	trunk.rings = 1
	trunk.cap_top = false
	trunk.cap_bottom = true
	st.append_from(trunk, 0, Transform3D(Basis(Vector3(0, 0, 1), deg_to_rad(2.5)), Vector3(0.0, 6.5, 0.0)))
	var mesh := st.commit()

	st.clear()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var leaf := SphereMesh.new()
	leaf.radial_segments = 7 if detail else 4
	leaf.rings = 4 if detail else 3
	leaf.radius = 1.45
	leaf.height = 2.2
	var blobs: Array = [
		[Vector3(0.0, 12.4, 0.0), 1.0],
		[Vector3(0.95, 11.2, 0.45), 0.72],
		[Vector3(-0.85, 11.6, -0.55), 0.66],
		[Vector3(0.25, 13.4, 0.35), 0.58],
		[Vector3(-0.35, 10.2, 0.7), 0.52],
	]
	if not detail:
		blobs = [blobs[0], blobs[1]]
	for b in blobs:
		var pos: Vector3 = b[0]
		var s: float = b[1]
		st.append_from(leaf, 0, Transform3D(Basis().scaled(Vector3(s, s * 1.12, s)), pos))
	st.commit(mesh)

	mesh.surface_set_material(0, bark_birch_material)
	mesh.surface_set_material(1, foliage_materials[SPECIES_BIRCH])
	return mesh


## Oak / broadleaf: short thick trunk, wide rounded crown.
func _make_oak(detail: bool) -> ArrayMesh:
	var st := SurfaceTool.new()

	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.20
	trunk.bottom_radius = 0.46
	trunk.height = 4.6
	trunk.radial_segments = 8 if detail else 5
	trunk.rings = 1
	trunk.cap_top = false
	trunk.cap_bottom = true
	st.append_from(trunk, 0, Transform3D(Basis(), Vector3(0.0, 2.3, 0.0)))

	var branch := CylinderMesh.new()
	branch.top_radius = 0.06
	branch.bottom_radius = 0.19
	branch.height = 3.2
	branch.radial_segments = 4
	branch.rings = 1
	branch.cap_top = false
	branch.cap_bottom = false
	if detail:
		st.append_from(branch, 0, Transform3D(Basis(Vector3(0, 0, 1), deg_to_rad(42.0)), Vector3(0.55, 3.6, 0.25)))
		st.append_from(branch, 0, Transform3D(Basis(Vector3(1, 0, 0), deg_to_rad(-45.0)), Vector3(-0.45, 3.9, -0.40)))
	var mesh := st.commit()

	st.clear()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var leaf := SphereMesh.new()
	leaf.radial_segments = 8 if detail else 5
	leaf.rings = 5 if detail else 3
	leaf.radius = 2.6
	leaf.height = 3.4
	var blobs: Array = [
		[Vector3(0.0, 7.4, 0.0), 1.0],
		[Vector3(1.9, 6.6, 0.7), 0.72],
		[Vector3(-1.8, 6.9, -0.6), 0.68],
		[Vector3(0.3, 8.6, -1.3), 0.60],
		[Vector3(-0.6, 8.2, 1.5), 0.55],
	]
	if not detail:
		blobs = [blobs[0], blobs[1], blobs[3]]
	for b in blobs:
		var pos: Vector3 = b[0]
		var s: float = b[1]
		st.append_from(leaf, 0, Transform3D(Basis().scaled(Vector3(s, s * 0.86, s)), pos))
	st.commit(mesh)

	mesh.surface_set_material(0, bark_material)
	mesh.surface_set_material(1, foliage_materials[SPECIES_OAK])
	return mesh


# ── Understory ──────────────────────────────────────────────────────────────

## Fern: arching fronds, each a tapered strip that curves out and down.
func _make_fern() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 313
	for f in range(5):
		var ang: float = TAU * float(f) / 5.0 + rng.randf_range(-0.25, 0.25)
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var side := Vector3(-dir.z, 0.0, dir.x)
		var length: float = rng.randf_range(0.55, 0.95)
		var rise: float = rng.randf_range(0.35, 0.6)
		var prev_l := Vector3.ZERO
		var prev_r := Vector3.ZERO
		var segs := 2
		for s in range(segs + 1):
			var t: float = float(s) / float(segs)
			# Arc: up then out and down.
			var centre: Vector3 = dir * (length * t) + Vector3(0.0, rise * sin(t * PI * 0.85) + 0.06, 0.0)
			var half_w: float = (0.085 * (1.0 - t * 0.8)) * (1.0 - t * 0.55)
			var left: Vector3 = centre - side * half_w
			var right: Vector3 = centre + side * half_w
			if s > 0:
				_add_tri(st, prev_l, prev_r, right)
				_add_tri(st, prev_l, right, left)
			prev_l = left
			prev_r = right
	var mesh := st.commit()
	mesh.surface_set_material(0, fern_material)
	return mesh


func _make_bush() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var leaf := SphereMesh.new()
	leaf.radial_segments = 6
	leaf.rings = 4
	leaf.radius = 0.85
	leaf.height = 1.15
	var blobs: Array = [
		[Vector3(0.0, 0.62, 0.0), 1.0],
		[Vector3(0.62, 0.48, 0.34), 0.70],
		[Vector3(-0.55, 0.55, -0.42), 0.64],
		[Vector3(0.12, 0.95, -0.25), 0.52],
	]
	for b in blobs:
		var pos: Vector3 = b[0]
		var s: float = b[1]
		st.append_from(leaf, 0, Transform3D(Basis().scaled(Vector3(s, s * 0.82, s)), pos))
	var mesh := st.commit()
	mesh.surface_set_material(0, foliage_materials[SPECIES_OAK])
	return mesh


func _make_sapling() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.03
	trunk.bottom_radius = 0.07
	trunk.height = 2.0
	trunk.radial_segments = 4
	trunk.rings = 1
	trunk.cap_top = false
	trunk.cap_bottom = false
	st.append_from(trunk, 0, Transform3D(Basis(), Vector3(0.0, 1.0, 0.0)))
	var mesh := st.commit()

	st.clear()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var leaf := SphereMesh.new()
	leaf.radial_segments = 5
	leaf.rings = 3
	leaf.radius = 0.55
	leaf.height = 0.8
	st.append_from(leaf, 0, Transform3D(Basis(), Vector3(0.0, 2.2, 0.0)))
	st.append_from(leaf, 0, Transform3D(Basis().scaled(Vector3(0.7, 0.7, 0.7)), Vector3(0.3, 1.7, 0.15)))
	st.commit(mesh)

	mesh.surface_set_material(0, bark_material)
	mesh.surface_set_material(1, foliage_materials[SPECIES_BIRCH])
	return mesh


## Fallen log lying on the ground, slightly mossy at the top.
func _make_log() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.26
	cyl.bottom_radius = 0.32
	cyl.height = 4.4
	cyl.radial_segments = 7
	cyl.rings = 1
	cyl.cap_top = true
	cyl.cap_bottom = true
	st.append_from(cyl, 0, Transform3D(Basis(Vector3(0, 0, 1), deg_to_rad(90.0)), Vector3(0.0, 0.28, 0.0)))
	var mesh := st.commit()
	mesh.surface_set_material(0, log_material)
	return mesh


func _make_rock() -> ArrayMesh:
	var sphere := SphereMesh.new()
	sphere.radius = 1.0
	sphere.height = 1.4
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
		var jitter := 0.80 + rng.randf() * 0.40
		verts[i] = Vector3(v.x * jitter, v.y * (0.70 + rng.randf() * 0.45), v.z * jitter)
	arrays[Mesh.ARRAY_VERTEX] = verts
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, rock_material)
	return mesh


# ── Ground cover ────────────────────────────────────────────────────────────

## A tuft of narrow blades, each one bent over slightly.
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
		var height: float = rng.randf_range(0.38, 0.78)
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
	var h: float = rng.randf_range(0.26, 0.44)
	_add_quad(st, Vector3.ZERO, Vector3(0.012, 0.0, 0.0), Vector3(0.0, h, 0.0), Vector3(0.012, h, 0.0))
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
