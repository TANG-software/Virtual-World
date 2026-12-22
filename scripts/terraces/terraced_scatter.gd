class_name TerracedScatter
extends Node3D
## Per-chunk vegetation and rocks for World C, drawn with MultiMesh instances.
##
## Species, all generated in code (no art assets):
##   grass    3 curved blades per tuft, wind-animated
##   flowers  stem + five petals, colour chosen per instance from a palette
##   herbs    low rosettes of broad leaves (ferns / hostas)
##   shrubs   clumped foliage mounds
##   conifer  tapered trunk + six jagged foliage skirts
##   broadleaf trunk + three branches + five canopy clusters
##   boulders jittered spheres, moss on the upper faces
##
## Terrain asks for a chunk's scatter when it builds the chunk and frees it when
## the chunk streams out, so memory stays flat however far you walk. Every
## density comes from the quality preset, so Low on a phone is genuinely light.

const GRASS_MAX_SLOPE := 0.30
const FLOWER_MAX_SLOPE := 0.26
const HERB_MAX_SLOPE := 0.38
const SHRUB_MAX_SLOPE := 0.36
const TREE_MAX_SLOPE := 0.20
const ROCK_MIN_SLOPE := 0.10

var field: TerracedField

var grass_mesh: ArrayMesh
var reed_mesh: ArrayMesh
var lily_mesh: ArrayMesh
var flower_mesh: ArrayMesh
var herb_mesh: ArrayMesh
var shrub_mesh: ArrayMesh
var pine_mesh: ArrayMesh
var broadleaf_mesh: ArrayMesh
var rock_mesh: ArrayMesh
var log_mesh: ArrayMesh

var grass_mat: ShaderMaterial
var reed_mat: ShaderMaterial
var lily_mat: ShaderMaterial
var herb_mat: ShaderMaterial
var flower_mat: ShaderMaterial
var foliage_mat: ShaderMaterial
var bark_mat: ShaderMaterial
var rock_mat: ShaderMaterial

var _preset: Dictionary = {}


func setup(p_field: TerracedField) -> void:
	field = p_field
	_preset = TS.get_preset()

	grass_mesh = _make_grass_mesh()
	reed_mesh = _make_reed_mesh()
	lily_mesh = _make_lily_mesh()
	flower_mesh = _make_flower_mesh()
	herb_mesh = _make_herb_mesh()
	shrub_mesh = _make_shrub_mesh()
	pine_mesh = _make_pine_mesh()
	broadleaf_mesh = _make_broadleaf_mesh()
	rock_mesh = _make_rock_mesh()
	log_mesh = _make_log_mesh()

	_build_materials()
	if not TS.has_listener(_apply_settings):
		TS.add_listener(_apply_settings)
	_apply_settings()


func _apply_settings() -> void:
	_preset = TS.get_preset()
	var anim := 1.0 if TS.animations_enabled else 0.0
	if grass_mat != null:
		grass_mat.set_shader_parameter("anim", anim)
	if herb_mat != null:
		herb_mat.set_shader_parameter("anim", anim)
	if reed_mat != null:
		reed_mat.set_shader_parameter("anim", anim)
	if lily_mat != null:
		lily_mat.set_shader_parameter("anim", anim)
	if flower_mat != null:
		flower_mat.set_shader_parameter("anim", anim)
	if foliage_mat != null:
		foliage_mat.set_shader_parameter("anim", anim)


# ---------------------------------------------------------------------------
# Chunk API (called by TerracedTerrain)
# ---------------------------------------------------------------------------

## `heights` is the (grid_n × grid_n) sample grid Terrain already built for this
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
	var ctx := {
		"root": root, "rng": rng, "heights": heights, "grid_n": grid_n,
		"step": step, "ox": ox, "oz": oz, "size": chunk_size, "result": result,
	}

	# Ground cover first, then shrubs, then the canopy, then rocks: cheap items
	# are submitted first so a frame budget cut still looks reasonable.
	_spawn_ground_cover(ctx)
	_spawn_wetland(ctx)
	_spawn_shrubs(ctx)
	_spawn_trees(ctx)
	_spawn_rocks(ctx)
	_spawn_logs(ctx)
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

func _spawn_ground_cover(ctx: Dictionary) -> void:
	var grass_target: int = int(_preset.get("grass_per_chunk", 2000))
	var flower_target: int = int(_preset.get("flowers_per_chunk", 400))
	var herb_target: int = int(_preset.get("herbs_per_chunk", 24))

	var grass_t: Array[Transform3D] = []
	var grass_c: Array[Color] = []
	var flower_t: Array[Transform3D] = []
	var flower_c: Array[Color] = []
	var herb_t: Array[Transform3D] = []
	var herb_c: Array[Color] = []

	var attempts := int(float(grass_target + flower_target + herb_target) * 1.7)
	var rng: RandomNumberGenerator = ctx.rng

	for i in range(attempts):
		var x: float = ctx.ox + rng.randf() * ctx.size
		var z: float = ctx.oz + rng.randf() * ctx.size
		var sample := _sample_grid(ctx.heights, ctx.grid_n, ctx.step, ctx.ox, ctx.oz, x, z)
		var h: float = sample.x
		var slope: float = sample.y
		if h < 11.0 or h > 360.0:
			continue
		if slope > HERB_MAX_SLOPE:
			continue  # nothing grows on steeper ground
		if _is_wet(x, z, h):
			continue
		var patch := field.sample_patch(x, z)

		if grass_t.size() < grass_target and slope < GRASS_MAX_SLOPE and patch > 0.34:
			var s := 0.85 + rng.randf() * 0.95
			var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(
				Vector3(s * (0.8 + rng.randf() * 0.5), s, s * (0.8 + rng.randf() * 0.5)))
			grass_t.append(Transform3D(basis, Vector3(x, h - 0.04, z)))
			grass_c.append(Color(rng.randf(), rng.randf(), 0.0, 1.0))
			continue

		if flower_t.size() < flower_target and slope < FLOWER_MAX_SLOPE and patch > 0.44 and h < 300.0:
			var sf := 0.8 + rng.randf() * 0.7
			var bf := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sf, sf * (0.8 + rng.randf() * 0.6), sf))
			flower_t.append(Transform3D(bf, Vector3(x, h - 0.02, z)))
			flower_c.append(Color(rng.randf(), rng.randf(), 0.0, 1.0))
			continue

		if herb_t.size() < herb_target and slope < HERB_MAX_SLOPE and patch > 0.30:
			var sh := 0.7 + rng.randf() * 0.8
			var bh := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sh, sh, sh))
			herb_t.append(Transform3D(bh, Vector3(x, h - 0.03, z)))
			herb_c.append(Color(rng.randf(), rng.randf(), 0.0, 1.0))

	_emit(ctx, "Grass", grass_mesh, grass_t, grass_c, grass_mat,
		GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, 4.0)
	_emit(ctx, "Flowers", flower_mesh, flower_t, flower_c, null,
		GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, 3.0)
	_emit(ctx, "Herbs", herb_mesh, herb_t, herb_c, herb_mat,
		GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, 3.0)


## Reeds in the shallows and lily pads on the open water. Both read the water
## surface out of the carve field, and both are placed along the shorelines the
## field reports for this chunk rather than by blind random sampling — a random
## point almost never lands on the narrow band where reeds actually grow.
func _spawn_wetland(ctx: Dictionary) -> void:
	var reed_target: int = int(_preset.get("reeds_per_chunk", 120))
	var lily_target: int = int(_preset.get("lilies_per_chunk", 20))
	if reed_target <= 0 and lily_target <= 0:
		return

	var rims := field.water_rims_near(ctx.ox, ctx.oz, ctx.size)
	if rims.is_empty():
		return

	var reed_t: Array[Transform3D] = []
	var reed_c: Array[Color] = []
	var lily_t: Array[Transform3D] = []
	var lily_c: Array[Color] = []
	var rng: RandomNumberGenerator = ctx.rng

	var per_rim := maxi(6, int(ceil(float(reed_target) / float(rims.size()) * 1.6)))

	for rim in rims:
		var c: Vector2 = rim.center
		var r: float = rim.radius
		for k in range(per_rim):
			if reed_t.size() >= reed_target:
				break
			# Walk the bank: a point on or just inside the rim.
			var a := rng.randf() * TAU
			var rr := r * (0.70 + rng.randf() * 0.46)
			var x := c.x + cos(a) * rr
			var z := c.y + sin(a) * rr
			var surf := field.water_surface_at(x, z)
			if surf < -1000.0:
				continue
			var sample := _sample_grid(ctx.heights, ctx.grid_n, ctx.step, ctx.ox, ctx.oz, x, z)
			var h: float = sample.x
			var depth := surf - h
			# Rooted at the waterline, or just above it on the marshy bank.
			if depth < -0.45 or depth > 0.75:
				continue
			var sr := 0.7 + rng.randf() * 0.7
			var br := Basis(Vector3.UP, rng.randf() * TAU).scaled(
				Vector3(sr, sr * (0.8 + rng.randf() * 0.6), sr))
			reed_t.append(Transform3D(br, Vector3(x, h - 0.05, z)))
			reed_c.append(Color(rng.randf(), rng.randf(), 0.0, 1.0))

	for rim in rims:
		var c2: Vector2 = rim.center
		var r2: float = rim.radius
		for k in range(maxi(4, int(ceil(float(lily_target) / float(rims.size()) * 1.5)))):
			if lily_t.size() >= lily_target:
				break
			var a2 := rng.randf() * TAU
			var rr2 := r2 * sqrt(rng.randf()) * 0.80
			var x2 := c2.x + cos(a2) * rr2
			var z2 := c2.y + sin(a2) * rr2
			var surf2 := field.water_surface_at(x2, z2)
			if surf2 < -1000.0:
				continue
			var sample2 := _sample_grid(ctx.heights, ctx.grid_n, ctx.step, ctx.ox, ctx.oz, x2, z2)
			# Open water only: never so close to the shore that a pad sits on mud.
			if surf2 - sample2.x < 0.30:
				continue
			var sl := 0.75 + rng.randf() * 0.6
			var bl := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sl, 1.0, sl))
			lily_t.append(Transform3D(bl, Vector3(x2, surf2 + 0.02, z2)))
			lily_c.append(Color(rng.randf(), 0.0, 0.0, 1.0))

	_emit(ctx, "Reeds", reed_mesh, reed_t, reed_c, reed_mat,
		GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, 3.0)
	_emit(ctx, "Lilies", lily_mesh, lily_t, lily_c, lily_mat,
		GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, 2.0)


func _spawn_shrubs(ctx: Dictionary) -> void:
	var target: int = int(_preset.get("shrubs_per_chunk", 24))
	if target <= 0:
		return
	var transforms: Array[Transform3D] = []
	var customs: Array[Color] = []
	var rng: RandomNumberGenerator = ctx.rng

	for i in range(target * 4):
		if transforms.size() >= target:
			break
		var x: float = ctx.ox + rng.randf() * ctx.size
		var z: float = ctx.oz + rng.randf() * ctx.size
		var sample := _sample_grid(ctx.heights, ctx.grid_n, ctx.step, ctx.ox, ctx.oz, x, z)
		var h: float = sample.x
		if sample.y > SHRUB_MAX_SLOPE or h < 11.0 or h > 330.0:
			continue
		if _is_wet(x, z, h):
			continue
		# Shrubs gather in the rougher, drier edges rather than open meadow.
		if field.sample_patch(x, z) < 0.30:
			continue
		var s := 0.6 + rng.randf() * 0.9
		var basis := Basis(Vector3.UP, rng.randf() * TAU) * _tilt(rng, 0.08)
		basis = basis.scaled(Vector3(s, s * (0.7 + rng.randf() * 0.5), s))
		transforms.append(Transform3D(basis, Vector3(x, h - 0.10, z)))
		customs.append(Color(rng.randf(), 0.0, 0.0, 1.0))

	_emit(ctx, "Shrubs", shrub_mesh, transforms, customs, null,
		GeometryInstance3D.SHADOW_CASTING_SETTING_ON, 6.0)

	# About a third of the shrubs carry a few flowers on the crown, so the
	# thickets read as flowering shrubs rather than green lumps.
	var bloom_t: Array[Transform3D] = []
	var bloom_c: Array[Color] = []
	for i in range(transforms.size()):
		if rng.randf() > 0.34:
			continue
		var base := transforms[i].origin
		var crown := base.y + 0.42
		for b in range(3):
			var ang := rng.randf() * TAU
			var off := Vector3(cos(ang), 0.0, sin(ang)) * rng.randf_range(0.06, 0.34)
			var sb := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(1.15, 1.15, 1.15))
			bloom_t.append(Transform3D(sb, Vector3(base.x + off.x, crown, base.z + off.z)))
			bloom_c.append(Color(rng.randf(), rng.randf(), 0.0, 1.0))
	_emit(ctx, "ShrubFlowers", flower_mesh, bloom_t, bloom_c, flower_mat,
		GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, 2.0)


func _spawn_trees(ctx: Dictionary) -> void:
	var target: int = int(_preset.get("trees_per_chunk", 60))
	if target <= 0:
		return
	var pine_t: Array[Transform3D] = []
	var pine_c: Array[Color] = []
	var leaf_t: Array[Transform3D] = []
	var leaf_c: Array[Color] = []
	var rng: RandomNumberGenerator = ctx.rng

	for i in range(target * 4):
		if pine_t.size() + leaf_t.size() >= target:
			break
		var x: float = ctx.ox + rng.randf() * ctx.size
		var z: float = ctx.oz + rng.randf() * ctx.size
		var sample := _sample_grid(ctx.heights, ctx.grid_n, ctx.step, ctx.ox, ctx.oz, x, z)
		var h: float = sample.x
		if sample.y > TREE_MAX_SLOPE or h < 12.0 or h > 300.0:
			continue
		if _is_wet(x, z, h):
			continue
		# Forests cluster: the patch noise acts as a stand mask.
		if field.sample_patch(x, z) < 0.42:
			continue

		var s := 0.7 + rng.randf() * 0.8
		var basis := Basis(Vector3.UP, rng.randf() * TAU) * _tilt(rng, 0.05)
		basis = basis.scaled(Vector3(s, s * (0.85 + rng.randf() * 0.4), s))
		var t := Transform3D(basis, Vector3(x, h - 0.15, z))
		# Conifers take the higher, colder ground; broadleaf fills the lowlands.
		if h > 120.0 or rng.randf() < 0.5:
			pine_t.append(t)
			pine_c.append(Color(rng.randf(), 0.0, 0.0, 1.0))
		else:
			leaf_t.append(t)
			leaf_c.append(Color(rng.randf(), 0.0, 0.0, 1.0))

	_emit(ctx, "Conifers", pine_mesh, pine_t, pine_c, null,
		GeometryInstance3D.SHADOW_CASTING_SETTING_ON, 8.0)
	_emit(ctx, "Broadleaf", broadleaf_mesh, leaf_t, leaf_c, null,
		GeometryInstance3D.SHADOW_CASTING_SETTING_ON, 8.0)


func _spawn_rocks(ctx: Dictionary) -> void:
	var target: int = int(_preset.get("rocks_per_chunk", 40))
	if target <= 0:
		return
	var transforms: Array[Transform3D] = []
	var customs: Array[Color] = []
	var rng: RandomNumberGenerator = ctx.rng

	for i in range(target * 4):
		if transforms.size() >= target:
			break
		var x: float = ctx.ox + rng.randf() * ctx.size
		var z: float = ctx.oz + rng.randf() * ctx.size
		var sample := _sample_grid(ctx.heights, ctx.grid_n, ctx.step, ctx.ox, ctx.oz, x, z)
		var h: float = sample.x
		if h < 10.0:
			continue
		# Boulders gather on broken ground and high slopes.
		var accept := sample.y > ROCK_MIN_SLOPE or (h > 150.0 and rng.randf() < 0.4)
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

	_emit(ctx, "Rocks", rock_mesh, transforms, customs, rock_mat,
		GeometryInstance3D.SHADOW_CASTING_SETTING_ON, 6.0)


## Fallen trunks in the clearings: a handful per chunk, half-sunk, so the forest
## floor has scale and a place for moss.
func _spawn_logs(ctx: Dictionary) -> void:
	var target: int = int(_preset.get("logs_per_chunk", 2))
	if target <= 0:
		return
	var transforms: Array[Transform3D] = []
	var customs: Array[Color] = []
	var rng: RandomNumberGenerator = ctx.rng

	for i in range(target * 8):
		if transforms.size() >= target:
			break
		var x: float = ctx.ox + rng.randf() * ctx.size
		var z: float = ctx.oz + rng.randf() * ctx.size
		var sample := _sample_grid(ctx.heights, ctx.grid_n, ctx.step, ctx.ox, ctx.oz, x, z)
		var h: float = sample.x
		if sample.y > 0.22 or h < 12.0 or h > 280.0:
			continue
		if _is_wet(x, z, h):
			continue
		var s := 0.7 + rng.randf() * 0.8
		var basis := Basis(Vector3.UP, rng.randf() * TAU) \
			* Basis(Vector3.RIGHT, PI * 0.5 + rng.randf_range(-0.10, 0.10)) \
			* Basis(Vector3.FORWARD, rng.randf_range(-0.12, 0.12))
		basis = basis.scaled(Vector3(s, s, s))
		transforms.append(Transform3D(basis, Vector3(x, h + 0.13 * s, z)))
		customs.append(Color(rng.randf(), 0.0, 0.0, 1.0))

	_emit(ctx, "Logs", log_mesh, transforms, customs, null,
		GeometryInstance3D.SHADOW_CASTING_SETTING_ON, 4.0)


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _emit(ctx: Dictionary, node_name: String, mesh: Mesh, transforms: Array[Transform3D],
		customs: Array[Color], override_mat: Material, shadow: int, margin: float) -> void:
	if transforms.is_empty() or mesh == null:
		return
	var mi := MultiMeshInstance3D.new()
	mi.name = node_name
	mi.multimesh = _multimesh(mesh, transforms, customs)
	if override_mat != null:
		mi.material_override = override_mat
	mi.cast_shadow = shadow
	mi.extra_cull_margin = margin
	ctx.root.add_child(mi)
	ctx.result.items.append(mi)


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


## Small random lean, so nothing stands perfectly upright.
func _tilt(rng: RandomNumberGenerator, amount: float) -> Basis:
	return Basis(Vector3.RIGHT, rng.randf_range(-amount, amount)) \
		* Basis(Vector3.FORWARD, rng.randf_range(-amount, amount))


func _is_wet(x: float, z: float, h: float) -> bool:
	if field == null:
		return false
	var carve := field.carve_sample(x, z)
	return carve.y > 0.12 and h < carve.x + 1.4


## Height and slope at a world position, from the chunk's height grid.
## One bilinear fetch plus the gradient of the containing cell — placement only
## needs an approximate slope, and this is called ~10 000 times per chunk.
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
	var grass_noise := _noise_texture(31, 0.05, 4)
	var rock_noise := _noise_texture(57, 0.08, 5)

	grass_mat = ShaderMaterial.new()
	grass_mat.shader = load("res://shaders/terraced_grass.gdshader")
	grass_mat.set_shader_parameter("base_color", Color(0.086, 0.145, 0.055))
	grass_mat.set_shader_parameter("tip_color", Color(0.447, 0.529, 0.216))
	grass_mat.set_shader_parameter("dry_color", Color(0.560, 0.494, 0.239))
	grass_mat.set_shader_parameter("blade_height", 1.0)

	# Herbs reuse the grass shader with broader, deeper leaves.
	herb_mat = ShaderMaterial.new()
	herb_mat.shader = load("res://shaders/terraced_grass.gdshader")
	herb_mat.set_shader_parameter("base_color", Color(0.055, 0.121, 0.043))
	herb_mat.set_shader_parameter("tip_color", Color(0.243, 0.412, 0.157))
	herb_mat.set_shader_parameter("dry_color", Color(0.318, 0.361, 0.169))
	herb_mat.set_shader_parameter("blade_height", 0.55)
	herb_mat.set_shader_parameter("wind_strength", 0.22)
	herb_mat.set_shader_parameter("dry_mix", 0.1)

	# Reeds reuse the flower shader: green stems (alpha 0) and brown seed heads
	# (alpha 1, taken from the palette).
	reed_mat = ShaderMaterial.new()
	reed_mat.shader = load("res://shaders/terraced_flower.gdshader")
	reed_mat.set_shader_parameter("stem_color", Color(0.208, 0.396, 0.165))
	reed_mat.set_shader_parameter("color_a", Color(0.400, 0.290, 0.145))
	reed_mat.set_shader_parameter("color_b", Color(0.470, 0.330, 0.160))
	reed_mat.set_shader_parameter("color_c", Color(0.330, 0.245, 0.130))
	reed_mat.set_shader_parameter("color_d", Color(0.520, 0.380, 0.190))
	reed_mat.set_shader_parameter("color_e", Color(0.360, 0.280, 0.150))
	reed_mat.set_shader_parameter("wind_strength", 0.22)
	reed_mat.set_shader_parameter("wind_speed", 1.1)
	reed_mat.set_shader_parameter("backlight_amount", 0.35)

	# Lily pads reuse the grass shader with a flat, dark green palette.
	lily_mat = ShaderMaterial.new()
	lily_mat.shader = load("res://shaders/terraced_grass.gdshader")
	lily_mat.set_shader_parameter("base_color", Color(0.106, 0.263, 0.114))
	lily_mat.set_shader_parameter("tip_color", Color(0.153, 0.353, 0.145))
	lily_mat.set_shader_parameter("dry_color", Color(0.180, 0.320, 0.130))
	lily_mat.set_shader_parameter("blade_height", 0.05)
	lily_mat.set_shader_parameter("wind_strength", 0.05)
	lily_mat.set_shader_parameter("dry_mix", 0.0)

	flower_mat = ShaderMaterial.new()
	flower_mat.shader = load("res://shaders/terraced_flower.gdshader")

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
	if shrub_mesh != null:
		shrub_mesh.surface_set_material(0, foliage_mat)
	if log_mesh != null:
		log_mesh.surface_set_material(0, bark_mat)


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

## Jitter a primitive's vertices by a position hash, so copies are never
## identical and seams stay welded (the hash is a pure function of position).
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


func _make_grass_mesh() -> ArrayMesh:
	# Three blades, each two segments long, so the silhouette curves instead of
	# ending in a straight spike.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in range(3):
		var rot := Basis(Vector3.UP, float(k) * PI / 3.0)
		var h := 1.0 - 0.16 * float(k)
		var w := 0.05
		var base_l := rot * Vector3(-w, 0.0, 0.0)
		var base_r := rot * Vector3(w, 0.0, 0.0)
		var mid_l := rot * Vector3(-w * 0.66, h * 0.55, 0.02)
		var mid_r := rot * Vector3(w * 0.66, h * 0.55, 0.02)
		var tip := rot * Vector3(0.045, h, 0.075)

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


func _make_flower_mesh() -> ArrayMesh:
	# Stem in the lower colour (alpha 0), petals in white (alpha 1): the flower
	# shader tints the petals per instance and keeps the stem green.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var stem := Color(0.20, 0.42, 0.14, 0.0)
	var petal := Color(1.0, 1.0, 1.0, 1.0)
	var head := Vector3(0.0, 0.34, 0.0)

	st.set_color(stem)
	st.add_vertex(Vector3(-0.008, 0.0, 0.0))
	st.add_vertex(Vector3(0.008, 0.0, 0.0))
	st.add_vertex(Vector3(0.010, head.y, 0.0))

	st.set_color(petal)
	for k in range(5):
		var a := float(k) / 5.0 * TAU
		var dir := Vector3(cos(a), 0.42, sin(a)).normalized()
		var perp := Vector3(-sin(a), 0.0, cos(a)) * 0.030
		var p0 := head + perp * 0.4
		var p1 := head - perp * 0.4
		var p2 := head + dir * 0.085 + perp
		var p3 := head + dir * 0.085 - perp
		st.add_vertex(p0)
		st.add_vertex(p1)
		st.add_vertex(p3)
		st.add_vertex(p0)
		st.add_vertex(p3)
		st.add_vertex(p2)

	st.generate_normals()
	return st.commit()


func _make_herb_mesh() -> ArrayMesh:
	# A rosette of seven broad leaves fanning out from the ground.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var leaves := 7
	for k in range(leaves):
		var a := float(k) / float(leaves) * TAU + 0.3
		var dir := Vector3(cos(a), 0.0, sin(a))
		var side := Vector3(-dir.z, 0.0, dir.x)
		var len := 0.42 + 0.10 * sin(float(k) * 2.1)
		var rise := 0.26 + 0.08 * cos(float(k) * 1.7)

		var base := Vector3(0.0, 0.02, 0.0)
		var mid := dir * (len * 0.55) + Vector3(0.0, rise * 0.75, 0.0)
		var tip := dir * len + Vector3(0.0, rise, 0.0)

		var w0 := 0.030
		var w1 := 0.048
		# Two quads per leaf, tapering outwards.
		st.add_vertex(base - side * w0)
		st.add_vertex(base + side * w0)
		st.add_vertex(mid + side * w1)
		st.add_vertex(base - side * w0)
		st.add_vertex(mid + side * w1)
		st.add_vertex(mid - side * w1)
		st.add_vertex(mid - side * w1)
		st.add_vertex(mid + side * w1)
		st.add_vertex(tip)
	st.generate_normals()
	return st.commit()


func _make_shrub_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var clumps := [
		{"p": Vector3(0.0, 0.34, 0.0), "s": 0.55},
		{"p": Vector3(0.34, 0.26, 0.12), "s": 0.40},
		{"p": Vector3(-0.28, 0.24, -0.20), "s": 0.36},
	]
	for i in range(clumps.size()):
		var ball := SphereMesh.new()
		ball.radius = 1.0
		ball.height = 1.5
		ball.radial_segments = 6
		ball.rings = 3
		var blob := _jittered(ball, 0.22, 0.62, i * 17)
		var s: float = clumps[i].s
		var t := Transform3D(Basis().scaled(Vector3(s, s, s)), clumps[i].p)
		st.append_from(blob, 0, t)
	return st.commit()


func _make_pine_mesh() -> ArrayMesh:
	# Trunk surface.
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.055
	trunk.bottom_radius = 0.24
	trunk.height = 3.2
	trunk.radial_segments = 6
	trunk.rings = 2
	trunk.cap_top = false
	trunk.cap_bottom = true

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.append_from(_jittered(trunk, 0.07, 1.0, 3), 0, Transform3D(Basis(), Vector3(0.0, 1.6, 0.0)))
	var mesh := st.commit()

	# Foliage surface: six jagged skirts, each smaller and higher than the last.
	var st2 := SurfaceTool.new()
	st2.begin(Mesh.PRIMITIVE_TRIANGLES)
	var layers := 6
	for i in range(layers):
		var t := float(i) / float(layers - 1)
		var cone := CylinderMesh.new()
		cone.top_radius = 0.02
		cone.bottom_radius = lerpf(1.55, 0.34, t)
		cone.height = lerpf(1.45, 0.95, t)
		cone.radial_segments = 9
		cone.rings = 1
		cone.cap_top = false
		cone.cap_bottom = true
		var y := lerpf(1.45, 5.15, t)
		var lean := Vector3(sin(float(i) * 1.7) * 0.05, 0.0, cos(float(i) * 2.3) * 0.05)
		var cone_mesh := _jittered(cone, 0.17, 1.0, i * 31 + 5)
		st2.append_from(cone_mesh, 0, Transform3D(Basis(), Vector3(0.0, y, 0.0) + lean))
	mesh = st2.commit(mesh)
	return mesh


func _make_broadleaf_mesh() -> ArrayMesh:
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.10
	trunk.bottom_radius = 0.30
	trunk.height = 3.0
	trunk.radial_segments = 6
	trunk.rings = 3
	trunk.cap_top = false
	trunk.cap_bottom = true

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.append_from(_jittered(trunk, 0.06, 1.0, 9), 0, Transform3D(Basis(), Vector3(0.0, 1.5, 0.0)))

	# Three branches leaving the trunk between 2.2 m and 2.9 m.
	for k in range(3):
		var a := float(k) / 3.0 * TAU + 0.6
		var branch := CylinderMesh.new()
		branch.top_radius = 0.025
		branch.bottom_radius = 0.075
		branch.height = 1.15
		branch.radial_segments = 4
		branch.rings = 1
		branch.cap_top = false
		branch.cap_bottom = false
		var dir := Vector3(cos(a), 0.0, sin(a))
		var basis := Basis(Vector3.UP, -a) * Basis(Vector3.RIGHT, -0.95)
		var base := Vector3(0.0, 2.2 + 0.25 * float(k), 0.0)
		st.append_from(_jittered(branch, 0.05, 1.0, k * 13), 0,
			Transform3D(basis, base + dir * 0.18 + Vector3(0.0, 0.32, 0.0)))
	var mesh := st.commit()

	# Canopy: five flattened, jittered clusters.
	var st2 := SurfaceTool.new()
	st2.begin(Mesh.PRIMITIVE_TRIANGLES)
	var blobs := [
		{"p": Vector3(0.0, 4.05, 0.0), "s": 1.45},
		{"p": Vector3(0.95, 3.45, 0.30), "s": 1.00},
		{"p": Vector3(-0.85, 3.55, -0.40), "s": 1.05},
		{"p": Vector3(0.15, 3.30, 0.90), "s": 0.92},
		{"p": Vector3(-0.20, 4.45, -0.55), "s": 0.80},
	]
	for i in range(blobs.size()):
		var ball := SphereMesh.new()
		ball.radius = 1.0
		ball.height = 1.6
		ball.radial_segments = 6
		ball.rings = 3
		var blob := _jittered(ball, 0.20, 0.70, i * 23 + 1)
		var s: float = blobs[i].s
		var t := Transform3D(Basis().scaled(Vector3(s, s, s)), blobs[i].p)
		st2.append_from(blob, 0, t)
	mesh = st2.commit(mesh)
	return mesh


func _make_reed_mesh() -> ArrayMesh:
	# Five tall blades in the lower colour (alpha 0) and a brown seed head
	# (alpha 1) on the tallest, so one material covers both.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var blade := Color(1.0, 1.0, 1.0, 0.0)
	var head := Color(1.0, 1.0, 1.0, 1.0)

	for k in range(5):
		var a := float(k) / 5.0 * TAU + 0.4
		var dir := Vector3(cos(a), 0.0, sin(a))
		var side := Vector3(-dir.z, 0.0, dir.x)
		var height := 0.85 + 0.30 * sin(float(k) * 2.3)
		var lean := dir * 0.12
		var w := 0.016

		st.set_color(blade)
		st.add_vertex(-side * w)
		st.add_vertex(side * w)
		st.add_vertex(lean + Vector3(0.0, height, 0.0) + side * w * 0.5)
		st.add_vertex(-side * w)
		st.add_vertex(lean + Vector3(0.0, height, 0.0) + side * w * 0.5)
		st.add_vertex(lean * 0.4 + Vector3(0.0, height * 0.55, 0.0) - side * w * 0.8)

	# Seed head: two crossed quads at the tip of the tallest blade.
	st.set_color(head)
	var top := Vector3(0.0, 1.02, 0.0)
	for q in range(2):
		var rot := Basis(Vector3.UP, float(q) * PI * 0.5)
		var s := rot * Vector3(0.030, 0.0, 0.0)
		var h2 := Vector3(0.0, 0.16, 0.0)
		st.add_vertex(top - s)
		st.add_vertex(top + s)
		st.add_vertex(top + s + h2)
		st.add_vertex(top - s)
		st.add_vertex(top + s + h2)
		st.add_vertex(top - s + h2)

	st.generate_normals()
	return st.commit()


func _make_lily_mesh() -> ArrayMesh:
	# A flat pad with a notch cut out of one side, cupped very slightly.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var segments := 13
	var radius := 0.30
	var centre := Vector3(0.0, 0.0, 0.0)
	for s in range(segments):
		var a0 := float(s) / float(segments) * TAU * 0.94 + 0.10
		var a1 := float(s + 1) / float(segments) * TAU * 0.94 + 0.10
		var p0 := Vector3(cos(a0) * radius, 0.012, sin(a0) * radius)
		var p1 := Vector3(cos(a1) * radius, 0.012, sin(a1) * radius)
		var m0 := Vector3(cos(a0) * radius * 0.55, 0.022, sin(a0) * radius * 0.55)
		var m1 := Vector3(cos(a1) * radius * 0.55, 0.022, sin(a1) * radius * 0.55)
		# inner ring
		st.add_vertex(centre)
		st.add_vertex(m0)
		st.add_vertex(m1)
		# outer ring
		st.add_vertex(m0)
		st.add_vertex(p0)
		st.add_vertex(p1)
		st.add_vertex(m0)
		st.add_vertex(p1)
		st.add_vertex(m1)
	st.generate_normals()
	return st.commit()


func _make_log_mesh() -> ArrayMesh:
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.10
	trunk.bottom_radius = 0.21
	trunk.height = 2.4
	trunk.radial_segments = 6
	trunk.rings = 2
	trunk.cap_top = true
	trunk.cap_bottom = true

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.append_from(_jittered(trunk, 0.10, 1.0, 41), 0, Transform3D(Basis(), Vector3(0.0, 0.0, 0.0)))
	return st.commit()


func _make_rock_mesh() -> ArrayMesh:
	var sphere := SphereMesh.new()
	sphere.radius = 1.0
	sphere.height = 1.45
	sphere.radial_segments = 9
	sphere.rings = 6
	return _jittered(sphere, 0.16, 0.78, 0)
