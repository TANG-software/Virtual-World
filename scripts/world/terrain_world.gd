class_name TerrainWorld
extends Node3D
## Streams terrain chunks around a target (the player) using worker threads.
##
## Threading model: a worker builds only Packed arrays (no scene-tree access);
## the main thread harvests the result and builds the mesh + MultiMeshes. That
## keeps generation off the frame budget without any threading hazards.

signal chunks_changed(count: int)

const CHUNK_SIZE := TerrainParams.CHUNK_SIZE

var params: TerrainParams
var generator: TerrainGenerator
var props: PropLibrary

var terrain_material: ShaderMaterial

var _chunks: Dictionary = {}
## Trunk positions per chunk (world space), for player collision.
var _trunks: Dictionary = {}
var _tasks: Dictionary = {}
var _results: Dictionary = {}
var _mutex := Mutex.new()
var _queue: Array[Vector2i] = []
var _center := Vector2i(2147483647, 2147483647)
var _radius := 4
var _max_tasks := 2
var _target: Node3D
var _running := true


func _ready() -> void:
	_configure()
	_build_resources()
	GameSettings.quality_changed.connect(_on_quality_changed)


func set_target(node: Node3D) -> void:
	_target = node


# ── Setup ───────────────────────────────────────────────────────────────────

func _configure() -> void:
	params = TerrainParams.new()
	params.world_seed = GameSettings.world_seed
	params.resolution = clampi(GameSettings.terrain_resolution, 17, 129)
	params.tree_density = GameSettings.tree_density
	params.scatter_density = clampf(GameSettings.tree_density * 1.1, 0.2, 1.4)
	generator = TerrainGenerator.new()
	generator.setup(params)

	var q: int = GameSettings.quality
	_max_tasks = 1 if q <= 0 else (2 if q == 1 else 3)
	# The render budget decides how many 64 m chunks are streamed: one ring
	# beyond the budget so a chunk is always ready before it comes into view.
	_radius = maxi(1, int(ceil(float(GameSettings.render_distance) / CHUNK_SIZE)))


func _build_resources() -> void:
	terrain_material = ShaderMaterial.new()
	terrain_material.shader = preload("res://shaders/terrain.gdshader")
	terrain_material.set_shader_parameter("sea_level", TerrainParams.SEA_LEVEL)
	terrain_material.set_shader_parameter("snow_line", 168.0)
	terrain_material.set_shader_parameter("anim_speed", GameSettings.anim_factor())
	_apply_material_quality()

	props = PropLibrary.new()
	props.build()


func _on_quality_changed() -> void:
	_configure()
	_apply_material_quality()
	rebuild()


## How far away trees keep their detailed mesh.
## The render budget in metres, for tools and the HUD.
func render_budget() -> float:
	return float(GameSettings.render_distance)


func near_tree_distance() -> float:
	# Detailed trees must cover at least the chunks around the player (the
	# mesh is chosen per chunk, so a smaller radius would pop the detail out
	# one chunk away). Beyond that the cheap mesh is indistinguishable.
	var budget: float = float(GameSettings.render_distance)
	return clampf(maxf(budget * 0.85, TerrainParams.CHUNK_SIZE * 1.6), 60.0, 140.0)


## Detail that only makes sense on faster hardware.
func _apply_material_quality() -> void:
	if terrain_material == null:
		return
	var high: bool = GameSettings.quality >= 2
	terrain_material.set_shader_parameter("bump_strength", 1.0 if high else 0.0)
	terrain_material.set_shader_parameter("detail_strength", 1.0 if high else 0.6)


## Drops every chunk and regenerates with the current quality settings.
func rebuild() -> void:
	_wait_for_tasks()
	for key in _chunks.keys():
		var chunk: Node = _chunks[key]
		chunk.queue_free()
	_chunks.clear()
	_trunks.clear()
	_mutex.lock()
	_results.clear()
	_mutex.unlock()
	_queue.clear()
	_center = Vector2i(2147483647, 2147483647)
	chunks_changed.emit(0)


# ── Streaming ───────────────────────────────────────────────────────────────

func _process(_delta: float) -> void:
	if not _running:
		return
	if _target == null:
		var cam := get_viewport().get_camera_3d()
		if cam:
			_target = cam
	if _target:
		var p := _target.global_position
		var c := Vector2i(floori(p.x / CHUNK_SIZE), floori(p.z / CHUNK_SIZE))
		if c != _center:
			_center = c
			_refresh()
	_harvest()
	_dispatch()


func _refresh() -> void:
	# Unload what fell outside the radius (with one chunk of hysteresis).
	for key in _chunks.keys():
		var k: Vector2i = key
		if absi(k.x - _center.x) > _radius + 1 or absi(k.y - _center.y) > _radius + 1:
			var chunk: Node = _chunks[key]
			chunk.queue_free()
			_chunks.erase(key)
			_trunks.erase(key)

	_queue.clear()
	var r := _radius
	var r2 := (r + 1) * (r + 1)
	for dz in range(-r, r + 1):
		for dx in range(-r, r + 1):
			if dx * dx + dz * dz > r2:
				continue
			var key := _center + Vector2i(dx, dz)
			if _chunks.has(key) or _tasks.has(key) or _results.has(key):
				continue
			_queue.append(key)
	var c := _center
	_queue.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return (a - c).length_squared() < (b - c).length_squared())


func _dispatch() -> void:
	while _tasks.size() < _max_tasks and not _queue.is_empty():
		var key: Vector2i = _queue.pop_front()
		if _chunks.has(key) or _tasks.has(key):
			continue
		_start_task(key)


func _start_task(key: Vector2i) -> void:
	var p := params
	var task_id := WorkerThreadPool.add_task(func() -> void:
		var gen := TerrainGenerator.new()
		gen.setup(p)
		var data: Dictionary = gen.build_chunk_data(key.x, key.y)
		_mutex.lock()
		_results[key] = data
		_mutex.unlock()
	, false, "terrain_chunk")
	_tasks[key] = task_id


func _harvest() -> void:
	if _tasks.is_empty():
		return
	var finished: Array = []
	for key in _tasks.keys():
		if WorkerThreadPool.is_task_completed(_tasks[key]):
			WorkerThreadPool.wait_for_task_completion(_tasks[key])
			finished.append(key)
	for key in finished:
		_tasks.erase(key)
		var data: Variant = null
		_mutex.lock()
		if _results.has(key):
			data = _results[key]
			_results.erase(key)
		_mutex.unlock()
		if data != null:
			_build_chunk(key, data)


func _build_chunk(key: Vector2i, data: Dictionary) -> void:
	# A chunk whose data arrived after the player moved far away is dropped.
	if absi(key.x - _center.x) > _radius + 2 or absi(key.y - _center.y) > _radius + 2:
		return
	var origin := Vector3(float(key.x) * CHUNK_SIZE, 0.0, float(key.y) * CHUNK_SIZE)
	var chunk := TerrainChunk.new()
	chunk.name = "Chunk_%d_%d" % [key.x, key.y]
	chunk.position = origin
	chunk.build(data, props, terrain_material, near_tree_distance(), float(GameSettings.render_distance), origin)
	add_child(chunk)
	_chunks[key] = chunk

	# Trunks are solid: the player is pushed out of them in resolve_trunks().
	var trunks := PackedVector3Array()
	for t in data["trees"]:
		var tr: Transform3D = t["transform"]
		trunks.append(tr.origin)
	_trunks[key] = trunks

	chunks_changed.emit(_chunks.size())


func _wait_for_tasks() -> void:
	for key in _tasks.keys():
		WorkerThreadPool.wait_for_task_completion(_tasks[key])
	_tasks.clear()


func _exit_tree() -> void:
	_running = false
	_wait_for_tasks()


# ── Queries used by the player / UI ─────────────────────────────────────────

func sample_height(x: float, z: float) -> float:
	return generator.sample_height(x, z)


func sample_normal(x: float, z: float) -> Vector3:
	return generator.sample_normal(x, z)


func sea_level() -> float:
	return TerrainParams.SEA_LEVEL


func chunk_count() -> int:
	return _chunks.size()


func loaded_chunks() -> int:
	return _chunks.size()


## Pushes `pos` out of any tree trunk it overlaps. Trees are the one thing in
## the forest you cannot walk through, and this is cheap: it only looks at the
## nine chunks around the player and early-outs on the X axis.
func resolve_trunks(pos: Vector3, radius: float) -> Vector3:
	if _trunks.is_empty():
		return pos
	var cx := floori(pos.x / CHUNK_SIZE)
	var cz := floori(pos.z / CHUNK_SIZE)
	var out := pos
	var r2 := radius * radius
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var key := Vector2i(cx + dx, cz + dz)
			if not _trunks.has(key):
				continue
			var arr: PackedVector3Array = _trunks[key]
			for i in range(arr.size()):
				var p: Vector3 = arr[i]
				var ax: float = p.x - out.x
				if ax > radius or ax < -radius:
					continue
				var az: float = p.z - out.z
				if az > radius or az < -radius:
					continue
				var d2: float = ax * ax + az * az
				if d2 < r2 and d2 > 0.000001:
					var d: float = sqrt(d2)
					var push: float = (radius - d) / d
					out.x -= ax * push
					out.z -= az * push
	return out


## Spawns on a river bank inside the forest — the view the reference
## photographs show — with a fallback to any flat dry ground.
func find_spawn_point() -> Vector3:
	var w: float = params.river_width
	var best := Vector3.ZERO
	var best_score := -INF
	for ring in range(1, 13):
		for i in range(24):
			var ang := float(i) / 24.0 * TAU + float(ring) * 0.41
			var dist := float(ring) * 26.0
			var x := cos(ang) * dist
			var z := sin(ang) * dist
			var h := sample_height(x, z)
			if h < TerrainParams.SEA_LEVEL + 1.2 or h > TerrainParams.SEA_LEVEL + 9.0:
				continue
			var slope := 1.0 - clampf(sample_normal(x, z).y, 0.0, 1.0)
			if slope > 0.16:
				continue
			var rd: float = generator.river_distance(x, z)
			if rd < w * 1.3 or rd > w * 3.4:
				continue
			var score := 10.0 - absf(h - (TerrainParams.SEA_LEVEL + 2.5)) - dist * 0.01
			if score > best_score:
				best_score = score
				best = Vector3(x, h, z)
	if best_score > -INF:
		return best

	# Fallback: any flat, dry, gently sloped ground.
	best_score = -INF
	for ring in range(0, 10):
		for i in range(20):
			var ang := float(i) / 20.0 * TAU + float(ring) * 0.37
			var dist := float(ring) * 30.0
			var x := cos(ang) * dist
			var z := sin(ang) * dist
			var h := sample_height(x, z)
			if h < TerrainParams.SEA_LEVEL + 3.0:
				continue
			var slope := 1.0 - clampf(sample_normal(x, z).y, 0.0, 1.0)
			if slope > 0.2:
				continue
			var score := 30.0 - slope * 120.0 - dist * 0.02
			if score > best_score:
				best_score = score
				best = Vector3(x, h, z)
	return best


