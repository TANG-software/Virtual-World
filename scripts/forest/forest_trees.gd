class_name ForestTrees
extends Node3D
## Trees for World G — Cedar.
##
## Five species, three levels of detail, all generated in code:
##   spruce  tall, narrow, nine drooping branch whorls (the dark conifers)
##   fir     denser and more conical, shorter branches
##   birch   white trunk, four branches, airy light-green canopy
##   alder   smaller broadleaf, for the river banks
##   snag    dead standing trunk with broken stubs
##
## Level of detail is chosen per *chunk*, not per tree: a 50 m chunk is either
## near, middle or far, so each chunk needs at most one MultiMesh per species and
## the whole forest stays inside a few dozen draw calls.

const SPECIES_SPRUCE := 0
const SPECIES_FIR := 1
const SPECIES_BIRCH := 2
const SPECIES_ALDER := 3
const SPECIES_SNAG := 4

var field: ForestField

## [species][lod] -> ArrayMesh
var meshes: Dictionary = {}
## LOD 2 merges all species into two silhouettes, so a far chunk costs two draw
## calls instead of five — that is the difference between ~85 and ~34 draw calls
## across the whole forest.
var far_conifer: ArrayMesh
var far_broadleaf: ArrayMesh
var bark_mat: ShaderMaterial
var needle_mat: ShaderMaterial
var leaf_mat: ShaderMaterial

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
	needle_mat.set_shader_parameter("anim", anim)
	leaf_mat.set_shader_parameter("anim", anim)


# ---------------------------------------------------------------------------
# Population (called by ForestTerrain, one chunk per budget window)
# ---------------------------------------------------------------------------

func populate(coord: Vector2i, heights: PackedFloat32Array, grid_n: int, chunk_size: float,
		_field: ForestField, dist: float, lod: int, owner_node: Node3D = null) -> Dictionary:
	var root := Node3D.new()
	root.name = "Trees_%d_%d" % [coord.x, coord.y]
	# Parented to the chunk that asked for it, so streaming the chunk out frees
	# the trees with it. Anything else leaks a forest behind you.
	if owner_node != null:
		owner_node.add_child(root)
	else:
		add_child(root)

	var ox := -ForestField.HALF_SIZE + float(coord.x) * chunk_size
	var oz := -ForestField.HALF_SIZE + float(coord.y) * chunk_size
	var step := chunk_size / float(maxi(grid_n - 3, 1))

	var rng := RandomNumberGenerator.new()
	rng.seed = int(field.seed_value) + coord.x * 73856093 + coord.y * 19349663

	var target: int = int(_preset.get("trees_per_chunk", 175))
	var trunks := PackedFloat32Array()

	# transforms/customs per species for this chunk's LOD
	var tf: Array = [[], [], [], [], []]
	var cs: Array = [[], [], [], [], []]

	var attempts := target * 3
	for i in range(attempts):
		if _count(tf) >= target:
			break
		var x: float = ox + rng.randf() * chunk_size
		var z: float = oz + rng.randf() * chunk_size
		var sample := _sample_grid(heights, grid_n, step, ox, oz, x, z)
		var h: float = sample.x
		var slope: float = sample.y
		if slope > 0.55:
			continue
		if field.is_underwater(x, z, 0.25):
			continue
		if field.gravel_at(x, z) > 0.45:
			continue          # keep the bars clear, as in the photos

		var patch := field.sample_patch(x, z)
		if patch < 0.22:
			continue          # a few natural clearings

		# Species mix: spruce dominates, birch gathers near the water, snags are rare.
		var near_water := 1.0 - clampf(_water_distance(x, z) / 40.0, 0.0, 1.0)
		var roll := rng.randf()
		var species := SPECIES_SPRUCE
		if roll > 0.97:
			species = SPECIES_SNAG
		elif roll > 0.72:
			species = SPECIES_BIRCH if near_water > 0.35 or h < 26.0 else SPECIES_SPRUCE
		elif roll > 0.62:
			species = SPECIES_ALDER if near_water > 0.45 else SPECIES_FIR
		elif roll > 0.45:
			species = SPECIES_FIR

		# The reference photographs are old-growth: 18-26 m stems with trunks you
		# cannot put your arms around. Scale the whole stand up accordingly.
		var s := 1.10 + rng.randf() * 0.72
		if species == SPECIES_BIRCH or species == SPECIES_ALDER:
			s *= 0.88
		elif rng.randf() < 0.03:
			s *= 1.55   # an emergent, towering over the canopy
		var basis := Basis(Vector3.UP, rng.randf() * TAU) \
			* Basis(Vector3.RIGHT, rng.randf_range(-0.035, 0.035)) \
			* Basis(Vector3.FORWARD, rng.randf_range(-0.035, 0.035))
		basis = basis.scaled(Vector3(s, s * (0.9 + rng.randf() * 0.3), s))

		tf[species].append(Transform3D(basis, Vector3(x, h - 0.12, z)))
		var kind := 1.0 if (species == SPECIES_BIRCH) else 0.0
		var moss := clampf(0.35 + rng.randf() * 0.65 + (1.0 - near_water) * 0.2, 0.0, 1.0)
		cs[species].append(Color(rng.randf(), kind, moss, 1.0))

		# Trunk collider: only worth storing for chunks the player can reach.
		if dist < 60.0:
			trunks.append(x)
			trunks.append(z)
			trunks.append(0.34 * s)

	# At LOD 2 the five species collapse into two silhouettes.
	if lod >= 2:
		var merged: Array = [[], []]
		var merged_c: Array = [[], []]
		for species in range(5):
			var group := 0 if species <= SPECIES_FIR or species == SPECIES_SNAG else 1
			merged[group].append_array(tf[species])
			merged_c[group].append_array(cs[species])
		tf = [merged[0], merged[1], [], [], []]
		cs = [merged_c[0], merged_c[1], [], [], []]

	var items: Array = []
	for species in range(5):
		if tf[species].is_empty():
			continue
		var mesh: ArrayMesh = meshes[species][lod]
		if lod >= 2:
			mesh = far_conifer if species == 0 else far_broadleaf
		if mesh == null:
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = mesh
		mm.instance_count = tf[species].size()
		for i in range(tf[species].size()):
			mm.set_instance_transform(i, tf[species][i])
			mm.set_instance_custom_data(i, cs[species][i])

		var mi := MultiMeshInstance3D.new()
		mi.name = "Trees_%s_%d" % [_species_name(species), lod]
		mi.multimesh = mm
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if (lod < 2 and bool(_preset.get("shadows", true))) else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.extra_cull_margin = 12.0
		root.add_child(mi)
		items.append(mi)

	return {"items": items, "trunks": trunks, "node": root}


func _count(tf: Array) -> int:
	var n := 0
	for a in tf:
		n += (a as Array).size()
	return n


func _species_name(species: int) -> String:
	match species:
		SPECIES_SPRUCE: return "Spruce"
		SPECIES_FIR: return "Fir"
		SPECIES_BIRCH: return "Birch"
		SPECIES_ALDER: return "Alder"
		_: return "Snag"


## Distance to the nearest river sample, cheap enough for placement.
func _water_distance(x: float, z: float) -> float:
	var best := 1.0e9
	var n: int = field.river.size()
	var stride := maxi(1, n / 90)
	var i := 0
	while i < n:
		var node: Dictionary = field.river[i]
		var p: Vector2 = node.pos
		var d := Vector2(x - p.x, z - p.y).length() - float(node.width)
		if d < best:
			best = d
		i += stride
	return best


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
# Materials
# ---------------------------------------------------------------------------

func _build_materials() -> void:
	var bark_noise := _noise_texture(77, 0.06, 5)
	var grain := _noise_texture(91, 0.09, 4)

	bark_mat = ShaderMaterial.new()
	bark_mat.shader = load("res://shaders/forest_bark.gdshader")
	bark_mat.set_shader_parameter("bark_noise", bark_noise)

	needle_mat = ShaderMaterial.new()
	needle_mat.shader = load("res://shaders/forest_needles.gdshader")

	leaf_mat = ShaderMaterial.new()
	leaf_mat.shader = load("res://shaders/forest_leaf.gdshader")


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
# Mesh construction
# ---------------------------------------------------------------------------

func _build_meshes() -> void:
	far_conifer = _make_spruce(2)
	far_broadleaf = _make_birch(2)
	meshes = {
		SPECIES_SPRUCE: [_make_spruce(0), _make_spruce(1), far_conifer],
		SPECIES_FIR: [_make_fir(0), _make_fir(1), far_conifer],
		SPECIES_BIRCH: [_make_birch(0), _make_birch(1), far_broadleaf],
		SPECIES_ALDER: [_make_alder(0), _make_alder(1), far_broadleaf],
		SPECIES_SNAG: [_make_snag(0), _make_snag(1), far_conifer],
	}
	for species in meshes.keys():
		var arr: Array = meshes[species]
		for lod in range(arr.size()):
			var mesh: ArrayMesh = arr[lod]
			if mesh == null:
				continue
			if mesh.get_surface_count() > 0:
				mesh.surface_set_material(0, bark_mat)
			if mesh.get_surface_count() > 1:
				mesh.surface_set_material(1, needle_mat if species <= SPECIES_FIR else leaf_mat)


## Trunk as its own surface, so the bark shader can do its own thing.
func _trunk_surface(height: float, r_bottom: float, r_top: float, sides: int, rings: int,
		salt: int) -> ArrayMesh:
	var cyl := CylinderMesh.new()
	cyl.top_radius = r_top
	cyl.bottom_radius = r_bottom
	cyl.height = height
	cyl.radial_segments = sides
	cyl.rings = rings
	cyl.cap_top = false
	cyl.cap_bottom = true
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.append_from(_jittered(cyl, 0.05, 1.0, salt), 0, Transform3D(Basis(), Vector3(0.0, height * 0.5, 0.0)))
	return st.commit()


## A drooping branch: a strip that leaves the trunk, arcs down, and ends in a
## needle fan. `t` is 0 at the base of the crown and 1 at the tip.
func _add_branch(st: SurfaceTool, y: float, angle: float, length: float, droop: float,
		width: float, fan: bool) -> void:
	var dir := Vector3(cos(angle), 0.0, sin(angle))
	var perp := Vector3(-dir.z, 0.0, dir.x)
	var base := Vector3(0.0, y, 0.0)

	var mid := base + dir * (length * 0.55) + Vector3(0.0, -droop * 0.35, 0.0)
	var tip := base + dir * length + Vector3(0.0, -droop, 0.0)

	# Strip: base -> mid -> tip, widening slightly then tapering.
	st.add_vertex(base - perp * width * 0.5)
	st.add_vertex(base + perp * width * 0.5)
	st.add_vertex(mid + perp * width * 0.9)
	st.add_vertex(base - perp * width * 0.5)
	st.add_vertex(mid + perp * width * 0.9)
	st.add_vertex(mid - perp * width * 0.9)

	st.add_vertex(mid - perp * width * 0.9)
	st.add_vertex(mid + perp * width * 0.9)
	st.add_vertex(tip)

	if fan:
		# A needle fan at the tip gives the branch a soft, feathered end.
		var f0 := tip + perp * width * 1.1
		var f1 := tip - perp * width * 1.1
		var f2 := tip + dir * width * 2.2 + Vector3(0.0, -droop * 0.25, 0.0)
		st.add_vertex(f0)
		st.add_vertex(f1)
		st.add_vertex(f2)


func _make_spruce(lod: int) -> ArrayMesh:
	var mesh := _trunk_surface(15.0, 0.42, 0.09, 6 if lod == 0 else 4, 3 if lod == 0 else 1, 11)

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	if lod == 0:
		var whorls := 9
		for i in range(whorls):
			var t := float(i) / float(whorls - 1)
			var y := lerpf(2.6, 13.6, t)
			var length := lerpf(2.5, 0.75, t)
			var droop := lerpf(0.85, 0.30, t)
			var count := 5 if t < 0.6 else 4
			for k in range(count):
				var angle := float(i) * 2.399 + float(k) / float(count) * TAU
				_add_branch(st, y, angle, length, droop, 0.30, true)
	elif lod == 1:
		var whorls := 4
		for i in range(whorls):
			var t := float(i) / float(whorls - 1)
			var y := lerpf(3.4, 13.0, t)
			var length := lerpf(2.2, 0.8, t)
			for k in range(3):
				var angle := float(i) * 2.399 + float(k) / 3.0 * TAU
				_add_branch(st, y, angle, length, 0.7, 0.36, false)
	else:
		# Far LOD: a four-sided cone reads as a conifer from any angle.
		var cone := CylinderMesh.new()
		cone.top_radius = 0.02
		cone.bottom_radius = 2.0
		cone.height = 12.0
		cone.radial_segments = 4
		cone.rings = 1
		cone.cap_top = false
		cone.cap_bottom = true
		st.append_from(_jittered(cone, 0.10, 1.0, 5), 0, Transform3D(Basis(), Vector3(0.0, 7.4, 0.0)))
	return st.commit(mesh)


func _make_fir(lod: int) -> ArrayMesh:
	var mesh := _trunk_surface(14.0, 0.38, 0.08, 6 if lod == 0 else 4, 3 if lod == 0 else 1, 21)

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	if lod == 0:
		var whorls := 8
		for i in range(whorls):
			var t := float(i) / float(whorls - 1)
			var y := lerpf(2.0, 13.2, t)
			var length := lerpf(2.0, 0.55, t)
			var droop := lerpf(0.55, 0.20, t)
			for k in range(6):
				var angle := float(i) * 2.399 + float(k) / 6.0 * TAU
				_add_branch(st, y, angle, length, droop, 0.26, true)
	elif lod == 1:
		for i in range(4):
			var t := float(i) / 3.0
			var y := lerpf(2.8, 12.6, t)
			var length := lerpf(1.9, 0.6, t)
			for k in range(4):
				var angle := float(i) * 2.399 + float(k) / 4.0 * TAU
				_add_branch(st, y, angle, length, 0.5, 0.32, false)
	else:
		var cone := CylinderMesh.new()
		cone.top_radius = 0.02
		cone.bottom_radius = 1.75
		cone.height = 11.5
		cone.radial_segments = 4
		cone.rings = 1
		cone.cap_top = false
		cone.cap_bottom = true
		st.append_from(_jittered(cone, 0.10, 1.0, 6), 0, Transform3D(Basis(), Vector3(0.0, 7.0, 0.0)))
	return st.commit(mesh)


func _make_birch(lod: int) -> ArrayMesh:
	var mesh := _trunk_surface(12.0, 0.26, 0.06, 6 if lod == 0 else 4, 4 if lod == 0 else 1, 31)

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	if lod == 0:
		# Three branches, then five airy canopy clusters.
		for k in range(3):
			var a := float(k) / 3.0 * TAU + 0.7
			var dir := Vector3(cos(a), 0.0, sin(a))
			var branch := CylinderMesh.new()
			branch.top_radius = 0.02
			branch.bottom_radius = 0.06
			branch.height = 1.8
			branch.radial_segments = 4
			branch.rings = 1
			branch.cap_top = false
			branch.cap_bottom = false
			var basis := Basis(Vector3.UP, -a) * Basis(Vector3.RIGHT, -0.85)
			st.append_from(_jittered(branch, 0.04, 1.0, k * 7), 0,
				Transform3D(basis, Vector3(0.0, 7.4 + float(k) * 0.7, 0.0) + dir * 0.25))
		var blobs := [
			Vector3(0.0, 10.2, 0.0), Vector3(1.15, 9.2, 0.35), Vector3(-1.0, 9.5, -0.5),
			Vector3(0.25, 11.0, 0.55), Vector3(-0.3, 8.8, 0.9),
		]
		for i in range(blobs.size()):
			var ball := SphereMesh.new()
			ball.radius = 1.35
			ball.height = 1.9
			ball.radial_segments = 6
			ball.rings = 3
			st.append_from(_jittered(ball, 0.26, 0.72, i * 13 + 3), 0,
				Transform3D(Basis(), blobs[i]))
	elif lod == 1:
		for i in range(2):
			var ball := SphereMesh.new()
			ball.radius = 1.7
			ball.height = 2.3
			ball.radial_segments = 5
			ball.rings = 2
			st.append_from(_jittered(ball, 0.24, 0.72, i * 17), 0,
				Transform3D(Basis(), Vector3(0.0, 9.6 + float(i) * 1.1, 0.0)))
	else:
		var ball := SphereMesh.new()
		ball.radius = 1.9
		ball.height = 2.6
		ball.radial_segments = 4
		ball.rings = 2
		st.append_from(_jittered(ball, 0.22, 0.75, 9), 0, Transform3D(Basis(), Vector3(0.0, 9.8, 0.0)))
	return st.commit(mesh)


func _make_alder(lod: int) -> ArrayMesh:
	var mesh := _trunk_surface(7.5, 0.16, 0.05, 6 if lod == 0 else 4, 2, 41)

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	if lod == 0:
		var blobs := [
			Vector3(0.0, 6.4, 0.0), Vector3(0.85, 5.7, 0.3), Vector3(-0.7, 5.9, -0.35),
		]
		for i in range(blobs.size()):
			var ball := SphereMesh.new()
			ball.radius = 1.05
			ball.height = 1.5
			ball.radial_segments = 6
			ball.rings = 3
			st.append_from(_jittered(ball, 0.24, 0.70, i * 11 + 2), 0, Transform3D(Basis(), blobs[i]))
	else:
		var ball := SphereMesh.new()
		ball.radius = 1.5
		ball.height = 2.0
		ball.radial_segments = 4
		ball.rings = 2
		st.append_from(_jittered(ball, 0.22, 0.72, 4), 0, Transform3D(Basis(), Vector3(0.0, 6.1, 0.0)))
	return st.commit(mesh)


func _make_snag(lod: int) -> ArrayMesh:
	var mesh := _trunk_surface(9.0, 0.30, 0.07, 5 if lod == 0 else 4, 2 if lod == 0 else 1, 51)
	if lod >= 2:
		return mesh

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Broken branch stubs.
	for k in range(4 if lod == 0 else 2):
		var y := 3.5 + float(k) * 1.6
		var a := float(k) * 2.1 + 0.4
		var dir := Vector3(cos(a), 0.0, sin(a))
		var perp := Vector3(-dir.z, 0.0, dir.x)
		var base := Vector3(0.0, y, 0.0)
		var tip := base + dir * (0.55 + 0.15 * float(k)) + Vector3(0.0, 0.25, 0.0)
		st.add_vertex(base - perp * 0.07)
		st.add_vertex(base + perp * 0.07)
		st.add_vertex(tip)
	return st.commit(mesh)


## Jitter a primitive by a position hash: copies are never identical, seams stay
## welded because the hash is a pure function of position.
func _jittered(prim: PrimitiveMesh, radius_jitter: float, y_scale: float,
		salt: int = 0) -> ArrayMesh:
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
