class_name Vegetation
extends Node3D
## Near-field ground cover: grass, wildflowers, herbs and reeds.
##
## Grass is the most expensive thing in the world to draw, so it only exists in
## a ring of patches around the player. Each 26 m patch is generated on a worker
## thread and turned into MultiMeshes on the main thread, exactly like terrain.

const PATCH_SIZE := 26.0

var terrain: TerrainWorld
var props: PropLibrary

var _patches: Dictionary = {}
var _tasks: Dictionary = {}
var _results: Dictionary = {}
var _mutex := Mutex.new()
var _queue: Array[Vector2i] = []
var _center := Vector2i(2147483647, 2147483647)
var _radius := 2
var _max_tasks := 2
var _target: Node3D
var _running := true


func _ready() -> void:
	_configure()
	GameSettings.settings_changed.connect(_on_settings_changed)


func set_target(node: Node3D) -> void:
	_target = node


func _on_settings_changed(section: String) -> void:
	if section in ["graphics", "all"]:
		_configure()
		rebuild()
	elif section == "animation":
		if props:
			props.set_anim_speed(GameSettings.anim_factor())


func _configure() -> void:
	# The grass ring always fits inside the render budget.
	var budget: float = float(GameSettings.render_distance)
	_radius = clampi(int(round(budget / (PATCH_SIZE * 2.0))), 1, 3)
	_max_tasks = 1 if GameSettings.quality <= 0 else 2


# ── Streaming ───────────────────────────────────────────────────────────────

func _process(_delta: float) -> void:
	if not _running or terrain == null:
		return
	if _target == null:
		var cam := get_viewport().get_camera_3d()
		if cam:
			_target = cam
	if _target == null:
		return
	var p := _target.global_position
	var c := Vector2i(floori(p.x / PATCH_SIZE), floori(p.z / PATCH_SIZE))
	if c != _center:
		_center = c
		_refresh()
	_harvest()
	_dispatch()


func _refresh() -> void:
	for key in _patches.keys():
		var k: Vector2i = key
		if absi(k.x - _center.x) > _radius + 1 or absi(k.y - _center.y) > _radius + 1:
			var node: Node = _patches[key]
			node.queue_free()
			_patches.erase(key)

	_queue.clear()
	var r := _radius
	var r2 := (r + 1) * (r + 1)
	for dz in range(-r, r + 1):
		for dx in range(-r, r + 1):
			if dx * dx + dz * dz > r2:
				continue
			var key := _center + Vector2i(dx, dz)
			if _patches.has(key) or _tasks.has(key) or _results.has(key):
				continue
			_queue.append(key)
	var c := _center
	_queue.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return (a - c).length_squared() < (b - c).length_squared())


func _dispatch() -> void:
	while _tasks.size() < _max_tasks and not _queue.is_empty():
		var key: Vector2i = _queue.pop_front()
		if _patches.has(key) or _tasks.has(key):
			continue
		_start_task(key)


func _start_task(key: Vector2i) -> void:
	var p := terrain.params
	var task_id := WorkerThreadPool.add_task(func() -> void:
		var data: Dictionary = _build_patch_data(p, key)
		_mutex.lock()
		_results[key] = data
		_mutex.unlock()
	, false, "vegetation_patch")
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
			_build_patch(key, data)


func rebuild() -> void:
	for key in _patches.keys():
		var node: Node = _patches[key]
		node.queue_free()
	_patches.clear()
	_mutex.lock()
	_results.clear()
	_mutex.unlock()
	_queue.clear()
	_center = Vector2i(2147483647, 2147483647)


func _exit_tree() -> void:
	_running = false
	for key in _tasks.keys():
		WorkerThreadPool.wait_for_task_completion(_tasks[key])
	_tasks.clear()


# ── Patch construction (main thread) ────────────────────────────────────────

func _build_patch(patch: Vector2i, data: Dictionary) -> void:
	if absi(patch.x - _center.x) > _radius + 2 or absi(patch.y - _center.y) > _radius + 2:
		return

	var node := Node3D.new()
	node.name = "Patch_%d_%d" % [patch.x, patch.y]
	node.position = Vector3(float(patch.x) * PATCH_SIZE, 0.0, float(patch.y) * PATCH_SIZE)

	_add_category(node, "Grass", props.grass_tuft, data["grass"])
	_add_category(node, "Flowers", props.flower_mesh, data["flowers"])
	_add_category(node, "Herbs", props.herb_mesh, data["herbs"])
	_add_category(node, "Reeds", props.reed_mesh, data["reeds"])

	add_child(node)
	_patches[patch] = node


func _add_category(parent: Node3D, node_name: String, source: Mesh, transforms: Array) -> void:
	if source == null or transforms.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = false
	mm.mesh = source
	mm.instance_count = transforms.size()
	for i in range(transforms.size()):
		mm.set_instance_transform(i, transforms[i])

	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.custom_aabb = AABB(Vector3(-2.0, -6.0, -2.0), Vector3(PATCH_SIZE + 4.0, 14.0, PATCH_SIZE + 4.0))
	parent.add_child(mmi)


# ── Patch generation (worker thread) ────────────────────────────────────────

func _build_patch_data(params: TerrainParams, patch: Vector2i) -> Dictionary:
	var gen := TerrainGenerator.new()
	gen.setup(params)
	var rng := RandomNumberGenerator.new()
	rng.seed = int(params.world_seed) + patch.x * 92837111 + patch.y * 689287499

	var density: float = clampf(GameSettings.grass_density, 0.0, 1.5)
	var empty := {"grass": [], "flowers": [], "herbs": [], "reeds": []}
	if density <= 0.02:
		return empty

	var step: float = 1.2 / maxf(density, 0.2)
	var origin_x := float(patch.x) * PATCH_SIZE
	var origin_z := float(patch.y) * PATCH_SIZE
	var cells: int = int(ceil(PATCH_SIZE / step))
	var n: int = cells + 2

	# One height grid per patch: exact heights, and slope from its neighbours.
	var heights := PackedFloat32Array()
	heights.resize(n * n)
	for j in range(n):
		for i in range(n):
			heights[j * n + i] = gen.sample_height(origin_x + float(i) * step, origin_z + float(j) * step)

	var grass: Array = []
	var flowers: Array = []
	var herbs: Array = []
	var reeds: Array = []

	for j in range(cells):
		for i in range(cells):
			var fx: float = rng.randf()
			var fz: float = rng.randf()
			var x: float = origin_x + (float(i) + fx) * step
			var z: float = origin_z + (float(j) + fz) * step

			# Bilinear height, so every plant sits exactly on the ground even
			# on a slope (a grid lookup alone would float or sink them).
			var h00: float = heights[j * n + i]
			var h10: float = heights[j * n + i + 1]
			var h01: float = heights[(j + 1) * n + i]
			var h11: float = heights[(j + 1) * n + i + 1]
			var h: float = lerpf(lerpf(h00, h10, fx), lerpf(h01, h11, fx), fz)
			if h < TerrainParams.SEA_LEVEL - 1.2:
				continue

			var i0: int = maxi(i - 1, 0)
			var i1: int = mini(i + 1, n - 1)
			var j0: int = maxi(j - 1, 0)
			var j1: int = mini(j + 1, n - 1)
			var dx: float = (heights[j * n + i1] - heights[j * n + i0]) / (float(i1 - i0) * step)
			var dz: float = (heights[j1 * n + i] - heights[j0 * n + i]) / (float(j1 - j0) * step)
			var slope: float = sqrt(dx * dx + dz * dz)

			# Water's edge: reeds and rushes instead of lawn.
			if h < TerrainParams.SEA_LEVEL + 1.8:
				if rng.randf() < 0.42:
					reeds.append(_xform(x, h, z, origin_x, origin_z, rng, 0.8, 1.5))
				continue

			if slope > 0.75:
				continue

			var cover: Vector4 = gen.ground_cover(x, z, h, slope)
			if cover.x <= 0.01:
				continue

			if rng.randf() < cover.x * 0.92:
				grass.append(_xform(x, h, z, origin_x, origin_z, rng, 0.7, 1.45))
			if rng.randf() < cover.y * 0.55:
				flowers.append(_xform(x, h, z, origin_x, origin_z, rng, 0.75, 1.25))
			if rng.randf() < cover.w * 0.24:
				herbs.append(_xform(x, h, z, origin_x, origin_z, rng, 0.7, 1.35))

	return {"grass": grass, "flowers": flowers, "herbs": herbs, "reeds": reeds}


func _xform(x: float, y: float, z: float, origin_x: float, origin_z: float,
		rng: RandomNumberGenerator, s_min: float, s_max: float) -> Transform3D:
	var s: float = rng.randf_range(s_min, s_max)
	var basis := Basis()
	basis = basis.rotated(Vector3.UP, rng.randf() * TAU)
	basis = basis.scaled(Vector3(s, s * rng.randf_range(0.85, 1.3), s))
	return Transform3D(basis, Vector3(x - origin_x, y - 0.04, z - origin_z))
