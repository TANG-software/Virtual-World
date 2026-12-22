class_name HighlandMeshBuilder
extends RefCounted
## Tiny flat-shaded mesh builder for procedural props.
##
## OWNER: pillar 1 (World / Terrain), but free for any pillar to use.
##
## Everything the world needs that is not terrain — trees, rocks, grass, and
## later buildings — is assembled from cones, cylinders, blobs and quads here.
## Faces are flat-shaded (three unique vertices per triangle) because that is
## what makes low-poly foliage read as crisp shapes instead of mush.
##
## Vertex colour carries two things:
##   rgb = albedo tint
##   a   = sway weight (0 at the base of a plant, 1 at the tip)

var verts := PackedVector3Array()
var normals := PackedVector3Array()
var colors := PackedColorArray()
var uvs := PackedVector2Array()


func is_empty() -> bool:
	return verts.is_empty()


func clear() -> void:
	verts.clear()
	normals.clear()
	colors.clear()
	uvs.clear()


func _push(v: Vector3, n: Vector3, c: Color, uv: Vector2) -> void:
	verts.append(v)
	normals.append(n)
	colors.append(c)
	uvs.append(uv)


## Add one triangle. With `outward` set, the winding is corrected so the face
## points away from that point — which removes every "inside-out" bug.
func add_tri(a: Vector3, b: Vector3, c: Vector3, color: Color, sway: float, outward := Vector3.ZERO, check := false) -> void:
	var n := (b - a).cross(c - a)
	if n.length_squared() < 1e-12:
		return
	n = n.normalized()
	if check:
		var centroid := (a + b + c) / 3.0
		if n.dot(centroid - outward) < 0.0:
			var tmp := b
			b = c
			c = tmp
			n = -n
	var col := Color(color.r, color.g, color.b, sway)
	_push(a, n, col, Vector2(0.0, 0.0))
	_push(b, n, col, Vector2(1.0, 0.0))
	_push(c, n, col, Vector2(1.0, 1.0))


func add_quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color, sway_a: float, sway_b: float, double_sided := true) -> void:
	var n := (b - a).cross(c - a)
	if n.length_squared() < 1e-12:
		return
	n = n.normalized()
	var ca := Color(color.r, color.g, color.b, sway_a)
	var cb := Color(color.r, color.g, color.b, sway_b)
	_push(a, n, ca, Vector2(0.0, 1.0))
	_push(b, n, ca, Vector2(1.0, 1.0))
	_push(c, n, cb, Vector2(1.0, 0.0))
	_push(a, n, ca, Vector2(0.0, 1.0))
	_push(c, n, cb, Vector2(1.0, 0.0))
	_push(d, n, cb, Vector2(0.0, 0.0))
	if double_sided:
		_push(a, -n, ca, Vector2(0.0, 1.0))
		_push(c, -n, cb, Vector2(1.0, 0.0))
		_push(b, -n, ca, Vector2(1.0, 1.0))
		_push(a, -n, ca, Vector2(0.0, 1.0))
		_push(d, -n, cb, Vector2(0.0, 0.0))
		_push(c, -n, cb, Vector2(1.0, 0.0))


## A cone standing on `base`. Used for conifer crowns and rock spires.
func add_cone(base: Vector3, radius: float, height: float, segments: int, color: Color, sway_base: float, sway_top: float) -> void:
	var apex := base + Vector3(0.0, height, 0.0)
	var axis := base + Vector3(0.0, height * 0.35, 0.0)
	var ring: Array[Vector3] = []
	for i in segments:
		var a := TAU * float(i) / float(segments)
		ring.append(base + Vector3(cos(a) * radius, 0.0, sin(a) * radius))

	for i in segments:
		var p0 := ring[i]
		var p1 := ring[(i + 1) % segments]
		add_tri(p0, p1, apex, color, sway_top, axis, true)
		add_tri(p0, p1, base, color.darkened(0.25), sway_base, base + Vector3(0.0, -1.0, 0.0), true)


func add_cylinder(base: Vector3, r_bottom: float, r_top: float, height: float, segments: int, color: Color, sway_base: float, sway_top: float) -> void:
	var top := base + Vector3(0.0, height, 0.0)
	var axis := base + Vector3(0.0, height * 0.5, 0.0)
	var lower: Array[Vector3] = []
	var upper: Array[Vector3] = []
	for i in segments:
		var a := TAU * float(i) / float(segments)
		var d := Vector3(cos(a), 0.0, sin(a))
		lower.append(base + d * r_bottom)
		upper.append(top + d * r_top)

	for i in segments:
		var j := (i + 1) % segments
		var p0 := lower[i]
		var p1 := lower[j]
		var p2 := upper[j]
		var p3 := upper[i]
		add_tri(p0, p1, p2, color, sway_top, axis, true)
		add_tri(p0, p2, p3, color, sway_top, axis, true)
		# caps
		add_tri(p0, p1, base, color.darkened(0.3), sway_base, base + Vector3(0.0, -1.0, 0.0), true)
		add_tri(p3, p2, top, color.lightened(0.08), sway_top, top + Vector3(0.0, 1.0, 0.0), true)


## A single tapered blade: wide at the base, a point at the tip, visible from
## both sides, sway increasing with height. Rectangle quads read as paper strips;
## a taper is what makes grass look like grass.
func add_blade(base_l: Vector3, base_r: Vector3, tip: Vector3, color: Color, sway_tip: float) -> void:
	var n := (base_r - base_l).cross(tip - base_l)
	if n.length_squared() < 1e-12:
		return
	n = n.normalized()
	var c_base := Color(color.r, color.g, color.b, 0.0)
	var c_tip := Color(color.r, color.g, color.b, sway_tip)
	for side in 2:
		var nn: Vector3 = n if side == 0 else -n
		_push(base_l, nn, c_base, Vector2(0.0, 1.0))
		_push(base_r, nn, c_base, Vector2(1.0, 1.0))
		_push(tip, nn, c_tip, Vector2(0.5, 0.0))


## A tapered limb between two arbitrary points — branches, stems, roots.
## Cylinders alone can only stand straight up, which is why procedural trees
## look like traffic cones; this is the primitive that fixes that.
func add_limb(from: Vector3, to: Vector3, r0: float, r1: float, segments: int, color: Color, sway_a: float, sway_b: float) -> void:
	var axis := to - from
	var length := axis.length()
	if length < 1e-4:
		return
	var dir := axis / length
	var up := Vector3.UP if absf(dir.y) < 0.94 else Vector3.RIGHT
	var side := dir.cross(up).normalized()
	var side2 := dir.cross(side).normalized()
	var mid := (from + to) * 0.5

	for i in segments:
		var a0 := TAU * float(i) / float(segments)
		var a1 := TAU * float(i + 1) / float(segments)
		var d0 := side * cos(a0) + side2 * sin(a0)
		var d1 := side * cos(a1) + side2 * sin(a1)
		var p0 := from + d0 * r0
		var p1 := from + d1 * r0
		var p2 := to + d1 * r1
		var p3 := to + d0 * r1
		add_tri(p0, p1, p2, color, sway_b, mid, true)
		add_tri(p0, p2, p3, color, sway_b, mid, true)


## A jittered low-poly sphere. Rocks, bushes and tree canopies are all blobs.
func add_blob(center: Vector3, radius: float, segments: int, rings: int, jitter: float, rng: RandomNumberGenerator, color: Color, sway: float) -> void:
	var grid: Array = []
	for r in rings + 1:
		var v := float(r) / float(rings)
		var phi := PI * v
		var row: Array[Vector3] = []
		for s in segments:
			var theta := TAU * float(s) / float(segments)
			var j := 1.0 + rng.randf_range(-jitter, jitter)
			row.append(center + Vector3(
				sin(phi) * cos(theta),
				cos(phi),
				sin(phi) * sin(theta)
			) * radius * j)
		grid.append(row)

	for r in rings:
		var row0: Array[Vector3] = grid[r]
		var row1: Array[Vector3] = grid[r + 1]
		for s in segments:
			var s2 := (s + 1) % segments
			var a: Vector3 = row0[s]
			var b: Vector3 = row0[s2]
			var c: Vector3 = row1[s2]
			var d: Vector3 = row1[s]
			add_tri(a, b, c, color, sway, center, true)
			add_tri(a, c, d, color, sway, center, true)


func commit() -> ArrayMesh:
	if verts.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
