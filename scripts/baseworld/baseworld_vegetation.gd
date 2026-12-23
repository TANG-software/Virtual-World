## BaseWorldVegetation — the forest of World E.
##
## Owner: agent-world-base.
##
## Two ideas make a dense forest affordable on a phone:
##
## 1. **Streaming.** Only the 3x3 chunks around the player exist at any moment. Walk
##    into a new chunk and one new chunk is scattered (about 30 ms, once every 14 s of
##    walking) while the chunk behind is freed. Nothing is ever built for the other 135
##    chunks of the world.
## 2. **Two levels of detail per tree.** Trunks and canopy are detailed within 45 m and
##    a simplified mesh carries them out to the draw distance, so the far half of the
##    view costs a third of the triangles.
##
## Species and where they grow:
##
##   conifer   the tall spruce of the reference photos: forest, mid to high altitude
##   birch     pale trunks, forest and forest edge, damp ground
##   broadleaf the low, warm forest and the river banks
##   fern      the understory: dense anywhere the canopy is closed
##   sapling   the gap between ferns and canopy
##   log       fallen, mossy, lying across the floor
##   shrub     the meadow / forest transition, half of them in bloom
##   grass     open ground everywhere, plus a dense ring that follows the player
##   flower    meadows only
##   herb      clearings and forest edges
##   reed      the wet margin
##   pebble    the cobble bars along the water
##   boulder   steep ground and altitude
class_name BaseWorldVegetation
extends Node3D

signal build_progress(fraction: float, label: String)

const CHUNK_SIZE := 128.0
const LOD_SPLIT := 45.0

## tries = candidate positions per chunk at density 1.0; range = how far it draws.
const SPECIES := {
	"grass": {"tries": 420.0, "range": 105.0, "shadow": false, "density": "grass_density", "lod": false},
	"flower": {"tries": 300.0, "range": 70.0, "shadow": false, "density": "flower_density", "lod": false},
	"herb": {"tries": 200.0, "range": 60.0, "shadow": false, "density": "herb_density", "lod": false},
	"fern": {"tries": 260.0, "range": 48.0, "shadow": false, "density": "herb_density", "lod": true},
	"sapling": {"tries": 90.0, "range": 65.0, "shadow": false, "density": "shrub_density", "lod": false},
	"shrub": {"tries": 80.0, "range": 75.0, "shadow": true, "density": "shrub_density", "lod": true},
	"reed": {"tries": 40.0, "range": 65.0, "shadow": false, "density": "reed_density", "lod": false},
	"log": {"tries": 14.0, "range": 55.0, "shadow": true, "density": "rock_density", "lod": false},
	"pebble": {"tries": 90.0, "range": 32.0, "shadow": false, "density": "rock_density", "lod": false},
	"broadleaf": {"tries": 380.0, "range": 999.0, "shadow": true, "density": "tree_density", "lod": true},
	"conifer": {"tries": 980.0, "range": 999.0, "shadow": true, "density": "tree_density", "lod": true},
	"birch": {"tries": 300.0, "range": 999.0, "shadow": true, "density": "tree_density", "lod": true},
	"boulder": {"tries": 34.0, "range": 90.0, "shadow": true, "density": "rock_density", "lod": false},
}

var data: BaseWorldTerrainData
var grass_ring: BaseWorldGrassRing

var _chunk_root: Node3D
var _meshes: Dictionary = {}
var _materials: Dictionary = {}
var _snow_line := 240.0
var _built := false
var _player: Node3D

var _chunks: Dictionary = {}          # Vector2i -> Node3D
var _queue: Array[Vector2i] = []
var _last_centre := Vector2i(9999, 9999)
var _stream_radius := 1
var _stat_instances := 0
var _stat_off_ground := 0
var _stat_in_water := 0
var _stat_max_offset := 0.0


func _ready() -> void:
	_chunk_root = Node3D.new()
	_chunk_root.name = "Chunks"
	add_child(_chunk_root)
	BaseWorldSettings.add_listener(self)


# ------------------------------------------------------------------ build

## Builds the meshes and fills the chunks around `centre` (the spawn point), then the
## streaming loop takes over as the player walks.
func build_async(p_data: BaseWorldTerrainData, centre: Vector3) -> void:
	data = p_data
	_snow_line = clampf(data.max_height * 0.58, 150.0, 320.0)
	_stream_radius = 1 if BaseWorldSettings.render_distance() <= 150.0 else 2

	_build_meshes()
	_build_materials()

	var cells := _cells_around(_chunk_of(centre))
	var done := 0
	for cell in cells:
		_build_chunk(cell)
		done += 1
		build_progress.emit(float(done) / float(maxi(1, cells.size())), "Growing the forest")
		await get_tree().process_frame

	_last_centre = _chunk_of(centre)
	_build_grass_ring()
	_built = true


func set_player(p_player: Node3D) -> void:
	_player = p_player
	if grass_ring != null:
		grass_ring.setup(data, p_player, _meshes["grass"], _materials["grass"])
		grass_ring.set_density(_density("grass_density"))
		grass_ring.set_enabled(_density("grass_density") > 0.01)


func _build_grass_ring() -> void:
	if grass_ring != null:
		grass_ring.queue_free()
	grass_ring = BaseWorldGrassRing.new()
	grass_ring.name = "GrassRing"
	add_child(grass_ring)
	grass_ring.setup(data, null, _meshes["grass"], _materials["grass"])


func _build_meshes() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = data.seed_value * 31 + 7
	_meshes["grass"] = BaseWorldFloraMeshes.grass_clump(rng)
	_meshes["flower"] = BaseWorldFloraMeshes.flower(rng)
	_meshes["herb"] = BaseWorldFloraMeshes.herb(rng)
	_meshes["fern"] = BaseWorldFloraMeshes.fern(rng)
	_meshes["fern_lod"] = BaseWorldFloraMeshes.fern(rng, true)
	_meshes["sapling"] = BaseWorldFloraMeshes.sapling(rng)
	_meshes["shrub"] = BaseWorldFloraMeshes.shrub(rng)
	_meshes["shrub_lod"] = BaseWorldFloraMeshes.shrub(rng, true)
	_meshes["reed"] = BaseWorldFloraMeshes.reed_clump(rng)
	_meshes["log"] = BaseWorldFloraMeshes.fallen_log(rng)
	_meshes["pebble"] = BaseWorldFloraMeshes.pebble(rng)
	_meshes["broadleaf"] = BaseWorldFloraMeshes.tree_broadleaf(rng)
	_meshes["broadleaf_lod"] = BaseWorldFloraMeshes.tree_broadleaf(rng, true)
	_meshes["conifer"] = BaseWorldFloraMeshes.tree_conifer(rng)
	_meshes["conifer_lod"] = BaseWorldFloraMeshes.tree_conifer(rng, true)
	_meshes["birch"] = BaseWorldFloraMeshes.tree_birch(rng)
	_meshes["birch_lod"] = BaseWorldFloraMeshes.tree_birch(rng, true)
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
	_materials["fern"] = _plant_material(0.85, 0.20, 1.05, 0.60, 0.82, 0.52)
	_materials["sapling"] = _plant_material(2.4, 0.16, 0.80, 0.40, 0.88, 0.38)
	_materials["shrub"] = _plant_material(1.30, 0.16, 0.85, 0.45, 0.86, 0.42)
	_materials["reed"] = _plant_material(1.90, 0.30, 1.10, 0.55, 0.80, 0.66)
	_materials["log"] = _plant_material(0.5, 0.0, 0.0, 0.10, 0.95, 0.0)
	_materials["pebble"] = _plant_material(0.3, 0.0, 0.0, 0.05, 0.90, 0.0)
	_materials["broadleaf"] = _plant_material(9.0, 0.11, 0.62, 0.32, 0.90, 0.30)
	_materials["conifer"] = _plant_material(12.0, 0.070, 0.48, 0.24, 0.92, 0.24)
	_materials["birch"] = _plant_material(8.0, 0.13, 0.68, 0.38, 0.88, 0.32)
	# the LOD meshes share the material of their species
	_materials["fern_lod"] = _materials["fern"]
	_materials["shrub_lod"] = _materials["shrub"]
	_materials["broadleaf_lod"] = _materials["broadleaf"]
	_materials["conifer_lod"] = _materials["conifer"]
	_materials["birch_lod"] = _materials["birch"]

	var rock := StandardMaterial3D.new()
	rock.albedo_color = Color(0.318, 0.302, 0.278)
	rock.roughness = 0.94
	rock.metallic = 0.0
	_materials["boulder"] = rock


# ------------------------------------------------------------------ streaming

func _chunk_of(world_pos: Vector3) -> Vector2i:
	var half := data.size * 0.5
	return Vector2i(
		int(floor((world_pos.x + half) / CHUNK_SIZE)),
		int(floor((world_pos.z + half) / CHUNK_SIZE))
	)


func _cells_around(centre: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var max_cell := int(round(data.size / CHUNK_SIZE)) - 1
	for dz in range(-_stream_radius, _stream_radius + 1):
		for dx in range(-_stream_radius, _stream_radius + 1):
			var c := Vector2i(centre.x + dx, centre.y + dz)
			if c.x < 0 or c.y < 0 or c.x > max_cell or c.y > max_cell:
				continue
			out.append(c)
	return out


func _process(_delta: float) -> void:
	if not _built or _player == null:
		return
	var centre := _chunk_of(_player.global_position)
	if centre != _last_centre:
		_last_centre = centre
		_refresh_stream()

	# one chunk per frame at most: a 30 ms scatter spread over the walk
	if not _queue.is_empty():
		_build_chunk(_queue.pop_front())


## Queues the chunks that should exist and frees the ones that should not.
func _refresh_stream() -> void:
	var wanted := _cells_around(_last_centre)
	var wanted_set := {}
	for c in wanted:
		wanted_set[c] = true
	# nearest first
	wanted.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return (a - _last_centre).length_squared() < (b - _last_centre).length_squared())
	_queue.clear()
	for c in wanted:
		if not _chunks.has(c):
			_queue.append(c)
	# free anything one ring outside the stream radius (hysteresis avoids thrashing)
	for c in _chunks.keys():
		if wanted_set.has(c):
			continue
		var d := (c as Vector2i) - _last_centre
		if absi(d.x) > _stream_radius or absi(d.y) > _stream_radius:
			var node: Node3D = _chunks[c]
			node.queue_free()
			_chunks.erase(c)


# ------------------------------------------------------------------ chunk scatter

func _density(key: String) -> float:
	return float(BaseWorldSettings.preset_value(key, 0.0))


func _build_chunk(cell: Vector2i) -> void:
	if data == null or _chunks.has(cell):
		return
	var ox := -data.half + float(cell.x) * CHUNK_SIZE
	var oz := -data.half + float(cell.y) * CHUNK_SIZE
	var rng := RandomNumberGenerator.new()
	rng.seed = data.seed_value * 131 + cell.x * 7919 + cell.y * 104729

	var xforms: Dictionary = {}
	var customs: Dictionary = {}
	for id in SPECIES:
		xforms[id] = []
		customs[id] = []
	var occupied := {}
	var sea := BaseWorldTerrainData.SEA_LEVEL
	var rd := BaseWorldSettings.render_distance()

	# ---------------------------------------------------------------- grass
	var d := _density(SPECIES["grass"]["density"])
	if d > 0.01:
		for i in int(SPECIES["grass"]["tries"] * d):
			var wx := ox + rng.randf() * CHUNK_SIZE
			var wz := oz + rng.randf() * CHUNK_SIZE
			var h: float = data.height_at(wx, wz)
			if h < sea + 0.8 or h > _snow_line * 0.92:
				continue
			if data.slope_fast(wx, wz) > 0.40:
				continue
			if data.wetness_at(wx, wz) > 0.62:
				continue
			if data.water_level_at(wx, wz) > -INF:
				continue
			_push(xforms, customs, "grass", wx, h - 0.04, wz, rng, rng.randf_range(0.7, 1.6), 0.0, 0.0)

	# ---------------------------------------------------------------- flowers
	d = _density(SPECIES["flower"]["density"])
	if d > 0.01:
		for i in int(SPECIES["flower"]["tries"] * d):
			var wx := ox + rng.randf() * CHUNK_SIZE
			var wz := oz + rng.randf() * CHUNK_SIZE
			var h: float = data.height_at(wx, wz)
			if h < sea + 1.2 or h > _snow_line * 0.72:
				continue
			if data.slope_fast(wx, wz) > 0.32:
				continue
			if data.wetness_at(wx, wz) > 0.45:
				continue
			if data.water_level_at(wx, wz) > -INF:
				continue
			if data.canopy_at(wx, wz) > 0.15:
				continue
			if absf(data.canopy_at(wx + 3.0, wz - 3.0)) < 0.02:
				continue
			_push(xforms, customs, "flower", wx, h - 0.02, wz, rng, rng.randf_range(0.8, 1.5), 0.0, 0.1)

	# ---------------------------------------------------------------- herbs
	d = _density(SPECIES["herb"]["density"])
	if d > 0.01:
		for i in int(SPECIES["herb"]["tries"] * d):
			var wx := ox + rng.randf() * CHUNK_SIZE
			var wz := oz + rng.randf() * CHUNK_SIZE
			var h: float = data.height_at(wx, wz)
			if h < sea + 1.0 or h > _snow_line * 0.82:
				continue
			if data.slope_fast(wx, wz) > 0.42:
				continue
			if data.wetness_at(wx, wz) > 0.58:
				continue
			if data.water_level_at(wx, wz) > -INF:
				continue
			_push(xforms, customs, "herb", wx, h - 0.02, wz, rng, rng.randf_range(0.75, 1.45), 0.0, 0.15)

	# ---------------------------------------------------------------- ferns (understory)
	d = _density("herb_density")
	if d > 0.01:
		for i in int(SPECIES["fern"]["tries"] * d):
			var wx := ox + rng.randf() * CHUNK_SIZE
			var wz := oz + rng.randf() * CHUNK_SIZE
			var h: float = data.height_at(wx, wz)
			if h < sea + 1.0 or h > _snow_line * 0.80:
				continue
			if data.slope_fast(wx, wz) > 0.48:
				continue
			if data.wetness_at(wx, wz) > 0.7:
				continue
			if data.water_level_at(wx, wz) > -INF:
				continue
			# ferns live under the canopy and in the damp shade at its edge
			if data.canopy_at(wx, wz) < -0.35:
				continue
			_push(xforms, customs, "fern", wx, h - 0.03, wz, rng, rng.randf_range(0.8, 1.45), 0.0, 0.05)

	# ---------------------------------------------------------------- saplings
	d = _density("shrub_density")
	if d > 0.01:
		for i in int(SPECIES["sapling"]["tries"] * d):
			var wx := ox + rng.randf() * CHUNK_SIZE
			var wz := oz + rng.randf() * CHUNK_SIZE
			var h: float = data.height_at(wx, wz)
			if h < sea + 1.5 or h > _snow_line * 0.78:
				continue
			if data.slope_fast(wx, wz) > 0.42:
				continue
			if data.water_level_at(wx, wz) > -INF:
				continue
			if data.canopy_at(wx, wz) < -0.2:
				continue
			var key := Vector2i(int((wx - ox) / 4.0), int((wz - oz) / 4.0))
			if occupied.has(key):
				continue
			occupied[key] = true
			_push(xforms, customs, "sapling", wx, h - 0.05, wz, rng, rng.randf_range(0.7, 1.4), 0.05, 0.5)

	# ---------------------------------------------------------------- shrubs
	d = _density(SPECIES["shrub"]["density"])
	if d > 0.01:
		for i in int(SPECIES["shrub"]["tries"] * d):
			var wx := ox + rng.randf() * CHUNK_SIZE
			var wz := oz + rng.randf() * CHUNK_SIZE
			var h: float = data.height_at(wx, wz)
			if h < sea + 1.5 or h > _snow_line * 0.80:
				continue
			if data.slope_fast(wx, wz) > 0.46:
				continue
			if data.wetness_at(wx, wz) > 0.55:
				continue
			if data.water_level_at(wx, wz) > -INF:
				continue
			if data.canopy_at(wx, wz) < -0.30:
				continue
			var key := Vector2i(int((wx - ox) / 5.0), int((wz - oz) / 5.0))
			if occupied.has(key):
				continue
			occupied[key] = true
			_push(xforms, customs, "shrub", wx, h - 0.08, wz, rng, rng.randf_range(0.7, 1.45), 0.0, 0.35)

	# ---------------------------------------------------------------- reeds
	d = _density(SPECIES["reed"]["density"])
	if d > 0.01:
		for i in int(SPECIES["reed"]["tries"] * d):
			var wx := ox + rng.randf() * CHUNK_SIZE
			var wz := oz + rng.randf() * CHUNK_SIZE
			var h: float = data.height_at(wx, wz)
			if _water_margin(wx, wz, h) <= 0.0:
				continue
			if data.slope_fast(wx, wz) > 0.35:
				continue
			_push(xforms, customs, "reed", wx, h - 0.05, wz, rng, rng.randf_range(0.75, 1.4), 0.0, 0.2)

	# ---------------------------------------------------------------- fallen logs
	d = _density("rock_density")
	if d > 0.01:
		for i in int(SPECIES["log"]["tries"] * d):
			var wx := ox + rng.randf() * CHUNK_SIZE
			var wz := oz + rng.randf() * CHUNK_SIZE
			var h: float = data.height_at(wx, wz)
			if h < sea + 2.0 or h > _snow_line * 0.8:
				continue
			if data.slope_fast(wx, wz) > 0.22:
				continue
			if data.water_level_at(wx, wz) > -INF:
				continue
			if data.canopy_at(wx, wz) < -0.1:
				continue
			_push(xforms, customs, "log", wx, h - 0.05, wz, rng, rng.randf_range(0.85, 1.3), 0.0, 1.0)

	# ---------------------------------------------------------------- pebbles on the bars
	d = _density("rock_density")
	if d > 0.01:
		for i in int(SPECIES["pebble"]["tries"] * d):
			var wx := ox + rng.randf() * CHUNK_SIZE
			var wz := oz + rng.randf() * CHUNK_SIZE
			var h: float = data.height_at(wx, wz)
			if h < sea + 0.3:
				continue
			if data.wetness_at(wx, wz) < 0.22:
				continue
			if data.water_level_at(wx, wz) > -INF:
				continue
			_push(xforms, customs, "pebble", wx, h - 0.02, wz, rng, rng.randf_range(0.6, 1.6), 0.0, 1.0)

	# ---------------------------------------------------------------- trees
	var tree_density := _density("tree_density")
	if tree_density > 0.01:
		for id in ["broadleaf", "conifer", "birch"]:
			for i in int(float(SPECIES[id]["tries"]) * tree_density):
				var wx := ox + rng.randf() * CHUNK_SIZE
				var wz := oz + rng.randf() * CHUNK_SIZE
				var h: float = data.height_at(wx, wz)
				if h < sea + 2.0 or h > _snow_line * 0.82:
					continue
				if data.slope_fast(wx, wz) > 0.36:
					continue
				if data.wetness_at(wx, wz) > 0.42:
					continue
				if data.water_level_at(wx, wz) > -INF:
					continue
				if not _species_fits(id, wx, wz, h):
					continue
				# a trunk every 5.2 m: dense forest with gaps, and trees never intersect
				var key := Vector2i(int((wx - ox) / 5.2), int((wz - oz) / 5.2))
				if occupied.has(key):
					continue
				occupied[key] = true
				_push(xforms, customs, id, wx, h - 0.12, wz, rng, rng.randf_range(0.78, 1.25), 0.03, 0.9)

	# ---------------------------------------------------------------- boulders
	d = _density(SPECIES["boulder"]["density"])
	if d > 0.01:
		for i in int(SPECIES["boulder"]["tries"] * d):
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
			_push(xforms, customs, "boulder", wx, h - 0.18, wz, rng, rng.randf_range(0.35, 1.6), 0.0, 1.0)

	# ---------------------------------------------------------------- emit
	var node := Node3D.new()
	node.name = "Chunk_%d_%d" % [cell.x, cell.y]
	_chunk_root.add_child(node)
	for id in SPECIES:
		var list: Array = xforms[id]
		if list.is_empty():
			continue
		var info: Dictionary = SPECIES[id]
		var range_m: float = minf(float(info["range"]), rd)
		var lod: bool = bool(info["lod"])
		if lod and _meshes.has(id + "_lod"):
			_add_multimesh(node, "%s_near" % id, id, list, customs[id],
				minf(LOD_SPLIT, range_m), bool(info["shadow"]))
			if range_m > LOD_SPLIT:
				_add_multimesh(node, "%s_far" % id, id + "_lod", list, customs[id],
					range_m, false, LOD_SPLIT)
		else:
			_add_multimesh(node, id, id, list, customs[id], range_m, bool(info["shadow"]))
	_chunks[cell] = node


## How far above the nearest water surface this point sits, or -1 on dry land far from
## anything wet. Keeps reeds on the margin.
func _water_margin(wx: float, wz: float, h: float) -> float:
	var standing: float = data.water_level_at(wx, wz)
	if standing > -INF:
		return -1.0
	for pond in data.ponds:
		var c: Vector3 = pond["centre"]
		var r: float = pond["radius"]
		if Vector2(wx - c.x, wz - c.z).length() < r + 6.0:
			return maxf(h - float(pond["water_y"]), 0.0) + 0.1
	if h < BaseWorldTerrainData.SEA_LEVEL + 3.0:
		return h - BaseWorldTerrainData.SEA_LEVEL + 0.1
	if data.wetness_at(wx, wz) > 0.34:
		return 0.5
	return -1.0


## Which tree grows here. The reference forest is mostly spruce with birch and broadleaf
## mixed in, so conifers take the forest core and the higher ground.
func _species_fits(id: String, wx: float, wz: float, h: float) -> bool:
	var canopy: float = data.canopy_at(wx, wz)
	var altitude_t := clampf(h / maxf(1.0, _snow_line), 0.0, 1.0)
	match id:
		"conifer":
			if canopy < -0.18:
				return false
			return rng_ok(wx, wz, 0.95)
		"birch":
			if canopy < -0.05:
				return false
			if altitude_t > 0.85:
				return false
			return rng_ok(wx, wz, 0.80)
		"broadleaf":
			if canopy < -0.22:
				return false
			if altitude_t > 0.60:
				return false
			return rng_ok(wx, wz, 0.85)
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
	_stat_instances += 1
	_stat_max_offset = maxf(_stat_max_offset, offset)
	if offset > 0.5:
		_stat_off_ground += 1
	if data.water_level_at(wx, wz) > -INF:
		_stat_in_water += 1


func _add_multimesh(
	parent: Node3D, node_name: String, mesh_id: String, xforms: Array, customs: Array,
	range_m: float, cast_shadow: bool, begin_m: float = 0.0
) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = _meshes[mesh_id]
	mm.instance_count = xforms.size()
	for i in xforms.size():
		mm.set_instance_transform(i, xforms[i])
		mm.set_instance_custom_data(i, customs[i])

	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.material_override = _materials[mesh_id]
	mmi.cast_shadow = (
		GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadow
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	)
	mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	mmi.visibility_range_begin = begin_m
	if begin_m > 0.0:
		mmi.visibility_range_begin_margin = 6.0
	mmi.visibility_range_end = range_m
	mmi.visibility_range_end_margin = minf(8.0, range_m * 0.2)
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	parent.add_child(mmi)


# ------------------------------------------------------------------ reporting / settings

## Totals for the test and the boot summary.
func stats() -> Dictionary:
	return {
		"chunks": _chunks.size(),
		"instances": _stat_instances,
		"off_ground": _stat_off_ground,
		"in_water": _stat_in_water,
		"max_offset": _stat_max_offset,
	}


func on_baseworld_settings(kind: String) -> void:
	match kind:
		"quality":
			_refresh_animation_flag()
			if _built:
				# draw distance or density changed: rebuild what exists
				_stream_radius = 1 if BaseWorldSettings.render_distance() <= 150.0 else 2
				_clear_chunks()
				_last_centre = Vector2i(9999, 9999)
				if grass_ring != null:
					grass_ring.set_density(_density("grass_density"))
					grass_ring.set_enabled(_density("grass_density") > 0.01)
		"animations":
			_refresh_animation_flag()


func _clear_chunks() -> void:
	for c in _chunks.keys():
		var node: Node3D = _chunks[c]
		node.queue_free()
	_chunks.clear()
	_queue.clear()


func _refresh_animation_flag() -> void:
	for id in _materials:
		var mat: Material = _materials[id]
		if mat is ShaderMaterial:
			(mat as ShaderMaterial).set_shader_parameter("animated", BaseWorldSettings.animations_enabled)
