class_name VistaVegetation
extends Node3D
## Living ground cover: forests, understory, meadow flowers, shore reeds and
## lily pads.
##
## Two placement strategies, because the two kinds of plant have opposite needs:
##
##  * Trees, shrubs, logs and rocks are scattered once for the whole world into
##    one MultiMeshInstance3D per species per terrain chunk, so the engine can
##    frustum- and distance-cull them chunk by chunk.
##
##  * Grass, herbs, flowers, reeds and lily pads are a disc that follows the
##    player. Re-scattering 16k instances in one frame would hitch, so the work
##    is sliced across frames.
##
## Where a plant lands is decided by four signals sampled from the world:
## altitude (relative to the snow and tree lines), slope, the terrain's forest
## mask, and the hydrology moisture field. That is what makes reeds hug the
## shoreline, flowers fill the meadows and pines climb the slopes.

enum K { PINE, BROADLEAF, BIRCH, DEAD, SHRUB, LOG, ROCK }

const DISC_RADIUS := 78.0
const DISC_TRIGGER := 22.0
const RESCATTER_SLICE := 2600

var terrain: VistaTerrain
var hydrology: VistaHydrology
var player: Node3D

var mat_foliage: ShaderMaterial
## When true this node only scatters rocks and fallen logs. The plants come from
## the shared scripts/flora/ module instead (FloraSystem), which has the species
## and the ecology; keeping the rocks here means World D still has scree on the
## slopes without duplicating a whole vegetation system.
var props_only: bool = false

var _world_species: Array[Dictionary] = []
var _disc: Array[Dictionary] = []
var _tree_root: Node3D
var _water_points: Array[Vector3] = []
var _world_sample: Array[Dictionary] = []
var _sample_stride: int = 1

## True once the world scatter and the first ground-cover pass have finished.
## Anything that wants to inspect the vegetation should wait for this.
var built := false
var _disc_center := Vector3(1e9, 0.0, 0.0)
var _rescat_active := false
var _rescat_entry := 0
var _rescat_index := 0
var _rescat_rng := RandomNumberGenerator.new()
var _rescat_water: Array[Vector3] = []

# ---------------------------------------------------------------- build -----

func build(t: VistaTerrain, h: VistaHydrology, p: Node3D, progress: Callable) -> void:
	terrain = t
	hydrology = h
	player = p
	_clear()
	_ensure_materials()
	_build_species()
	_collect_water_points()

	_world_sample.clear()
	_sample_stride = maxi(1, (terrain.grid * terrain.grid) / 70)
	_tree_root = Node3D.new()
	_tree_root.name = "Flora"
	add_child(_tree_root)

	var density: float = float(VistaSettings.tier_value("veg")) * VistaSettings.flora_scale()
	var rng := RandomNumberGenerator.new()
	rng.seed = 7717 + terrain.hm_n
	for cj in range(terrain.grid):
		for ci in range(terrain.grid):
			_scatter_chunk(ci, cj, density, rng)
		progress.call(0.90 + 0.08 * float(cj) / float(terrain.grid), "Planting forests and meadows")
		await get_tree().process_frame

	if not props_only:
		_build_disc()
		_start_rescatter(true)
	built = true
	progress.call(0.99, "Ground cover ready")

func _clear() -> void:
	built = false
	for c in get_children():
		c.queue_free()
	_disc.clear()
	_world_species.clear()
	_disc_center = Vector3(1e9, 0.0, 0.0)
	_rescat_active = false

# ------------------------------------------------------------ materials -----

func _ensure_materials() -> void:
	if mat_foliage != null:
		return
	mat_foliage = ShaderMaterial.new()
	mat_foliage.shader = load("res://shaders/vista_foliage.gdshader")
	var nz := FastNoiseLite.new()
	nz.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	nz.seed = 3301
	nz.frequency = 0.055
	nz.fractal_octaves = 4
	var tex := NoiseTexture2D.new()
	tex.width = 256
	tex.height = 256
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.noise = nz
	mat_foliage.set_shader_parameter("foliage_tex", tex)
	mat_foliage.set_shader_parameter("wind", VistaSettings.animation_scale())
	if not VistaSettings.animation_changed.is_connected(_on_animation_changed):
		VistaSettings.animation_changed.connect(_on_animation_changed)

func _card_material(tex: Texture2D, wind_amount: float, wind_height: float,
		backlight: Color) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/vista_card.gdshader")
	m.set_shader_parameter("card_tex", tex)
	m.set_shader_parameter("wind", VistaSettings.animation_scale())
	m.set_shader_parameter("wind_amount", wind_amount)
	m.set_shader_parameter("wind_height", wind_height)
	m.set_shader_parameter("backlight_color", backlight)
	return m

func _on_animation_changed(_mode: int) -> void:
	var w: float = VistaSettings.animation_scale()
	if mat_foliage != null:
		mat_foliage.set_shader_parameter("wind", w)
	for e: Dictionary in _disc:
		var m: ShaderMaterial = e["material"]
		if m != null:
			m.set_shader_parameter("wind", w)

# -------------------------------------------------------------- species -----

func _build_species() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242 + terrain.hm_n
	var v: float = float(VistaSettings.tier_value("veg")) * VistaSettings.flora_scale()
	var far: float = float(VistaSettings.tier_value("far"))

	_world_species = [
		{"id": "pine", "kind": K.PINE,
			"meshes": [VistaFlora.conifer(11, 8.2), VistaFlora.conifer(29, 9.6), VistaFlora.conifer(47, 7.1)],
			"per_chunk": 58, "range": minf(far, 820.0), "min_s": 0.62, "max_s": 1.35, "shadow": true},
		{"id": "broadleaf", "kind": K.BROADLEAF,
			"meshes": [VistaFlora.broadleaf(13, 9.0), VistaFlora.broadleaf(31, 7.4)],
			"per_chunk": 46, "range": minf(far, 800.0), "min_s": 0.68, "max_s": 1.25, "shadow": true},
		{"id": "birch", "kind": K.BIRCH,
			"meshes": [VistaFlora.birch(17, 7.4)],
			"per_chunk": 13, "range": minf(far, 700.0), "min_s": 0.70, "max_s": 1.15, "shadow": true},
		{"id": "dead", "kind": K.DEAD,
			"meshes": [VistaFlora.dead_tree(19, 6.0)],
			"per_chunk": 5, "range": minf(far, 620.0), "min_s": 0.65, "max_s": 1.2, "shadow": true},
		{"id": "shrub", "kind": K.SHRUB,
			"meshes": [VistaFlora.shrub(23, 1.0), VistaFlora.shrub(41, 1.3)],
			"per_chunk": 62, "range": minf(far, 380.0), "min_s": 0.55, "max_s": 1.35, "shadow": true},
		{"id": "log", "kind": K.LOG,
			"meshes": [VistaFlora.log_prop(53, 3.2)],
			"per_chunk": 4, "range": minf(far, 260.0), "min_s": 0.8, "max_s": 1.3, "shadow": true},
		{"id": "rock", "kind": K.ROCK,
			"meshes": [VistaFlora.rock(59, 1.0), VistaFlora.rock(67, 0.6)],
			"per_chunk": 16, "range": minf(far, 420.0), "min_s": 0.5, "max_s": 1.9, "shadow": true},
	]
	# Scale the per-chunk caps by the tier density.
	for sp: Dictionary in _world_species:
		sp["cap"] = maxi(1, int(float(sp["per_chunk"]) * v))
	if props_only:
		var keep: Array[Dictionary] = []
		for sp: Dictionary in _world_species:
			var k: int = int(sp["kind"])
			if k == K.LOG or k == K.ROCK:
				keep.append(sp)
		_world_species = keep
	print("[flora] species: ", _world_species.size(), "  veg density ", v)

## Acceptance probability for a plant at a point. 0 = cannot grow here.
func _prob(kind: int, h: float, rel: float, slope: float, forest: float, moist: float,
		water_gap: float) -> float:
	var above_treeline: bool = h > terrain.tree_line
	var above_snow: bool = h > terrain.snow_line
	match kind:
		K.PINE:
			if above_treeline or slope > 0.52 or forest < 0.24 or moist > 0.85:
				return 0.0
			# Conifers take the higher, drier ground; broadleaf keeps the valleys.
			var alt_pref: float = smoothstep(0.10, 0.42, rel)
			return clampf(forest * 0.36 * alt_pref, 0.0, 0.9)
		K.BROADLEAF:
			if h > terrain.tree_line * 0.86 or slope > 0.40 or forest < 0.30:
				return 0.0
			var low_pref: float = 1.0 - smoothstep(0.55, 0.95, rel)
			return clampf(forest * (0.16 + moist * 0.30) * low_pref, 0.0, 0.9)
		K.BIRCH:
			if h > terrain.tree_line * 0.82 or slope > 0.38 or forest < 0.24 or moist < 0.22:
				return 0.0
			return clampf(forest * moist * 0.30, 0.0, 0.6)
		K.DEAD:
			if above_snow or slope > 0.58:
				return 0.0
			return 0.020 + slope * 0.05
		K.SHRUB:
			if above_treeline or slope > 0.60 or forest < 0.12:
				return 0.0
			return clampf(0.10 + moist * 0.26 + forest * 0.10, 0.0, 0.55)
		K.LOG:
			if slope > 0.26 or forest < 0.42 or above_treeline:
				return 0.0
			return 0.012
		K.ROCK:
			if above_snow and slope < 0.2:
				return 0.0
			return clampf(0.014 + slope * 0.10, 0.0, 0.18)
	return 0.0

# ------------------------------------------------------------- scatter ------

func _scatter_chunk(ci: int, cj: int, density: float, rng: RandomNumberGenerator) -> void:
	var origin := Vector3(-terrain.half + float(ci) * VistaTerrain.CHUNK_SIZE, 0.0,
			-terrain.half + float(cj) * VistaTerrain.CHUNK_SIZE)
	var span: float = VistaTerrain.CHUNK_SIZE
	var span_h: float = maxf(terrain.max_h - terrain.min_h, 1.0)

	var buckets: Dictionary = {}
	for sp: Dictionary in _world_species:
		buckets[sp["id"]] = []

	var attempts: int = int(380.0 * density)
	for _a in range(attempts):
		var x: float = origin.x + rng.randf() * span
		var z: float = origin.z + rng.randf() * span
		if not terrain.in_bounds(x, z, 8.0):
			continue
		var h: float = terrain.height_at(x, z)
		var slope: float = terrain.slope_at(x, z)
		var forest: float = terrain.sample_forest_mask(x, z)
		var moist: float = hydrology.moisture_at(x, z)
		var rel: float = (h - terrain.min_h) / span_h
		var water_gap: float = h - hydrology.water_level_at(x, z)

		for sp: Dictionary in _world_species:
			var bucket: Array = buckets[sp["id"]]
			if bucket.size() >= int(sp["cap"]):
				continue
			var p: float = _prob(int(sp["kind"]), h, rel, slope, forest, moist, water_gap)
			if p <= 0.0 or rng.randf() > p:
				continue
			var s: float = lerpf(float(sp["min_s"]), float(sp["max_s"]), rng.randf())
			var b := Basis.from_euler(Vector3(0.0, rng.randf() * TAU, 0.0))
			if int(sp["kind"]) == K.LOG:
				b = b * Basis.from_euler(Vector3(0.0, 0.0, rng.randf_range(-0.25, 0.25)))
			b = b.scaled(Vector3(s, s * rng.randf_range(0.9, 1.2), s))
			var tint: float = rng.randf_range(0.80, 1.16)
			bucket.append({
				"xf": Transform3D(b, Vector3(x, h - 0.12 * s, z)),
				"col": Color(tint, tint * rng.randf_range(0.94, 1.04), tint * 0.96, 1.0),
			})

	for sp: Dictionary in _world_species:
		var bucket: Array = buckets[sp["id"]]
		if bucket.is_empty():
			continue
		# Keep a spatially spread sample so tests and tooling can prove plants
		# landed where the rules said they should. Sampling every chunk would
		# bias the result towards the chunks visited first.
		if (cj * terrain.grid + ci) % _sample_stride != 0:
			continue
		if _world_sample.size() >= 900:
			continue
		_world_sample.append({"id": String(sp["id"]), "xf": (bucket[0] as Dictionary)["xf"]})
		if bucket.size() > 1:
			_world_sample.append({"id": String(sp["id"]),
				"xf": (bucket[bucket.size() - 1] as Dictionary)["xf"]})
		var meshes: Array = sp["meshes"]
		# Split the bucket across the mesh variants so a forest is not clones.
		var per_variant: Array = []
		for _m in range(meshes.size()):
			per_variant.append([])
		for item: Dictionary in bucket:
			(per_variant[randi() % meshes.size()] as Array).append(item)
		for vi in range(meshes.size()):
			var items: Array = per_variant[vi]
			if items.is_empty():
				continue
			var node := MultiMeshInstance3D.new()
			node.name = "%s%d_%d_%d" % [sp["id"], vi, ci, cj]
			node.multimesh = _make_multimesh(meshes[vi], items)
			node.material_override = mat_foliage
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if bool(sp["shadow"]) \
					else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.visibility_range_end = float(sp["range"])
			node.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			_tree_root.add_child(node)

func _make_multimesh(mesh: Mesh, items: Array) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = items.size()
	for i in range(items.size()):
		var it: Dictionary = items[i]
		mm.set_instance_transform(i, it["xf"])
		mm.set_instance_color(i, it["col"])
	return mm

# ---------------------------------------------------------------- water -----

func _collect_water_points() -> void:
	_water_points.clear()
	for r: Dictionary in hydrology.rivers:
		var pts: Array = r["points"]
		var i: int = 0
		while i < pts.size():
			_water_points.append(pts[i])
			i += 3
	for l: Dictionary in hydrology.lakes:
		var c: Vector2 = l["center"]
		_water_points.append(Vector3(c.x, float(l["level"]), c.y))
	for p: Dictionary in hydrology.ponds:
		var c2: Vector2 = p["center"]
		_water_points.append(Vector3(c2.x, float(p["level"]), c2.y))

# ------------------------------------------------------------ ground disc ---

func _build_disc() -> void:
	_disc.clear()
	var grass_tex := VistaFlora.grass_texture()
	var herb_tex := VistaFlora.herb_texture()
	var reed_tex := VistaFlora.reed_texture()
	var lily_tex := VistaFlora.lily_texture()

	var fs: float = VistaSettings.flora_scale()
	var grass_count: int = int(9000.0 * float(VistaSettings.tier_value("grass")) * fs)
	var herb_count: int = int(3000.0 * float(VistaSettings.tier_value("herbs")) * fs)
	var flower_count: int = int(2600.0 * float(VistaSettings.tier_value("flowers")) * fs)
	var reed_count: int = int(1500.0 * float(VistaSettings.tier_value("reeds")) * fs)
	var lily_count: int = int(420.0 * float(VistaSettings.tier_value("reeds")) * fs)

	_disc = [
		{"id": "grass", "kind": 0, "count": grass_count,
			"mesh": VistaFlora.grass_tuft(71), "material": _card_material(grass_tex, 0.20, 0.72,
					Color(0.34, 0.42, 0.16))},
		{"id": "herb", "kind": 1, "count": herb_count,
			"mesh": VistaFlora.herb(73), "material": _card_material(herb_tex, 0.11, 0.46,
					Color(0.28, 0.38, 0.14))},
		{"id": "flower_a", "kind": 2, "count": int(float(flower_count) * 0.42),
			"mesh": VistaFlora.flower(79),
			"material": _card_material(VistaFlora.flower_texture(Color(0.97, 0.96, 0.93),
					Color(0.96, 0.80, 0.22), 11), 0.06, 0.34, Color(0.36, 0.36, 0.16))},
		{"id": "flower_b", "kind": 2, "count": int(float(flower_count) * 0.33),
			"mesh": VistaFlora.flower(83),
			"material": _card_material(VistaFlora.flower_texture(Color(0.93, 0.52, 0.70),
					Color(0.98, 0.86, 0.32), 22), 0.06, 0.34, Color(0.36, 0.36, 0.16))},
		{"id": "flower_c", "kind": 2, "count": int(float(flower_count) * 0.25),
			"mesh": VistaFlora.flower(89),
			"material": _card_material(VistaFlora.flower_texture(Color(0.86, 0.80, 0.40),
					Color(0.76, 0.58, 0.16), 33), 0.06, 0.34, Color(0.36, 0.36, 0.16))},
		{"id": "reed", "kind": 3, "count": reed_count,
			"mesh": VistaFlora.reed(97), "material": _card_material(reed_tex, 0.13, 1.4,
					Color(0.30, 0.34, 0.16))},
		{"id": "lily", "kind": 4, "count": lily_count,
			"mesh": VistaFlora.lily_pad(101), "material": _card_material(lily_tex, 0.0, 1.0,
					Color(0.20, 0.30, 0.12))},
	]

	for e: Dictionary in _disc:
		var count: int = int(e["count"])
		if count <= 0:
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = e["mesh"]
		mm.instance_count = count
		var node := MultiMeshInstance3D.new()
		node.name = "Disc_" + String(e["id"])
		node.multimesh = mm
		node.material_override = e["material"]
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		node.extra_cull_margin = DISC_RADIUS + 30.0
		add_child(node)
		e["node"] = node
		e["mm"] = mm
		var placed: Array[Transform3D] = []
		placed.resize(count)
		e["placed"] = placed
		# Water surface each instance was placed against, for verification.
		var refs := PackedFloat32Array()
		refs.resize(count)
		refs.fill(-INF)
		e["ref"] = refs

func _start_rescatter(force: bool = false) -> void:
	if player == null:
		return
	var p: Vector3 = player.global_position
	if not force and Vector2(p.x, p.z).distance_to(Vector2(_disc_center.x, _disc_center.z)) < DISC_TRIGGER:
		return
	_disc_center = p
	_rescat_active = true
	_rescat_entry = 0
	_rescat_index = 0
	_rescat_rng.seed = 991 + int(p.x * 0.5) * 31 + int(p.z * 0.5) * 17
	_rescat_water.clear()
	for wp: Vector3 in _water_points:
		if absf(wp.x - p.x) < DISC_RADIUS + 150.0 and absf(wp.z - p.z) < DISC_RADIUS + 150.0:
			_rescat_water.append(wp)

## Writes an instance and keeps an authoritative copy.
##
## The headless renderer is a dummy: it never stores MultiMesh data, so
## get_instance_transform() always reads back identity there. Keeping the
## transforms in GDScript is what lets tests/vista_smoke_test.tscn verify that
## plants were actually placed, and it costs ~50 bytes per instance.
func _put(e: Dictionary, mm: MultiMesh, i: int, xf: Transform3D) -> void:
	mm.set_instance_transform(i, xf)
	var raw: Variant = e.get("placed")
	if raw is Array:
		(raw as Array)[i] = xf

func _hide(e: Dictionary, mm: MultiMesh, i: int) -> void:
	_put(e, mm, i, Transform3D(Basis().scaled(Vector3.ZERO), Vector3(0.0, -9999.0, 0.0)))

func _rescatter_tick() -> void:
	if not _rescat_active:
		return
	var budget: int = RESCATTER_SLICE
	while budget > 0 and _rescat_entry < _disc.size():
		var e: Dictionary = _disc[_rescat_entry]
		var mm: MultiMesh = e.get("mm")
		if mm == null:
			_rescat_entry += 1
			_rescat_index = 0
			continue
		var total: int = mm.instance_count
		var end: int = mini(total, _rescat_index + budget)
		for i in range(_rescat_index, end):
			_place_one(e, mm, i)
			budget -= 1
		_rescat_index = end
		if _rescat_index >= total:
			_rescat_entry += 1
			_rescat_index = 0
	if _rescat_entry >= _disc.size():
		_rescat_active = false

func _place_one(e: Dictionary, mm: MultiMesh, i: int) -> void:
	var kind: int = int(e["kind"])
	var c: Vector3 = _disc_center
	var rng := _rescat_rng

	if kind == 4:
		# lily pad: on the water surface, inside a pond or lake
		if _rescat_water.is_empty():
			_hide(e, mm, i)
			return
		var wp: Vector3 = _rescat_water[rng.randi() % _rescat_water.size()]
		var ang: float = rng.randf() * TAU
		var rad: float = sqrt(rng.randf()) * 5.5
		var x: float = wp.x + cos(ang) * rad
		var z: float = wp.z + sin(ang) * rad
		var lvl: float = hydrology.water_level_at(x, z)
		if lvl == -INF or terrain.height_at(x, z) > lvl - 0.25:
			_hide(e, mm, i)
			return
		var s: float = rng.randf_range(0.7, 1.4)
		var b := Basis.from_euler(Vector3(0.0, rng.randf() * TAU, 0.0)).scaled(Vector3(s, 1.0, s))
		_put(e, mm, i, Transform3D(b, Vector3(x, lvl + 0.015, z)))
		var refs_l: PackedFloat32Array = e["ref"]
		refs_l[i] = lvl
		var g: float = rng.randf_range(0.80, 1.12)
		mm.set_instance_color(i, Color(g, g * 1.02, g * 0.9, 1.0))
		return

	if kind == 3:
		# Reeds grow on the shore, not in the channel: from a water point, walk
		# outward until the ground breaks the surface and plant there.
		if _rescat_water.is_empty():
			_hide(e, mm, i)
			return
		var wp2: Vector3 = _rescat_water[rng.randi() % _rescat_water.size()]
		var dir: float = rng.randf() * TAU
		var dx: float = cos(dir)
		var dz: float = sin(dir)
		var found := false
		var px: float = wp2.x
		var pz: float = wp2.z
		var ph: float = 0.0
		var lvl2: float = hydrology.water_level_at(wp2.x, wp2.z)
		if lvl2 == -INF:
			_hide(e, mm, i)
			return
		var step: float = 0.45
		var dist: float = step
		while dist < 15.0:
			px = wp2.x + dx * dist
			pz = wp2.z + dz * dist
			ph = terrain.height_at(px, pz)
			if ph >= lvl2 - 0.05:
				found = true
				break
			dist += step
		if not found or ph > lvl2 + 2.0:
			_hide(e, mm, i)
			return
		if terrain.slope_at(px, pz) > 0.62:
			_hide(e, mm, i)
			return
		var s2: float = rng.randf_range(0.75, 1.35)
		var b2 := Basis.from_euler(Vector3(0.0, rng.randf() * TAU, 0.0)).scaled(
				Vector3(s2, s2 * rng.randf_range(0.8, 1.25), s2))
		_put(e, mm, i, Transform3D(b2, Vector3(px, ph - 0.10, pz)))
		var refs_r: PackedFloat32Array = e["ref"]
		refs_r[i] = lvl2
		var g2: float = rng.randf_range(0.82, 1.14)
		mm.set_instance_color(i, Color(g2, g2 * 1.02, g2 * 0.88, 1.0))
		return

	# grass, herbs and flowers: rejection-sample the disc until a spot suits them
	for _try in range(6):
		var ang3: float = rng.randf() * TAU
		var rad3: float = sqrt(rng.randf()) * DISC_RADIUS
		var x3: float = c.x + cos(ang3) * rad3
		var z3: float = c.z + sin(ang3) * rad3
		if not terrain.in_bounds(x3, z3, 4.0):
			continue
		var h3: float = terrain.height_at(x3, z3)
		var slope3: float = terrain.slope_at(x3, z3)
		var moist3: float = hydrology.moisture_at(x3, z3)
		var forest3: float = terrain.sample_forest_mask(x3, z3)
		var ok := false
		match kind:
			0:   # grass: everywhere that is not a cliff, snow or bare rock
				ok = h3 < terrain.tree_line + 55.0 and slope3 < 0.46 \
						and rng.randf() < 0.45 + moist3 * 0.55
			1:   # herbs: shade and damp soil
				ok = h3 < terrain.tree_line and slope3 < 0.42 and moist3 > 0.14 \
						and rng.randf() < 0.30 + moist3 * 0.5 + forest3 * 0.25
			2:   # flowers: open meadow, not deep forest
				ok = h3 < terrain.tree_line * 0.9 and slope3 < 0.34 \
						and moist3 > 0.12 and moist3 < 0.92 \
						and rng.randf() < (0.34 + moist3 * 0.5) * (1.0 - forest3 * 0.55)
		if not ok:
			continue
		var s3: float = rng.randf_range(0.72, 1.30)
		var b3 := Basis.from_euler(Vector3(0.0, rng.randf() * TAU, 0.0)).scaled(
				Vector3(s3, s3 * rng.randf_range(0.8, 1.3), s3))
		_put(e, mm, i, Transform3D(b3, Vector3(x3, h3 - 0.04, z3)))
		var g3: float = rng.randf_range(0.80, 1.18)
		mm.set_instance_color(i, Color(g3, g3 * rng.randf_range(0.97, 1.06), g3 * 0.94, 1.0))
		return
	_hide(e, mm, i)

func _process(_delta: float) -> void:
	if player != null:
		_start_rescatter(false)
	_rescatter_tick()

# ---------------------------------------------------------------- stats -----

func counts() -> Dictionary:
	var out := {}
	for sp: Dictionary in _world_species:
		out[String(sp["id"])] = 0
	if _tree_root == null:
		return out
	for c in _tree_root.get_children():
		var mm: MultiMesh = (c as MultiMeshInstance3D).multimesh
		if mm == null:
			continue
		var nm: String = String(c.name)
		for sp: Dictionary in _world_species:
			if nm.begins_with(String(sp["id"])):
				out[String(sp["id"])] = int(out[String(sp["id"])]) + mm.instance_count
				break
	return out

func disc_counts() -> Dictionary:
	var out := {}
	for c in get_children():
		if c is MultiMeshInstance3D and String(c.name).begins_with("Disc_"):
			var mm: MultiMesh = (c as MultiMeshInstance3D).multimesh
			out[String(c.name).substr(5)] = mm.instance_count if mm != null else 0
	return out

## Placement results per ground-cover species: {id: {placed, hidden}}.
func disc_report() -> Dictionary:
	var out := {}
	for e: Dictionary in _disc:
		var arr: Array = []
		var raw: Variant = e.get("placed")
		if raw is Array:
			arr = raw
		var placed := 0
		var hidden := 0
		if true:
			for xf: Transform3D in arr:
				if xf.origin.y < -100.0:
					hidden += 1
				else:
					placed += 1
		out[String(e["id"])] = {"placed": placed, "hidden": hidden}
	return out

## The water level each instance was placed against (-INF when hidden).
func refs_of(id: String) -> PackedFloat32Array:
	for e: Dictionary in _disc:
		if String(e["id"]) == id:
			var raw: Variant = e.get("ref")
			if raw is PackedFloat32Array:
				return raw
	return PackedFloat32Array()

## The recorded transforms for one ground-cover species.
func placed_of(id: String) -> Array:
	for e: Dictionary in _disc:
		if String(e["id"]) == id:
			var raw: Variant = e.get("placed")
			if raw is Array:
				return raw
	return []

## A sample of world-scatter placements, for tests and tooling.
func world_sample() -> Array:
	return _world_sample

## True when nothing is still being generated or re-scattered.
func is_settled() -> bool:
	return built and not _rescat_active
