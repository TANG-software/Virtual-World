class_name HighlandVegetation
extends Node3D
## Paints the island: trees, shrubs, herbs, flowers, rocks, and grass.
##
## OWNER: pillar 1 (World / Terrain).
##
## Five separate scatter passes, each with its own rules, because a forest is not
## one thing distributed evenly:
##
##   trees    high, wet, gentle ground — conifers up high, broadleaf low,
##            birch in the river valleys, a few dead snags for honesty
##   shrubs   forest edges, river banks, the scrub between biomes
##   herbs    meadow ground, fine stems, some flowering
##   flowers  only where it is flat and moist, in five colours
##   rocks    steep or high ground, with moss on the ones that face up
##
## Props are bucketed into 1 km regions so each batch is frustum-culled as a
## unit — 16 regions × a handful of species is what keeps a whole forest cheap.
## Grass is different: it is only worth drawing where individual blades read, so
## it follows the player and rebuilds when they have walked far enough.

const REGION_SIZE := 1024.0
const GRASS_REBUILD_DISTANCE := 45.0

enum Kind {
	CONIFER_A, CONIFER_B, BROADLEAF_A, BROADLEAF_B, BIRCH, DEAD,
	SHRUB_BARE, SHRUB_BERRY, HERB, HERB_FLOWER,
	FLOWER_W, FLOWER_Y, FLOWER_P, FLOWER_B, FLOWER_R,
	ROCK,
	COUNT,
}

var _gen: HighlandTerrainGenerator
var _material: ShaderMaterial
var _grass_material: ShaderMaterial
var _prop_root: Node3D
var _grass_root: Node3D
var _grass_meshes: Array[ArrayMesh] = []
var _grass_anchor := Vector3(1e9, 0.0, 1e9)
var _focus := Vector3.ZERO
var _rng := RandomNumberGenerator.new()

## How many of each species were placed — reported by the boot summary.
var counts: Dictionary = {}


func build(gen: HighlandTerrainGenerator, material: ShaderMaterial) -> void:
	_gen = gen
	_material = material
	_rng.seed = HighlandTerrainGenerator.WORLD_SEED + 777

	for child in get_children():
		child.queue_free()

	_prop_root = Node3D.new()
	_prop_root.name = "Props"
	add_child(_prop_root)

	_grass_root = Node3D.new()
	_grass_root.name = "Grass"
	add_child(_grass_root)

	_grass_material = _material.duplicate() as ShaderMaterial
	if _grass_material:
		_grass_material.set_shader_parameter("normal_up", 0.85)
		_grass_material.set_shader_parameter("wind_strength", 0.75)
		_grass_material.set_shader_parameter("translucency", 0.5)

	_scatter_all()
	_build_grass_meshes()


# --- meshes ------------------------------------------------------------------

func _build_meshes() -> Array[ArrayMesh]:
	var m: Array[ArrayMesh] = []
	m.resize(Kind.COUNT)
	m[Kind.CONIFER_A] = HighlandPropFactory.conifer(_rng, 0)
	m[Kind.CONIFER_B] = HighlandPropFactory.conifer(_rng, 1)
	m[Kind.BROADLEAF_A] = HighlandPropFactory.broadleaf(_rng, 0)
	m[Kind.BROADLEAF_B] = HighlandPropFactory.broadleaf(_rng, 1)
	m[Kind.BIRCH] = HighlandPropFactory.birch(_rng)
	m[Kind.DEAD] = HighlandPropFactory.dead_tree(_rng)
	m[Kind.SHRUB_BARE] = HighlandPropFactory.shrub(_rng, false)
	m[Kind.SHRUB_BERRY] = HighlandPropFactory.shrub(_rng, true)
	m[Kind.HERB] = HighlandPropFactory.herb(_rng, false)
	m[Kind.HERB_FLOWER] = HighlandPropFactory.herb(_rng, true)
	var flowers: Array[Kind] = [
		Kind.FLOWER_W, Kind.FLOWER_Y, Kind.FLOWER_P, Kind.FLOWER_B, Kind.FLOWER_R,
	]
	for i in flowers.size():
		m[flowers[i]] = HighlandPropFactory.flower(
			_rng, HighlandPropFactory.FLOWER_PALETTES[i % HighlandPropFactory.FLOWER_PALETTES.size()]
		)
	m[Kind.ROCK] = HighlandPropFactory.rock(_rng)
	return m


func _build_grass_meshes() -> void:
	_grass_meshes = [
		HighlandPropFactory.grass_tuft(_rng, true),
		HighlandPropFactory.grass_tuft(_rng, false),
	]
	for mesh in _grass_meshes:
		var mmi := MultiMeshInstance3D.new()
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = false
		mm.mesh = mesh
		mm.instance_count = 0
		mmi.multimesh = mm
		mmi.material_override = _grass_material if _grass_material else _material
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		_grass_root.add_child(mmi)


# --- scatter -----------------------------------------------------------------

func _scatter_all() -> void:
	var density := float(HighlandConfig.q("vegetation_density", 1.0))
	counts.clear()
	if density <= 0.001:
		return

	var meshes := _build_meshes()
	var half := HighlandTerrainGenerator.HALF_WORLD
	var regions := int(ceil(HighlandTerrainGenerator.WORLD_SIZE / REGION_SIZE))
	var buckets: Dictionary = {}

	for ry in regions:
		for rx in regions:
			var x0 := -half + float(rx) * REGION_SIZE
			var z0 := -half + float(ry) * REGION_SIZE
			var list: Array = []
			list.resize(Kind.COUNT)
			for i in Kind.COUNT:
				list[i] = []

			_scatter_trees(list, x0, z0, density)
			_scatter_shrubs(list, x0, z0, density)
			_scatter_ground_cover(list, x0, z0, density)
			_scatter_rocks(list, x0, z0, density)

			buckets[Vector2i(rx, ry)] = list

	for key in buckets:
		var list: Array = buckets[key]
		var region: Vector2i = key
		for kind in list.size():
			var transforms: Array = list[kind]
			if transforms.is_empty():
				continue
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_custom_data = false
			mm.mesh = meshes[kind]
			mm.instance_count = transforms.size()
			for i in transforms.size():
				mm.set_instance_transform(i, transforms[i])

			var mmi := MultiMeshInstance3D.new()
			mmi.name = "Props_%d_%d_%d" % [region.x, region.y, kind]
			mmi.multimesh = mm
			mmi.material_override = _material
			# Bushes, herbs and flowers are too small to justify a shadow pass.
			mmi.cast_shadow = (
				GeometryInstance3D.SHADOW_CASTING_SETTING_ON
				if kind <= Kind.DEAD or kind == Kind.ROCK
				else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			)
			mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
			_prop_root.add_child(mmi)

			counts[kind] = counts.get(kind, 0) + transforms.size()


func _place(list: Array, kind: int, x: float, z: float, h: float, scale: float, sink: float) -> void:
	list[kind].append(Transform3D(
		Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3.ONE * scale),
		Vector3(x, h - sink, z)
	))


func _scatter_trees(list: Array, x0: float, z0: float, density: float) -> void:
	var attempts := int(round(190.0 * density))
	for a in attempts:
		var x := x0 + _rng.randf() * REGION_SIZE
		var z := z0 + _rng.randf() * REGION_SIZE
		var h := _gen.height_at(x, z)
		if h < HighlandTerrainGenerator.SEA_LEVEL + 2.5 or h > 330.0:
			continue
		var slope := _gen.slope_at(x, z)
		if slope > 0.40:
			continue
		if _gen.is_bank(x, z):
			continue

		var wet := _gen.moisture_at(x, z)
		var altitude_fade := 1.0 - smoothstep(170.0, 330.0, h)
		# Trees need water; dry uplands thin out to nothing.
		if _rng.randf() > (0.28 + wet * 0.58) * altitude_fade:
			continue

		var kind := Kind.BROADLEAF_A
		var roll := _rng.randf()
		if h > 210.0:
			kind = Kind.CONIFER_A if roll < 0.72 else Kind.CONIFER_B
		elif h > 140.0:
			kind = Kind.CONIFER_A if roll < 0.5 else (Kind.CONIFER_B if roll < 0.75 else Kind.BROADLEAF_A)
		elif h > 70.0:
			kind = Kind.BROADLEAF_A if roll < 0.45 else (Kind.CONIFER_A if roll < 0.72 else Kind.BROADLEAF_B)
		else:
			if _gen.is_bank(x, z) or wet > 0.6:
				kind = Kind.BIRCH if roll < 0.4 else Kind.BROADLEAF_A
			elif roll < 0.34:
				kind = Kind.BROADLEAF_B
			elif roll < 0.58:
				kind = Kind.BROADLEAF_A
			elif roll < 0.72:
				kind = Kind.BIRCH
			elif roll < 0.80:
				kind = Kind.DEAD
			else:
				kind = Kind.CONIFER_B

		_place(list, kind, x, z, h, _rng.randf_range(0.78, 1.3), 0.15)


func _scatter_shrubs(list: Array, x0: float, z0: float, density: float) -> void:
	var attempts := int(round(130.0 * density))
	for a in attempts:
		var x := x0 + _rng.randf() * REGION_SIZE
		var z := z0 + _rng.randf() * REGION_SIZE
		var h := _gen.height_at(x, z)
		if h < HighlandTerrainGenerator.SEA_LEVEL + 1.5 or h > 260.0:
			continue
		if _gen.slope_at(x, z) > 0.48:
			continue
		var wet := _gen.moisture_at(x, z)
		# Shrubs like the edges: banks and the dry side of a tree line.
		var near_water := _gen.is_bank(x, z) or h < HighlandTerrainGenerator.SEA_LEVEL + 6.0
		if _rng.randf() > (0.30 + wet * 0.35 + (0.3 if near_water else 0.0)):
			continue
		var kind := Kind.SHRUB_BERRY if _rng.randf() < 0.35 else Kind.SHRUB_BARE
		_place(list, kind, x, z, h, _rng.randf_range(0.75, 1.45), 0.12)


func _scatter_ground_cover(list: Array, x0: float, z0: float, density: float) -> void:
	var attempts := int(round(150.0 * density))
	for a in attempts:
		var x := x0 + _rng.randf() * REGION_SIZE
		var z := z0 + _rng.randf() * REGION_SIZE
		var h := _gen.height_at(x, z)
		if h < HighlandTerrainGenerator.SEA_LEVEL + 1.0 or h > 250.0:
			continue
		if _gen.slope_at(x, z) > 0.36:
			continue
		var wet := _gen.moisture_at(x, z)
		if wet < 0.28:
			continue

		var roll := _rng.randf()
		var kind: int
		if roll < 0.34:
			kind = Kind.HERB
		elif roll < 0.46:
			kind = Kind.HERB_FLOWER
		else:
			# Flowers want flat, moist, open ground — not the forest floor.
			if _gen.is_bank(x, z):
				continue
			var palette: Array[Kind] = [
				Kind.FLOWER_W, Kind.FLOWER_Y, Kind.FLOWER_P, Kind.FLOWER_B, Kind.FLOWER_R,
			]
			kind = palette[_rng.randi_range(0, palette.size() - 1)]

		_place(list, kind, x, z, h, _rng.randf_range(0.8, 1.5), 0.05)


func _scatter_rocks(list: Array, x0: float, z0: float, density: float) -> void:
	var attempts := int(round(28.0 * density))
	for a in attempts:
		var x := x0 + _rng.randf() * REGION_SIZE
		var z := z0 + _rng.randf() * REGION_SIZE
		var h := _gen.height_at(x, z)
		if h < HighlandTerrainGenerator.SEA_LEVEL + 0.5:
			continue
		var slope := _gen.slope_at(x, z)
		if slope < 0.18 and _rng.randf() < 0.6:
			continue
		_place(list, Kind.ROCK, x, z, h, _rng.randf_range(0.55, 1.7), 0.28)


# --- grass -------------------------------------------------------------------

func update_focus(pos: Vector3) -> void:
	_focus = pos
	if _grass_meshes.is_empty():
		return
	if Vector2(pos.x - _grass_anchor.x, pos.z - _grass_anchor.z).length() < GRASS_REBUILD_DISTANCE:
		return
	_grass_anchor = pos
	_rebuild_grass()


func _rebuild_grass() -> void:
	var density := float(HighlandConfig.q("grass_density", 1.0))
	var radius := float(HighlandConfig.q("grass_radius", 52.0))
	var nodes := _grass_root.get_children()

	if density <= 0.001 or radius <= 1.0:
		for n in nodes:
			(n as MultiMeshInstance3D).multimesh.instance_count = 0
		return

	var target := int(round(2600.0 * density))
	var tall: Array[Transform3D] = []
	var short: Array[Transform3D] = []
	var tall_cd: Array[Color] = []
	var short_cd: Array[Color] = []

	for i in target:
		# Square-root radius keeps the ring evenly dense instead of clumped.
		var ang := _rng.randf() * TAU
		var r := sqrt(_rng.randf()) * radius
		var x := _focus.x + cos(ang) * r
		var z := _focus.z + sin(ang) * r
		var h := _gen.height_at(x, z)
		if h < HighlandTerrainGenerator.SEA_LEVEL + 0.6:
			continue
		if _gen.slope_at(x, z) > 0.45:
			continue
		if _gen.moisture_at(x, z) < 0.20:
			continue
		var xf := Transform3D(
			Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3.ONE * _rng.randf_range(0.7, 1.5)),
			Vector3(x, h - 0.05, z)
		)
		var cd := Color(_rng.randf(), _rng.randf(), _rng.randf(), 0.0)
		if _rng.randf() < 0.45:
			tall.append(xf)
			tall_cd.append(cd)
		else:
			short.append(xf)
			short_cd.append(cd)

	var groups := [[tall, tall_cd], [short, short_cd]]
	for gi in groups.size():
		if gi >= nodes.size():
			break
		var mmi := nodes[gi] as MultiMeshInstance3D
		var xf_list: Array = groups[gi][0]
		var cd_list: Array = groups[gi][1]
		var mm := mmi.multimesh
		mm.instance_count = xf_list.size()
		for i in xf_list.size():
			mm.set_instance_transform(i, xf_list[i])
		mmi.custom_aabb = AABB(
			Vector3(_focus.x - radius - 4.0, -60.0, _focus.z - radius - 4.0),
			Vector3(radius * 2.0 + 8.0, 420.0, radius * 2.0 + 8.0)
		)


func apply_quality() -> void:
	if _prop_root:
		for child in _prop_root.get_children():
			_prop_root.remove_child(child)
			child.queue_free()
	_scatter_all()
	_grass_anchor = Vector3(1e9, 0.0, 1e9)
	update_focus(_focus)


func set_animated(value: float) -> void:
	if _material:
		_material.set_shader_parameter("animated", value)
	if _grass_material:
		_grass_material.set_shader_parameter("animated", value)


## Total props placed, for the boot summary and the self-test.
func total_props() -> int:
	var n := 0
	for k in counts:
		n += int(counts[k])
	return n
