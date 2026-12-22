class_name VistaVegetation
extends Node3D
## Scatters trees, rocks and grass over the terrain.
##
## Trees and rocks live in one MultiMeshInstance3D per terrain chunk so the
## engine can frustum- and distance-cull them chunk by chunk. Grass is a single
## MultiMesh in a disc that follows the player, which keeps the near field dense
## without paying for the whole world.

const TREES_PER_CHUNK := 150
const ROCKS_PER_CHUNK := 26
const GRASS_MAX := 9000
const GRASS_RADIUS := 70.0
const GRASS_RESCATTER_DISTANCE := 14.0

var terrain: VistaTerrain
var material: ShaderMaterial
var grass_material: ShaderMaterial

var tree_mesh: ArrayMesh
var rock_mesh: ArrayMesh
var grass_mesh: ArrayMesh

var _tree_root: Node3D
var _rock_root: Node3D
var _grass_node: MultiMeshInstance3D
var _grass_mm: MultiMesh
var _grass_center := Vector3(1e9, 0, 0)
var _player: Node3D

# ---------------------------------------------------------------- build -----

func build(t: VistaTerrain, player: Node3D, progress: Callable) -> void:
	terrain = t
	_player = player
	if not VistaSettings.animation_changed.is_connected(_on_animation_changed):
		VistaSettings.animation_changed.connect(_on_animation_changed)
	_clear()
	_ensure_material()
	tree_mesh = _make_tree_mesh()
	rock_mesh = _make_rock_mesh()
	grass_mesh = _make_grass_mesh()

	_tree_root = Node3D.new()
	_tree_root.name = "Trees"
	add_child(_tree_root)
	_rock_root = Node3D.new()
	_rock_root.name = "Rocks"
	add_child(_rock_root)

	var density: float = float(VistaSettings.tier_value("veg"))
	var grid: int = terrain.grid
	var far: float = float(VistaSettings.tier_value("far"))
	var rng := RandomNumberGenerator.new()
	rng.seed = 7717 + terrain.hm_n

	for cj in range(grid):
		for ci in range(grid):
			_scatter_chunk(ci, cj, density, far, rng)
		progress.call(0.90 + 0.08 * float(cj) / float(grid), "Growing forests")
		await get_tree().process_frame

	_build_grass()
	progress.call(0.99, "VistaVegetation ready")

func _on_animation_changed(_mode: int) -> void:
	var w: float = VistaSettings.animation_scale()
	if material != null:
		material.set_shader_parameter("wind", w)
	if grass_material != null:
		grass_material.set_shader_parameter("wind", w)

func _clear() -> void:
	for c in get_children():
		c.queue_free()
	_grass_node = null
	_grass_mm = null
	_grass_center = Vector3(1e9, 0, 0)

# ------------------------------------------------------------- materials ----

func _ensure_material() -> void:
	if material == null:
		material = ShaderMaterial.new()
		material.shader = load("res://shaders/vista_foliage.gdshader")
		var nz := FastNoiseLite.new()
		nz.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		nz.seed = 3301
		nz.frequency = 0.09
		nz.fractal_octaves = 3
		var tex := NoiseTexture2D.new()
		tex.width = 256
		tex.height = 256
		tex.seamless = true
		tex.generate_mipmaps = true
		tex.noise = nz
		material.set_shader_parameter("foliage_tex", tex)
		material.set_shader_parameter("wind", VistaSettings.animation_scale())

	if grass_material == null:
		grass_material = ShaderMaterial.new()
		grass_material.shader = load("res://shaders/vista_grass.gdshader")
		grass_material.set_shader_parameter("blade_tex", _make_grass_texture())
		grass_material.set_shader_parameter("wind", VistaSettings.animation_scale())

# ------------------------------------------------------------ tree mesh -----

func _make_tree_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	# Trunk
	st.set_color(Color(0.29, 0.21, 0.15))
	_add_tapered(st, 0.0, 2.6, 0.20, 0.11, 6, true)

	# Three stacked canopy cones
	var leaf := Color(0.20, 0.36, 0.18)
	var leaf2 := Color(0.26, 0.42, 0.20)
	st.set_color(leaf)
	_add_tapered(st, 2.1, 4.6, 1.55, 0.0, 8, true)
	st.set_color(leaf2)
	_add_tapered(st, 3.5, 6.1, 1.20, 0.0, 8, true)
	st.set_color(leaf)
	_add_tapered(st, 4.8, 7.4, 0.80, 0.0, 8, true)

	st.generate_normals()
	return st.commit()

func _make_rock_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_color(Color(0.36, 0.35, 0.33))
	var rng := RandomNumberGenerator.new()
	rng.seed = 8801
	var t := (1.0 + sqrt(5.0)) * 0.5
	var raw := [
		Vector3(-1, t, 0), Vector3(1, t, 0), Vector3(-1, -t, 0), Vector3(1, -t, 0),
		Vector3(0, -1, t), Vector3(0, 1, t), Vector3(0, -1, -t), Vector3(0, 1, -t),
		Vector3(t, 0, -1), Vector3(t, 0, 1), Vector3(-t, 0, -1), Vector3(-t, 0, 1),
	]
	var faces := [
		0, 11, 5, 0, 5, 1, 0, 1, 7, 0, 7, 10, 0, 10, 11,
		1, 5, 9, 5, 11, 4, 11, 10, 2, 10, 7, 6, 7, 1, 8,
		3, 9, 4, 3, 4, 2, 3, 2, 6, 3, 6, 8, 3, 8, 9,
		4, 9, 5, 2, 4, 11, 6, 2, 10, 8, 6, 7, 9, 8, 1,
	]
	var pts: Array[Vector3] = []
	for v: Vector3 in raw:
		var jitter: float = 0.72 + rng.randf() * 0.45
		pts.append(v.normalized() * jitter)
	for i in range(0, faces.size(), 3):
		var a: Vector3 = pts[faces[i]]
		var b: Vector3 = pts[faces[i + 1]]
		var c: Vector3 = pts[faces[i + 2]]
		st.add_vertex(a)
		st.add_vertex(b)
		st.add_vertex(c)
	st.generate_normals()
	return st.commit()

func _make_grass_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var h: float = 0.85
	var w: float = 0.55
	# Two crossed quads, double sided by the shader.
	for i in range(2):
		var ang: float = float(i) * PI * 0.5
		var dx: float = cos(ang) * w * 0.5
		var dz: float = sin(ang) * w * 0.5
		var a := Vector3(-dx, 0.0, -dz)
		var b := Vector3(dx, 0.0, dz)
		var c := Vector3(-dx, h, -dz)
		var d := Vector3(dx, h, dz)
		st.set_color(Color(0.32, 0.42, 0.20))
		st.set_uv(Vector2(0.0, 1.0)); st.add_vertex(a)
		st.set_color(Color(0.32, 0.42, 0.20))
		st.set_uv(Vector2(1.0, 1.0)); st.add_vertex(b)
		st.set_color(Color(0.62, 0.70, 0.38))
		st.set_uv(Vector2(0.0, 0.0)); st.add_vertex(c)
		st.set_color(Color(0.62, 0.70, 0.38))
		st.set_uv(Vector2(1.0, 0.0)); st.add_vertex(d)
		st.add_index(0 + i * 4); st.add_index(1 + i * 4); st.add_index(2 + i * 4)
		st.add_index(1 + i * 4); st.add_index(3 + i * 4); st.add_index(2 + i * 4)
	st.generate_normals()
	return st.commit()

func _make_grass_texture() -> ImageTexture:
	var s: int = 64
	var img := Image.create_empty(s, s, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))
	var blades := [
		{"x": 0.30, "w": 0.055, "h": 0.92, "lean": 0.10},
		{"x": 0.50, "w": 0.065, "h": 1.00, "lean": -0.02},
		{"x": 0.70, "w": 0.050, "h": 0.86, "lean": -0.12},
		{"x": 0.40, "w": 0.035, "h": 0.62, "lean": 0.16},
		{"x": 0.62, "w": 0.032, "h": 0.70, "lean": -0.18},
	]
	for y in range(s):
		var v: float = float(y) / float(s - 1)          # 0 at top, 1 at bottom
		for b: Dictionary in blades:
			var bh: float = float(b["h"])
			if v < 1.0 - bh:
				continue
			var t: float = (1.0 - v) / bh                # 0 at base, 1 at tip
			var half: float = float(b["w"]) * (1.0 - pow(t, 1.35))
			var cx: float = float(b["x"]) + float(b["lean"]) * t * t
			for x in range(s):
				var u: float = float(x) / float(s - 1)
				if absf(u - cx) <= half:
					var shade: float = lerpf(0.55, 1.0, t)
					img.set_pixel(x, y, Color(shade, shade, shade, 1.0))
	return ImageTexture.create_from_image(img)

func _add_tapered(st: SurfaceTool, y0: float, y1: float, r0: float, r1: float, segs: int, cap: bool) -> void:
	for i in range(segs):
		var a0: float = TAU * float(i) / float(segs)
		var a1: float = TAU * float(i + 1) / float(segs)
		var p0 := Vector3(cos(a0) * r0, y0, sin(a0) * r0)
		var p1 := Vector3(cos(a1) * r0, y0, sin(a1) * r0)
		var q0 := Vector3(cos(a0) * r1, y1, sin(a0) * r1)
		var q1 := Vector3(cos(a1) * r1, y1, sin(a1) * r1)
		st.add_vertex(p0); st.add_vertex(q0); st.add_vertex(p1)
		st.add_vertex(p1); st.add_vertex(q0); st.add_vertex(q1)
		if cap and r1 > 0.001:
			st.add_vertex(Vector3.ZERO + Vector3(0.0, y1, 0.0))
			st.add_vertex(q0); st.add_vertex(q1)
	if cap and r0 > 0.001:
		for i in range(segs):
			var a0: float = TAU * float(i) / float(segs)
			var a1: float = TAU * float(i + 1) / float(segs)
			st.add_vertex(Vector3(0.0, y0, 0.0))
			st.add_vertex(Vector3(cos(a1) * r0, y0, sin(a1) * r0))
			st.add_vertex(Vector3(cos(a0) * r0, y0, sin(a0) * r0))

# -------------------------------------------------------------- scatter -----

func _scatter_chunk(ci: int, cj: int, density: float, far: float, rng: RandomNumberGenerator) -> void:
	var origin := Vector3(-terrain.half + float(ci) * VistaTerrain.CHUNK_SIZE, 0.0,
			-terrain.half + float(cj) * VistaTerrain.CHUNK_SIZE)
	var span: float = VistaTerrain.CHUNK_SIZE

	var tree_xf: Array[Transform3D] = []
	var tree_col: Array[Color] = []
	var rock_xf: Array[Transform3D] = []
	var rock_col: Array[Color] = []
	var tries: int = int(float(TREES_PER_CHUNK) / maxf(density, 0.05)) + 40
	for _i in range(tries):
		var px: float = origin.x + rng.randf() * span
		var pz: float = origin.z + rng.randf() * span
		if not terrain.in_bounds(px, pz, 6.0):
			continue
		var slope: float = terrain.slope_at(px, pz)
		var h: float = terrain.height_at(px, pz)
		if h > terrain.tree_line or slope > 0.42 or h < terrain.min_h + 1.5:
			continue
		var forest: float = terrain.sample_forest_mask(px, pz)
		if rng.randf() > forest * density:
			continue
		var s: float = 0.65 + rng.randf() * 0.85
		var b := Basis.from_euler(Vector3(0.0, rng.randf() * TAU, 0.0)).scaled(Vector3(s, s * (0.85 + rng.randf() * 0.35), s))
		tree_xf.append(Transform3D(b, Vector3(px, h - 0.25, pz)))
		var tint: float = 0.82 + rng.randf() * 0.36
		tree_col.append(Color(tint, tint * (0.94 + rng.randf() * 0.12), tint * 0.94, 1.0))
		if tree_xf.size() >= int(float(TREES_PER_CHUNK) * density) + 4:
			break

	for _i in range(int(float(ROCKS_PER_CHUNK) * density) + 3):
		var px: float = origin.x + rng.randf() * span
		var pz: float = origin.z + rng.randf() * span
		if not terrain.in_bounds(px, pz, 6.0):
			continue
		var h: float = terrain.height_at(px, pz)
		var slope: float = terrain.slope_at(px, pz)
		if slope < 0.06 and rng.randf() > 0.35:
			continue
		var s: float = 0.6 + rng.randf() * 2.6
		var b := Basis.from_euler(Vector3(rng.randf() * TAU, rng.randf() * TAU, rng.randf() * TAU)).scaled(Vector3(s, s * (0.6 + rng.randf() * 0.5), s))
		rock_xf.append(Transform3D(b, Vector3(px, h - s * 0.25, pz)))
		var g: float = 0.78 + rng.randf() * 0.4
		rock_col.append(Color(g, g, g * 0.98, 1.0))

	if not tree_xf.is_empty():
		var mm := _make_multimesh(tree_mesh, tree_xf, tree_col)
		var node := MultiMeshInstance3D.new()
		node.name = "Trees_%d_%d" % [ci, cj]
		node.multimesh = mm
		node.material_override = material
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		node.visibility_range_begin = 0.0
		node.visibility_range_end = minf(far, 760.0)
		node.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		_tree_root.add_child(node)

	if not rock_xf.is_empty():
		var mm := _make_multimesh(rock_mesh, rock_xf, rock_col)
		var node := MultiMeshInstance3D.new()
		node.name = "Rocks_%d_%d" % [ci, cj]
		node.multimesh = mm
		node.material_override = material
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		node.visibility_range_end = minf(far, 480.0)
		node.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		_rock_root.add_child(node)

func _make_multimesh(mesh: Mesh, xf: Array[Transform3D], cols: Array[Color]) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = xf.size()
	for i in range(xf.size()):
		mm.set_instance_transform(i, xf[i])
		mm.set_instance_color(i, cols[i])
	return mm

# ---------------------------------------------------------------- grass -----

func _build_grass() -> void:
	var density: float = float(VistaSettings.tier_value("grass"))
	if density <= 0.001:
		return
	_grass_mm = MultiMesh.new()
	_grass_mm.transform_format = MultiMesh.TRANSFORM_3D
	_grass_mm.use_colors = true
	_grass_mm.mesh = grass_mesh
	_grass_mm.instance_count = int(float(GRASS_MAX) * density)
	_grass_node = MultiMeshInstance3D.new()
	_grass_node.name = "Grass"
	_grass_node.multimesh = _grass_mm
	_grass_node.material_override = grass_material
	_grass_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_grass_node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_grass_node.extra_cull_margin = GRASS_RADIUS + 20.0
	add_child(_grass_node)
	_rescatter_grass(true)

func _rescatter_grass(force: bool = false) -> void:
	if _grass_mm == null or _player == null:
		return
	var p: Vector3 = _player.global_position
	if not force and Vector2(p.x, p.z).distance_to(Vector2(_grass_center.x, _grass_center.z)) < GRASS_RESCATTER_DISTANCE:
		return
	_grass_center = p
	var rng := RandomNumberGenerator.new()
	rng.seed = 991 + int(p.x * 0.5) * 31 + int(p.z * 0.5) * 17
	var count: int = _grass_mm.instance_count
	for i in range(count):
		var ang: float = rng.randf() * TAU
		var rad: float = sqrt(rng.randf()) * GRASS_RADIUS
		var x: float = p.x + cos(ang) * rad
		var z: float = p.z + sin(ang) * rad
		if not terrain.in_bounds(x, z, 4.0):
			_grass_mm.set_instance_transform(i, Transform3D(Basis().scaled(Vector3.ZERO), Vector3(0, -9999, 0)))
			continue
		var h: float = terrain.height_at(x, z)
		var slope: float = terrain.slope_at(x, z)
		if h > terrain.tree_line + 30.0 or slope > 0.40 or h < terrain.min_h + 1.0:
			_grass_mm.set_instance_transform(i, Transform3D(Basis().scaled(Vector3.ZERO), Vector3(0, -9999, 0)))
			continue
		var s: float = 0.7 + rng.randf() * 0.9
		var b := Basis.from_euler(Vector3(0.0, rng.randf() * TAU, 0.0)).scaled(Vector3(s, s * (0.7 + rng.randf() * 0.8), s))
		_grass_mm.set_instance_transform(i, Transform3D(b, Vector3(x, h - 0.05, z)))
		var g: float = 0.75 + rng.randf() * 0.5
		_grass_mm.set_instance_color(i, Color(g, g * (0.95 + rng.randf() * 0.15), g * 0.9, 1.0))

func _process(_delta: float) -> void:
	if _grass_mm != null:
		_rescatter_grass(false)
