class_name HighlandTerrainChunk
extends Node3D
## One 512 m tile of terrain: mesh + collision, rebuilt when its LOD changes.
##
## OWNER: pillar 1 (World / Terrain).
##
## A chunk owns three things and nothing else:
##   * a MeshInstance3D whose ArrayMesh is regenerated at a given LOD
##   * an optional StaticBody3D with a trimesh collider (near chunks only)
##   * the vertex colours that tell the terrain shader what biome it is
##
## Cracks between two LODs are hidden with a downward "skirt" ring around the
## tile: the fine side has extra vertices on the shared edge, the skirt fills
## the sliver, and the seam is invisible because it points at the ground.

const LOD_SEGMENTS: PackedInt32Array = [128, 64, 32, 16]
const SKIRT_DEPTH := 10.0
const MICRO_BY_LOD: PackedFloat32Array = [1.0, 0.55, 0.0, 0.0]

# Biome palette. Kept here so all four agents agree on what "grass" looks like.
const C_SAND := Color(0.78, 0.73, 0.58)
const C_WET_SAND := Color(0.55, 0.52, 0.44)
const C_GRASS_LUSH := Color(0.24, 0.38, 0.17)
const C_GRASS_DRY := Color(0.46, 0.45, 0.25)
const C_SCRUB := Color(0.38, 0.36, 0.24)
const C_DIRT := Color(0.35, 0.29, 0.22)
const C_ROCK := Color(0.44, 0.42, 0.41)
const C_ROCK_DARK := Color(0.29, 0.28, 0.29)
const C_SNOW := Color(0.93, 0.95, 0.99)
const C_GRAVEL := Color(0.66, 0.63, 0.56)
const C_GRAVEL_WET := Color(0.44, 0.43, 0.40)

var cx: int = 0
var cy: int = 0
var chunk_size: float = 512.0
var lod: int = -1
var built_lod: int = -1
var has_collision: bool = false

var mesh_instance: MeshInstance3D
var body: StaticBody3D

var _gen: HighlandTerrainGenerator
var _material: Material
var _origin := Vector3.ZERO
var _heights := PackedFloat32Array()
var _segments: int = 0


func setup(gen: HighlandTerrainGenerator, chunk_x: int, chunk_y: int, size: float, material: Material) -> void:
	_gen = gen
	cx = chunk_x
	cy = chunk_y
	chunk_size = size
	_material = material
	name = "Chunk_%d_%d" % [cx, cy]

	mesh_instance = MeshInstance3D.new()
	mesh_instance.name = "Mesh"
	mesh_instance.material_override = material
	mesh_instance.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(mesh_instance)

	body = StaticBody3D.new()
	body.name = "Body"
	body.collision_layer = 1
	body.collision_mask = 0
	add_child(body)

	_origin = Vector3(
		-HighlandTerrainGenerator.HALF_WORLD + float(cx) * chunk_size,
		0.0,
		-HighlandTerrainGenerator.HALF_WORLD + float(cy) * chunk_size
	)
	position = _origin


## Build (or rebuild) the mesh at `level`. Cheap no-op if already at that LOD.
func ensure_lod(level: int, want_collision: bool) -> void:
	if built_lod == level and has_collision == want_collision:
		return
	build(level, want_collision)


func build(level: int, want_collision: bool) -> void:
	built_lod = level
	lod = level
	_segments = LOD_SEGMENTS[clampi(level, 0, LOD_SEGMENTS.size() - 1)]

	var seg := _segments
	var step := chunk_size / float(seg)
	var side := seg + 1
	var count := side * side
	var micro_amp := MICRO_BY_LOD[clampi(level, 0, MICRO_BY_LOD.size() - 1)] * 2.2

	_heights.resize(count)

	var positions := PackedVector3Array()
	var normals := PackedVector3Array()
	var tangents := PackedFloat32Array()
	var colors := PackedColorArray()
	var uvs := PackedVector2Array()
	var micros := PackedFloat32Array()

	positions.resize(count)
	normals.resize(count)
	tangents.resize(count * 4)
	colors.resize(count)
	uvs.resize(count)
	micros.resize(count)

	# --- 1. sample the heightfield ------------------------------------------
	for j in side:
		var wz := _origin.z + float(j) * step
		var row := j * side
		for i in side:
			var wx := _origin.x + float(i) * step
			var m := _gen.micro_at(wx, wz)
			micros[row + i] = m
			var h := _gen.height_at(wx, wz)
			if micro_amp > 0.0:
				h += m * micro_amp
			_heights[row + i] = h
			positions[row + i] = Vector3(float(i) * step, h, float(j) * step)
			uvs[row + i] = Vector2(wx, wz) * 0.02

	# --- 2. normals + tangents + biome colours ------------------------------
	for j in side:
		var jm := maxi(j - 1, 0)
		var jp := mini(j + 1, seg)
		var row := j * side
		for i in side:
			var im := maxi(i - 1, 0)
			var ip := mini(i + 1, seg)
			var dx := (_heights[row + ip] - _heights[row + im]) / (float(ip - im) * step)
			var dz := (_heights[jp * side + i] - _heights[jm * side + i]) / (float(jp - jm) * step)
			var n := Vector3(-dx, 1.0, -dz).normalized()
			var k := row + i
			normals[k] = n

			var t := Vector3(1.0, 0.0, 0.0)
			t = t - n * n.dot(t)
			if t.length_squared() < 0.0001:
				t = Vector3(0.0, 0.0, 1.0)
			t = t.normalized()
			tangents[k * 4] = t.x
			tangents[k * 4 + 1] = t.y
			tangents[k * 4 + 2] = t.z
			tangents[k * 4 + 3] = 1.0

			colors[k] = _biome_color(
				_origin.x + float(i) * step,
				_origin.z + float(j) * step,
				_heights[k],
				1.0 - n.y,
				micros[k]
			)

	# --- 3. indices, clockwise seen from above = front-facing ---------------
	var indices := PackedInt32Array()
	indices.resize(seg * seg * 6)
	var ptr := 0
	for j in seg:
		var row := j * side
		var next := (j + 1) * side
		for i in seg:
			var a := row + i
			var b := a + 1
			var c := next + i
			var d := c + 1
			indices[ptr] = a
			indices[ptr + 1] = b
			indices[ptr + 2] = c
			indices[ptr + 3] = b
			indices[ptr + 4] = d
			indices[ptr + 5] = c
			ptr += 6

	var tri_end := indices.size()
	var top_count := positions.size()

	# --- 4. skirt: duplicate the border ring 10 m lower, stitch outward -----
	var ring := _skirt_ring(seg, side)
	for idx in ring:
		positions.append(positions[idx] + Vector3(0.0, -SKIRT_DEPTH, 0.0))
		normals.append(normals[idx])
		tangents.append(tangents[idx * 4])
		tangents.append(tangents[idx * 4 + 1])
		tangents.append(tangents[idx * 4 + 2])
		tangents.append(tangents[idx * 4 + 3])
		colors.append(colors[idx])
		uvs.append(uvs[idx])

	for k in ring.size() - 1:
		var t0 := ring[k]
		var t1 := ring[k + 1]
		var b0 := top_count + k
		var b1 := top_count + k + 1
		indices.append(t0)
		indices.append(b0)
		indices.append(t1)
		indices.append(t1)
		indices.append(b0)
		indices.append(b1)

	# --- 5. upload ----------------------------------------------------------
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = positions
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TANGENT] = tangents
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh_instance.mesh = mesh
	mesh_instance.custom_aabb = AABB(
		Vector3(0.0, -SKIRT_DEPTH - 220.0, 0.0),
		Vector3(chunk_size, HighlandTerrainGenerator.MAX_HEIGHT + 320.0, chunk_size)
	)

	# --- 6. collision (visible surface only, never the skirt) ---------------
	_build_collision(want_collision, positions, indices, tri_end)


func _skirt_ring(seg: int, side: int) -> PackedInt32Array:
	var ring := PackedInt32Array()
	for i in range(0, seg):
		ring.append(i)                       # top edge, left -> right
	for j in range(0, seg):
		ring.append(j * side + seg)          # right edge, top -> bottom
	for i in range(seg, 0, -1):
		ring.append(seg * side + i)          # bottom edge, right -> left
	for j in range(seg, 0, -1):
		ring.append(j * side)                # left edge, bottom -> top
	ring.append(0)                           # close the loop
	return ring


func _build_collision(want: bool, positions: PackedVector3Array, indices: PackedInt32Array, tri_end: int) -> void:
	if not want:
		if has_collision:
			for child in body.get_children():
				child.queue_free()
			has_collision = false
		return

	var faces := PackedVector3Array()
	faces.resize(tri_end)
	for t in tri_end:
		faces[t] = positions[indices[t]]

	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	shape.backface_collision = false

	var col: CollisionShape3D = null
	for child in body.get_children():
		if child is CollisionShape3D:
			col = child
			break
	if col == null:
		col = CollisionShape3D.new()
		col.name = "Shape"
		body.add_child(col)
	col.shape = shape
	has_collision = true


## The biome paint job. Reads like a table of "if the ground is X, it is Y".
func _biome_color(wx: float, wz: float, h: float, steep: float, micro: float) -> Color:
	var wet := _gen.moisture_at(wx, wz)
	var c := C_GRASS_LUSH.lerp(C_GRASS_DRY, clampf(1.0 - wet * 1.25, 0.0, 1.0))

	# Dry lowland scrub, then dirt where it gets steeper.
	c = c.lerp(C_SCRUB, clampf((1.0 - wet) * 0.45, 0.0, 1.0))
	c = c.lerp(C_DIRT, clampf(steep * 0.9 - 0.12, 0.0, 0.35))

	# Rock takes over on slopes.
	var rock := C_ROCK.lerp(C_ROCK_DARK, clampf(steep * 1.3, 0.0, 1.0))
	c = c.lerp(rock, smoothstep(0.30, 0.62, steep))

	# Snow line, with a noisy edge and nothing clinging to cliffs.
	var snow_edge := HighlandTerrainGenerator.SNOW_LINE + micro * 55.0
	var snow := smoothstep(snow_edge - 45.0, snow_edge + 25.0, h) * (1.0 - smoothstep(0.35, 0.7, steep))
	c = c.lerp(C_SNOW, clampf(snow, 0.0, 1.0))

	# Beaches, and darker wet sand right at the waterline.
	if h < HighlandTerrainGenerator.SEA_LEVEL + 4.0:
		var beach := 1.0 - smoothstep(HighlandTerrainGenerator.SEA_LEVEL + 0.5, HighlandTerrainGenerator.SEA_LEVEL + 4.0, h)
		c = c.lerp(C_SAND, beach)
		if h < HighlandTerrainGenerator.SEA_LEVEL + 0.8:
			c = c.lerp(C_WET_SAND, 0.55)

	# River banks: damp earth, and pale shingle bars where the river drops it.
	if h < HighlandTerrainGenerator.SEA_LEVEL + 220.0 and _gen.is_bank(wx, wz):
		c = c.lerp(C_DIRT, 0.35)
		if _gen.is_gravel(wx, wz):
			c = c.lerp(C_GRAVEL, 0.85)
			if h < HighlandTerrainGenerator.SEA_LEVEL + 1.6:
				c = c.lerp(C_GRAVEL_WET, 0.55)

	return c


func free_chunk() -> void:
	if mesh_instance:
		mesh_instance.mesh = null
	queue_free()
