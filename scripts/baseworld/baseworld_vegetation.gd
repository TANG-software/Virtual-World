## BaseWorldVegetation — everything that grows in World E.
##
## Owner: agent-world-base.
##
## Seven species are scattered per 128 m chunk, each with its own biome rule:
##
##   grass    open ground, low, everywhere the sun reaches
##   flowers  meadows only: open ground away from the forest noise, low altitude
##   herbs    forest edges and clearings, a little steeper than flowers
##   shrubs   the transition band between meadow and forest
##   reeds    the wet margin: pond rims, river banks, the shore
##   trees    three species split by altitude and moisture — broadleaf low and warm,
##            birch mid and damp, conifer high and cold
##   boulders where nothing else would grow: steep ground and altitude
##
## Density comes from the quality preset, so Low draws trees and boulders only and
## Ultra fills the meadow. Every chunk is its own set of MultiMeshes with a distance
## range, so the renderer culls whole patches of forest at once.
class_name BaseWorldVegetation
extends Node3D

signal build_progress(fraction: float, label: String)

const CHUNK_SIZE := 128.0

## Species table. `tries` is the number of candidate positions sampled per chunk at
## density 1.0; `range_m` is how far away the patch is still drawn.
const SPECIES := {
	"grass": {"tries": 260.0, "range_m": 130.0, "shadow": false, "density": "grass_density"},
	"flower": {"tries": 480.0, "range_m": 105.0, "shadow": false, "density": "flower_density"},
	"herb": {"tries": 260.0, "range_m": 95.0, "shadow": false, "density": "herb_density"},
	"shrub": {"tries": 90.0, "range_m": 300.0, "shadow": true, "density": "shrub_density"},
	"reed": {"tries": 34.0, "range_m": 170.0, "shadow": false, "density": "reed_density"},
	"broadleaf": {"tries": 260.0, "range_m": 780.0, "shadow": true, "density": "tree_density"},
	"conifer": {"tries": 210.0, "range_m": 780.0, "shadow": true, "density": "tree_density"},
	"birch": {"tries": 140.0, "range_m": 720.0, "shadow": true, "density": "tree_density"},
	"boulder": {"tries": 30.0, "range_m": 520.0, "shadow": true, "density": "rock_density"},
}

var data: BaseWorldTerrainData
var _chunk_root: Node3D
var _meshes: Dictionary = {}          # species -> ArrayMesh
var _materials: Dictionary = {}       # species -> Material
var _forest_noise: FastNoiseLite
var _meadow_noise: FastNoiseLite
var _built := false
var _snow_line := 240.0
## The dense grass that follows the player (see baseworld_grass_ring.gd).
var grass_ring: BaseWorldGrassRing

## Placement self-check, filled while scattering and read by tools/baseworld_test.gd.
## MultiMesh buffers cannot be read back on a headless (dummy) renderer, so the plants
## verify their own footing here instead.
var last_scatter_stats := {
	"instances": 0, "off_ground": 0, "in_water": 0, "max_offset": 0.0,
}


func _ready() -> void:
	_chunk_root = Node3D.new()
	_chunk_root.name = "Chunks"
	add_child(_chunk_root)
	BaseWorldSettings.add_listener(self)


## Coroutine: yields every few chunks so the loading screen keeps animating.
func build_async(p_data: BaseWorldTerrainData) -> void:
	data = p_data
	_snow_line = clampf(data.max_height * 0.58, 150.0, 320.0)

	_forest_noise = FastNoiseLite.new()
	_forest_noise.seed = data.seed_value + 991
	_forest_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_forest_noise.frequency = 0.0042
	_forest_noise.fractal_octaves = 3

	_meadow_noise = FastNoiseLite.new()
	_meadow_noise.seed = data.seed_value + 1307
	_meadow_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_meadow_noise.frequency = 0.009
	_meadow_noise.fractal_octaves = 2

	_build_meshes()
	_build_materials()
	await _scatter_all()
	_build_grass_ring()
	_built = true


## Grass within walking distance is a dense ring around the player rather than part of
## the chunk scatter: a chunk holds a few hundred clumps, the ring holds 7000 in 55 m.
func _build_grass_ring() -> void:
	if grass_ring != null:
		grass_ring.queue_free()
	grass_ring = BaseWorldGrassRing.new()
	grass_ring.name = "GrassRing"
	add_child(grass_ring)
	grass_ring.setup(data, null, _meshes["grass"], _materials["grass"])


func set_player(p_player: Node3D) -> void:
	if grass_ring != null:
		grass_ring.setup(data, p_player, _meshes["grass"], _materials["grass"])
		grass_ring.set_density(_density("grass_density"))
		grass_ring.set_enabled(_density("grass_density") > 0.01)


# ------------------------------------------------------------------ assets

func _build_meshes() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = data.seed_value * 31 + 7
	_meshes["grass"] = BaseWorldFloraMeshes.grass_clump(rng)
	_meshes["flower"] = BaseWorldFloraMeshes.flower(rng)
	_meshes["herb"] = BaseWorldFloraMeshes.herb(rng)
	_meshes["shrub"] = BaseWorldFloraMeshes.shrub(rng)
	_meshes["reed"] = BaseWorldFloraMeshes.reed_clump(rng)
	_meshes["broadleaf"] = BaseWorldFloraMeshes.tree_broadleaf(rng)
	_meshes["conifer"] = BaseWorldFloraMeshes.tree_conifer(rng)
	_meshes["birch"] = BaseWorldFloraMeshes.tree_birch(rng)
	_meshes["boulder"] = BaseWorldFloraMeshes.boulder(rng)


func _plant_material(blade_height: float, wind: float, speed: float, translucency: float,
	roughness: float, sway: float) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/baseworld_foliage.gdshader")
	mat.set_shader_parameter("use_vertex_color", true)
	mat.set_shader_parameter("blade_height", blade_height)
	mat.set_shader_parameter("wind_strength", wind)
	mat.set_shader_parameter("wind_speed", speed)
	mat.set_shader_parameter("sway_scale", sway)
	mat.set_shader_parameter("translucency", translucency)
	mat.set_shader_parameter("roughness_value", roughness)
	mat.set_shader_parameter("backlight_color", Color(0.639, 0.729, 0.365))
	mat.set_shader_parameter("animated", BaseWorldSettings.animations_enabled)
	return mat


func _build_materials() -> void:
	_materials["grass"] = _plant_material(0.95, 0.34, 1.25, 0.55, 0.88, 0.60)
	_materials["flower"] = _plant_material(0.42, 0.30, 1.45, 0.75, 0.72, 0.70)
	_materials["herb"] = _plant_material(0.55, 0.26, 1.30, 0.65, 0.78, 0.62)
	_materials["shrub"] = _plant_material(1.30, 0.16, 0.85, 0.45, 0.86, 0.42)
	_materials["reed"] = _plant_material(1.90, 0.30, 1.10, 0.55, 0.80, 0.66)
	_materials["broadleaf"] = _plant_material(7.0, 0.11, 0.62, 0.32, 0.90, 0.30)
	_materials["conifer"] = _plant_material(8.5, 0.075, 0.50, 0.24, 0.92, 0.26)
	_materials["birch"] = _plant_material(6.6, 0.13, 0.68, 0.38, 0.88, 0.32)

	var rock := StandardMaterial3D.new()
	rock.albedo_color = Color(0.318, 0.302, 0.278)
	rock.roughness = 0.94
	rock.metallic = 0.0
	_materials["boulder"] = rock


# ------------------------------------------------------------------ scatter

func _scatter_all() -> void:
	for child in _chunk_root.get_children():
		_chunk_root.remove_child(child)
		child.queue_free()
	if data == null:
		return

	last_scatter_stats = {"instances": 0, "off_ground": 0, "in_water": 0, "max_offset": 0.0}
	var chunks := int(round(data.size / CHUNK_SIZE))
	var total := chunks * chunks
	var done := 0

	for cz in chunks:
		for cx in chunks:
			var rng := RandomNumberGenerator.new()
			rng.seed = data.seed_value * 131 + cx * 7919 + cz * 104729
			_scatter_chunk(cx, cz, rng)
			done += 1
			if done % 4 == 0:
				build_progress.emit(float(done) / float(total), "Planting the world")
				await get_tree().process_frame


func _density(key: String) -> float:
	return float(BaseWorldSettings.preset_value(key, 0.0))


func _scatter_chunk(cx: int, cz: int, rng: RandomNumberGenerator) -> void:
	var ox := -data.half + float(cx) * CHUNK_SIZE
	var oz := -data.half + float(cz) * CHUNK_SIZE
	var half_chunk := CHUNK_SIZE * 0.5

	# per chunk instance buffers, one per species
	var xforms: Dictionary = {}
	var customs: Dictionary = {}
	for id in SPECIES:
		xforms[id] = []
		customs[id] = []
	# a coarse occupancy grid keeps trunks and shrubs from growing inside each other
	var occupied := {}

	var sea := BaseWorldTerrainData.SEA_LEVEL

	# ---------------------------------------------------------------- grass
	var grass_density := _density(SPECIES["grass"]["density"])
	if grass_density > 0.01:
		var tries := int(SPECIES["grass"]["tries"] * grass_density)
		for i in tries:
			var wx := ox + rng.randf() * CHUNK_SIZE
			var wz := oz + rng.randf() * CHUNK_SIZE
			var h: float = data.height_at(wx, wz)
			if h < sea + 0.8 or h > _snow_line * 0.92:
				continue
			if data.slope_fast(wx, wz) > 0.38:
				continue
			if data.wetness_at(wx, wz) > 0.6:
				continue
			var scale_v := rng.randf_range(0.7, 1.6)
			_push(xforms, customs, "grass", wx, h - 0.04, wz, rng, scale_v, 0.0, 0.0)

	# ---------------------------------------------------------------- flowers
	var flower_density := _density(SPECIES["flower"]["density"])
	if flower_density > 0.01:
		var tries := int(SPECIES["flower"]["tries"] * flower_density)
		for i in tries:
			var wx := ox + rng.randf() * CHUNK_SIZE
			var wz := oz + rng.randf() * CHUNK_SIZE
			var h: float = data.height_at(wx, wz)
			if h < sea + 1.2 or h > _snow_line * 0.72:
				continue
			if data.slope_fast(wx, wz) > 0.30:
				continue
			if data.wetness_at(wx, wz) > 0.42:
				continue
			# meadows: open ground, and patchy so they grow in drifts
			var meadow: float = _meadow_noise.get_noise_2d(wx, wz)
			if meadow < -0.12:
				continue
			if _forest_noise.get_noise_2d(wx, wz) > 0.35:
				continue
			var scale_v := rng.randf_range(0.8, 1.5)
			_push(xforms, customs, "flower", wx, h - 0.02, wz, rng, scale_v, 0.0, 0.1)

	# ---------------------------------------------------------------- herbs
	var herb_density := _density(SPECIES["herb"]["density"])
	if herb_density > 0.01:
		var tries := int(SPECIES["herb"]["tries"] * herb_density)
		for i in tries:
			var wx := ox + rng.randf() * CHUNK_SIZE
			var wz := oz + rng.randf() * CHUNK_SIZE
			var h: float = data.height_at(wx, wz)
			if h < sea + 1.0 or h > _snow_line * 0.82:
				continue
			if data.slope_fast(wx, wz) > 0.40:
				continue
			if data.wetness_at(wx, wz) > 0.55:
				continue
			# clearings and forest edges
			var forest: float = _forest_noise.get_noise_2d(wx, wz)
			if forest < -0.45:
				continue
			var scale_v := rng.randf_range(0.75, 1.45)
			_push(xforms, customs, "herb", wx, h - 0.02, wz, rng, scale_v, 0.0, 0.15)

	# ---------------------------------------------------------------- shrubs
	var shrub_density := _density(SPECIES["shrub"]["density"])
	if shrub_density > 0.01:
		var tries := int(SPECIES["shrub"]["tries"] * shrub_density)
		for i in tries:
			var wx := ox + rng.randf() * CHUNK_SIZE
			var wz := oz + rng.randf() * CHUNK_SIZE
			var h: float = data.height_at(wx, wz)
			if h < sea + 1.5 or h > _snow_line * 0.80:
				continue
			if data.slope_fast(wx, wz) > 0.45:
				continue
			if data.wetness_at(wx, wz) > 0.5:
				continue
			var forest: float = _forest_noise.get_noise_2d(wx, wz)
			# thickest where meadow meets forest
			if forest < -0.30:
				continue
			var key := Vector2i(int((wx - ox) / 5.0), int((wz - oz) / 5.0))
			if occupied.has(key):
				continue
			occupied[key] = true
			var scale_v := rng.randf_range(0.7, 1.45)
			_push(xforms, customs, "shrub", wx, h - 0.08, wz, rng, scale_v, 0.0, 0.35)

	# ---------------------------------------------------------------- reeds
	var reed_density := _density(SPECIES["reed"]["density"])
	if reed_density > 0.01:
		var tries := int(SPECIES["reed"]["tries"] * reed_density)
		for i in tries:
			var wx := ox + rng.randf() * CHUNK_SIZE
			var wz := oz + rng.randf() * CHUNK_SIZE
			var h: float = data.height_at(wx, wz)
			# the wet margin: just above a pond, a river or the sea
			var margin := _water_margin(wx, wz, h)
			if margin <= 0.0:
				continue
			if data.slope_fast(wx, wz) > 0.35:
				continue
			var scale_v := rng.randf_range(0.75, 1.4)
			_push(xforms, customs, "reed", wx, h - 0.05, wz, rng, scale_v, 0.0, 0.2)

	# ---------------------------------------------------------------- trees
	var tree_density := _density("tree_density")
	if tree_density > 0.01:
		for id in ["broadleaf", "conifer", "birch"]:
			var tries := int(float(SPECIES[id]["tries"]) * tree_density)
			for i in tries:
				var wx := ox + rng.randf() * CHUNK_SIZE
				var wz := oz + rng.randf() * CHUNK_SIZE
				var h: float = data.height_at(wx, wz)
				if h < sea + 2.0 or h > _snow_line * 0.80:
					continue
				if data.slope_fast(wx, wz) > 0.34:
					continue
				if data.wetness_at(wx, wz) > 0.38:
					continue
				if data.water_level_at(wx, wz) > -INF:
					continue
				if not _species_fits(id, wx, wz, h):
					continue
				# one trunk per 6 m cell
				var key := Vector2i(int((wx - ox) / 6.0), int((wz - oz) / 6.0))
				if occupied.has(key):
					continue
				occupied[key] = true
				var scale_v := rng.randf_range(0.72, 1.30)
				_push(xforms, customs, id, wx, h - 0.12, wz, rng, scale_v, 0.0, 0.85)

	# ---------------------------------------------------------------- boulders
	var rock_density := _density("rock_density")
	if rock_density > 0.01:
		var tries := int(SPECIES["boulder"]["tries"] * rock_density)
		for i in tries:
			var wx := ox + rng.randf() * CHUNK_SIZE
			var wz := oz + rng.randf() * CHUNK_SIZE
			var h: float = data.height_at(wx, wz)
			if h < sea + 0.4:
				continue
			if data.water_level_at(wx, wz) > -INF:
				continue
			var slope: float = data.slope_fast(wx, wz)
			if slope < 0.16 and rng.randf() > 0.2:
				continue
			var scale_v := rng.randf_range(0.35, 1.6)
			_push(xforms, customs, "boulder", wx, h - 0.18, wz, rng, scale_v, 0.0, 1.0)

	# ---------------------------------------------------------------- emit meshes
	for id in SPECIES:
		var list: Array = xforms[id]
		if list.is_empty():
			continue
		var info: Dictionary = SPECIES[id]
		_add_multimesh(
			"%s_%d_%d" % [id, cx, cz], id, list, customs[id],
			float(info["range_m"]), bool(info["shadow"])
		)


## How far above the nearest water surface this point sits, or -1 when it is dry land
## too far from anything wet. Used to keep reeds on the margin.
func _water_margin(wx: float, wz: float, h: float) -> float:
	var standing: float = data.water_level_at(wx, wz)
	if standing > -INF:
		return -1.0                      # in the water itself
	# near a pond or the shore?
	for pond in data.ponds:
		var c: Vector3 = pond["centre"]
		var r: float = pond["radius"]
		var d := Vector2(wx - c.x, wz - c.z).length()
		if d < r + 6.0:
			return maxf(h - float(pond["water_y"]), 0.0) + 0.1
	if h < BaseWorldTerrainData.SEA_LEVEL + 3.0:
		return h - BaseWorldTerrainData.SEA_LEVEL + 0.1
	# river bank
	if data.wetness_at(wx, wz) > 0.34:
		return 0.5
	return -1.0


## Which tree grows here: broadleaf low and warm, birch mid and damp, conifer high.
func _species_fits(id: String, wx: float, wz: float, h: float) -> bool:
	var forest: float = _forest_noise.get_noise_2d(wx, wz)
	var wet: float = data.wetness_at(wx, wz)
	var altitude_t := clampf(h / maxf(1.0, _snow_line), 0.0, 1.0)

	match id:
		"broadleaf":
			if altitude_t > 0.62:
				return false
			if forest < -0.22:
				return false
			return rng_ok(wx, wz, 0.92)
		"birch":
			if altitude_t < 0.20 or altitude_t > 0.78:
				return false
			if forest < -0.02:
				return false
			if wet > 0.30:
				return false
			return rng_ok(wx, wz, 0.95)
		"conifer":
			if altitude_t < 0.35:
				return false
			if forest < -0.15:
				return false
			return rng_ok(wx, wz, 0.95)
	return true


## Deterministic pseudo random gate so the same spot always gets the same answer.
func rng_ok(wx: float, wz: float, threshold: float) -> bool:
	var v: float = absf(sin(wx * 12.9898 + wz * 78.233) * 43758.5453)
	return fmod(v, 1.0) < threshold


func _push(
	xforms: Dictionary, customs: Dictionary, id: String,
	wx: float, wy: float, wz: float, rng: RandomNumberGenerator,
	scale_v: float, tilt: float, stiffness: float
) -> void:
	var yaw := rng.randf() * TAU
	var basis := Basis(Vector3.UP, yaw)
	if tilt > 0.0:
		basis = basis.rotated(Vector3.RIGHT, rng.randf_range(-tilt, tilt))
		basis = basis.rotated(Vector3.FORWARD, rng.randf_range(-tilt, tilt))
	basis = basis.scaled(Vector3(
		scale_v * rng.randf_range(0.9, 1.1),
		scale_v * rng.randf_range(0.9, 1.15),
		scale_v * rng.randf_range(0.9, 1.1)
	))
	(xforms[id] as Array).append(Transform3D(basis, Vector3(wx, wy, wz)))
	(customs[id] as Array).append(Color(rng.randf(), scale_v, rng.randf(), stiffness))

	# self-check: the plant must stand on the ground and out of the water
	var ground: float = data.height_at(wx, wz)
	var offset: float = absf(wy - ground)
	last_scatter_stats["instances"] = int(last_scatter_stats["instances"]) + 1
	last_scatter_stats["max_offset"] = maxf(float(last_scatter_stats["max_offset"]), offset)
	if offset > 0.5:
		last_scatter_stats["off_ground"] = int(last_scatter_stats["off_ground"]) + 1
	if data.water_level_at(wx, wz) > -INF:
		last_scatter_stats["in_water"] = int(last_scatter_stats["in_water"]) + 1


func _add_multimesh(
	node_name: String, id: String, xforms: Array, customs: Array,
	view_distance: float, cast_shadow: bool
) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = _meshes[id]
	mm.instance_count = xforms.size()
	for i in xforms.size():
		mm.set_instance_transform(i, xforms[i])
		mm.set_instance_custom_data(i, customs[i])

	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.material_override = _materials[id]
	mmi.cast_shadow = (
		GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadow
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	)
	mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	mmi.visibility_range_end = view_distance
	mmi.visibility_range_end_margin = view_distance * 0.18
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	_chunk_root.add_child(mmi)


# ------------------------------------------------------------------ settings

func on_baseworld_settings(kind: String) -> void:
	match kind:
		"quality":
			if _built:
				_scatter_all()
			_refresh_grass_ring()
			_refresh_animation_flag()
		"animations":
			_refresh_animation_flag()


func _refresh_grass_ring() -> void:
	if grass_ring != null:
		grass_ring.set_density(_density("grass_density"))
		grass_ring.set_enabled(_density("grass_density") > 0.01)


func _refresh_animation_flag() -> void:
	for id in _materials:
		var mat: Material = _materials[id]
		if mat is ShaderMaterial:
			(mat as ShaderMaterial).set_shader_parameter("animated", BaseWorldSettings.animations_enabled)
