class_name ForestTerrain
extends Node3D
## Streaming terrain for World G.
##
## The render distance is a hard budget: chunks outside it are freed, the camera
## far plane is pinned just past the fog wall, and the vegetation queue drops any
## job whose chunk has gone. That is what keeps a phone at frame rate — not lower
## detail, but less world.
##
## Vertex colour, consumed by `forest_terrain.gdshader`:
##   r = gravel bank   g = moss   b = bare rock   a = leaf litter / grass

const CHUNK_SIZE := 50.0
const CHUNK_RES: Array[int] = [32, 16, 8]
const MAX_LOD := 2
const COLLISION_RES := 16

var field: ForestField
var trees: Node = null
var understory: Node = null
var player: Node3D = null
var camera: Camera3D = null

var render_distance := 100.0
var material: ShaderMaterial
var build_budget_ms := 5.0

var _chunks: Dictionary = {}
var _queue: Array[Dictionary] = []
var _queued: Dictionary = {}
var _scatter_queue: Array[Dictionary] = []
var _scatter_pending: Dictionary = {}
var _scatter_budget_ms := 5.0
var _acc := 0.0
var _warm_total := 0
var _warm_done := 0


func setup(p_field: ForestField) -> void:
	field = p_field
	material = _make_material()
	_apply_settings()


func _ready() -> void:
	FC.add_listener(_apply_settings)


func _process(_delta: float) -> void:
	if player == null:
		return
	_acc += _delta
	if _acc >= 0.2:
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

	_warm_total = coords.size()
	_warm_done = 0
	for coord in coords:
		_ensure_chunk(coord, _lod_for(_dist(coord)))
		_warm_done += 1
		await get_tree().process_frame


func world_to_chunk(pos: Vector3) -> Vector2i:
	return Vector2i(
		int(floor((pos.x + ForestField.HALF_SIZE) / CHUNK_SIZE)),
		int(floor((pos.z + ForestField.HALF_SIZE) / CHUNK_SIZE)))


func chunk_center(coord: Vector2i) -> Vector3:
	return Vector3(
		-ForestField.HALF_SIZE + (float(coord.x) + 0.5) * CHUNK_SIZE,
		0.0,
		-ForestField.HALF_SIZE + (float(coord.y) + 0.5) * CHUNK_SIZE)


func chunk_count() -> int:
	return _chunks.size()


func instance_count() -> int:
	var total := 0
	for coord in _chunks.keys():
		var data: Dictionary = _chunks[coord]
		for item in data.get("items", []):
			if is_instance_valid(item):
				var mm: MultiMesh = item.multimesh
				if mm != null:
					total += mm.instance_count
	return total


## Trunks near a point, as (x, z, radius) triples — used for simple solidity
## without a physics body per tree.
func trunks_near(pos: Vector3, radius: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var c := world_to_chunk(pos)
	var span := int(ceil(radius / CHUNK_SIZE)) + 1
	for dz in range(-span, span + 1):
		for dx in range(-span, span + 1):
			var data: Variant = _chunks.get(Vector2i(c.x + dx, c.y + dz))
			if data == null:
				continue
			var trunks: PackedFloat32Array = data.get("trunks", PackedFloat32Array())
			for i in range(0, trunks.size(), 3):
				var d := Vector2(trunks[i] - pos.x, trunks[i + 1] - pos.z).length()
				if d < radius + trunks[i + 2]:
					out.append(trunks[i])
					out.append(trunks[i + 1])
					out.append(trunks[i + 2])
	return out


# ---------------------------------------------------------------------------
# Settings
# ---------------------------------------------------------------------------

func _apply_settings() -> void:
	var pres := FC.get_preset()
	render_distance = FC.render_distance
	build_budget_ms = 5.0
	_scatter_budget_ms = 5.0
	if material != null:
		material.set_shader_parameter("water_line", field.water_level if field != null else 14.0)
	var vp := get_viewport()
	if vp != null:
		vp.set("msaa_3d", int(pres.msaa))
		# Internal resolution scale: the cheapest mobile win there is, and it does
		# not change the composition or the feel of the world.
		vp.set("scaling_3d_mode", Viewport.SCALING_3D_MODE_BILINEAR)
		vp.set("scaling_3d_scale", float(pres.get("render_scale", 1.0)))
	if camera != null:
		# Nothing past the fog wall is ever drawn: the far plane sits one half
		# chunk beyond it, which is exactly where the last visible chunk ends.
		camera.far = render_distance + CHUNK_SIZE * 0.5 + 8.0
	_acc = 1.0


# ---------------------------------------------------------------------------
# Streaming
# ---------------------------------------------------------------------------

func _dist(coord: Vector2i) -> float:
	if player == null:
		return 0.0
	var c := chunk_center(coord)
	return Vector2(c.x - player.global_position.x, c.z - player.global_position.z).length()


func _lod_for(dist: float) -> int:
	var bias := int(FC.get_preset().lod_bias)
	var lod := 0
	if dist > render_distance * 0.62:
		lod = 2
	elif dist > render_distance * 0.30:
		lod = 1
	return clampi(lod + bias, 0, MAX_LOD)


func _refresh_stream() -> void:
	var pc := world_to_chunk(player.global_position)
	var radius := int(ceil(render_distance / CHUNK_SIZE)) + 1
	var keep: Dictionary = {}

	for dz in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			var coord := Vector2i(pc.x + dx, pc.y + dz)
			var dist := _dist(coord)
			if dist > render_distance + CHUNK_SIZE * 0.6:
				continue
			keep[coord] = true
			var lod := _lod_for(dist)
			var existing: Variant = _chunks.get(coord)
			if existing == null:
				_enqueue(coord, lod)
			elif int(existing.lod) != lod:
				_enqueue(coord, lod)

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
		var existing: Variant = _chunks.get(coord)
		if existing != null and int(existing.lod) == lod:
			continue
		_ensure_chunk(coord, lod)
		if Time.get_ticks_usec() > deadline:
			break


func _build_scatter_some() -> void:
	if _scatter_queue.is_empty() or trees == null:
		return
	var deadline := Time.get_ticks_usec() + int(_scatter_budget_ms * 1000.0)
	while not _scatter_queue.is_empty():
		var job: Dictionary = _scatter_queue.pop_front()
		var coord: Vector2i = job.coord
		_scatter_pending.erase(coord)
		var data: Variant = _chunks.get(coord)
		if data == null:
			continue
		if data.get("scatter_done", false):
			continue
		var owner_node: Node3D = data.get("node")
		var ctx: Dictionary = trees.populate(coord, job.heights, job.grid_n, CHUNK_SIZE, field,
			float(job.dist), _lod_for(float(job.dist)), owner_node)
		var items: Array = ctx.get("items", [])
		var trunks: PackedFloat32Array = ctx.get("trunks", PackedFloat32Array())
		if understory != null:
			items.append_array(understory.populate(coord, job.heights, job.grid_n, CHUNK_SIZE,
				field, float(job.dist), trunks, owner_node))
		data["items"] = items
		data["trunks"] = trunks
		data["scatter_done"] = true
		if Time.get_ticks_usec() > deadline:
			break


func _ensure_chunk(coord: Vector2i, lod: int) -> void:
	lod = clampi(lod, 0, MAX_LOD)
	var existing: Variant = _chunks.get(coord)
	if existing != null:
		if int(existing.lod) == lod and existing.get("scatter_done", false):
			return
		_free_chunk(coord)

	var node := Node3D.new()
	node.name = "Chunk_%d_%d" % [coord.x, coord.y]
	add_child(node)

	var mi := MeshInstance3D.new()
	mi.material_override = material
	node.add_child(mi)

	var build := _build_mesh(coord, lod)
	mi.mesh = build.mesh

	var dist := _dist(coord)
	var data := {
		"node": node,
		"mesh": mi,
		"lod": lod,
		"items": [],
		"trunks": PackedFloat32Array(),
		"scatter_done": false,
		"coord": coord,
	}
	_chunks[coord] = data

	if dist <= render_distance * 0.75:
		_build_collider(node, coord)

	if dist <= render_distance + CHUNK_SIZE:
		_scatter_queue.append({
			"coord": coord,
			"heights": build.heights,
			"grid_n": build.grid_n,
			"dist": dist,
		})
		_scatter_pending[coord] = true


func _free_chunk(coord: Vector2i) -> void:
	var data: Variant = _chunks.get(coord)
	if data == null:
		return
	var node: Node3D = data.node
	if is_instance_valid(node):
		node.queue_free()
	_chunks.erase(coord)


# ---------------------------------------------------------------------------
# Mesh
# ---------------------------------------------------------------------------

func _build_mesh(coord: Vector2i, lod: int) -> Dictionary:
	var res: int = CHUNK_RES[lod]
	var step := CHUNK_SIZE / float(res)
	var ox := -ForestField.HALF_SIZE + float(coord.x) * CHUNK_SIZE
	var oz := -ForestField.HALF_SIZE + float(coord.y) * CHUNK_SIZE

	var gn := res + 3
	var heights := PackedFloat32Array()
	heights.resize(gn * gn)
	for j in range(gn):
		var z := oz + (float(j) - 1.0) * step
		var row := j * gn
		for i in range(gn):
			heights[row + i] = field.get_height(ox + (float(i) - 1.0) * step, z)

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

			var n := Vector3(
				(heights[gi - 1] - heights[gi + 1]) * inv,
				1.0,
				(heights[gi - gn] - heights[gi + gn]) * inv).normalized()
			normals[idx] = n
			uvs[idx] = Vector2(x, z) * 0.02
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
	return {"mesh": mesh, "heights": heights, "grid_n": gn}


func _vertex_color(h: float, n: Vector3, x: float, z: float) -> Color:
	var slope := 1.0 - clampf(n.y, 0.0, 1.0)
	var patch := field.sample_patch(x, z)

	# Gravel bars: just above the water, close to the river.
	var gravel := field.gravel_at(x, z)
	gravel *= 1.0 - smoothstep(0.25, 0.55, slope)

	# Moss: gentle ground, patchy.
	var moss := (1.0 - smoothstep(0.10, 0.42, slope)) * smoothstep(0.35, 0.85, patch)
	moss *= 1.0 - gravel

	# Rock: steep faces.
	var rock := smoothstep(0.38, 0.68, slope)

	# Litter everywhere else.
	var litter := clampf(1.0 - gravel - moss - rock, 0.0, 1.0)
	return Color(gravel, moss, rock, litter)


func _build_collider(node: Node3D, coord: Vector2i) -> void:
	var body := StaticBody3D.new()
	body.name = "Collision"
	body.collision_layer = 1
	body.collision_mask = 0
	node.add_child(body)

	var shape := CollisionShape3D.new()
	body.add_child(shape)

	var res := COLLISION_RES
	var step := CHUNK_SIZE / float(res)
	var ox := -ForestField.HALF_SIZE + float(coord.x) * CHUNK_SIZE
	var oz := -ForestField.HALF_SIZE + float(coord.y) * CHUNK_SIZE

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


# ---------------------------------------------------------------------------
# Material
# ---------------------------------------------------------------------------

func _make_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/forest_terrain.gdshader")
	mat.set_shader_parameter("macro_noise", _noise_texture(1337, 0.004, 5))
	mat.set_shader_parameter("detail_noise", _noise_texture(4242, 0.09, 4))
	mat.set_shader_parameter("water_line", field.water_level if field != null else 14.0)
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
