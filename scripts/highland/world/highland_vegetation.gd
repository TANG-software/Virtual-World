class_name HighlandVegetation
extends Node3D
## Paints the island: canopy, ferns, shrubs, herbs, flowers, dead wood, rocks.
##
## OWNER: pillar 1 (World / Terrain).
##
## Matching the reference photographs is a *distribution* problem before it is a
## mesh problem. Three things do the work:
##
##  1. **A forest field.** `HighlandTerrainGenerator.forest_at()` is a
##     low-frequency noise, so trees arrive in stands with clearings between
##     them. Uniform scatter reads as a park; stands read as a forest.
##  2. **A closed canopy.** Density inside a stand is high enough that crowns
##     touch. Outside a stand there are almost no trees at all, which is what
##     makes the stands legible.
##  3. **A layered floor.** Ferns under the canopy, grass on the banks, herbs and
##     flowers only in the light, logs and mossy boulders throughout. Real ground
##     is never one thing.
##
## Props are bucketed into 512 m regions so each batch is frustum-culled as a
## unit *and* so whole regions can be switched off past the view distance — the
## single biggest saving on a phone.

const REGION_SIZE := 512.0
const GRASS_REBUILD_DISTANCE := 45.0

enum Kind {
	CONIFER_A, CONIFER_B, BROADLEAF_A, BROADLEAF_B, BIRCH, DEAD,
	FERN_LARGE, FERN_SMALL, SHRUB_BARE, SHRUB_BERRY,
	HERB, HERB_FLOWER, FLOWER_W, FLOWER_Y, FLOWER_P, FLOWER_B, FLOWER_R,
	LOG, ROCK,
	COUNT,
}

## Kinds tall enough to cast a shadow worth paying for.
const SHADOW_CASTERS := [
	Kind.CONIFER_A, Kind.CONIFER_B, Kind.BROADLEAF_A, Kind.BROADLEAF_B,
	Kind.BIRCH, Kind.DEAD, Kind.LOG, Kind.ROCK,
]

var _gen: HighlandTerrainGenerator
var _material: ShaderMaterial
var _grass_material: ShaderMaterial
var _prop_root: Node3D
var _grass_root: Node3D
var _grass_meshes: Array[ArrayMesh] = []
var _regions: Array[MultiMeshInstance3D] = []
var _grass_anchor := Vector3(1e9, 0.0, 1e9)
var _focus := Vector3.ZERO
var _rng := RandomNumberGenerator.new()

var _near_root: Node3D
var _near: Array[MultiMeshInstance3D] = []
var _near_anchor := Vector3(1e9, 0.0, 1e9)
var _near_meshes: Array[ArrayMesh] = []

var counts: Dictionary = {}
var region_trees: Dictionary = {}

const TREE_KINDS := [Kind.CONIFER_A, Kind.CONIFER_B, Kind.BROADLEAF_A, Kind.BROADLEAF_B, Kind.BIRCH]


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
	_build_near()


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
	m[Kind.FERN_LARGE] = HighlandPropFactory.fern(_rng, true)
	m[Kind.FERN_SMALL] = HighlandPropFactory.fern(_rng, false)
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
	m[Kind.LOG] = HighlandPropFactory.fallen_log(_rng)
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
	region_trees.clear()
	_regions.clear()
	if density <= 0.001:
		return

	var meshes := _build_meshes()
	var half := HighlandTerrainGenerator.HALF_WORLD
	var regions := int(ceil(HighlandTerrainGenerator.WORLD_SIZE / REGION_SIZE))

	for ry in regions:
		for rx in regions:
			var x0 := -half + float(rx) * REGION_SIZE
			var z0 := -half + float(ry) * REGION_SIZE
			var list: Array = []
			list.resize(Kind.COUNT)
			for i in Kind.COUNT:
				list[i] = []

			_scatter_trees(list, x0, z0, density)
			_scatter_ferns(list, x0, z0, density)
			_scatter_shrubs(list, x0, z0, density)
			_scatter_ground_cover(list, x0, z0, density)
			_scatter_deadwood(list, x0, z0, density)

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
				mmi.name = "Props_%d_%d_%d" % [rx, ry, kind]
				mmi.multimesh = mm
				mmi.material_override = _material
				mmi.cast_shadow = (
					GeometryInstance3D.SHADOW_CASTING_SETTING_ON
					if SHADOW_CASTERS.has(kind)
					else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				)
				mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
				# Culling is done per region in update_focus, by distance.
				mmi.set_meta("region_center", Vector3(x0 + REGION_SIZE * 0.5, 0.0, z0 + REGION_SIZE * 0.5))
				_prop_root.add_child(mmi)
				_regions.append(mmi)
				counts[kind] = counts.get(kind, 0) + transforms.size()
				if TREE_KINDS.has(kind):
					var key := Vector2i(rx, ry)
					region_trees[key] = region_trees.get(key, 0) + transforms.size()


## How many props of a kind sit within `radius` of a point. Used by the boot
## summary and the self-test to prove the forest is where the player is.
func count_near(kind: int, pos: Vector3, radius: float) -> int:
	var n := 0
	var r2 := radius * radius
	for mmi in _regions:
		if not is_instance_valid(mmi) or mmi.multimesh == null:
			continue
		if not String(mmi.name).ends_with("_%d" % kind):
			continue
		var mm := mmi.multimesh
		for i in mm.instance_count:
			var o := mm.get_instance_transform(i).origin
			var dx := o.x - pos.x
			var dz := o.z - pos.z
			if dx * dx + dz * dz <= r2:
				n += 1
	return n


func _place(list: Array, kind: int, x: float, z: float, h: float, scale: float, sink: float) -> void:
	list[kind].append(Transform3D(
		Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3.ONE * scale),
		Vector3(x, h - sink, z)
	))


## How strongly woodland claims this spot, 0..1.
func _canopy_density(x: float, z: float) -> float:
	var f := _gen.forest_at(x, z)
	# A hard-ish shoulder: stands are stands, not a gradient.
	return smoothstep(0.34, 0.60, f)


## Trees are placed on a jittered grid, not by rejection sampling.
##
## Uniform random attempts waste most of their budget on water and on slopes
## nothing can grow on — half this island is sea and a lot of the rest is cliff —
## which is why the first version produced 190 trees per km² and read as a park.
## A grid visits every place a tree *could* stand, so the density that comes out
## is the density the land can actually carry: about 1,500–2,000 per km² inside
## a stand, which is a closed canopy.
func _scatter_trees(list: Array, x0: float, z0: float, density: float) -> void:
	var spacing := 10.0
	var jitter := spacing * 0.45
	var steps := int(REGION_SIZE / spacing)
	for gz in steps:
		for gx in steps:
			var x := x0 + (float(gx) + 0.5) * spacing + _rng.randf_range(-jitter, jitter)
			var z := z0 + (float(gz) + 0.5) * spacing + _rng.randf_range(-jitter, jitter)

			var h := _gen.height_at(x, z)
			if h < HighlandTerrainGenerator.SEA_LEVEL + 2.5 or h > 330.0:
				continue
			if _gen.slope_at(x, z) > 0.42:
				continue
			if _gen.is_bank(x, z) or _gen.is_gravel(x, z):
				continue

			var wet := _gen.moisture_at(x, z)
			var stand := _canopy_density(x, z)
			var altitude_fade := 1.0 - smoothstep(200.0, 330.0, h)
			var accept := (0.04 + stand * 0.94) * (0.50 + wet * 0.50) * altitude_fade * density
			if _rng.randf() > accept:
				continue

			var kind := Kind.CONIFER_A
			var roll := _rng.randf()
			if h > 230.0:
				kind = Kind.CONIFER_A if roll < 0.8 else Kind.CONIFER_B
			elif h > 150.0:
				kind = Kind.CONIFER_A if roll < 0.55 else (Kind.CONIFER_B if roll < 0.82 else Kind.BROADLEAF_A)
			elif h > 70.0:
				kind = Kind.CONIFER_A if roll < 0.36 else (Kind.BROADLEAF_A if roll < 0.62 else
					(Kind.BIRCH if roll < 0.84 else Kind.BROADLEAF_B))
			else:
				if wet > 0.58:
					kind = Kind.BIRCH if roll < 0.42 else (Kind.BROADLEAF_A if roll < 0.72 else Kind.CONIFER_B)
				elif roll < 0.34:
					kind = Kind.BROADLEAF_A
				elif roll < 0.58:
					kind = Kind.BIRCH
				elif roll < 0.72:
					kind = Kind.BROADLEAF_B
				elif roll < 0.80:
					kind = Kind.DEAD
				else:
					kind = Kind.CONIFER_B

			_place(list, kind, x, z, h, _rng.randf_range(0.80, 1.25), 0.15)


func _scatter_ferns(list: Array, x0: float, z0: float, density: float) -> void:
	var attempts := int(round(900.0 * density))
	for a in attempts:
		var x := x0 + _rng.randf() * REGION_SIZE
		var z := z0 + _rng.randf() * REGION_SIZE
		var h := _gen.height_at(x, z)
		if h < HighlandTerrainGenerator.SEA_LEVEL + 1.5 or h > 280.0:
			continue
		if _gen.slope_at(x, z) > 0.46:
			continue
		# Ferns want shade and damp: dense under the canopy, gone in the open.
		var shade := _canopy_density(x, z)
		var wet := _gen.moisture_at(x, z)
		if _rng.randf() > (0.12 + shade * 0.75) * (0.4 + wet * 0.6):
			continue
		var kind := Kind.FERN_LARGE if _rng.randf() < 0.55 else Kind.FERN_SMALL
		_place(list, kind, x, z, h, _rng.randf_range(0.8, 1.5), 0.02)


func _scatter_shrubs(list: Array, x0: float, z0: float, density: float) -> void:
	var attempts := int(round(170.0 * density))
	for a in attempts:
		var x := x0 + _rng.randf() * REGION_SIZE
		var z := z0 + _rng.randf() * REGION_SIZE
		var h := _gen.height_at(x, z)
		if h < HighlandTerrainGenerator.SEA_LEVEL + 1.5 or h > 260.0:
			continue
		if _gen.slope_at(x, z) > 0.48:
			continue
		var wet := _gen.moisture_at(x, z)
		var near_water := _gen.is_bank(x, z) or h < HighlandTerrainGenerator.SEA_LEVEL + 6.0
		# Shrubs live at the edge: the bank, and the seam between stand and clearing.
		var edge := 1.0 - absf(_gen.forest_at(x, z) - 0.55) * 3.0
		if _rng.randf() > clampf(0.10 + wet * 0.28 + edge * 0.45 + (0.35 if near_water else 0.0), 0.0, 1.0):
			continue
		var kind := Kind.SHRUB_BERRY if _rng.randf() < 0.38 else Kind.SHRUB_BARE
		_place(list, kind, x, z, h, _rng.randf_range(0.75, 1.45), 0.12)


func _scatter_ground_cover(list: Array, x0: float, z0: float, density: float) -> void:
	var attempts := int(round(190.0 * density))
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
		# Flowers need light, so they thin out under a closed canopy.
		var open := 1.0 - _canopy_density(x, z) * 0.85

		var roll := _rng.randf()
		var kind: int
		if roll < 0.34:
			kind = Kind.HERB
		elif roll < 0.48:
			kind = Kind.HERB_FLOWER
		else:
			if _gen.is_bank(x, z) or _gen.is_gravel(x, z):
				continue
			if _rng.randf() > open:
				continue
			var palette: Array[Kind] = [
				Kind.FLOWER_W, Kind.FLOWER_Y, Kind.FLOWER_P, Kind.FLOWER_B, Kind.FLOWER_R,
			]
			kind = palette[_rng.randi_range(0, palette.size() - 1)]

		_place(list, kind, x, z, h, _rng.randf_range(0.8, 1.5), 0.05)


func _scatter_deadwood(list: Array, x0: float, z0: float, density: float) -> void:
	# Fallen logs: a handful per region, mostly in the stands.
	var logs := int(round(14.0 * density))
	for a in logs:
		var x := x0 + _rng.randf() * REGION_SIZE
		var z := z0 + _rng.randf() * REGION_SIZE
		var h := _gen.height_at(x, z)
		if h < HighlandTerrainGenerator.SEA_LEVEL + 1.5:
			continue
		if _gen.slope_at(x, z) > 0.34:
			continue
		if _rng.randf() > 0.25 + _canopy_density(x, z) * 0.7:
			continue
		_place(list, Kind.LOG, x, z, h, _rng.randf_range(0.8, 1.3), 0.05)

	var rocks := int(round(34.0 * density))
	for a in rocks:
		var x := x0 + _rng.randf() * REGION_SIZE
		var z := z0 + _rng.randf() * REGION_SIZE
		var h := _gen.height_at(x, z)
		if h < HighlandTerrainGenerator.SEA_LEVEL + 0.5:
			continue
		var slope := _gen.slope_at(x, z)
		if slope < 0.18 and _rng.randf() < 0.55:
			continue
		_place(list, Kind.ROCK, x, z, h, _rng.randf_range(0.5, 1.7), 0.28)


# --- the forest you are standing in -----------------------------------------
#
# A static scatter over 16 km² can never match a real forest: at the ~4,000 trees
# per km² a photograph shows, the island would need 60,000+ trees, and every one
# of them would be resident even though a 100 m view distance means you can only
# ever see about 1% of them.
#
# So the dense layer follows the player. Within ~80 m the trees are placed on a
# 6.5 m grid — a closed canopy, the way the reference looks — and it is rebuilt
# when you have walked far enough that the ring is no longer centred on you.
# The static scatter still supplies everything beyond that, so the horizon stays
# populated and the rebuild is cheap (~600 placements, a few milliseconds).

const NEAR_RADIUS := 80.0
const NEAR_SPACING := 9.0
const NEAR_MOVE := 18.0

func _build_near() -> void:
	_near_root = Node3D.new()
	_near_root.name = "NearForest"
	add_child(_near_root)
	_near_meshes = [
		HighlandPropFactory.conifer(_rng, 0),
		HighlandPropFactory.broadleaf(_rng, 0),
		HighlandPropFactory.birch(_rng),
		HighlandPropFactory.fern(_rng, true),
		HighlandPropFactory.shrub(_rng, true),
	]
	for mesh in _near_meshes:
		var mmi := MultiMeshInstance3D.new()
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = false
		mm.mesh = mesh
		mm.instance_count = 0
		mmi.multimesh = mm
		mmi.material_override = _material
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		_near_root.add_child(mmi)
		_near.append(mmi)


func _rebuild_near() -> void:
	if _near.is_empty():
		return
	var buckets: Array = [[], [], [], [], []]
	var half := int(ceil(NEAR_RADIUS / NEAR_SPACING))
	var r2 := NEAR_RADIUS * NEAR_RADIUS

	for gz in range(-half, half + 1):
		for gx in range(-half, half + 1):
			var off := Vector2(float(gx), float(gz)) * NEAR_SPACING
			if off.length_squared() > r2:
				continue
			var x := _focus.x + off.x + _rng.randf_range(-2.0, 2.0)
			var z := _focus.z + off.y + _rng.randf_range(-2.0, 2.0)

			var h := _gen.height_at(x, z)
			if h < HighlandTerrainGenerator.SEA_LEVEL + 2.0:
				continue
			if _gen.slope_at(x, z) > 0.44:
				continue
			if _gen.is_bank(x, z) or _gen.is_gravel(x, z):
				continue

			var stand := _canopy_density(x, z)
			var wet := _gen.moisture_at(x, z)
			var roll := _rng.randf()

			if roll < (0.05 + stand * 0.92):
				var kind := 0
				if h > 150.0:
					kind = 0 if _rng.randf() < 0.7 else 2
				elif wet > 0.55:
					kind = 2 if _rng.randf() < 0.45 else 1
				else:
					kind = 0 if _rng.randf() < 0.45 else 1
				buckets[kind].append(Transform3D(
					Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3.ONE * _rng.randf_range(0.8, 1.25)),
					Vector3(x, h - 0.15, z)))
			elif roll < 0.10 + stand * 0.98:
				buckets[3].append(Transform3D(
					Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3.ONE * _rng.randf_range(0.8, 1.5)),
					Vector3(x, h - 0.02, z)))
			elif roll < 0.14 + stand * 1.0:
				buckets[4].append(Transform3D(
					Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3.ONE * _rng.randf_range(0.7, 1.3)),
					Vector3(x, h - 0.10, z)))

	for i in _near.size():
		var mm := _near[i].multimesh
		var list: Array = buckets[i]
		mm.instance_count = list.size()
		for j in list.size():
			mm.set_instance_transform(j, list[j])


# --- distance culling --------------------------------------------------------

## Called as the player moves. Everything beyond the view distance is switched
## off wholesale: on a phone that is the difference between drawing one stand of
## trees and drawing the whole island.
func update_focus(pos: Vector3) -> void:
	_focus = pos

	# The dense near-field layer follows the player.
	if Vector2(pos.x - _near_anchor.x, pos.z - _near_anchor.z).length() > NEAR_MOVE:
		_near_anchor = pos
		_rebuild_near()

	var view := float(HighlandConfig.q("view_distance", 100.0))
	var limit := view + REGION_SIZE * 0.75
	for mmi in _regions:
		if not is_instance_valid(mmi):
			continue
		var c: Vector3 = mmi.get_meta("region_center", Vector3.ZERO)
		mmi.visible = Vector2(c.x - pos.x, c.z - pos.z).length() <= limit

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

	for i in target:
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
		if _rng.randf() < 0.45:
			tall.append(xf)
		else:
			short.append(xf)

	var groups := [tall, short]
	for gi in groups.size():
		if gi >= nodes.size():
			break
		var mmi := nodes[gi] as MultiMeshInstance3D
		var xf_list: Array = groups[gi]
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


## The middle of the most heavily wooded region, snapped to walkable ground.
## Spawning in a clearing makes a forest world open on an empty field, so the
## spawn follows the trees rather than the other way round.
## Where the forest is thickest and the ground is walkable. The player should
## open their eyes inside a stand, not on a bald hill with trees on the horizon.
func best_spawn(gen: HighlandTerrainGenerator) -> Vector3:
	var best := Vector3(INF, 0.0, 0.0)
	var best_score := -INF
	var lim := HighlandTerrainGenerator.HALF_WORLD - 96.0
	var step := 28.0
	var x := -lim
	while x < lim:
		var z := -lim
		while z < lim:
			var h := gen.height_at(x, z)
			if h > 8.0 and h < 150.0 and gen.slope_at(x, z) < 0.20 \
					and not gen.is_bank(x, z) and not gen.is_gravel(x, z):
				var f := gen.forest_at(x, z)
				var centre := 1.0 - Vector2(x, z).length() / HighlandTerrainGenerator.HALF_WORLD
				var score := f * 4.0 + centre * 0.7
				if score > best_score:
					best_score = score
					best = Vector3(x, h, z)
			z += step
		x += step
	return best


func total_props() -> int:
	var n := 0
	for k in counts:
		n += int(counts[k])
	return n
