extends RefCounted
class_name FloraMeshes
##
## VIRTUAL WORLD — procedural plant geometry, matched to the reference photos.
## -----------------------------------------------------------------------------
## The target look is a dense temperate rainforest: tall conifers with bare mossy
## trunks, slim white birches, a bright broadleaf understory, sword ferns
## everywhere, mossy fallen logs and mossy boulders.
##
## Every builder takes a `detail` level so the same species can be drawn two ways:
##   detail 0  full geometry, used inside ~38 m
##   detail 1  roughly a third of the triangles, used out to the 100 m cull
## That is what lets the near field be lush while the whole view stays cheap.
##
## DESIGN RULES (they are what make it read as real)
##
##   * Normals are written EXPLICITLY and every flora material is double sided,
##     so the geometry is immune to triangle-winding differences between the
##     Forward+ and Mobile renderers.
##   * Trunks and branches are tapered tubes on a real branch skeleton. Branches
##     fork, and each fork is thinner and shorter than its parent.
##   * A conifer's trunk is VISIBLE for the lower third. In the photographs you
##     read a tree by its bare trunk first and its needle mass second.
##   * Moss is baked into vertex colours on the lower trunk, on the upper face of
##     logs and on the top of boulders. It is the single cheapest cue that says
##     "wet temperate forest".
##   * Canopies are many small irregular lumps plus leaf cards on the silhouette.
##     A few big lumps read as broccoli.
##   * UV.y stores the normalised height of every vertex (0 at the root, 1 at the
##     tip) so the shader can bend plants in the wind with the base planted.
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

	func sign() -> float:
		return -1.0 if next() < 0.5 else 1.0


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
## `col0` is used at `from`, `col1` at `to`, letting moss fade up a trunk.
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
			var jitter := 1.0 + rng.rnd(-0.24, 0.24)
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


## Drooping needle skirt: the layered branch mass of a conifer.
## `rings` 1 gives one triangle per segment, 2 gives a curved skirt with body.
static func needle_skirt(st: SurfaceTool, y_top: float, radius: float, drop: float,
		segs: int, rings: int, col_a: Color, col_b: Color, h: float, rng: Rand) -> void:
	var apex := Vector3(0.0, y_top, 0.0)
	var rim: Array = []
	for s in range(segs):
		var ang := TAU * float(s) / float(segs)
		var r := radius * rng.rnd(0.78, 1.22)
		rim.append(Vector3(cos(ang) * r, y_top - drop * rng.rnd(0.75, 1.15), sin(ang) * r))

	var mid: Array = []
	if rings >= 2:
		for s in range(segs):
			var p: Vector3 = rim[s]
			mid.append(apex.lerp(p, 0.55) + Vector3(0.0, drop * 0.18, 0.0))

	for s in range(segs):
		var s2 := (s + 1) % segs
		var p0: Vector3 = rim[s]
		var p1: Vector3 = rim[s2]
		var n0 := Vector3(p0.x, 0.55, p0.z).normalized()
		var n1 := Vector3(p1.x, 0.55, p1.z).normalized()

		if rings >= 2:
			var m0: Vector3 = mid[s]
			var m1: Vector3 = mid[s2]
			var nm := Vector3((m0.x + m1.x) * 0.5, 0.7, (m0.z + m1.z) * 0.5).normalized()
			st.set_color(col_b)
			st.set_normal(nm)
			st.set_uv(Vector2(0.5, h))
			st.add_vertex(apex)
			st.set_color(col_b)
			st.set_normal(nm)
			st.set_uv(Vector2(0.2, h))
			st.add_vertex(m0)
			st.set_color(col_a)
			st.set_normal(nm)
			st.set_uv(Vector2(0.2, h))
			st.add_vertex(m1)

			st.set_color(col_b)
			st.set_normal(nm)
			st.set_uv(Vector2(0.5, h))
			st.add_vertex(apex)
			st.set_color(col_a)
			st.set_normal(nm)
			st.set_uv(Vector2(0.2, h))
			st.add_vertex(m1)
			st.set_color(col_b)
			st.set_normal(nm)
			st.set_uv(Vector2(0.2, h))
			st.add_vertex(m0)

			st.set_color(col_a)
			st.set_normal(n0)
			st.set_uv(Vector2(0.2, h))
			st.add_vertex(m0)
			st.set_color(col_a)
			st.set_normal(n0)
			st.set_uv(Vector2(0.0, h))
			st.add_vertex(p0)
			st.set_color(col_a)
			st.set_normal(n1)
			st.set_uv(Vector2(0.0, h))
			st.add_vertex(p1)

			st.set_color(col_a)
			st.set_normal(n0)
			st.set_uv(Vector2(0.2, h))
			st.add_vertex(m0)
			st.set_color(col_a)
			st.set_normal(n1)
			st.set_uv(Vector2(0.0, h))
			st.add_vertex(p1)
			st.set_color(col_a)
			st.set_normal(n1)
			st.set_uv(Vector2(0.2, h))
			st.add_vertex(m1)
		else:
			st.set_color(col_b)
			st.set_normal(n0)
			st.set_uv(Vector2(0.5, h))
			st.add_vertex(apex)
			st.set_color(col_a)
			st.set_normal(n0)
			st.set_uv(Vector2(0.0, h))
			st.add_vertex(p0)
			st.set_color(col_a)
			st.set_normal(n1)
			st.set_uv(Vector2(0.0, h))
			st.add_vertex(p1)


# =============================================================================
# CONIFER — the dominant tree in the photographs
# =============================================================================
## Tall straight trunk, bare and mossy for the lower third, then stacked drooping
## needle whorls that narrow toward the top.
static func build_conifer(seed_value: int, height: float, spread: float, detail: int,
		bark_a: Color, bark_b: Color, moss: Color,
		needle_a: Color, needle_b: Color) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := Rand.new(seed_value)

	var radial := 7 if detail == 0 else 5
	var trunk_segs := 6 if detail == 0 else 3
	var r_base := height * 0.020
	var r_top := height * 0.004

	# --- trunk, with moss creeping up the bottom third ----------------------
	for i in range(trunk_segs):
		var t0 := float(i) / float(trunk_segs)
		var t1 := float(i + 1) / float(trunk_segs)
		var p0 := Vector3(rng.rnd(-0.03, 0.03), height * t0, rng.rnd(-0.03, 0.03))
		var p1 := Vector3(rng.rnd(-0.03, 0.03), height * t1, rng.rnd(-0.03, 0.03))
		var r0 := lerpf(r_base, r_top, t0)
		var r1 := lerpf(r_base, r_top, t1)
		# Moss is strongest at the foot and fades out by 40% height.
		var m0 := clampf(1.0 - t0 / 0.40, 0.0, 1.0)
		var m1 := clampf(1.0 - t1 / 0.40, 0.0, 1.0)
		var c0 := bark_a.lerp(bark_b, rng.next()).lerp(moss, m0 * 0.75)
		var c1 := bark_a.lerp(bark_b, rng.next()).lerp(moss, m1 * 0.75)
		tube(st, p0, p1, r0, r1, radial, c0, c1, t0, t1)

	# --- needle whorls ------------------------------------------------------
	var whorls := 6 if detail == 0 else 4
	var first := 0.30
	for i in range(whorls):
		var t := float(i) / float(whorls - 1)
		var y := height * (first + (1.0 - first) * t * 0.94)
		var r := spread * lerpf(1.0, 0.20, pow(t, 0.85)) * rng.rnd(0.90, 1.10)
		var drop := height * lerpf(0.075, 0.030, t)
		var h := clampf(y / maxf(height, 0.1), 0.0, 1.0)
		var ca := needle_a.lerp(needle_b, t * 0.7)
		var cb := needle_b.lerp(needle_a, rng.rnd(0.0, 0.45))
		needle_skirt(st, y, r, drop, 8 if detail == 0 else 6,
				2 if detail == 0 else 1, ca, cb, h, rng)

		# A few branch tips break the silhouette so it is not a stack of cones.
		if detail == 0:
			var branches := 3
			for b in range(branches):
				var ang := TAU * (float(b) / float(branches)) + rng.rnd(-0.5, 0.5) \
						+ float(i) * 1.7
				var dir := Vector3(cos(ang), rng.rnd(-0.55, -0.15), sin(ang)).normalized()
				var from := Vector3(0.0, y + drop * 0.25, 0.0)
				var to := from + dir * r * rng.rnd(0.85, 1.25)
				tube(st, from, to, r * 0.035, r * 0.008, 3, ca, cb, h, h)

	# --- leader spike -------------------------------------------------------
	var top_y := height * 0.985
	needle_skirt(st, height, spread * 0.14, height * 0.03, 6, 1,
			needle_b, needle_a, 1.0, rng)

	return st.commit()


# =============================================================================
# BIRCH — the pale trunks that give the forest its vertical rhythm
# =============================================================================
static func build_birch(seed_value: int, height: float, spread: float, detail: int,
		bark: Color, fleck: Color, leaf_a: Color, leaf_b: Color) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := Rand.new(seed_value)

	var radial := 6 if detail == 0 else 4
	var segs := 7 if detail == 0 else 4
	var lean := Vector3(rng.rnd(-0.035, 0.035), 1.0, rng.rnd(-0.035, 0.035)).normalized()

	# Trunk in short segments so dark lenticel bands can alternate along it.
	for i in range(segs):
		var t0 := float(i) / float(segs)
		var t1 := float(i + 1) / float(segs)
		var p0 := lean * height * t0
		var p1 := lean * height * t1
		var r0 := height * 0.011 * lerpf(1.0, 0.45, t0)
		var r1 := height * 0.011 * lerpf(1.0, 0.45, t1)
		var c := bark
		if rng.next() < 0.42:
			c = fleck
		# A hint of moss at the very foot.
		if t0 < 0.18:
			c = c.lerp(Color(0.30, 0.40, 0.20), 0.35)
		tube(st, p0, p1, r0, r1, radial, c, bark, t0, t1)

	# Thin ascending branches.
	var tips: Array = []
	var branches := 5 if detail == 0 else 3
	for i in range(branches):
		var ang := TAU * float(i) / float(branches) + rng.rnd(-0.35, 0.35)
		var dir := Vector3(cos(ang) * 0.60, 0.80, sin(ang) * 0.60).normalized()
		var from := lean * height * rng.rnd(0.55, 0.82)
		var length := height * rng.rnd(0.16, 0.26)
		tube(st, from, from + dir * length, height * 0.006, height * 0.002,
				3, bark, fleck, clampf(from.y / height, 0.0, 1.0),
				clampf((from.y + length) / height, 0.0, 1.0))
		tips.append([from + dir * length, length])

	# Light, airy crown: many small lumps, not a few big ones.
	var lumps := tips.size() * 2 if detail == 0 else tips.size()
	for i in range(lumps):
		var t: Array = tips[i % tips.size()]
		var pos: Vector3 = t[0]
		var off := Vector3(rng.rnd(-1, 1), rng.rnd(-0.2, 0.7), rng.rnd(-1, 1)).normalized()
		var centre := pos + off * spread * rng.rnd(0.10, 0.55)
		var h := clampf(centre.y / maxf(height, 0.1), 0.0, 1.0)
		blob(st, centre, spread * rng.rnd(0.22, 0.40), 0.82,
				5 if detail == 0 else 4, 2, leaf_a, leaf_b, h, rng)

	return st.commit()


# =============================================================================
# BROADLEAF UNDERSTORY — the bright green mid-layer
# =============================================================================
## Multi-stem, arching, bright. This is what fills the gap between the ferns and
## the conifer canopy in the photographs.
static func build_broadleaf(seed_value: int, height: float, spread: float, detail: int,
		bark_a: Color, bark_b: Color, leaf_a: Color, leaf_b: Color) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := Rand.new(seed_value)

	var stems := 3 if detail == 0 else 2
	for i in range(stems):
		var ang := TAU * float(i) / float(stems) + rng.rnd(-0.4, 0.4)
		var out := Vector3(cos(ang), 0.0, sin(ang))
		# Arching stem: rises then leans outward, like a vine maple.
		var p0 := Vector3.ZERO
		var p1 := out * spread * 0.18 + Vector3(0.0, height * 0.55, 0.0)
		var p2 := out * spread * 0.55 + Vector3(0.0, height * 0.92, 0.0)
		var c0 := bark_a.lerp(bark_b, rng.next())
		tube(st, p0, p1, height * 0.030, height * 0.018, 5, c0, c0, 0.0, 0.55)
		tube(st, p1, p2, height * 0.018, height * 0.008, 4, c0, c0, 0.55, 0.95)

		# Leaf mass along the upper stem.
		var clusters := 3 if detail == 0 else 2
		for c in range(clusters):
			var t := 0.55 + 0.45 * float(c) / float(maxi(clusters - 1, 1))
			var centre := p0.lerp(p2, t) + Vector3(
					rng.rnd(-spread, spread) * 0.35,
					rng.rnd(-0.05, 0.30) * height * 0.2,
					rng.rnd(-spread, spread) * 0.35)
			var h := clampf(centre.y / maxf(height, 0.1), 0.0, 1.0)
			var ca := leaf_a.lerp(leaf_b, rng.next())
			blob(st, centre, spread * rng.rnd(0.26, 0.44), 0.72,
					5 if detail == 0 else 4, 2, ca, leaf_b, h, rng)

			# A couple of leaf cards on the silhouette.
			if detail == 0:
				for k in range(2):
					var off := Vector3(rng.rnd(-1, 1), rng.rnd(-0.3, 0.8), rng.rnd(-1, 1)).normalized()
					var base := centre + off * spread * 0.42
					leaf_card(st, base, base + off * spread * 0.28,
							spread * rng.rnd(0.22, 0.36), off, ca, leaf_b, h)

	return st.commit()


# =============================================================================
# SWORD FERN — the understory that defines the look
# =============================================================================
## Arching fronds, each a rachis with paired leaflets. Detail 1 swaps the
## leaflets for a single tapered card so a hundred ferns stay affordable.
static func build_fern(seed_value: int, height: float, spread: float, detail: int,
		stem_col: Color, leaf_a: Color, leaf_b: Color) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := Rand.new(seed_value)

	var fronds := 6 if detail == 0 else 5
	for f in range(fronds):
		var ang := TAU * float(f) / float(fronds) + rng.rnd(-0.22, 0.22)
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var side := dir.cross(Vector3.UP).normalized()

		if detail == 0:
			var steps := 3
			var prev := Vector3(0.0, height * 0.10, 0.0)
			for s in range(1, steps + 1):
				var t := float(s) / float(steps)
				# Arc up and out, then droop at the tip.
				var p := Vector3(0.0, height * (0.10 + 0.72 * sin(t * PI * 0.78)), 0.0) \
						+ dir * spread * t * 1.05
				p.y -= t * t * height * 0.28
				var h := clampf(p.y / maxf(height, 0.1), 0.0, 1.0)
				tube(st, prev, p, height * 0.014 * (1.0 - t * 0.5),
						height * 0.010 * (1.0 - t * 0.6), 3, stem_col, stem_col,
						clampf(prev.y / maxf(height, 0.1), 0.0, 1.0), h)

				# Paired leaflets, shrinking toward the tip.
				var leaf_len := spread * 0.34 * (1.0 - t * 0.55)
				var ca := leaf_a.lerp(leaf_b, rng.next())
				leaf_card(st, p, p + (side + dir * 0.30).normalized() * leaf_len,
						leaf_len * 0.55, Vector3.UP, ca, leaf_b, h)
				leaf_card(st, p, p + (-side + dir * 0.30).normalized() * leaf_len,
						leaf_len * 0.55, Vector3.UP, ca, leaf_b, h)
				prev = p
		else:
			# One tapered card per frond.
			var base := Vector3(0.0, height * 0.10, 0.0)
			var tip := dir * spread * 1.0 + Vector3(0.0, height * 0.55, 0.0)
			var ca2 := leaf_a.lerp(leaf_b, rng.next())
			leaf_card(st, base, tip, spread * 0.55, Vector3.UP, ca2, leaf_b, 0.85)
			leaf_card(st, base, tip, spread * 0.40, side, ca2, leaf_b, 0.85)

	return st.commit()


# =============================================================================
# SALAL / LOW LEAFY SHRUB
# =============================================================================
static func build_shrub(seed_value: int, height: float, spread: float, detail: int,
		stem_col: Color, leaf_a: Color, leaf_b: Color) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := Rand.new(seed_value)

	var stems := 5 if detail == 0 else 3
	for i in range(stems):
		var ang := TAU * float(i) / float(stems) + rng.rnd(-0.35, 0.35)
		var dir := Vector3(cos(ang) * rng.rnd(0.30, 0.65), 1.0,
				sin(ang) * rng.rnd(0.30, 0.65)).normalized()
		var to := dir * height * rng.rnd(0.60, 0.95)
		tube(st, Vector3.ZERO, to, height * 0.030, height * 0.012, 4,
				stem_col, stem_col, 0.0, clampf(to.y / maxf(height, 0.1), 0.0, 1.0))

		var centre := to + Vector3(rng.rnd(-spread, spread) * 0.4, rng.rnd(-0.05, 0.18),
				rng.rnd(-spread, spread) * 0.4)
		var h := clampf(centre.y / maxf(height, 0.1), 0.0, 1.0)
		blob(st, centre, spread * rng.rnd(0.55, 0.85), 0.75,
				5 if detail == 0 else 4, 2, leaf_a, leaf_b, h, rng)

		# Broad evergreen leaves catch light; a few cards sell that.
		if detail == 0:
			for k in range(2):
				var off := Vector3(rng.rnd(-1, 1), rng.rnd(-0.2, 0.6), rng.rnd(-1, 1)).normalized()
				var base := centre + off * spread * 0.45
				leaf_card(st, base, base + off * spread * 0.40,
						spread * rng.rnd(0.30, 0.46), off, leaf_a, leaf_b, h)

	return st.commit()


# =============================================================================
# FALLEN LOG — mossy, broken, lying on the forest floor
# =============================================================================
## Axis along X, resting on the ground: the lowest point is at y = 0.
static func build_log(seed_value: int, length: float, radius: float, detail: int,
		bark_a: Color, bark_b: Color, moss: Color) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := Rand.new(seed_value)

	var radial := 8 if detail == 0 else 5
	var segs := 6 if detail == 0 else 3
	var half := length * 0.5

	# Slight bow so it is not a perfect cylinder.
	var bow := radius * rng.rnd(0.0, 0.5)
	for i in range(segs):
		var t0 := float(i) / float(segs)
		var t1 := float(i + 1) / float(segs)
		var x0 := lerpf(-half, half, t0)
		var x1 := lerpf(-half, half, t1)
		var y0 := radius + sin(t0 * PI) * bow
		var y1 := radius + sin(t1 * PI) * bow
		var r0 := radius * lerpf(1.0, 0.78, t0) * rng.rnd(0.94, 1.06)
		var r1 := radius * lerpf(1.0, 0.78, t1) * rng.rnd(0.94, 1.06)

		# Bark underneath, moss on top: build the tube by hand so colour can vary
		# with the vertical angle of each vertex.
		var axis := Vector3(x1 - x0, y1 - y0, 0.0)
		var b := _basis_for(axis)
		var right: Vector3 = b[0]
		var fwd: Vector3 = b[1]
		var from := Vector3(x0, y0, 0.0)
		var to := Vector3(x1, y1, 0.0)

		for s in range(radial):
			var a0 := TAU * float(s) / float(radial)
			var a1 := TAU * float(s + 1) / float(radial)
			var n0 := right * cos(a0) + fwd * sin(a0)
			var n1 := right * cos(a1) + fwd * sin(a1)
			# World-up component decides how mossy this strip is.
			var m0 := clampf(n0.y * 1.4, 0.0, 1.0)
			var m1 := clampf(n1.y * 1.4, 0.0, 1.0)
			var c00 := bark_a.lerp(bark_b, rng.next()).lerp(moss, m0 * 0.9)
			var c01 := bark_a.lerp(bark_b, rng.next()).lerp(moss, m1 * 0.9)

			var p0 := from + n0 * r0
			var p1 := from + n1 * r0
			var q0 := to + n0 * r1
			var q1 := to + n1 * r1

			st.set_color(c00)
			st.set_normal(n0)
			st.set_uv(Vector2(t0, 0.0))
			st.add_vertex(p0)
			st.set_color(c00)
			st.set_normal(n1)
			st.set_uv(Vector2(t0, 0.0))
			st.add_vertex(p1)
			st.set_color(c01)
			st.set_normal(n1)
			st.set_uv(Vector2(t1, 0.0))
			st.add_vertex(q1)

			st.set_color(c00)
			st.set_normal(n0)
			st.set_uv(Vector2(t0, 0.0))
			st.add_vertex(p0)
			st.set_color(c01)
			st.set_normal(n1)
			st.set_uv(Vector2(t1, 0.0))
			st.add_vertex(q1)
			st.set_color(c01)
			st.set_normal(n0)
			st.set_uv(Vector2(t1, 0.0))
			st.add_vertex(q0)

	# Broken, splintered ends: a ragged disc at each tip.
	for s in range(radial):
		var ang := TAU * float(s) / float(radial)
		var ang2 := TAU * float(s + 1) / float(radial)
		var jitter := rng.rnd(0.7, 1.25)
		var p0 := Vector3(-half, radius + jitter * radius * 0.5, 0.0) \
				+ Vector3(0.0, cos(ang) * radius * 0.85, sin(ang) * radius * 0.85)
		var p1 := Vector3(-half, radius + jitter * radius * 0.5, 0.0) \
				+ Vector3(0.0, cos(ang2) * radius * 0.85, sin(ang2) * radius * 0.85)
		var c := bark_b.lerp(bark_a, rng.next())
		st.set_color(c)
		st.set_normal(Vector3.LEFT)
		st.set_uv(Vector2(0.0, 0.0))
		st.add_vertex(Vector3(-half, radius, 0.0))
		st.set_color(c)
		st.set_normal(Vector3.LEFT)
		st.set_uv(Vector2(1.0, 0.0))
		st.add_vertex(p0)
		st.set_color(c)
		st.set_normal(Vector3.LEFT)
		st.set_uv(Vector2(1.0, 0.0))
		st.add_vertex(p1)

	return st.commit()


# =============================================================================
# MOSSY BOULDER
# =============================================================================
static func build_boulder(seed_value: int, radius: float, detail: int,
		rock_a: Color, rock_b: Color, moss: Color) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := Rand.new(seed_value)

	var segs := 8 if detail == 0 else 6
	var rings := 4 if detail == 0 else 3
	var grid: Array = []
	for r in range(rings + 1):
		var row: Array = []
		var phi := PI * float(r) / float(rings)
		for s in range(segs):
			var theta := TAU * float(s) / float(segs)
			var dir := Vector3(sin(phi) * cos(theta), cos(phi) * 0.72, sin(phi) * sin(theta))
			var jitter := 1.0 + rng.rnd(-0.28, 0.24)
			var p := dir * radius * jitter
			# Flatten the underside so it sits in the ground instead of on it.
			if p.y < 0.0:
				p.y *= 0.55
			row.append(p)
		grid.append(row)

	for r in range(rings):
		for s in range(segs):
			var s2 := (s + 1) % segs
			var p00: Vector3 = grid[r][s]
			var p01: Vector3 = grid[r][s2]
			var p10: Vector3 = grid[r + 1][s]
			var p11: Vector3 = grid[r + 1][s2]
			var n00 := p00.normalized()
			var n01 := p01.normalized()
			var n10 := p10.normalized()
			var n11 := p11.normalized()

			var c00 := _boulder_col(n00, rock_a, rock_b, moss, rng)
			var c01 := _boulder_col(n01, rock_a, rock_b, moss, rng)
			var c10 := _boulder_col(n10, rock_a, rock_b, moss, rng)
			var c11 := _boulder_col(n11, rock_a, rock_b, moss, rng)

			st.set_color(c00)
			st.set_normal(n00)
			st.set_uv(Vector2(0.0, 0.0))
			st.add_vertex(p00)
			st.set_color(c01)
			st.set_normal(n01)
			st.set_uv(Vector2(0.3, 0.0))
			st.add_vertex(p01)
			st.set_color(c11)
			st.set_normal(n11)
			st.set_uv(Vector2(0.6, 0.0))
			st.add_vertex(p11)

			st.set_color(c00)
			st.set_normal(n00)
			st.set_uv(Vector2(0.0, 0.0))
			st.add_vertex(p00)
			st.set_color(c11)
			st.set_normal(n11)
			st.set_uv(Vector2(0.6, 0.0))
			st.add_vertex(p11)
			st.set_color(c10)
			st.set_normal(n10)
			st.set_uv(Vector2(0.3, 0.0))
			st.add_vertex(p10)

	return st.commit()


static func _boulder_col(n: Vector3, rock_a: Color, rock_b: Color, moss: Color,
		rng: Rand) -> Color:
	var rock := rock_a.lerp(rock_b, rng.next())
	# Moss lives on upward faces and fades on the sides.
	var m := clampf((n.y - 0.15) * 2.2, 0.0, 1.0)
	return rock.lerp(moss, m * 0.85)


# =============================================================================
# GROUND COVER (kept from the earlier palette, tuned)
# =============================================================================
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


## Flower: stem, two small leaves, a ring of petals and a raised centre.
## COLOR.a is the surface flag read by flora_flower.gdshader:
##   1.00 petal, 0.35 centre, 0.00 stem/leaf.
static func build_flower(seed_value: int, height: float, petal_len: float,
		petals: int, stem_col: Color, leaf_col: Color) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := Rand.new(seed_value)

	var stem := Color(stem_col.r, stem_col.g, stem_col.b, 0.0)
	var leaf := Color(leaf_col.r, leaf_col.g, leaf_col.b, 0.0)

	var head := Vector3(rng.rnd(-0.03, 0.03), height, rng.rnd(-0.03, 0.03))
	tube(st, Vector3.ZERO, head, height * 0.016, height * 0.010, 4,
			stem, stem, 0.0, 0.94)

	for i in range(2):
		var t := 0.35 + 0.25 * float(i)
		var p := head * t
		var dir := Vector3(cos(float(i) * PI), 0.0, sin(float(i) * PI))
		leaf_card(st, p, p + dir * petal_len * 0.9 + Vector3(0.0, petal_len * 0.3, 0.0),
				petal_len * 0.45, Vector3.UP, leaf, leaf, t)

	var petal_col := Color(1.0, 1.0, 1.0, 1.0)
	for i in range(petals):
		var ang := TAU * float(i) / float(petals) + rng.rnd(-0.08, 0.08)
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var mid := head + dir * petal_len * 0.45
		var outer := head + dir * petal_len
		mid.y += petal_len * 0.10
		outer.y -= petal_len * 0.06
		var side := dir.cross(Vector3.UP).normalized() * petal_len * 0.34

		st.set_color(petal_col)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.0, 0.95))
		st.add_vertex(head)
		st.set_color(petal_col)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.5, 1.0))
		st.add_vertex(mid + side)
		st.set_color(petal_col)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.5, 0.99))
		st.add_vertex(outer)

		st.set_color(petal_col)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.0, 0.95))
		st.add_vertex(head)
		st.set_color(petal_col)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.5, 0.99))
		st.add_vertex(outer)
		st.set_color(petal_col)
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.5, 1.0))
		st.add_vertex(mid - side)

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

		var side := dir.cross(Vector3.UP).normalized()
		leaf_card(st, Vector3(0.0, h * 0.15, 0.0), top, height * 0.06,
				side, col_base, col_tip, 1.0)

		if rng.next() < 0.55:
			blob(st, top - Vector3(0.0, height * 0.06, 0.0), height * 0.035,
					2.6, 4, 2, head_col, head_col, 1.0, rng)

	return st.commit()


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
