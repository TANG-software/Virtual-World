extends RefCounted
class_name FloraMeshes
##
## VIRTUAL WORLD — procedural plant geometry.
## -----------------------------------------------------------------------------
## Every plant in the world is generated here: trunks, branches, canopies,
## shrubs, ferns, leafy herbs, flowers and reeds. Nothing is imported, so the
## repository stays free of binary assets and the whole flora palette costs a
## few hundred KB of code.
##
## DESIGN RULES (they matter for realism)
##
##   * Normals are written EXPLICITLY and every flora material is double sided,
##     so the geometry is immune to triangle-winding differences between the
##     Forward+ and Mobile renderers.
##   * Trunks and branches are tapered tubes on a real branch skeleton, not a
##     cylinder with cones stuck on it. Branches fork, and each fork is thinner
##     and shorter than its parent, which is what makes a tree read as a tree.
##   * Canopies are built from many small irregular blobs plus leaf cards on the
##     silhouette. Blobs carry the mass cheaply; cards break up the outline.
##   * UV.y stores the normalised height of every vertex (0 at the root, 1 at the
##     tip). The shaders use it to bend plants in the wind: the base stays
##     planted and the tip travels.
##   * Colour variation is baked into vertex colours, and per-instance tint is
##     multiplied on top by the MultiMesh, so no two plants look identical.
##
## All builders return an ArrayMesh with a single surface.
## -----------------------------------------------------------------------------

## Deterministic little LCG so a species always builds the same shape.
class Rand:
	var state: int = 1

	func _init(seed_value: int) -> void:
		state = (seed_value * 2654435761) & 0x7FFFFFFF
		if state == 0:
			state = 12345

	func next() -> float:
		state = (state * 1103515245 + 12345) & 0x7FFFFFFF
		return float(state) / float(0x7FFFFFFF)

	func rnd(from: float, to: float) -> float:
		return from + (to - from) * next()

	func pick(from: float, to: float) -> float:
		return rnd(from, to)


# =============================================================================
# LOW-LEVEL PRIMITIVES
# =============================================================================
static func _basis_for(axis: Vector3) -> Array:
	var a := axis.normalized()
	var up := Vector3.UP
	if absf(a.dot(up)) > 0.94:
		up = Vector3.RIGHT
	var right := a.cross(up).normalized()
	var fwd := right.cross(a).normalized()
	return [right, fwd]


## Tapered tube from `from` to `to`. Normals are radial, so it shades like bark.
static func tube(st: SurfaceTool, from: Vector3, to: Vector3, r0: float, r1: float,
		segs: int, col0: Color, col1: Color, h0: float, h1: float) -> void:
	var axis := to - from
	if axis.length() < 0.0001:
		return
	var b := _basis_for(axis)
	var right: Vector3 = b[0]
	var fwd: Vector3 = b[1]

	for i in range(segs):
		var a0 := TAU * float(i) / float(segs)
		var a1 := TAU * float(i + 1) / float(segs)
		var n0 := right * cos(a0) + fwd * sin(a0)
		var n1 := right * cos(a1) + fwd * sin(a1)

		var p0 := from + n0 * r0
		var p1 := from + n1 * r0
		var q0 := to + n0 * r1
		var q1 := to + n1 * r1

		st.set_color(col0)
		st.set_normal(n0)
		st.set_uv(Vector2(0.0, h0))
		st.add_vertex(p0)
		st.set_color(col0)
		st.set_normal(n1)
		st.set_uv(Vector2(0.3, h0))
		st.add_vertex(p1)
		st.set_color(col1)
		st.set_normal(n1)
		st.set_uv(Vector2(0.3, h1))
		st.add_vertex(q1)

		st.set_color(col0)
		st.set_normal(n0)
		st.set_uv(Vector2(0.0, h0))
		st.add_vertex(p0)
		st.set_color(col1)
		st.set_normal(n1)
		st.set_uv(Vector2(0.3, h1))
		st.add_vertex(q1)
		st.set_color(col1)
		st.set_normal(n0)
		st.set_uv(Vector2(0.0, h1))
		st.add_vertex(q0)


## Low-poly organic blob used for canopy masses. Jittered so it is never a ball.
static func blob(st: SurfaceTool, center: Vector3, radius: float, squash: float,
		segs: int, rings: int, col_a: Color, col_b: Color, h: float, rng: Rand) -> void:
	var grid: Array = []
	for r in range(rings + 1):
		var row: Array = []
		var phi := PI * float(r) / float(rings)
		for s in range(segs):
			var theta := TAU * float(s) / float(segs)
			var dir := Vector3(sin(phi) * cos(theta), cos(phi) * squash, sin(phi) * sin(theta))
			var jitter := 1.0 + rng.rnd(-0.22, 0.22)
			row.append(center + dir * radius * jitter)
		grid.append(row)

	for r in range(rings):
		for s in range(segs):
			var s2 := (s + 1) % segs
			var p00: Vector3 = grid[r][s]
			var p01: Vector3 = grid[r][s2]
			var p10: Vector3 = grid[r + 1][s]
			var p11: Vector3 = grid[r + 1][s2]
			var n00 := (p00 - center).normalized()
			var n01 := (p01 - center).normalized()
			var n10 := (p10 - center).normalized()
			var n11 := (p11 - center).normalized()
			# Slightly darker underneath: cheap baked ambient occlusion.
			var c00 := col_a.lerp(col_b, clampf(n00.y * 0.5 + 0.5, 0.0, 1.0))
			var c01 := col_a.lerp(col_b, clampf(n01.y * 0.5 + 0.5, 0.0, 1.0))
			var c10 := col_a.lerp(col_b, clampf(n10.y * 0.5 + 0.5, 0.0, 1.0))
			var c11 := col_a.lerp(col_b, clampf(n11.y * 0.5 + 0.5, 0.0, 1.0))

			st.set_color(c00)
			st.set_normal(n00)
			st.set_uv(Vector2(0.0, h))
			st.add_vertex(p00)
			st.set_color(c01)
			st.set_normal(n01)
			st.set_uv(Vector2(0.3, h))
			st.add_vertex(p01)
			st.set_color(c11)
			st.set_normal(n11)
			st.set_uv(Vector2(0.6, h))
			st.add_vertex(p11)

			st.set_color(c00)
			st.set_normal(n00)
			st.set_uv(Vector2(0.0, h))
			st.add_vertex(p00)
			st.set_color(c11)
			st.set_normal(n11)
			st.set_uv(Vector2(0.6, h))
			st.add_vertex(p11)
			st.set_color(c10)
			st.set_normal(n10)
			st.set_uv(Vector2(0.3, h))
			st.add_vertex(p10)


## A pointed leaf card: base -> tip, widest in the middle. Two triangles.
static func leaf_card(st: SurfaceTool, base: Vector3, tip: Vector3, width: float,
		face: Vector3, col0: Color, col1: Color, h: float) -> void:
	var axis := tip - base
	if axis.length() < 0.0001:
		return
	var side := axis.cross(face)
	if side.length() < 0.0001:
		return
	side = side.normalized() * width * 0.5
	var mid := base + axis * 0.45
	var n := face.normalized()

	st.set_color(col0)
	st.set_normal(n)
	st.set_uv(Vector2(0.0, h))
	st.add_vertex(base)
	st.set_color(col1)
	st.set_normal(n)
	st.set_uv(Vector2(0.5, h + 0.02))
	st.add_vertex(mid + side)
	st.set_color(col1)
	st.set_normal(n)
	st.set_uv(Vector2(1.0, h + 0.04))
	st.add_vertex(tip)

	st.set_color(col0)
	st.set_normal(n)
	st.set_uv(Vector2(0.0, h))
	st.add_vertex(base)
	st.set_color(col1)
	st.set_normal(n)
	st.set_uv(Vector2(1.0, h + 0.04))
	st.add_vertex(tip)
	st.set_color(col1)
	st.set_normal(n)
	st.set_uv(Vector2(0.5, h + 0.02))
	st.add_vertex(mid - side)


## Cone used for conifer tiers and flower spikes.
static func cone(st: SurfaceTool, base_y: float, radius: float, height: float,
		segs: int, col_base: Color, col_tip: Color, h0: float, h1: float,
		centre: Vector3 = Vector3.ZERO) -> void:
	var tip := centre + Vector3(0.0, base_y + height, 0.0)
	var slope := radius / maxf(height, 0.001)

	for i in range(segs):
		var a0 := TAU * float(i) / float(segs)
		var a1 := TAU * float(i + 1) / float(segs)
		var c0 := Vector3(cos(a0), 0.0, sin(a0))
		var c1 := Vector3(cos(a1), 0.0, sin(a1))
		var p0 := centre + c0 * radius + Vector3(0.0, base_y, 0.0)
		var p1 := centre + c1 * radius + Vector3(0.0, base_y, 0.0)
		var n0 := Vector3(c0.x, slope, c0.z).normalized()
		var n1 := Vector3(c1.x, slope, c1.z).normalized()

		st.set_color(col_base)
		st.set_normal(n0)
		st.set_uv(Vector2(0.0, h0))
		st.add_vertex(p0)
		st.set_color(col_base)
		st.set_normal(n1)
		st.set_uv(Vector2(0.3, h0))
		st.add_vertex(p1)
		st.set_color(col_tip)
		st.set_normal((n0 + n1).normalized())
		st.set_uv(Vector2(0.15, h1))
		st.add_vertex(tip)


# =============================================================================
# TREES
# =============================================================================
## Recursive branch skeleton. Returns the tips so the caller can hang foliage on
## them. Each level is thinner, shorter and more numerous than its parent.
static func _branch(st: SurfaceTool, rng: Rand, from: Vector3, dir: Vector3,
		length: float, radius: float, depth: int, max_depth: int,
		bark_a: Color, bark_b: Color, h_base: float, h_scale: float,
		tips: Array) -> void:
	var to := from + dir * length
	var r_end := radius * 0.62
	var h0 := h_base
	var h1 := clampf(h_base + length * h_scale, 0.0, 1.0)
	var col0 := bark_a.lerp(bark_b, rng.next())
	var col1 := bark_a.lerp(bark_b, rng.next())
	tube(st, from, to, radius, r_end, 6 if depth == 0 else 4, col0, col1, h0, h1)

	if depth >= max_depth:
		tips.append([to, dir, length])
		return

	var children: float = 2.0 if depth == 0 else rng.rnd(2.0, 3.0)
	var n := int(children)
	for i in range(n):
		var spread := rng.rnd(0.45, 0.95)
		var spin := TAU * (float(i) / float(n)) + rng.rnd(-0.4, 0.4)
		# Build a direction that leans away from the parent by `spread` radians.
		var b := _basis_for(dir)
		var side: Vector3 = b[0] * cos(spin) + b[1] * sin(spin)
		var child_dir := (dir * cos(spread) + side * sin(spread)).normalized()
		child_dir.y += 0.18
		child_dir = child_dir.normalized()
		_branch(st, rng, to, child_dir, length * rng.rnd(0.55, 0.78),
				r_end, depth + 1, max_depth, bark_a, bark_b, h1, h_scale, tips)


## Broadleaf: wide crown, forking skeleton, blob mass plus leaf cards.
static func build_broadleaf(seed_value: int, height: float, crown_spread: float,
		bark_a: Color, bark_b: Color, leaf_a: Color, leaf_b: Color) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := Rand.new(seed_value)

	var trunk_h := height * 0.42
	var trunk_r := height * 0.032
	var tips: Array = []

	# Trunk with a slight lean, so it does not look extruded.
	var lean := Vector3(rng.rnd(-0.05, 0.05), 1.0, rng.rnd(-0.05, 0.05)).normalized()
	_branch(st, rng, Vector3.ZERO, lean, trunk_h, trunk_r, 0, 2,
			bark_a, bark_b, 0.0, 1.0 / maxf(height, 0.1), tips)

	# Canopy: a blob at every tip, sized by the crown spread.
	for t in tips:
		var pos: Vector3 = t[0]
		var dir: Vector3 = t[1]
		var seg_len: float = t[2]
		var centre := pos + dir * seg_len * 0.35
		var r := crown_spread * rng.rnd(0.42, 0.72)
		var h := clampf(centre.y / maxf(height, 0.1), 0.0, 1.0)
		var ca := leaf_a.lerp(leaf_b, rng.next())
		var cb := leaf_b.lerp(leaf_a, rng.rnd(0.2, 0.7))
		blob(st, centre, r, rng.rnd(0.62, 0.85), 6, 3, ca, cb, h, rng)

	# Leaf cards on the silhouette break up the blob edges.
	for i in range(tips.size() * 3):
		var t: Array = tips[rng.rnd(0.0, float(tips.size()) - 0.001) * 1.0]
		var pos: Vector3 = t[0]
		var off := Vector3(rng.rnd(-1, 1), rng.rnd(-0.4, 1), rng.rnd(-1, 1))
		var base := pos + off.normalized() * crown_spread * rng.rnd(0.7, 1.15)
		var tip := base + off.normalized() * crown_spread * rng.rnd(0.25, 0.45)
		var h := clampf(base.y / maxf(height, 0.1), 0.0, 1.0)
		leaf_card(st, base, tip, crown_spread * rng.rnd(0.3, 0.5),
				off.normalized(), leaf_a, leaf_b, h)

	return st.commit()


## Conifer: straight trunk, stacked skirts that narrow toward the top.
static func build_conifer(seed_value: int, height: float, width: float,
		bark_a: Color, bark_b: Color, needle_a: Color, needle_b: Color) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := Rand.new(seed_value)

	var trunk_h := height * 0.98
	tube(st, Vector3.ZERO, Vector3(0.0, trunk_h, 0.0),
			height * 0.026, height * 0.006, 6, bark_a, bark_b, 0.0, 1.0)

	var tiers := 5
	var start := height * 0.22
	for i in range(tiers):
		var t := float(i) / float(tiers - 1)
		var y := start + (height - start) * t * 0.88
		var r := width * lerpf(1.0, 0.28, t) * rng.rnd(0.92, 1.08)
		var h := height * lerpf(0.30, 0.16, t)
		var h0 := clampf(y / maxf(height, 0.1), 0.0, 1.0)
		var ca := needle_a.lerp(needle_b, t * 0.8)
		var cb := needle_b.lerp(needle_a, rng.rnd(0.0, 0.4))
		cone(st, y, r, h, 8, ca, cb, h0, clampf(h0 + h / height, 0.0, 1.0))

	return st.commit()


## Birch: slender pale trunk with dark flecks, light airy crown.
static func build_birch(seed_value: int, height: float, width: float,
		bark: Color, fleck: Color, leaf_a: Color, leaf_b: Color) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := Rand.new(seed_value)

	# Trunk in short segments so flecks can alternate along its length.
	var segs := 6
	var lean := Vector3(rng.rnd(-0.03, 0.03), 1.0, rng.rnd(-0.03, 0.03)).normalized()
	for i in range(segs):
		var t0 := float(i) / float(segs)
		var t1 := float(i + 1) / float(segs)
		var p0 := lean * height * t0
		var p1 := lean * height * t1
		var r0 := height * 0.020 * lerpf(1.0, 0.5, t0)
		var r1 := height * 0.020 * lerpf(1.0, 0.5, t1)
		var c := bark
		if rng.next() < 0.35:
			c = fleck
		tube(st, p0, p1, r0, r1, 5, c, bark, t0, t1)

	# A few thin upward branches with small light canopies.
	var tips: Array = []
	for i in range(3):
		var ang := TAU * float(i) / 3.0 + rng.rnd(-0.3, 0.3)
		var dir := Vector3(cos(ang) * 0.55, 0.85, sin(ang) * 0.55).normalized()
		var from := lean * height * rng.rnd(0.55, 0.8)
		_branch(st, rng, from, dir, height * rng.rnd(0.18, 0.28),
				height * 0.010, 1, 2, bark, fleck, 0.6, 0.4, tips)

	for t in tips:
		var pos: Vector3 = t[0]
		var centre := pos + Vector3(0.0, height * 0.04, 0.0)
		var h := clampf(centre.y / maxf(height, 0.1), 0.0, 1.0)
		blob(st, centre, width * rng.rnd(0.34, 0.52), 0.8, 5, 2,
				leaf_a, leaf_b, h, rng)

	return st.commit()


# =============================================================================
# SHRUBS AND HERBS
# =============================================================================
## Woody shrub: several stems fanning out of the ground, topped with small masses.
static func build_shrub(seed_value: int, height: float, spread: float,
		stem_a: Color, stem_b: Color, leaf_a: Color, leaf_b: Color) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := Rand.new(seed_value)

	var stems := 5
	for i in range(stems):
		var ang := TAU * float(i) / float(stems) + rng.rnd(-0.35, 0.35)
		var dir := Vector3(cos(ang) * rng.rnd(0.25, 0.6), 1.0,
				sin(ang) * rng.rnd(0.25, 0.6)).normalized()
		var to := dir * height * rng.rnd(0.55, 0.95)
		tube(st, Vector3.ZERO, to, height * 0.035, height * 0.014, 4,
				stem_a, stem_b, 0.0, clampf(to.y / maxf(height, 0.1), 0.0, 1.0))

		var clusters := 1
		for c in range(clusters):
			var centre := to + Vector3(rng.rnd(-spread, spread), rng.rnd(-0.05, 0.25),
					rng.rnd(-spread, spread)) * 0.6
			var h := clampf(centre.y / maxf(height, 0.1), 0.0, 1.0)
			blob(st, centre, spread * rng.rnd(0.62, 0.95), 0.8, 5, 2,
					leaf_a, leaf_b, h, rng)

	return st.commit()


## Fern: fronds of paired leaflets on a curving rachis.
static func build_fern(seed_value: int, height: float, spread: float,
		stem_col: Color, leaf_a: Color, leaf_b: Color) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := Rand.new(seed_value)

	var fronds := 5
	for f in range(fronds):
		var ang := TAU * float(f) / float(fronds) + rng.rnd(-0.25, 0.25)
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var steps := 4
		var prev := Vector3(0.0, height * 0.05, 0.0)
		for s in range(1, steps + 1):
			var t := float(s) / float(steps)
			# The frond arcs outward then droops at the tip.
			var p := Vector3(0.0, height * (0.05 + 0.75 * sin(t * PI * 0.85)), 0.0) \
					+ dir * spread * t * 1.1
			p.y += (1.0 - t) * height * 0.12
			var h := clampf(p.y / maxf(height, 0.1), 0.0, 1.0)
			tube(st, prev, p, height * 0.012 * (1.0 - t * 0.6),
					height * 0.010 * (1.0 - t * 0.7), 3, stem_col, stem_col,
					clampf(prev.y / maxf(height, 0.1), 0.0, 1.0), h)

			# Leaflets either side of the rachis, shrinking toward the tip.
			var side := dir.cross(Vector3.UP).normalized()
			var leaf_len := spread * 0.42 * (1.0 - t * 0.65)
			var ca := leaf_a.lerp(leaf_b, rng.next())
			leaf_card(st, p, p + (side + dir * 0.35).normalized() * leaf_len,
					leaf_len * 0.5, Vector3.UP, ca, leaf_b, h)
			leaf_card(st, p, p + (-side + dir * 0.35).normalized() * leaf_len,
					leaf_len * 0.5, Vector3.UP, ca, leaf_b, h)
			prev = p

	return st.commit()


## Leafy herb: a rosette of broad leaves close to the ground. Cheap and it is
## what actually covers a real forest floor.
static func build_herb(seed_value: int, height: float, leaf_len: float,
		stem_col: Color, leaf_a: Color, leaf_b: Color) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := Rand.new(seed_value)

	var leaves := 6
	for i in range(leaves):
		var ang := TAU * float(i) / float(leaves) + rng.rnd(-0.3, 0.3)
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var lift := rng.rnd(0.55, 0.95)
		var base := Vector3(0.0, height * 0.12, 0.0)
		var tip := dir * leaf_len * rng.rnd(0.75, 1.15) + Vector3(0.0, height * lift, 0.0)
		var ca := leaf_a.lerp(leaf_b, rng.next())
		leaf_card(st, base, tip, leaf_len * rng.rnd(0.45, 0.7),
				Vector3.UP + dir * 0.35, ca, leaf_b,
				clampf(tip.y / maxf(height, 0.1), 0.0, 1.0))
		tube(st, Vector3.ZERO, base, height * 0.02, height * 0.014, 3,
				stem_col, stem_col, 0.0, 0.2)

	return st.commit()


## Flower: thin stem, a few small leaves, a ring of petals and a raised centre.
## Petals are flagged in COLOR.r so the shader can colour them per instance.
static func build_flower(seed_value: int, height: float, petal_len: float,
		petals: int, stem_col: Color, leaf_col: Color) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := Rand.new(seed_value)

	# COLOR.a is the surface flag read by flora_flower.gdshader:
	#   1.00 petal, 0.35 centre, 0.00 stem/leaf.
	var stem := Color(stem_col.r, stem_col.g, stem_col.b, 0.0)
	var leaf := Color(leaf_col.r, leaf_col.g, leaf_col.b, 0.0)

	var head := Vector3(rng.rnd(-0.03, 0.03), height, rng.rnd(-0.03, 0.03))
	tube(st, Vector3.ZERO, head, height * 0.016, height * 0.010, 4,
			stem, stem, 0.0, 0.94)

	# Two small leaves on the stem.
	for i in range(2):
		var t := 0.35 + 0.25 * float(i)
		var p := head * t
		var dir := Vector3(cos(float(i) * PI), 0.0, sin(float(i) * PI))
		leaf_card(st, p, p + dir * petal_len * 0.9 + Vector3(0.0, petal_len * 0.3, 0.0),
				petal_len * 0.45, Vector3.UP, leaf, leaf, t)

	# Petals: alpha 1 flags them for the per-instance colour.
	var petal_col := Color(1.0, 1.0, 1.0, 1.0)
	for i in range(petals):
		var ang := TAU * float(i) / float(petals) + rng.rnd(-0.08, 0.08)
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var mid := head + dir * petal_len * 0.45
		var outer := head + dir * petal_len
		mid.y += petal_len * 0.10
		outer.y -= petal_len * 0.06
		var side := dir.cross(Vector3.UP).normalized() * petal_len * 0.34

		st.set_color(Color(1, 1, 1, 1))
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.0, 0.95))
		st.add_vertex(head)
		st.set_color(Color(1, 1, 1, 1))
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.5, 1.0))
		st.add_vertex(mid + side)
		st.set_color(Color(1, 1, 1, 1))
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.5, 0.99))
		st.add_vertex(outer)

		st.set_color(Color(1, 1, 1, 1))
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.0, 0.95))
		st.add_vertex(head)
		st.set_color(Color(1, 1, 1, 1))
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.5, 0.99))
		st.add_vertex(outer)
		st.set_color(Color(1, 1, 1, 1))
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.5, 1.0))
		st.add_vertex(mid - side)

	# Raised centre: alpha 0.35 marks it as the warm disc.
	var c0 := Color(1.0, 1.0, 1.0, 0.35)
	var rise := petal_len * 0.30
	for i in range(6):
		var a0 := TAU * float(i) / 6.0
		var a1 := TAU * float(i + 1) / 6.0
		var p0 := head + Vector3(cos(a0), 0.0, sin(a0)) * petal_len * 0.22
		var p1 := head + Vector3(cos(a1), 0.0, sin(a1)) * petal_len * 0.22
		var apex := head + Vector3(0.0, rise, 0.0)
		st.set_color(c0)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.0, 1.0))
		st.add_vertex(p0)
		st.set_color(c0)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.3, 1.0))
		st.add_vertex(p1)
		st.set_color(c0)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.15, 1.0))
		st.add_vertex(apex)

	return st.commit()


## Grass tuft: crossed blades, tapered so they are not flat rectangles.
static func build_grass(seed_value: int, height: float, blades: int,
		width: float, col_base: Color, col_tip: Color) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := Rand.new(seed_value)

	for b in range(blades):
		var ang := TAU * float(b) / float(blades) + rng.rnd(-0.3, 0.3)
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var side := dir.cross(Vector3.UP).normalized()
		var h := height * rng.rnd(0.7, 1.25)
		var lean := dir * h * rng.rnd(0.1, 0.35)

		var p0 := side * width * 0.5
		var p1 := -side * width * 0.5
		var p2 := -side * width * 0.18 + Vector3(0.0, h, 0.0) + lean
		var p3 := side * width * 0.18 + Vector3(0.0, h, 0.0) + lean

		st.set_color(col_base)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.0, 0.0))
		st.add_vertex(p0)
		st.set_color(col_base)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(1.0, 0.0))
		st.add_vertex(p1)
		st.set_color(col_tip)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(1.0, 1.0))
		st.add_vertex(p2)

		st.set_color(col_base)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.0, 0.0))
		st.add_vertex(p0)
		st.set_color(col_tip)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(1.0, 1.0))
		st.add_vertex(p2)
		st.set_color(col_tip)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.0, 1.0))
		st.add_vertex(p3)

	return st.commit()


## Reed: tall upright blades with a seed head, for pond and river margins.
static func build_reed(seed_value: int, height: float,
		col_base: Color, col_tip: Color, head_col: Color) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := Rand.new(seed_value)

	var stems := 5
	for i in range(stems):
		var ang := TAU * float(i) / float(stems) + rng.rnd(-0.4, 0.4)
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var h := height * rng.rnd(0.65, 1.0)
		var top := dir * rng.rnd(0.05, 0.28) + Vector3(0.0, h, 0.0)
		tube(st, Vector3.ZERO, top, height * 0.012, height * 0.006, 3,
				col_base, col_tip, 0.0, clampf(h / maxf(height, 0.1), 0.0, 1.0))

		# Narrow blade along the stem.
		var side := dir.cross(Vector3.UP).normalized()
		leaf_card(st, Vector3(0.0, h * 0.15, 0.0), top, height * 0.06,
				side, col_base, col_tip, 1.0)

		# Seed head: a short dense spike near the top.
		if rng.next() < 0.55:
			blob(st, top - Vector3(0.0, height * 0.06, 0.0), height * 0.035,
					2.6, 4, 2, head_col, head_col, 1.0, rng)

	return st.commit()


## Lily pad: a flat notched disc, laid on the water surface.
static func build_lily_pad(seed_value: int, radius: float,
		col_a: Color, col_b: Color) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := Rand.new(seed_value)

	var segs := 10
	var notch := rng.rnd(0.25, 0.5)
	for i in range(segs):
		var a0 := notch + (TAU - notch * 2.0) * float(i) / float(segs)
		var a1 := notch + (TAU - notch * 2.0) * float(i + 1) / float(segs)
		var p0 := Vector3(cos(a0), 0.0, sin(a0)) * radius
		var p1 := Vector3(cos(a1), 0.0, sin(a1)) * radius
		# Slight lift at the rim so the pad is not a flat decal.
		p0.y = radius * 0.04
		p1.y = radius * 0.04
		st.set_color(col_a)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.0, 0.0))
		st.add_vertex(Vector3.ZERO)
		st.set_color(col_b)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(1.0, 0.0))
		st.add_vertex(p0)
		st.set_color(col_b)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(1.0, 0.0))
		st.add_vertex(p1)

	return st.commit()
