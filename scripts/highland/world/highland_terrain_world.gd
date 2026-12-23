class_name HighlandTerrainWorld
extends Node3D
## Pillar 1 — the World. Owns the heightfield, the chunks, the water, the plants.
##
## OWNER: pillar 1 agent. This is the contract other pillars talk to:
##
##   signals   progress_changed(fraction, label)   loading screen
##             world_ready                          everything built
##             spawn_ready(position)                where the player starts
##   methods   update_focus(position)               call every frame with the player
##             get_spawn_point()                    valid after spawn_ready
##
## Nothing else in the project should touch `_gen` or the chunks directly.
##
## Loading is a three-step pipeline so the game never freezes:
##   1. a worker thread builds the 513×513 heightfield (~1 s, off the main thread)
##   2. chunk meshes are built a few per frame, nearest first, with a progress bar
##   3. water and vegetation are attached once the ground exists
##
## After that, `update_focus` keeps the LOD ring centred on the player: chunks
## near the camera get 128×128 quads and a trimesh collider, distant ones drop
## to 16×16 with no collider at all.

signal progress_changed(fraction: float, label: String)
signal world_ready
signal spawn_ready(position: Vector3)

const CHUNK_SIZE := 512.0
const CHUNKS_PER_SIDE := 8
const BUILDS_PER_FRAME := 3
const LOD0_DISTANCE := 380.0
const LOD1_DISTANCE := 820.0
const LOD2_DISTANCE := 1500.0
## Collision is NOT tied to the LOD ring: the player must never be able to walk
## off the edge of the colliders, so every chunk within this radius gets one.
const COLLISION_DISTANCE := 900.0

var gen: HighlandTerrainGenerator
var water: HighlandWaterSurface
var vegetation: HighlandVegetation

var _thread: Thread
var _chunks: Array[HighlandTerrainChunk] = []
var _queue: Array[HighlandTerrainChunk] = []
var _focus := Vector3.ZERO
var _spawn := Vector3.ZERO
var _built := 0
var _total := 0
var _ready_sent := false
var _refresh_timer := 0.0

var _water_quality_built := -1
var _terrain_material: ShaderMaterial
var _water_material: ShaderMaterial
var _foliage_material: ShaderMaterial


func _ready() -> void:
	HighlandConfig.quality_changed.connect(_on_quality_changed)
	HighlandConfig.animations_changed.connect(_on_animations_changed)

	# The web export is single-threaded: `Thread` never runs the callback, so the
	# world would sit on the loading screen forever. Step it across frames there.
	if OS.has_feature("web"):
		_run_stepped()
	else:
		_thread = Thread.new()
		_thread.start(_generate_in_thread)


## Web path: build the heightfield a slice at a time so the loading bar keeps
## drawing and the tab never looks hung.
func _run_stepped() -> void:
	gen = HighlandTerrainGenerator.new()
	gen.begin()
	while not gen.step(18):
		progress_changed.emit(gen.step_progress() * 0.55, "Raising mountains")
		await get_tree().process_frame
	progress_changed.emit(0.58, "Carving rivers")
	await get_tree().process_frame
	gen.finish()
	_on_generated()


func _generate_in_thread() -> void:
	var g := HighlandTerrainGenerator.new()
	g.generate()
	gen = g
	# Back to the main thread: nothing below this line may touch nodes.
	_on_generated.call_deferred()


func _on_generated() -> void:
	if _thread != null and _thread.is_started():
		_thread.wait_to_finish()

	_spawn = gen.find_spawn_point()
	_focus = _spawn

	_build_materials()
	_build_chunks()

	_rebuild_water()

	vegetation = HighlandVegetation.new()
	vegetation.name = "HighlandVegetation"
	add_child(vegetation)
	vegetation.build(gen, _foliage_material)

	# The scatter decides where the trees went; the player starts among them.
	var wood := vegetation.best_spawn(gen)
	if is_finite(wood.x):
		_spawn = wood
		_focus = _spawn

	_on_animations_changed(HighlandConfig.animations)
	emit_signal("spawn_ready", _spawn)
	progress_changed.emit(0.0, "Growing forests")


func _build_materials() -> void:
	var tex_size := 256
	match int(HighlandConfig.q("water_quality", 2)):
		0:
			tex_size = 128
		1:
			tex_size = 192
		_:
			tex_size = 256

	_terrain_material = HighlandWorldMaterials.terrain(tex_size)
	_water_material = HighlandWorldMaterials.water(tex_size)
	_foliage_material = HighlandWorldMaterials.foliage()
	_apply_material_quality()


func _build_chunks() -> void:
	_chunks.clear()
	_total = CHUNKS_PER_SIDE * CHUNKS_PER_SIDE
	_built = 0

	for cy in CHUNKS_PER_SIDE:
		for cx in CHUNKS_PER_SIDE:
			var chunk := HighlandTerrainChunk.new()
			chunk.setup(gen, cx, cy, CHUNK_SIZE, _terrain_material)
			add_child(chunk)
			_chunks.append(chunk)

	_refresh_lod()


func _process(delta: float) -> void:
	if gen == null or not gen.generated:
		return

	_refresh_timer -= delta
	if _refresh_timer <= 0.0:
		_refresh_timer = 0.3
		_refresh_lod()

	var budget := BUILDS_PER_FRAME
	while budget > 0 and not _queue.is_empty():
		var chunk: HighlandTerrainChunk = _queue.pop_front()
		var want := _lod_for(chunk)
		chunk.ensure_lod(want, _wants_collision(chunk))
		budget -= 1
		if not _ready_sent:
			_built += 1
			progress_changed.emit(
				clampf(float(_built) / float(maxi(_total, 1)), 0.0, 1.0),
				"Raising mountains"
			)

	if not _ready_sent and _queue.is_empty() and _built >= _total:
		_ready_sent = true
		world_ready.emit()


func _lod_for(chunk: HighlandTerrainChunk) -> int:
	var bias := float(HighlandConfig.q("terrain_lod_bias", 1.0))
	var cx := chunk.position.x + CHUNK_SIZE * 0.5
	var cz := chunk.position.z + CHUNK_SIZE * 0.5
	var d := Vector2(cx - _focus.x, cz - _focus.z).length() * bias
	if d < LOD0_DISTANCE:
		return 0
	if d < LOD1_DISTANCE:
		return 1
	if d < LOD2_DISTANCE:
		return 2
	return 3


func _refresh_lod() -> void:
	if _chunks.is_empty():
		return

	# Terrain is culled far beyond the prop budget on purpose. A LOD3 chunk is
	# ~290 vertices — hiding it saves nothing and leaves a hole in the horizon
	# that no amount of fog hides convincingly. The props are the expensive part
	# and HighlandVegetation culls those at the full view distance.
	var view := float(HighlandConfig.q("view_distance", 100.0)) * 6.0 + CHUNK_SIZE
	for chunk in _chunks:
		chunk.visible = _chunk_distance(chunk) <= view

	var dirty: Array[HighlandTerrainChunk] = []
	for chunk in _chunks:
		var want := _lod_for(chunk)
		if chunk.built_lod != want or chunk.has_collision != _wants_collision(chunk):
			dirty.append(chunk)

	if dirty.is_empty():
		_queue.clear()
		return

	# Nearest first: what the player can see gets fixed before what they cannot.
	dirty.sort_custom(
		func(a: HighlandTerrainChunk, b: HighlandTerrainChunk) -> bool:
			return _chunk_distance(a) < _chunk_distance(b)
	)
	_queue = dirty


func _wants_collision(chunk: HighlandTerrainChunk) -> bool:
	return _chunk_distance(chunk) <= COLLISION_DISTANCE


func _chunk_distance(chunk: HighlandTerrainChunk) -> float:
	var cx := chunk.position.x + CHUNK_SIZE * 0.5
	var cz := chunk.position.z + CHUNK_SIZE * 0.5
	return Vector2(cx - _focus.x, cz - _focus.z).length()


# --- public API --------------------------------------------------------------

## Call every frame with the player's world position.
func update_focus(pos: Vector3) -> void:
	_focus = pos
	if vegetation:
		vegetation.update_focus(pos)


func get_spawn_point() -> Vector3:
	return _spawn


func get_generator() -> HighlandTerrainGenerator:
	return gen


# --- quality / animation -----------------------------------------------------

func _on_quality_changed(_tier: int) -> void:
	_apply_material_quality()
	_rebuild_water()
	_refresh_timer = 0.0
	if vegetation:
		vegetation.apply_quality()
	_on_animations_changed(HighlandConfig.animations)


## Ocean tessellation depends on the water-quality tier, so a tier change
## rebuilds it. ~200 ms, once, from the settings menu.
func _rebuild_water() -> void:
	if gen == null or _water_material == null:
		return
	var tier := int(HighlandConfig.q("water_quality", 2))
	if water != null and _water_quality_built == tier:
		return
	if water != null:
		water.queue_free()
		remove_child(water)
	water = HighlandWaterSurface.new()
	water.name = "Water"
	add_child(water)
	water.build(gen, _water_material)
	water.set_animated(HighlandConfig.anim())
	_water_quality_built = tier


func _apply_material_quality() -> void:
	var detail := float(HighlandConfig.q("detail_normal", 1.0))
	if _terrain_material:
		_terrain_material.set_shader_parameter("normal_strength", detail)
		_terrain_material.set_shader_parameter("snow_line", HighlandTerrainGenerator.SNOW_LINE)
		_terrain_material.set_shader_parameter("sea_level", HighlandTerrainGenerator.SEA_LEVEL)
	if _water_material:
		_water_material.set_shader_parameter("wave_detail", float(int(HighlandConfig.q("water_quality", 2)) + 1) / 4.0)
	if _foliage_material:
		_foliage_material.set_shader_parameter("shadow_strength", 1.0 if bool(HighlandConfig.q("shadows_enabled", true)) else 0.0)


func _on_animations_changed(enabled: bool) -> void:
	var value := 1.0 if enabled else 0.0
	if water:
		water.set_animated(value)
	if vegetation:
		vegetation.set_animated(value)
