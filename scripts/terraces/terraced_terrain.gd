class_name TerracedTerrain
extends Node3D
## Streaming, LOD'd terrain mesh built from `TerracedField`.
##
## * The world is split into 250 m chunks. Each chunk picks an LOD from its
##   distance to the player and is rebuilt only when that LOD changes.
## * Chunks are built inside a per-frame time budget, so streaming never stalls
##   the frame, and a `warmup()` coroutine builds the first ring before play.
## * Near chunks get a trimesh collider (exact match with the visual mesh).
## * Vertex colours carry the rock/snow/sand/grass weights the terrain shader
##   blends with — no textures needed, nothing to author.

const CHUNK_SIZE := 250.0
const CHUNK_RES: Array[int] = [64, 32, 16, 8]
const MAX_LOD := 3
const COLLISION_RES := 32

var field: TerracedField
var scatter: Node = null          # optional: TerracedScatter, receives build/free calls
var player: Node3D = null

var view_distance := 1500.0
var collision_distance := 300.0
var build_budget_ms := 7.0
var lod_offset := 0

var material: ShaderMaterial

var _chunks: Dictionary = {}       # Vector2i -> { node, mesh, body, lod, scatter }
var _queue: Array[Dictionary] = []
var _queued: Dictionary = {}       # Vector2i -> lod
## Vegetation is built in its own queue, one chunk per budget window, so a
## chunk never pays for its terrain mesh and its plants in the same frame.
var _scatter_queue: Array[Dictionary] = []
var _scatter_pending: Dictionary = {}
var scatter_budget_ms := 6.0
var _acc := 0.0
var _warmup_total := 0
var _warmup_done := 0


func setup(p_field: TerracedField) -> void:
	field = p_field
	material = _make_material()
	_apply_settings()


func _ready() -> void:
	set_process(true)
	TS.add_listener(_apply_settings)


func _process(delta: float) -> void:
	if player == null:
		return
	_acc += delta
	if _acc >= 0.25:
		_acc = 0.0
		_refresh_stream()
	_build_some()
	_build_scatter_some()


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

func warmup(center: Vector3, ring: int = 1) -> void:
	var c := world_to_chunk(center)
	var coords: Array[Vector2i] = []
	for dz in range(-ring, ring + 1):
		for dx in range(-ring, ring + 1):
			coords.append(Vector2i(c.x + dx, c.y + dz))
	coords.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return Vector2(a - c).length_squared() < Vector2(b - c).length_squared())

	_warmup_total = coords.size()
	_warmup_done = 0
	for coord in coords:
		_ensure_chunk(coord, _lod_for_distance(_dist_to_player(coord)))
		_warmup_done += 1
		await get_tree().process_frame


func warmup_progress() -> float:
	if _warmup_total <= 0:
		return 1.0
	return clampf(float(_warmup_done) / float(_warmup_total), 0.0, 1.0)


func world_to_chunk(pos: Vector3) -> Vector2i:
	return Vector2i(
		int(floor((pos.x + TerracedField.HALF_SIZE) / CHUNK_SIZE)),
		int(floor((pos.z + TerracedField.HALF_SIZE) / CHUNK_SIZE)))


func chunk_center(coord: Vector2i) -> Vector3:
	return Vector3(
		-TerracedField.HALF_SIZE + (float(coord.x) + 0.5) * CHUNK_SIZE,
		0.0,
		-TerracedField.HALF_SIZE + (float(coord.y) + 0.5) * CHUNK_SIZE)


func chunk_count() -> int:
	return _chunks.size()


func height_at(x: float, z: float) -> float:
	return field.get_height(x, z)


# ---------------------------------------------------------------------------
# Settings
# ---------------------------------------------------------------------------

func _apply_settings() -> void:
	var pres := TS.get_preset()
	view_distance = float(pres.view_distance)
	collision_distance = float(pres.collision_distance)
	lod_offset = int(pres.lod_offset)
	build_budget_ms = 7.0 if pres.lod_offset == 0 else 9.0

	if material != null:
		material.set_shader_parameter("snow_amount", 1.0)
		material.set_shader_parameter("rock_amount", 1.0)
		material.set_shader_parameter("height_max", field.max_height if field != null else 640.0)
		var vp := get_viewport()
		if vp != null:
			vp.set("msaa_3d", int(pres.msaa))
	_acc = 1.0  # force a stream refresh on the next frame


# ---------------------------------------------------------------------------
# Streaming
# ---------------------------------------------------------------------------

func _dist_to_player(coord: Vector2i) -> float:
	if player == null:
		return 0.0
	var c := chunk_center(coord)
	return Vector2(c.x - player.global_position.x, c.z - player.global_position.z).length()


func _lod_for_distance(dist: float) -> int:
	var lod := 0
	if dist > view_distance * 0.62:
		lod = 3
	elif dist > view_distance * 0.32:
		lod = 2
	elif dist > view_distance * 0.13:
		lod = 1
	return clampi(lod + lod_offset, 0, MAX_LOD)


func _refresh_stream() -> void:
	var pc := world_to_chunk(player.global_position)
	var radius := int(ceil(view_distance / CHUNK_SIZE)) + 1
	var keep: Dictionary = {}

	for dz in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			var coord := Vector2i(pc.x + dx, pc.y + dz)
			var dist := _dist_to_player(coord)
			if dist > view_distance + CHUNK_SIZE * 0.7:
				continue
			keep[coord] = true
			var lod := _lod_for_distance(dist)
			var existing: Variant = _chunks.get(coord)
			if existing == null:
				_enqueue(coord, lod)
			elif int(existing.lod) != lod:
				_enqueue(coord, lod)
			elif existing.scatter == null and scatter != null \
					and dist <= float(TS.get_preset().scatter_distance) \
					and not _scatter_pending.has(coord) and not _queued.has(coord):
				# The chunk was built out of scatter range and has since been
				# approached: rebuild it so the vegetation appears.
				_enqueue(coord, lod)

	# Drop chunks that left the view.
	for coord in _chunks.keys():
		if not keep.has(coord):
			_free_chunk(coord)


func _enqueue(coord: Vector2i, lod: int) -> void:
	if _queued.has(coord) and int(_queued[coord]) == lod:
		return
	_queued[coord] = lod
	_queue.append({"coord": coord, "lod": lod})


func _build_some() -> void:
	if _queue.is_empty():
		return
	var deadline := Time.get_ticks_usec() + int(build_budget_ms * 1000.0)
	while not _queue.is_empty():
		var job: Dictionary = _queue.pop_front()
		var coord: Vector2i = job.coord
		var lod: int = job.lod
		_queued.erase(coord)
		# A newer job may have superseded this one.
		var existing: Variant = _chunks.get(coord)
		if existing != null and int(existing.lod) == lod:
			continue
		_ensure_chunk(coord, lod)
		if Time.get_ticks_usec() > deadline:
			break


func _ensure_chunk(coord: Vector2i, lod: int) -> void:
	lod = clampi(lod, 0, MAX_LOD)
	var existing: Variant = _chunks.get(coord)
	if existing != null:
		if int(existing.lod) == lod:
			return
		_free_chunk(coord)

	var node := Node3D.new()
	node.name = "Chunk_%d_%d" % [coord.x, coord.y]
	add_child(node)

	var mesh_instance := MeshInstance3D.new()
	mesh_instance.material_override = material
	mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	node.add_child(mesh_instance)

	var data := {
		"node": node,
		"mesh": mesh_instance,
		"body": null,
		"lod": lod,
		"scatter": null,
		"coord": coord,
	}

	var dist := _dist_to_player(coord)
	var build := _build_mesh(coord, lod)
	mesh_instance.mesh = build.mesh

	if dist <= collision_distance:
		data.body = _build_collider(node, coord)

	_chunks[coord] = data

	if scatter != null and dist <= float(TS.get_preset().scatter_distance):
		_scatter_queue.append({"coord": coord, "heights": build.heights, "grid_n": build.grid_n})
		_scatter_pending[coord] = true


func _build_scatter_some() -> void:
	if _scatter_queue.is_empty() or scatter == null:
		return
	var deadline := Time.get_ticks_usec() + int(scatter_budget_ms * 1000.0)
	while not _scatter_queue.is_empty():
		var job: Dictionary = _scatter_queue.pop_front()
		var coord: Vector2i = job.coord
		_scatter_pending.erase(coord)
		var data: Variant = _chunks.get(coord)
		if data == null or data.scatter != null:
			continue  # the chunk streamed out again before its plants were built
		data.scatter = scatter.build_chunk(coord, job.heights, job.grid_n, CHUNK_SIZE, field)
		if Time.get_ticks_usec() > deadline:
			break


func _free_chunk(coord: Vector2i) -> void:
	var data: Variant = _chunks.get(coord)
	if data == null:
		return
	if data.scatter != null and scatter != null:
		scatter.free_chunk(data.scatter)
	var node: Node3D = data.node
	if is_instance_valid(node):
		node.queue_free()
	_chunks.erase(coord)


# ---------------------------------------------------------------------------
# Mesh building
# ---------------------------------------------------------------------------

func _build_mesh(coord: Vector2i, lod: int) -> Dictionary:
	var res: int = CHUNK_RES[lod]
	var step := CHUNK_SIZE / float(res)
	var ox := -TerracedField.HALF_SIZE + float(coord.x) * CHUNK_SIZE
	var oz := -TerracedField.HALF_SIZE + float(coord.y) * CHUNK_SIZE

	# Sample one extra ring on each side so normals come from the grid instead
	# of three more height queries per vertex.
	var gn := res + 3
	var heights := PackedFloat32Array()
	heights.resize(gn * gn)
	for j in range(gn):
		var z := oz + (float(j) - 1.0) * step
		var row := j * gn
		for i in range(gn):
			var x := ox + (float(i) - 1.0) * step
			heights[row + i] = field.get_height(x, z)

	var vcount := (res + 1) * (res + 1)
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	verts.resize(vcount)
	normals.resize(vcount)
	uvs.resize(vcount)
	colors.resize(vcount)

	var inv := 1.0 / (2.0 * step)
	for j in range(res + 1):
		for i in range(res + 1):
			var idx := j * (res + 1) + i
			var gi := (j + 1) * gn + (i + 1)
			var h := heights[gi]
			var x := ox + float(i) * step
			var z := oz + float(j) * step
			verts[idx] = Vector3(x, h, z)

			var hl := heights[gi - 1]
			var hr := heights[gi + 1]
			var hd := heights[gi - gn]
			var hu := heights[gi + gn]
			var n := Vector3((hl - hr) * inv, 1.0, (hd - hu) * inv).normalized()
			normals[idx] = n
			uvs[idx] = Vector2(x, z) * 0.01
			colors[idx] = _vertex_color(h, n, x, z)

	var indices := PackedInt32Array()
	indices.resize(res * res * 6)
	var w := res + 1
	var k := 0
	for j in range(res):
		for i in range(res):
			var i0 := j * w + i
			var i1 := i0 + 1
			var i2 := i0 + w
			var i3 := i2 + 1
			# Godot's front face is clockwise seen from the front, i.e. the
			# opposite of the right-hand rule — verified against PlaneMesh.
			indices[k] = i0
			indices[k + 1] = i1
			indices[k + 2] = i2
			indices[k + 3] = i1
			indices[k + 4] = i3
			indices[k + 5] = i2
			k += 6



	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)

	return {"mesh": mesh, "heights": heights, "grid_n": gn, "step": step, "origin": Vector2(ox, oz)}


func _vertex_color(h: float, n: Vector3, x: float, z: float) -> Color:
	var slope := 1.0 - clampf(n.y, 0.0, 1.0)
	var hn := clampf(h / field.max_height, 0.0, 1.0)

	# Rock: steep faces, plus broken patches on gentle high ground.
	var rock := smoothstep(0.20, 0.46, slope)
	var patch := field.sample_patch(x, z)
	rock = maxf(rock, smoothstep(0.56, 0.92, patch) * smoothstep(0.10, 0.34, slope) * 0.9)
	rock *= 0.85 + 0.15 * smoothstep(0.35, 0.9, hn)

	# Snow: high altitude, away from cliffs, with a wind-blown patchiness.
	var snow_alt := smoothstep(0.58, 0.76, hn)
	var snow := snow_alt * (1.0 - smoothstep(0.34, 0.66, slope))
	snow = maxf(snow, smoothstep(0.78, 0.90, hn) * (1.0 - smoothstep(0.45, 0.8, slope)))
	snow *= 0.75 + 0.25 * smoothstep(0.25, 0.75, patch)

	# Sand / silt near water level and on the flats beside rivers.
	var sand := 1.0 - smoothstep(10.5, 19.0, h)
	sand *= 1.0 - smoothstep(0.18, 0.42, slope)

	var grass := clampf(1.0 - rock - snow - sand, 0.0, 1.0)
	return Color(rock, snow, sand, grass)


func _build_collider(node: Node3D, coord: Vector2i) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "Collision"
	body.collision_layer = 1
	body.collision_mask = 0
	node.add_child(body)

	var shape := CollisionShape3D.new()
	body.add_child(shape)

	var res := COLLISION_RES
	var step := CHUNK_SIZE / float(res)
	var ox := -TerracedField.HALF_SIZE + float(coord.x) * CHUNK_SIZE
	var oz := -TerracedField.HALF_SIZE + float(coord.y) * CHUNK_SIZE

	var grid := PackedVector3Array()
	grid.resize((res + 1) * (res + 1))
	for j in range(res + 1):
		var z := oz + float(j) * step
		for i in range(res + 1):
			var x := ox + float(i) * step
			grid[j * (res + 1) + i] = Vector3(x, field.get_height(x, z), z)

	var faces := PackedVector3Array()
	faces.resize(res * res * 6)
	var w := res + 1
	var k := 0
	for j in range(res):
		for i in range(res):
			var a := grid[j * w + i]
			var b := grid[j * w + i + 1]
			var c := grid[(j + 1) * w + i]
			var d := grid[(j + 1) * w + i + 1]
			faces[k] = a
			faces[k + 1] = b
			faces[k + 2] = c
			faces[k + 3] = b
			faces[k + 4] = d
			faces[k + 5] = c
			k += 6

	var concave := ConcavePolygonShape3D.new()
	concave.set_faces(faces)
	shape.shape = concave
	return body


# ---------------------------------------------------------------------------
# Material
# ---------------------------------------------------------------------------

func _make_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/terraced_terrain.gdshader")
	mat.set_shader_parameter("macro_noise", _noise_texture(1337, 0.006, 5))
	mat.set_shader_parameter("detail_noise", _noise_texture(4242, 0.055, 4))
	mat.set_shader_parameter("height_max", field.max_height if field != null else 640.0)
	return mat


func _noise_texture(p_seed: int, freq: float, octaves: int) -> NoiseTexture2D:
	var noise := FastNoiseLite.new()
	noise.seed = p_seed
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = freq
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = octaves
	noise.fractal_gain = 0.5

	var tex := NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.noise = noise
	return tex
