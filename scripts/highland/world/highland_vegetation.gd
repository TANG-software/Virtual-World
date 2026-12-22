class_name HighlandVegetation
extends Node3D
## Scatters trees, bushes and rocks over the terrain, plus grass near the player.
##
## OWNER: pillar 1 (World / Terrain).
##
## Two different problems, two different answers:
##
## * **Trees** are permanent. They are bucketed into 1 km regions so each region
##   is its own MultiMeshInstance3D and gets frustum-culled as a unit. 16
##   regions × 5 prop types is 80 draw calls for a whole forest, which is the
##   difference between 30 fps and 90 fps on a phone.
## * **Grass** is only worth drawing where you can see individual blades. It is
##   a single MultiMesh that is rebuilt around the player when they walk 45 m,
##   so a 2 km forest costs the same as a 60 m clearing.
##
## Density comes from `HighlandConfig` and nothing is placed on slopes you could
## not stand on, in water, or inside a river channel.

const REGION_SIZE := 1024.0
const GRASS_REBUILD_DISTANCE := 45.0

enum Prop { CONIFER_A, CONIFER_B, BROADLEAF, BUSH, ROCK }

var _gen: HighlandTerrainGenerator
var _material: ShaderMaterial
var _prop_root: Node3D
var _grass: MultiMeshInstance3D
var _grass_mesh: ArrayMesh
var _grass_anchor := Vector3(1e9, 0.0, 1e9)
var _focus := Vector3.ZERO
var _rng := RandomNumberGenerator.new()


func build(gen: HighlandTerrainGenerator, material: ShaderMaterial) -> void:
	_gen = gen
	_material = material
	_rng.seed = HighlandTerrainGenerator.WORLD_SEED + 777

	for child in get_children():
		child.queue_free()

	_prop_root = Node3D.new()
	_prop_root.name = "Props"
	add_child(_prop_root)

	_scatter_props()
	_build_grass_mesh()


# --- permanent props ---------------------------------------------------------

func _scatter_props() -> void:
	var density := float(HighlandConfig.q("vegetation_density", 1.0))
	if density <= 0.001:
		return

	var meshes: Array[ArrayMesh] = [
		HighlandPropFactory.conifer(_rng, 0),
		HighlandPropFactory.conifer(_rng, 1),
		HighlandPropFactory.broadleaf(_rng),
		HighlandPropFactory.bush(_rng),
		HighlandPropFactory.rock(_rng),
	]

	var half := HighlandTerrainGenerator.HALF_WORLD
	var regions := int(ceil(HighlandTerrainGenerator.WORLD_SIZE / REGION_SIZE))
	# buckets[region_index][prop] -> Array[Transform3D]
	var buckets: Dictionary = {}

	for ry in regions:
		for rx in regions:
			var rx0 := -half + float(rx) * REGION_SIZE
			var rz0 := -half + float(ry) * REGION_SIZE
			var list: Array = [[], [], [], [], []]

			var attempts := int(round(210.0 * density))
			for a in attempts:
				var x := rx0 + _rng.randf() * REGION_SIZE
				var z := rz0 + _rng.randf() * REGION_SIZE
				var h := _gen.height_at(x, z)
				if h < HighlandTerrainGenerator.SEA_LEVEL + 2.0 or h > 330.0:
					continue
				var slope := _gen.slope_at(x, z)
				if slope > 0.40:
					continue
				if _gen.is_bank(x, z):
					continue

				var wet := _gen.moisture_at(x, z)
				var roll := _rng.randf()

				# Thinning with altitude, and thinner still on dry ground.
				var altitude_fade := 1.0 - smoothstep(180.0, 330.0, h)
				if roll > (0.30 + wet * 0.55) * altitude_fade:
					continue

				var type := Prop.BROADLEAF
				if h > 150.0 or (h > 90.0 and wet < 0.45):
					type = Prop.CONIFER_A if _rng.randf() < 0.6 else Prop.CONIFER_B
				elif h > 60.0:
					type = Prop.CONIFER_A if _rng.randf() < 0.35 else Prop.BROADLEAF
				elif wet < 0.30 and _rng.randf() < 0.4:
					type = Prop.BUSH

				var s := _rng.randf_range(0.78, 1.28)
				var xf := Transform3D(
					Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3.ONE * s),
					Vector3(x, h - 0.15, z)
				)
				list[type].append(xf)

			# Rocks: prefer steep, high, open ground.
			var rock_attempts := int(round(26.0 * density))
			for a in rock_attempts:
				var x := rx0 + _rng.randf() * REGION_SIZE
				var z := rz0 + _rng.randf() * REGION_SIZE
				var h := _gen.height_at(x, z)
				if h < HighlandTerrainGenerator.SEA_LEVEL + 0.5:
					continue
				var slope := _gen.slope_at(x, z)
				if slope < 0.18 and _rng.randf() < 0.55:
					continue
				var s := _rng.randf_range(0.6, 1.7)
				var xf := Transform3D(
					Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3.ONE * s),
					Vector3(x, h - 0.25, z)
				)
				list[Prop.ROCK].append(xf)

			buckets[Vector2i(rx, ry)] = list

	# One MultiMeshInstance3D per (region, prop type) that has instances.
	for key in buckets:
		var list: Array = buckets[key]
		var region: Vector2i = key
		for prop in list.size():
			var transforms: Array = list[prop]
			if transforms.is_empty():
				continue
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_custom_data = true
			mm.mesh = meshes[prop]
			mm.instance_count = transforms.size()
			for i in transforms.size():
				mm.set_instance_transform(i, transforms[i])
				mm.set_instance_custom_data(
					i,
					Color(_rng.randf(), _rng.randf(), _rng.randf(), 0.0)
				)

			var mmi := MultiMeshInstance3D.new()
			mmi.name = "Props_%d_%d_%d" % [region.x, region.y, prop]
			mmi.multimesh = mm
			mmi.material_override = _material
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if prop != Prop.BUSH else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
			_prop_root.add_child(mmi)


# --- grass -------------------------------------------------------------------

func _build_grass_mesh() -> void:
	_grass_mesh = HighlandPropFactory.grass_tuft(_rng)
	_grass = MultiMeshInstance3D.new()
	_grass.name = "Grass"
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = _grass_mesh
	mm.instance_count = 0
	_grass.multimesh = mm
	_grass.material_override = _material
	_grass.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_grass.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(_grass)


## Called by HighlandTerrainWorld as the player moves. Rebuilds grass when they have
## walked far enough that the old patch would be behind them.
func update_focus(pos: Vector3) -> void:
	_focus = pos
	if _grass == null:
		return
	if Vector2(pos.x - _grass_anchor.x, pos.z - _grass_anchor.z).length() < GRASS_REBUILD_DISTANCE:
		return
	_grass_anchor = pos
	_rebuild_grass()


func _rebuild_grass() -> void:
	var density := float(HighlandConfig.q("grass_density", 1.0))
	var radius := float(HighlandConfig.q("grass_radius", 52.0))
	if density <= 0.001 or radius <= 1.0:
		_grass.multimesh.instance_count = 0
		return

	var target := int(round(2400.0 * density))
	var xforms: Array[Transform3D] = []
	var customs: Array[Color] = []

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
		if _gen.moisture_at(x, z) < 0.22:
			continue
		var s := _rng.randf_range(0.7, 1.5)
		xforms.append(Transform3D(
			Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3.ONE * s),
			Vector3(x, h - 0.05, z)
		))
		customs.append(Color(_rng.randf(), _rng.randf(), _rng.randf(), 0.0))

	var mm := _grass.multimesh
	mm.instance_count = xforms.size()
	for i in xforms.size():
		mm.set_instance_transform(i, xforms[i])
		mm.set_instance_custom_data(i, customs[i])

	_grass.custom_aabb = AABB(
		Vector3(_focus.x - radius - 4.0, -60.0, _focus.z - radius - 4.0),
		Vector3(radius * 2.0 + 8.0, 400.0, radius * 2.0 + 8.0)
	)


## Rebuild from scratch after a quality change (density is a tier value).
## The old batches are cleared first, or every menu visit would stack another
## forest on top of the last one.
func apply_quality() -> void:
	if _prop_root:
		for child in _prop_root.get_children():
			_prop_root.remove_child(child)
			child.queue_free()
	_scatter_props()
	_grass_anchor = Vector3(1e9, 0.0, 1e9)
	update_focus(_focus)


func set_animated(value: float) -> void:
	if _material:
		_material.set_shader_parameter("animated", value)
