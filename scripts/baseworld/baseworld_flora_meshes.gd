## BaseWorldFloraMeshes — every plant in World E, built from triangles at load time.
##
## Owner: agent-world-base.
##
## No textures, no imported models: each species is generated once and then instanced
## thousands of times. Two things make the low poly shapes read as real plants:
##
##   1. **Baked vertex colours.** Bark, leaf mass, grass blades and petals carry their
##      own colour ramp (dark at the base, sunlit at the tip), so one shader draws the
##      whole world and nothing needs a texture lookup.
##   2. **Deliberate irregularity.** Canopy blobs are radially jittered, conifer rims are
##      ragged, grass blades curve and vary in height. Even silhouettes stay organic.
##
## Normals are set explicitly (radial for tubes and blobs, face normal for blades)
## instead of relying on generate_normals(), so the winding order of a triangle can
## never flip a plant's lighting.
class_name BaseWorldFloraMeshes
extends RefCounted

# ------------------------------------------------------------------ palette
const BARK_DARK := Color(0.204, 0.161, 0.114)
const BARK_LIGHT := Color(0.396, 0.325, 0.235)
const BIRCH_BARK := Color(0.784, 0.776, 0.745)
const BIRCH_MARK := Color(0.235, 0.216, 0.196)

const LEAF_DEEP := Color(0.098, 0.196, 0.078)
const LEAF_MID := Color(0.216, 0.365, 0.129)
const LEAF_SUN := Color(0.463, 0.596, 0.216)
const CONIFER_DEEP := Color(0.063, 0.145, 0.086)
const CONIFER_SUN := Color(0.235, 0.400, 0.180)
const GRASS_DEEP := Color(0.098, 0.184, 0.071)
const GRASS_SUN := Color(0.412, 0.549, 0.216)
const DRY_GRASS := Color(0.545, 0.502, 0.259)
const HERB_LEAF := Color(0.176, 0.310, 0.122)
const REED_STEM := Color(0.290, 0.353, 0.157)
const REED_HEAD := Color(0.353, 0.259, 0.157)
const PETAL_WHITE := Color(0.965, 0.949, 0.902)
const PETAL_YELLOW := Color(0.965, 0.808, 0.216)
const PETAL_PURPLE := Color(0.573, 0.365, 0.769)
const PETAL_RED := Color(0.816, 0.239, 0.216)
const PETAL_PINK := Color(0.925, 0.545, 0.678)
const PETAL_CENTRE := Color(0.949, 0.706, 0.157)
const FERN_DARK := Color(0.094, 0.184, 0.063)
const FERN_LIGHT := Color(0.310, 0.478, 0.145)
const MOSS := Color(0.204, 0.310, 0.098)
const PEBBLE_DARK := Color(0.298, 0.290, 0.271)
const PEBBLE_LIGHT := Color(0.514, 0.494, 0.451)
const ROCK_DARK := Color(0.216, 0.204, 0.188)
const ROCK_LIGHT := Color(0.435, 0.412, 0.376)


# ================================================================== primitives

static func _st() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st


static func _commit(st: SurfaceTool) -> ArrayMesh:
	var mesh := st.commit()
	return mesh


static func _tri(
	st: SurfaceTool,
	p0: Vector3, p1: Vector3, p2: Vector3,
	n0: Vector3, n1: Vector3, n2: Vector3,
	c0: Color, c1: Color, c2: Color
) -> void:
	st.set_color(c0)
	st.set_normal(n0)
	st.add_vertex(p0)
	st.set_color(c1)
	st.set_normal(n1)
	st.add_vertex(p1)
	st.set_color(c2)
	st.set_normal(n2)
	st.add_vertex(p2)


## A tapered tube from `a` to `b` — trunks, branches, stems.
static func _tube(
	st: SurfaceTool, a: Vector3, b: Vector3, ra: float, rb: float,
	segments: int, ca: Color, cb: Color
) -> void:
	var axis := b - a
	if axis.length() < 0.0005:
		return
	axis = axis.normalized()
	var ref := Vector3.UP if absf(axis.dot(Vector3.UP)) < 0.94 else Vector3.RIGHT
	var u := axis.cross(ref).normalized()
	var v := axis.cross(u).normalized()
	for i in segments:
		var t0 := TAU * float(i) / float(segments)
		var t1 := TAU * float(i + 1) / float(segments)
		var d0 := (u * cos(t0) + v * sin(t0)).normalized()
		var d1 := (u * cos(t1) + v * sin(t1)).normalized()
		var a0 := a + d0 * ra
		var a1 := a + d1 * ra
		var b0 := b + d0 * rb
		var b1 := b + d1 * rb
		_tri(st, a0, b0, a1, d0, d0, d1, ca, cb, cb)
		_tri(st, a1, b0, b1, d1, d0, d1, ca, cb, cb)


## A jittered ellipsoid — leaf clusters, shrub bodies, boulders.
static func _blob(
	st: SurfaceTool, centre: Vector3, radius: float, segments: int, rings: int,
	c_low: Color, c_high: Color, jitter: float, rng: RandomNumberGenerator,
	squash := Vector3.ONE, flatten_bottom := false
) -> void:
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	for i in rings + 1:
		var phi := PI * float(i) / float(rings)
		for j in segments:
			var theta := TAU * float(j) / float(segments)
			var dir := Vector3(sin(phi) * cos(theta), cos(phi), sin(phi) * sin(theta))
			var r: float = radius * (1.0 + rng.randf_range(-jitter, jitter))
			var local := Vector3(dir.x * squash.x, dir.y * squash.y, dir.z * squash.z) * r
			if flatten_bottom and local.y < 0.0:
				local.y *= 0.35
			var p := centre + local
			verts.append(p)
			norms.append(dir.normalized())
			var h := clampf((p.y - (centre.y - radius * squash.y)) / maxf(0.001, 2.0 * radius * squash.y), 0.0, 1.0)
			cols.append(c_low.lerp(c_high, h))

	for i in rings:
		for j in segments:
			var j1 := (j + 1) % segments
			var i0 := i * segments + j
			var i1 := i * segments + j1
			var i2 := (i + 1) * segments + j
			var i3 := (i + 1) * segments + j1
			if i != 0:
				_tri(st, verts[i0], verts[i2], verts[i1], norms[i0], norms[i2], norms[i1],
					cols[i0], cols[i2], cols[i1])
			if i != rings - 1:
				_tri(st, verts[i1], verts[i2], verts[i3], norms[i1], norms[i2], norms[i3],
					cols[i1], cols[i2], cols[i3])


## A cone with a ragged rim — one layer of a spruce.
static func _cone(
	st: SurfaceTool, base_centre: Vector3, radius: float, height: float,
	segments: int, c_low: Color, c_high: Color, rng: RandomNumberGenerator,
	ragged: float
) -> void:
	var apex := base_centre + Vector3(0.0, height, 0.0)
	var rim := PackedVector3Array()
	var dirs := PackedVector3Array()
	for j in segments:
		var t := TAU * float(j) / float(segments)
		var d := Vector3(cos(t), 0.0, sin(t))
		var r: float = radius * (1.0 - ragged * rng.randf())
		rim.append(base_centre + d * r + Vector3(0.0, rng.randf_range(-0.06, 0.06) * height, 0.0))
		dirs.append(d)
	for j in segments:
		var j1 := (j + 1) % segments
		var n0 := (dirs[j] + Vector3(0.0, 0.55, 0.0)).normalized()
		var n1 := (dirs[j1] + Vector3(0.0, 0.55, 0.0)).normalized()
		var n2 := Vector3(0.0, 1.0, 0.0)
		_tri(st, rim[j], apex, rim[j1], n0, n2, n1, c_low, c_high, c_low)


## A curved, tapered blade or leaf. Used for grass, herb leaves, petals, reeds.
static func _blade(
	st: SurfaceTool, base: Vector3, dir: Vector3, height: float, width: float,
	c_base: Color, c_tip: Color, segments: int, curve: Vector3
) -> void:
	dir = dir.normalized()
	var side := dir.cross(Vector3.UP)
	if side.length() < 0.001:
		side = Vector3.RIGHT
	side = side.normalized()
	var face_n := side.cross(dir).normalized()
	# blades read better when their normal leans upward, like a field of grass
	var n := (face_n * 0.45 + Vector3.UP * 0.55).normalized()

	var prev_l := base
	var prev_r := base
	for i in range(1, segments + 1):
		var t := float(i) / float(segments)
		var centre := base + dir * (height * t) + curve * (t * t)
		var w: float = width * (1.0 - t * 0.9) * 0.5
		var l := centre - side * w
		var r := centre + side * w
		var c := c_base.lerp(c_tip, t)
		if i == 1:
			_tri(st, base, l, r, n, n, n, c_base, c, c)
		else:
			_tri(st, prev_l, l, prev_r, n, n, n, c_base.lerp(c_tip, t - 1.0 / float(segments)), c, c)
			_tri(st, prev_r, l, r, n, n, n, c_base.lerp(c_tip, t - 1.0 / float(segments)), c, c)
		prev_l = l
		prev_r = r


# ================================================================== plants

## A clump of grass: nine blades in slightly different directions, so one instance
## already looks like a tuft instead of a single spike.
static func grass_clump(rng: RandomNumberGenerator) -> ArrayMesh:
	var st := _st()
	var blades := 13
	for b in blades:
		var ang := TAU * float(b) / float(blades) + rng.randf_range(-0.35, 0.35)
		var spread := rng.randf_range(0.14, 0.68)
		var dir := Vector3(cos(ang) * spread, 1.0, sin(ang) * spread)
		var height := rng.randf_range(0.38, 1.05)
		var width := rng.randf_range(0.050, 0.090)
		var curve := Vector3(cos(ang), 0.0, sin(ang)) * rng.randf_range(0.12, 0.38) * height
		var tip := GRASS_SUN if rng.randf() > 0.26 else DRY_GRASS
		_blade(st, Vector3(rng.randf_range(-0.09, 0.09), 0.0, rng.randf_range(-0.09, 0.09)),
			dir, height, width, GRASS_DEEP, tip, 3, curve)
	return _commit(st)


## A herb: a couple of stems with paired leaves and a small flower head.
static func herb(rng: RandomNumberGenerator) -> ArrayMesh:
	var st := _st()
	var stems := rng.randi_range(2, 3)
	for s in stems:
		var ang := TAU * float(s) / float(stems) + rng.randf_range(-0.5, 0.5)
		var base := Vector3(cos(ang) * 0.05, 0.0, sin(ang) * 0.05)
		var height := rng.randf_range(0.22, 0.40)
		var top := base + Vector3(cos(ang) * 0.04, height, sin(ang) * 0.04)
		_tube(st, base, top, 0.010, 0.005, 4, HERB_LEAF.darkened(0.25), HERB_LEAF)
		# leaves: short, wide, angled up out of the stem
		for k in 5:
			var t := 0.18 + 0.16 * float(k)
			var p := base.lerp(top, t)
			var lang := ang + float(k) * 1.7
			var ldir := Vector3(cos(lang) * 0.85, 1.35, sin(lang) * 0.85)
			_blade(st, p, ldir, 0.085 + rng.randf_range(0.0, 0.03), 0.075,
				HERB_LEAF.darkened(0.2), HERB_LEAF.lightened(0.2), 2,
				Vector3(ldir.x, -0.05, ldir.z) * 0.25)
		# flower head: broad petals so it reads as a flower, not a spark
		var petal := _pick_petal(rng)
		for k in 6:
			var pang := TAU * float(k) / 6.0 + rng.randf_range(-0.1, 0.1)
			var pdir := Vector3(cos(pang) * 0.95, 0.55, sin(pang) * 0.95)
			_blade(st, top, pdir, 0.062, 0.052, petal, petal.lightened(0.22), 2,
				Vector3(pdir.x, 0.02, pdir.z) * 0.06)
		_blob(st, top + Vector3(0, 0.014, 0), 0.020, 5, 2, PETAL_CENTRE.darkened(0.2),
			PETAL_CENTRE, 0.12, rng)
	return _commit(st)


## A single meadow flower on a tall stem. Cheap enough to scatter by the thousand.
static func flower(rng: RandomNumberGenerator) -> ArrayMesh:
	var st := _st()
	var petal := _pick_petal(rng)
	var blooms := rng.randi_range(1, 2)
	for b in blooms:
		var ang := rng.randf() * TAU
		var height := rng.randf_range(0.16, 0.30)
		var base := Vector3(cos(ang) * 0.04, 0.0, sin(ang) * 0.04)
		var top := base + Vector3(cos(ang) * 0.03, height, sin(ang) * 0.03)
		_tube(st, base, top, 0.008, 0.005, 3, HERB_LEAF.darkened(0.3), HERB_LEAF)
		# one leaf per stem
		var ldir := Vector3(cos(ang + 1.6), 1.1, sin(ang + 1.6))
		_blade(st, base.lerp(top, 0.45), ldir, 0.085, 0.055,
			HERB_LEAF.darkened(0.1), HERB_LEAF.lightened(0.2), 2,
			Vector3(ldir.x, -0.03, ldir.z) * 0.3)
		# a broad, flat bloom facing up
		var petals := rng.randi_range(5, 7)
		for k in petals:
			var pang := TAU * float(k) / float(petals) + rng.randf_range(-0.12, 0.12)
			var pdir := Vector3(cos(pang), 0.30, sin(pang))
			_blade(st, top, pdir, rng.randf_range(0.075, 0.10), rng.randf_range(0.055, 0.075),
				petal, petal.lightened(0.25), 2, Vector3(pdir.x, 0.03, pdir.z) * 0.10)
		_blob(st, top + Vector3(0, 0.010, 0), 0.022, 5, 2, PETAL_CENTRE.darkened(0.25),
			PETAL_CENTRE, 0.10, rng)
	return _commit(st)


## A woody shrub: a low mound of leaf blobs with a few stems poking out.
static func shrub(rng: RandomNumberGenerator, low: bool = false) -> ArrayMesh:
	var st := _st()
	var lumps := 2 if low else rng.randi_range(4, 6)
	var spread := rng.randf_range(0.5, 0.95)
	var height := rng.randf_range(0.7, 1.25)
	for i in lumps:
		var ang := TAU * float(i) / float(lumps) + rng.randf_range(-0.5, 0.5)
		var dist := rng.randf_range(0.0, spread)
		var c := Vector3(cos(ang) * dist, height * rng.randf_range(0.45, 1.0), sin(ang) * dist)
		var r := rng.randf_range(0.34, 0.58)
		_blob(st, c, r, 4 if low else 6, 2 if low else 3, LEAF_DEEP,
			LEAF_MID.lerp(LEAF_SUN, rng.randf_range(0.2, 0.7)),
			0.22, rng, Vector3(1.0, 0.82, 1.0), true)
	# a few woody stems at the base
	for i in 3:
		var ang := TAU * float(i) / 3.0
		_tube(st, Vector3.ZERO, Vector3(cos(ang) * 0.12, height * 0.6, sin(ang) * 0.12),
			0.035, 0.015, 4, BARK_DARK, BARK_LIGHT)
	# roughly half the shrubs are in bloom
	if rng.randf() > 0.45:
		var petal := _pick_petal(rng)
		var blooms := rng.randi_range(6, 12)
		for i in blooms:
			var ang := TAU * rng.randf()
			var dist := rng.randf_range(0.1, spread * 0.95)
			var y := height * rng.randf_range(0.65, 1.05)
			var c := Vector3(cos(ang) * dist, y, sin(ang) * dist)
			_blob(st, c, rng.randf_range(0.05, 0.09), 4, 2,
				petal.darkened(0.1), petal.lightened(0.25), 0.2, rng, Vector3(1.0, 0.55, 1.0))
	return _commit(st)


## Reeds for the water's edge: tall blades plus a brown seed head.
static func reed_clump(rng: RandomNumberGenerator) -> ArrayMesh:
	var st := _st()
	var count := rng.randi_range(9, 13)
	for i in count:
		var ang := TAU * float(i) / float(count) + rng.randf_range(-0.6, 0.6)
		var dir := Vector3(cos(ang) * rng.randf_range(0.05, 0.25), 1.0, sin(ang) * rng.randf_range(0.05, 0.25))
		var height := rng.randf_range(1.0, 1.9)
		var curve := Vector3(cos(ang), 0.0, sin(ang)) * rng.randf_range(0.10, 0.35)
		_blade(st, Vector3(cos(ang) * 0.05, 0.0, sin(ang) * 0.05), dir, height,
			rng.randf_range(0.03, 0.05), REED_STEM.darkened(0.35), REED_STEM, 3, curve)
		if rng.randf() > 0.45:
			var top := Vector3(cos(ang) * 0.05, 0.0, sin(ang) * 0.05) + dir.normalized() * height * 0.94 + curve * 0.88
			_blob(st, top, 0.045, 4, 2, REED_HEAD.darkened(0.25), REED_HEAD, 0.12, rng,
				Vector3(0.7, 2.6, 0.7))
	return _commit(st)


## Broadleaf tree: leaning trunk, three branches, five jittered canopy lumps.
static func tree_broadleaf(rng: RandomNumberGenerator, low: bool = false) -> ArrayMesh:
	var st := _st()
	if low:
		return _tree_broadleaf_lod(rng)
	var height := rng.randf_range(4.6, 7.2)
	var lean := Vector3(rng.randf_range(-0.28, 0.28), 0.0, rng.randf_range(-0.28, 0.28))
	var mid := Vector3(0.0, height * 0.55, 0.0) + lean * 0.5
	var top := Vector3(0.0, height * 0.86, 0.0) + lean
	_tube(st, Vector3.ZERO, Vector3(0.0, height * 0.22, 0.0) + lean * 0.2, 0.31, 0.26, 7,
		BARK_DARK.lerp(MOSS, 0.55), BARK_DARK.lerp(MOSS, 0.25))
	_tube(st, Vector3(0.0, height * 0.22, 0.0) + lean * 0.2, mid, 0.26, 0.19, 7,
		BARK_DARK.lerp(MOSS, 0.2), BARK_LIGHT)
	_tube(st, mid, top, 0.19, 0.10, 6, BARK_DARK, BARK_LIGHT)
	for i in 3:
		var ang := TAU * float(i) / 3.0 + rng.randf_range(-0.6, 0.6)
		var from := mid.lerp(top, rng.randf_range(0.1, 0.6))
		var to := from + Vector3(cos(ang) * rng.randf_range(0.9, 1.7), rng.randf_range(0.5, 1.2),
			sin(ang) * rng.randf_range(0.9, 1.7))
		_tube(st, from, to, 0.09, 0.04, 5, BARK_DARK, BARK_LIGHT)

	var crown := top + Vector3(0.0, height * 0.10, 0.0)
	# many small lumps read as leaf mass; a few big ones read as broccoli
	var lumps := 9
	for i in lumps:
		var ang := TAU * float(i) / float(lumps) + rng.randf_range(-0.7, 0.7)
		var dist := rng.randf_range(0.15, 1.55)
		var c := crown + Vector3(cos(ang) * dist, rng.randf_range(-0.55, 1.25), sin(ang) * dist)
		var r := rng.randf_range(0.62, 1.15)
		var hi := LEAF_MID.lerp(LEAF_SUN, rng.randf_range(0.35, 1.0))
		_blob(st, c, r, 6, 3, LEAF_DEEP, hi, 0.34, rng, Vector3(1.0, 0.84, 1.0))
	return _commit(st)


## Spruce / fir: a narrow trunk under six ragged cone layers.
static func tree_conifer(rng: RandomNumberGenerator, low: bool = false) -> ArrayMesh:
	var st := _st()
	if low:
		return _tree_conifer_lod(rng)
	var height := rng.randf_range(9.0, 15.0)
	var trunk_top := Vector3(0.0, height * 0.42, 0.0)
	_tube(st, Vector3.ZERO, Vector3(0.0, height * 0.18, 0.0), 0.26, 0.22, 6,
		BARK_DARK.lerp(MOSS, 0.5), BARK_DARK)
	_tube(st, Vector3(0.0, height * 0.18, 0.0), trunk_top, 0.22, 0.10, 6, BARK_DARK, BARK_LIGHT)
	_tube(st, trunk_top, Vector3(0.0, height * 0.95, 0.0), 0.10, 0.03, 5, BARK_DARK, BARK_LIGHT)

	var layers := 9
	for i in layers:
		var t := float(i) / float(layers - 1)
		var y := height * (0.34 + 0.56 * t)
		var radius: float = lerpf(1.95, 0.28, pow(t, 0.85)) * rng.randf_range(0.88, 1.12)
		var cone_h: float = height * 0.26 * lerpf(1.0, 0.45, t)
		_cone(st, Vector3(0.0, y, 0.0), radius, cone_h, 7,
			CONIFER_DEEP, CONIFER_SUN.lerp(CONIFER_DEEP, t * 0.55), rng, 0.38)
	# crown tip
	_cone(st, Vector3(0.0, height * 0.86, 0.0), 0.26, height * 0.16, 6,
		CONIFER_DEEP, CONIFER_SUN, rng, 0.25)
	return _commit(st)


## Birch: slim pale trunk with dark marks, small bright crown.
static func tree_birch(rng: RandomNumberGenerator, low: bool = false) -> ArrayMesh:
	var st := _st()
	if low:
		return _tree_birch_lod(rng)
	var height := rng.randf_range(5.2, 7.4)
	var lean := Vector3(rng.randf_range(-0.22, 0.22), 0.0, rng.randf_range(-0.22, 0.22))
	var sections := 4
	var prev := Vector3.ZERO
	for i in range(1, sections + 1):
		var t := float(i) / float(sections)
		var p := Vector3(0.0, height * t * 0.92, 0.0) + lean * t
		var c0 := BIRCH_BARK if i % 2 == 1 else BIRCH_MARK.lerp(BIRCH_BARK, 0.55)
		var c1 := BIRCH_BARK if i % 2 == 0 else BIRCH_MARK.lerp(BIRCH_BARK, 0.55)
		_tube(st, prev, p, lerpf(0.125, 0.04, float(i - 1) / float(sections)),
			lerpf(0.125, 0.04, t), 6, c0, c1)
		prev = p

	var crown := prev + Vector3(0.0, height * 0.10, 0.0)
	for i in 7:
		var ang := TAU * float(i) / 7.0 + rng.randf_range(-0.7, 0.7)
		var dist := rng.randf_range(0.12, 1.15)
		var c := crown + Vector3(cos(ang) * dist, rng.randf_range(-0.40, 1.15), sin(ang) * dist)
		var r := rng.randf_range(0.60, 1.05)
		_blob(st, c, r, 6, 3, LEAF_MID, LEAF_SUN.lightened(0.12), 0.34, rng,
			Vector3(1.0, 0.9, 1.0))
	return _commit(st)


## --- distant tree variants -------------------------------------------------------
## A third of the triangles, drawn from 45 m out where the silhouette is all you can
## read anyway. Same species, same colours, same wind.

static func _tree_broadleaf_lod(rng: RandomNumberGenerator) -> ArrayMesh:
	var st := _st()
	var height := rng.randf_range(4.6, 7.2)
	var lean := Vector3(rng.randf_range(-0.25, 0.25), 0.0, rng.randf_range(-0.25, 0.25))
	var top := Vector3(0.0, height * 0.72, 0.0) + lean
	_tube(st, Vector3.ZERO, top, 0.26, 0.10, 4, BARK_DARK.lerp(MOSS, 0.3), BARK_LIGHT)
	var crown := top + Vector3(0.0, height * 0.14, 0.0)
	for i in 3:
		var ang := TAU * float(i) / 3.0 + rng.randf_range(-0.5, 0.5)
		var dist := rng.randf_range(0.2, 1.0)
		var c := crown + Vector3(cos(ang) * dist, rng.randf_range(-0.2, 0.8), sin(ang) * dist)
		_blob(st, c, rng.randf_range(1.0, 1.6), 5, 2, LEAF_DEEP,
			LEAF_MID.lerp(LEAF_SUN, rng.randf_range(0.3, 0.9)), 0.3, rng, Vector3(1.0, 0.85, 1.0))
	return _commit(st)


static func _tree_conifer_lod(rng: RandomNumberGenerator) -> ArrayMesh:
	var st := _st()
	var height := rng.randf_range(9.0, 15.0)
	_tube(st, Vector3.ZERO, Vector3(0.0, height * 0.9, 0.0), 0.20, 0.05, 4,
		BARK_DARK.lerp(MOSS, 0.3), BARK_LIGHT)
	for i in 4:
		var t := float(i) / 3.0
		var y := height * (0.36 + 0.54 * t)
		var radius: float = lerpf(1.85, 0.32, pow(t, 0.85))
		_cone(st, Vector3(0.0, y, 0.0), radius, height * 0.30 * lerpf(1.0, 0.5, t), 5,
			CONIFER_DEEP, CONIFER_SUN.lerp(CONIFER_DEEP, t * 0.55), rng, 0.35)
	return _commit(st)


static func _tree_birch_lod(rng: RandomNumberGenerator) -> ArrayMesh:
	var st := _st()
	var height := rng.randf_range(5.2, 7.4)
	var lean := Vector3(rng.randf_range(-0.2, 0.2), 0.0, rng.randf_range(-0.2, 0.2))
	var top := Vector3(0.0, height * 0.86, 0.0) + lean
	_tube(st, Vector3.ZERO, top, 0.11, 0.04, 4, BIRCH_BARK, BIRCH_MARK.lerp(BIRCH_BARK, 0.6))
	var crown := top + Vector3(0.0, height * 0.08, 0.0)
	for i in 3:
		var ang := TAU * float(i) / 3.0 + rng.randf_range(-0.5, 0.5)
		var dist := rng.randf_range(0.1, 0.8)
		var c := crown + Vector3(cos(ang) * dist, rng.randf_range(-0.2, 0.8), sin(ang) * dist)
		_blob(st, c, rng.randf_range(0.8, 1.2), 5, 2, LEAF_MID, LEAF_SUN.lightened(0.1),
			0.3, rng, Vector3(1.0, 0.9, 1.0))
	return _commit(st)


## A weathered boulder: a squashed, heavily jittered blob.
static func boulder(rng: RandomNumberGenerator) -> ArrayMesh:
	var st := _st()
	var radius := rng.randf_range(0.7, 1.15)
	_blob(st, Vector3(0.0, radius * 0.55, 0.0), radius, 7, 4, ROCK_DARK, ROCK_LIGHT,
		0.22, rng, Vector3(1.15, 0.78, 1.0), true)
	return _commit(st)


## A fern: arching fronds with paired leaflets. The signature plant of the reference
## photos' understory.
static func fern(rng: RandomNumberGenerator, low: bool = false) -> ArrayMesh:
	var st := _st()
	var fronds := rng.randi_range(3, 4) if low else rng.randi_range(6, 9)
	for f in fronds:
		var ang := TAU * float(f) / float(fronds) + rng.randf_range(-0.35, 0.35)
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var length := rng.randf_range(0.45, 0.90)
		var rise := rng.randf_range(0.45, 0.95)
		var prev := Vector3(rng.randf_range(-0.03, 0.03), 0.02, rng.randf_range(-0.03, 0.03))
		var segs := 2 if low else 4
		for i in range(1, segs + 1):
			var t := float(i) / float(segs)
			var p: Vector3 = prev + dir * (length / float(segs)) 				+ Vector3(0.0, rise * (sin(t * PI * 0.8) - sin((t - 1.0 / float(segs)) * PI * 0.8)), 0.0)
			_tube(st, prev, p, 0.014 * (1.0 - t * 0.6), 0.010 * (1.0 - t * 0.7), 3,
				FERN_DARK, FERN_LIGHT)
			if i >= 2 and not low:
				for side in [-1, 1]:
					var perp := Vector3(-dir.z, 0.0, dir.x) * float(side)
					var leaf_dir := (perp * 0.9 + dir * 0.30 + Vector3(0.0, 0.30, 0.0)).normalized()
					_blade(st, p, leaf_dir, 0.12 * (1.0 - t * 0.35), 0.055,
						FERN_DARK, FERN_LIGHT, 2, Vector3(0.0, -0.02, 0.0))
			prev = p
	return _commit(st)


## A young tree: enough to fill the understory between the ferns and the canopy.
static func sapling(rng: RandomNumberGenerator) -> ArrayMesh:
	var st := _st()
	var height := rng.randf_range(1.3, 2.6)
	var lean := Vector3(rng.randf_range(-0.18, 0.18), 0.0, rng.randf_range(-0.18, 0.18))
	_tube(st, Vector3.ZERO, Vector3(0.0, height, 0.0) + lean, 0.055, 0.025, 5,
		BARK_DARK.lerp(MOSS, 0.35), BARK_LIGHT)
	var crown := Vector3(0.0, height, 0.0) + lean
	for i in 4:
		var ang := TAU * float(i) / 4.0 + rng.randf_range(-0.6, 0.6)
		var dist := rng.randf_range(0.05, 0.38)
		var c := crown + Vector3(cos(ang) * dist, rng.randf_range(-0.1, 0.45), sin(ang) * dist)
		_blob(st, c, rng.randf_range(0.22, 0.42), 5, 3, LEAF_DEEP,
			LEAF_MID.lerp(LEAF_SUN, rng.randf_range(0.3, 0.9)), 0.3, rng, Vector3(1.0, 0.85, 1.0))
	return _commit(st)


## A fallen log, mossy on top, the way they lie across the forest floor in the photos.
static func fallen_log(rng: RandomNumberGenerator) -> ArrayMesh:
	var st := _st()
	var length := rng.randf_range(2.2, 4.5)
	var radius := rng.randf_range(0.16, 0.30)
	var dir := Vector3(rng.randf_range(0.85, 1.0), 0.0, rng.randf_range(-0.35, 0.35)).normalized()
	var start := -dir * length * 0.5
	var mid := start + dir * length * 0.5 + Vector3(0.0, radius * 0.25, 0.0)
	var end := start + dir * length
	_tube(st, start, mid, radius * 0.9, radius, 6, BARK_DARK, BARK_DARK.lerp(BARK_LIGHT, 0.4))
	_tube(st, mid, end, radius, radius * 0.75, 6, BARK_DARK.lerp(BARK_LIGHT, 0.4), BARK_LIGHT)
	# moss along the top
	var caps := int(length / 0.5)
	for i in caps:
		var t := (float(i) + 0.5) / float(caps)
		var c := start.lerp(end, t) + Vector3(0.0, radius * 0.75, 0.0)
		_blob(st, c, radius * rng.randf_range(0.45, 0.75), 4, 2, MOSS.darkened(0.25), MOSS,
			0.3, rng, Vector3(1.4, 0.4, 1.2))
	# a couple of broken branch stubs
	for i in 2:
		var t := rng.randf_range(0.2, 0.8)
		var base := start.lerp(end, t)
		var bdir := Vector3(rng.randf_range(-0.4, 0.4), rng.randf_range(0.5, 1.0), rng.randf_range(-0.4, 0.4))
		_tube(st, base, base + bdir * rng.randf_range(0.25, 0.5), radius * 0.35, 0.02, 4,
			BARK_DARK, BARK_LIGHT)
	return _commit(st)


## A river pebble, for the cobble bars the water leaves behind.
static func pebble(rng: RandomNumberGenerator) -> ArrayMesh:
	var st := _st()
	var r := rng.randf_range(0.10, 0.26)
	_blob(st, Vector3(0.0, r * 0.42, 0.0), r, 6, 3, PEBBLE_DARK, PEBBLE_LIGHT,
		0.26, rng, Vector3(1.25, 0.62, 1.0), true)
	return _commit(st)


static func _pick_petal(rng: RandomNumberGenerator) -> Color:
	var roll := rng.randf()
	if roll < 0.30:
		return PETAL_WHITE
	elif roll < 0.55:
		return PETAL_YELLOW
	elif roll < 0.75:
		return PETAL_PURPLE
	elif roll < 0.90:
		return PETAL_PINK
	return PETAL_RED
