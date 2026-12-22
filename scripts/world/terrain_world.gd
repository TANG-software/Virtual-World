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

var terrain_material: ShaderMaterial
var foliage_material: ShaderMaterial
var bark_material: StandardMaterial3D
var rock_material: StandardMaterial3D
var tree_mesh: ArrayMesh
var rock_mesh: ArrayMesh

var _chunks: Dictionary = {}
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
	generator = TerrainGenerator.new()
	generator.setup(params)

	var q: int = GameSettings.quality
	_max_tasks = 1 if q <= 0 else (2 if q == 1 else 3)
	_radius = maxi(2, int(round(float(GameSettings.chunk_radius) * clampf(GameSettings.view_distance, 0.4, 2.0))))


func _build_resources() -> void:
	terrain_material = ShaderMaterial.new()
	terrain_material.shader = preload("res://shaders/terrain.gdshader")
	terrain_material.set_shader_parameter("sea_level", TerrainParams.SEA_LEVEL)
	terrain_material.set_shader_parameter("snow_line", 168.0)
	terrain_material.set_shader_parameter("anim_speed", GameSettings.anim_factor())
	_apply_material_quality()

	foliage_material = ShaderMaterial.new()
	foliage_material.shader = preload("res://shaders/foliage.gdshader")
	foliage_material.set_shader_parameter("anim_speed", GameSettings.anim_factor())

	bark_material = StandardMaterial3D.new()
	bark_material.albedo_color = Color(0.22, 0.16, 0.12)
	bark_material.roughness = 0.95
	bark_material.metallic_specular = 0.1

	rock_material = StandardMaterial3D.new()
	rock_material.albedo_color = Color(0.42, 0.41, 0.39)
	rock_material.roughness = 0.92
	rock_material.metallic_specular = 0.12

	tree_mesh = _build_tree_mesh()
	rock_mesh = _build_rock_mesh()


func _on_quality_changed() -> void:
	_configure()
	_apply_material_quality()
	rebuild()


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
	var chunk := TerrainChunk.new()
	chunk.name = "Chunk_%d_%d" % [key.x, key.y]
	chunk.position = Vector3(float(key.x) * CHUNK_SIZE, 0.0, float(key.y) * CHUNK_SIZE)
	chunk.build(data, terrain_material, tree_mesh, rock_mesh)
	add_child(chunk)
	_chunks[key] = chunk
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


## Finds a pleasant dry, gently sloped spot near the origin to spawn on.
func find_spawn_point() -> Vector3:
	var best := Vector3(0.0, 0.0, 0.0)
	var best_score := -INF
	for ring in range(0, 9):
		for i in range(20):
			var ang := float(i) / 20.0 * TAU + float(ring) * 0.37
			var dist := float(ring) * 30.0
			var x := cos(ang) * dist
			var z := sin(ang) * dist
			var h := sample_height(x, z)
			if h < TerrainParams.SEA_LEVEL + 6.0:
				continue
			var slope := 1.0 - clampf(sample_normal(x, z).y, 0.0, 1.0)
			if slope > 0.12:
				continue
			# Prefer open plains with a view: moderate height, flat ground.
			var score := 40.0 - absf(h - 42.0) - slope * 160.0
			if score > best_score:
				best_score = score
				best = Vector3(x, h, z)
	return best


# ── Prop meshes ─────────────────────────────────────────────────────────────

func _build_tree_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()

	# Trunk (surface 0)
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.14
	trunk.bottom_radius = 0.34
	trunk.height = 5.4
	trunk.radial_segments = 6
	trunk.rings = 1
	trunk.cap_top = false
	trunk.cap_bottom = true
	st.append_from(trunk, 0, Transform3D(Basis(), Vector3(0.0, 2.7, 0.0)))
	var mesh := st.commit()

	# Canopy (surface 1) — three stacked cones, cheap and reads well at distance.
	st.clear()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = 2.4
	cone.height = 3.8
	cone.radial_segments = 7
	cone.rings = 1
	cone.cap_top = false
	cone.cap_bottom = true
	st.append_from(cone, 0, Transform3D(Basis(), Vector3(0.0, 6.2, 0.0)))
	st.append_from(cone, 0, Transform3D(Basis().scaled(Vector3(0.76, 0.86, 0.76)), Vector3(0.0, 7.9, 0.0)))
	st.append_from(cone, 0, Transform3D(Basis().scaled(Vector3(0.5, 0.74, 0.5)), Vector3(0.0, 9.3, 0.0)))
	st.commit(mesh)

	mesh.surface_set_material(0, bark_material)
	mesh.surface_set_material(1, foliage_material)
	return mesh


func _build_rock_mesh() -> ArrayMesh:
	var sphere := SphereMesh.new()
	sphere.radius = 1.0
	sphere.height = 1.5
	sphere.radial_segments = 7
	sphere.rings = 4
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.append_from(sphere, 0, Transform3D.IDENTITY)
	# Push vertices around so no two rocks look alike.
	var arrays := st.commit_to_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var rng := RandomNumberGenerator.new()
	rng.seed = 991
	for i in range(verts.size()):
		var v := verts[i]
		var jitter := 0.82 + rng.randf() * 0.36
		verts[i] = Vector3(v.x * jitter, v.y * (0.75 + rng.randf() * 0.4), v.z * jitter)
	arrays[Mesh.ARRAY_VERTEX] = verts
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, rock_material)
	return mesh
