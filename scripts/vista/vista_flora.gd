class_name VistaFlora
extends RefCounted
## Procedural plant library.
##
## Every tree, shrub, grass tuft, herb, flower, reed and lily pad in the world is
## generated here as an ArrayMesh or an Image at load time. Nothing is loaded
## from disk, so a fresh clone runs with no import step.
##
## Two conventions matter throughout:
##
##  1. Godot front faces wind so that `(b - a).cross(c - a)` points AWAY from the
##     viewer. Every primitive below is wound to satisfy that, so back-face
##     culling works. Blobs re-wind per triangle against their centre.
##  2. Vertex colour is authored explicitly and its ALPHA channel is reused as a
##     material mask: 1.0 = wood/rock (rough, opaque), 0.0 = leaf (softer, gets
##     the backlight term). The foliage shader reads COLOR.a for this.

const PHI := 1.6180339887

## Bark and leaf palettes. Slightly desaturated so the sky can do the colouring.
const BARK_DARK := Color(0.235, 0.176, 0.125)
const BARK_LIGHT := Color(0.365, 0.290, 0.205)
const BIRCH_BARK := Color(0.855, 0.845, 0.815)
const BIRCH_BAND := Color(0.230, 0.215, 0.200)
const PINE_NEEDLE := Color(0.128, 0.235, 0.150)
const PINE_NEEDLE_LIT := Color(0.240, 0.360, 0.190)
const LEAF_DARK := Color(0.170, 0.285, 0.130)
const LEAF_LIGHT := Color(0.330, 0.430, 0.180)
const LEAF_AUTUMN := Color(0.470, 0.330, 0.110)
const SHRUB_DARK := Color(0.150, 0.245, 0.120)
const SHRUB_LIGHT := Color(0.290, 0.375, 0.165)
const DEAD_WOOD := Color(0.400, 0.375, 0.345)
const ROCK_DARK := Color(0.300, 0.295, 0.280)
const ROCK_LIGHT := Color(0.520, 0.505, 0.470)
const MOSS := Color(0.230, 0.330, 0.170)

static var _ico_v: Array[Vector3] = [
	Vector3(-1, PHI, 0), Vector3(1, PHI, 0), Vector3(-1, -PHI, 0), Vector3(1, -PHI, 0),
	Vector3(0, -1, PHI), Vector3(0, 1, PHI), Vector3(0, -1, -PHI), Vector3(0, 1, -PHI),
	Vector3(PHI, 0, -1), Vector3(PHI, 0, 1), Vector3(-PHI, 0, -1), Vector3(-PHI, 0, 1),
]
static var _ico_f: Array[int] = [
	0, 11, 5, 0, 5, 1, 0, 1, 7, 0, 7, 10, 0, 10, 11,
	1, 5, 9, 5, 11, 4, 11, 10, 2, 10, 7, 6, 7, 1, 8,
	3, 9, 4, 3, 4, 2, 3, 2, 6, 3, 6, 8, 3, 8, 9,
	4, 9, 5, 2, 4, 11, 6, 2, 10, 8, 6, 7, 9, 8, 1,
]

# ---------------------------------------------------------------- primitives --

static func _v(st: SurfaceTool, pos: Vector3, nrm: Vector3, col: Color) -> void:
	st.set_normal(nrm)
	st.set_color(col)
	st.add_vertex(pos)

## A tapered tube between two points with explicit radial normals, so lighting
## never depends on how the triangles happen to be wound.
static func tube(st: SurfaceTool, a: Vector3, b: Vector3, ra: float, rb: float,
		segs: int, ca: Color, cb: Color) -> void:
	var d: Vector3 = b - a
	if d.length_squared() < 1e-9:
		return
	var dir: Vector3 = d.normalized()
	var ref: Vector3 = Vector3.UP if absf(dir.y) < 0.95 else Vector3.RIGHT
	var u: Vector3 = dir.cross(ref).normalized()
	var v: Vector3 = dir.cross(u).normalized()
	var pa: Array[Vector3] = []
	var pb: Array[Vector3] = []
	var nn: Array[Vector3] = []
	for i in range(segs + 1):
		var ang: float = TAU * float(i) / float(segs)
		var radial: Vector3 = u * cos(ang) + v * sin(ang)
		pa.append(a + radial * ra)
		pb.append(b + radial * rb)
		nn.append(radial)
	for i in range(segs):
		var j: int = i + 1
		_v(st, pa[i], nn[i], ca)
		_v(st, pb[i], nn[i], cb)
		_v(st, pa[j], nn[j], ca)
		_v(st, pb[i], nn[i], cb)
		_v(st, pb[j], nn[j], cb)
		_v(st, pa[j], nn[j], ca)

## A jittered icosphere. Every triangle is re-wound so its geometric normal
## points away from the centre, which keeps back-face culling correct.
static func blob(st: SurfaceTool, centre: Vector3, radius: float, jitter: float,
		rng: RandomNumberGenerator, c_low: Color, c_high: Color,
		squash: Vector3 = Vector3.ONE) -> void:
	var pts: Array[Vector3] = []
	for p: Vector3 in _ico_v:
		var r: float = radius * (1.0 - jitter * 0.5 + rng.randf() * jitter)
		pts.append(centre + p.normalized() * r * squash)
	for f in range(0, _ico_f.size(), 3):
		var p0: Vector3 = pts[_ico_f[f]]
		var p1: Vector3 = pts[_ico_f[f + 1]]
		var p2: Vector3 = pts[_ico_f[f + 2]]
		var n: Vector3 = (p1 - p0).cross(p2 - p0)
		if n.dot(p0 - centre) > 0.0:
			var tmp: Vector3 = p1
			p1 = p2
			p2 = tmp
		for p: Vector3 in [p0, p1, p2]:
			var local: float = clampf((p.y - (centre.y - radius)) / maxf(radius * 2.0, 0.001), 0.0, 1.0)
			var col: Color = c_low.lerp(c_high, local)
			# a = 0 marks leaf tissue for the shader's backlight term
			col.a = c_low.a
			_v(st, p, (p - centre).normalized(), col)

## A two-sided card (used for grass, herbs, flowers, reeds, lily pads).
static func card(st: SurfaceTool, base: Vector3, right: Vector3, height: float,
		width: float, col_bottom: Color, col_top: Color) -> void:
	var half: Vector3 = right * (width * 0.5)
	var bl: Vector3 = base - half
	var br: Vector3 = base + half
	var tl: Vector3 = base - half + Vector3.UP * height
	var tr: Vector3 = base + half + Vector3.UP * height
	var nrm: Vector3 = right.cross(Vector3.UP).normalized()
	# (bl, br, tl) and (br, tr, tl) wind so the face points along +normal.
	st.set_normal(nrm); st.set_color(col_bottom); st.set_uv(Vector2(0, 1)); st.add_vertex(bl)
	st.set_normal(nrm); st.set_color(col_bottom); st.set_uv(Vector2(1, 1)); st.add_vertex(br)
	st.set_normal(nrm); st.set_color(col_top); st.set_uv(Vector2(0, 0)); st.add_vertex(tl)
	st.set_normal(nrm); st.set_color(col_bottom); st.set_uv(Vector2(1, 1)); st.add_vertex(br)
	st.set_normal(nrm); st.set_color(col_top); st.set_uv(Vector2(1, 0)); st.add_vertex(tr)
	st.set_normal(nrm); st.set_color(col_top); st.set_uv(Vector2(0, 0)); st.add_vertex(tl)

static func _begin() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st

# ------------------------------------------------------------------- trees --

## Conifer: a leaning trunk with 6-9 drooping needle skirts stacked to the tip.
static func conifer(seed_value: int, height: float = 8.5) -> ArrayMesh:
	var st := _begin()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var lean := Vector3(rng.randf_range(-0.22, 0.22), 0.0, rng.randf_range(-0.22, 0.22))
	var top := Vector3(0.0, height, 0.0) + lean
	tube(st, Vector3.ZERO, top, 0.26, 0.05, 6, BARK_DARK, BARK_LIGHT)

	var tiers: int = rng.randi_range(6, 9)
	var start: float = height * 0.16
	var span: float = height - start
	for i in range(tiers):
		var t: float = float(i) / float(tiers)
		var y: float = start + span * t
		var r: float = lerpf(height * 0.20, height * 0.035, pow(t, 0.85)) * rng.randf_range(0.88, 1.12)
		var tier_h: float = (span / float(tiers)) * rng.randf_range(1.5, 2.1)
		var base_c := Vector3(lean.x * (y / height), y, lean.z * (y / height))
		var c_lo: Color = PINE_NEEDLE.lerp(PINE_NEEDLE_LIT, rng.randf() * 0.25)
		c_lo.a = 0.0
		var c_hi: Color = PINE_NEEDLE_LIT
		c_hi.a = 0.0
		tube(st, base_c, base_c + Vector3(0.0, tier_h, 0.0), r, 0.02, 8, c_lo, c_hi)
	return st.commit()

## Broadleaf: a curved trunk, two or three rising limbs, and a crown of
## overlapping leaf blobs. The silhouette is deliberately irregular.
static func broadleaf(seed_value: int, height: float = 9.0) -> ArrayMesh:
	var st := _begin()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var trunk_top := Vector3(rng.randf_range(-0.35, 0.35), height * 0.42, rng.randf_range(-0.35, 0.35))
	var mid := Vector3(trunk_top.x * 0.4, height * 0.21, trunk_top.z * 0.4)
	tube(st, Vector3.ZERO, mid, 0.36, 0.26, 6, BARK_DARK, BARK_DARK.lerp(BARK_LIGHT, 0.4))
	tube(st, mid, trunk_top, 0.26, 0.16, 6, BARK_DARK.lerp(BARK_LIGHT, 0.4), BARK_LIGHT)

	var leaf_lo := LEAF_DARK.lerp(LEAF_AUTUMN, rng.randf() * 0.22)
	leaf_lo.a = 0.0
	var leaf_hi := LEAF_LIGHT.lerp(LEAF_AUTUMN, rng.randf() * 0.30)
	leaf_hi.a = 0.0

	var limbs: int = rng.randi_range(3, 4)
	for i in range(limbs):
		var ang: float = TAU * float(i) / float(limbs) + rng.randf_range(-0.4, 0.4)
		var out := Vector3(cos(ang), 0.0, sin(ang))
		var from := trunk_top + Vector3(0.0, rng.randf_range(-0.5, 0.5), 0.0)
		var to := from + out * rng.randf_range(1.1, 1.9) + Vector3(0.0, rng.randf_range(0.9, 1.7), 0.0)
		tube(st, from, to, 0.13, 0.06, 4, BARK_DARK, BARK_LIGHT)
		blob(st, to + Vector3(0.0, 0.35, 0.0), rng.randf_range(1.05, 1.55), 0.30, rng, leaf_lo, leaf_hi)
	# A crown mass over the middle so the limbs read as one canopy.
	var crown := trunk_top + Vector3(0.0, height * 0.30, 0.0)
	for i in range(rng.randi_range(2, 3)):
		var off := Vector3(rng.randf_range(-1.1, 1.1), rng.randf_range(-0.4, 0.8), rng.randf_range(-1.1, 1.1))
		blob(st, crown + off, rng.randf_range(1.2, 1.9), 0.28, rng, leaf_lo, leaf_hi,
				Vector3(1.0, 0.78, 1.0))
	return st.commit()

## Birch: slim pale trunk with dark lenticel bands, sparse airy crown.
static func birch(seed_value: int, height: float = 7.4) -> ArrayMesh:
	var st := _begin()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var lean := Vector3(rng.randf_range(-0.3, 0.3), 0.0, rng.randf_range(-0.3, 0.3))
	var steps: int = 6
	for i in range(steps):
		var t0: float = float(i) / float(steps)
		var t1: float = float(i + 1) / float(steps)
		var p0 := Vector3(lean.x * t0 * t0, height * t0, lean.z * t0 * t0)
		var p1 := Vector3(lean.x * t1 * t1, height * t1, lean.z * t1 * t1)
		var r0: float = lerpf(0.17, 0.035, t0)
		var r1: float = lerpf(0.17, 0.035, t1)
		# Alternating pale bark and dark banding is what makes a birch read as one.
		var c0: Color = BIRCH_BARK if (i % 2 == 0) else BIRCH_BAND
		var c1: Color = BIRCH_BARK if (i % 2 == 1) else BIRCH_BAND
		c0.a = 1.0
		c1.a = 1.0
		tube(st, p0, p1, r0, r1, 6, c0, c1)

	var leaf_lo := Color(0.290, 0.400, 0.150)
	leaf_lo.a = 0.0
	var leaf_hi := Color(0.480, 0.560, 0.220)
	leaf_hi.a = 0.0
	var top := Vector3(lean.x, height, lean.z)
	for i in range(rng.randi_range(4, 6)):
		var ang: float = rng.randf() * TAU
		var rad: float = rng.randf_range(0.5, 1.5)
		var c := top + Vector3(cos(ang) * rad, rng.randf_range(-1.6, 0.3), sin(ang) * rad)
		blob(st, c, rng.randf_range(0.62, 1.05), 0.34, rng, leaf_lo, leaf_hi,
				Vector3(1.0, 0.72, 1.0))
	return st.commit()

## Dead standing snag: bare grey limbs. Adds age to a forest.
static func dead_tree(seed_value: int, height: float = 6.0) -> ArrayMesh:
	var st := _begin()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var top := Vector3(rng.randf_range(-0.4, 0.4), height, rng.randf_range(-0.4, 0.4))
	tube(st, Vector3.ZERO, top, 0.24, 0.05, 5, DEAD_WOOD.darkened(0.35), DEAD_WOOD)
	for i in range(rng.randi_range(3, 6)):
		var t: float = rng.randf_range(0.35, 0.92)
		var from := Vector3(top.x * t, height * t, top.z * t)
		var ang: float = rng.randf() * TAU
		var to := from + Vector3(cos(ang), rng.randf_range(0.1, 0.7), sin(ang)) * rng.randf_range(0.8, 2.0)
		tube(st, from, to, 0.08, 0.02, 4, DEAD_WOOD, DEAD_WOOD.darkened(0.15))
	return st.commit()

# ---------------------------------------------------------------- understory --

## Shrub: a cluster of low leaf blobs on a stubby stem.
static func shrub(seed_value: int, size: float = 1.0) -> ArrayMesh:
	var st := _begin()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	tube(st, Vector3.ZERO, Vector3(0.0, 0.42 * size, 0.0), 0.07 * size, 0.05 * size, 4,
			BARK_DARK, BARK_LIGHT)
	var lo := SHRUB_DARK
	lo.a = 0.0
	var hi := SHRUB_LIGHT
	hi.a = 0.0
	var lobes: int = rng.randi_range(3, 5)
	for i in range(lobes):
		var ang: float = TAU * float(i) / float(lobes) + rng.randf_range(-0.5, 0.5)
		var rad: float = rng.randf_range(0.0, 0.42) * size
		var c := Vector3(cos(ang) * rad, rng.randf_range(0.42, 0.82) * size, sin(ang) * rad)
		blob(st, c, rng.randf_range(0.34, 0.56) * size, 0.34, rng, lo, hi,
				Vector3(1.0, 0.78, 1.0))
	return st.commit()

## Fallen log with a mossy top.
static func log_prop(seed_value: int, length: float = 3.2) -> ArrayMesh:
	var st := _begin()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var a := Vector3(-length * 0.5, 0.28, 0.0)
	var b := Vector3(length * 0.5, 0.24, rng.randf_range(-0.25, 0.25))
	tube(st, a, b, 0.30, 0.22, 7, BARK_DARK, BARK_DARK.lerp(BARK_LIGHT, 0.5))
	# moss caps along the top
	for i in range(4):
		var t: float = (float(i) + 0.5) / 4.0
		var c := a.lerp(b, t) + Vector3(0.0, 0.24, 0.0)
		var moss := MOSS
		moss.a = 0.0
		blob(st, c, rng.randf_range(0.16, 0.26), 0.45, rng, moss, moss.lightened(0.25),
				Vector3(1.6, 0.42, 1.2))
	return st.commit()

static func rock(seed_value: int, size: float = 1.0) -> ArrayMesh:
	var st := _begin()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var c := Vector3(0.0, size * 0.42, 0.0)
	blob(st, c, size, 0.42, rng, ROCK_DARK, ROCK_LIGHT, Vector3(1.15, 0.82, 1.05))
	return st.commit()

# ------------------------------------------------------------- ground cover --

## Three crossed cards. The blade shapes live in the texture, the geometry only
## has to give it volume from every angle.
static func grass_tuft(seed_value: int) -> ArrayMesh:
	var st := _begin()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var h: float = 0.72
	var w: float = 0.62
	var lo := Color(0.250, 0.330, 0.150)
	var hi := Color(0.520, 0.610, 0.290)
	lo.a = 0.0
	hi.a = 0.0
	for i in range(3):
		var ang: float = float(i) * PI / 3.0 + rng.randf_range(-0.15, 0.15)
		var right := Vector3(cos(ang), 0.0, sin(ang))
		card(st, Vector3.ZERO, right, h * rng.randf_range(0.85, 1.15), w, lo, hi)
	return st.commit()

static func herb(seed_value: int) -> ArrayMesh:
	var st := _begin()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var lo := Color(0.200, 0.320, 0.150)
	var hi := Color(0.430, 0.560, 0.260)
	lo.a = 0.0
	hi.a = 0.0
	for i in range(2):
		var ang: float = float(i) * PI * 0.5 + rng.randf_range(-0.3, 0.3)
		var right := Vector3(cos(ang), 0.0, sin(ang))
		card(st, Vector3.ZERO, right, rng.randf_range(0.34, 0.52), rng.randf_range(0.42, 0.58),
				lo, hi)
	return st.commit()

static func flower(seed_value: int) -> ArrayMesh:
	var st := _begin()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var lo := Color(0.230, 0.330, 0.150)
	var hi := Color(0.330, 0.430, 0.190)
	lo.a = 0.0
	hi.a = 0.0
	# two crossed cards keep the bloom visible from any angle
	for i in range(2):
		var ang: float = float(i) * PI * 0.5 + rng.randf_range(-0.25, 0.25)
		var right := Vector3(cos(ang), 0.0, sin(ang))
		card(st, Vector3.ZERO, right, rng.randf_range(0.26, 0.40), rng.randf_range(0.26, 0.36),
				lo, hi)
	return st.commit()

static func reed(seed_value: int) -> ArrayMesh:
	var st := _begin()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var lo := Color(0.240, 0.300, 0.140)
	var hi := Color(0.470, 0.500, 0.240)
	lo.a = 0.0
	hi.a = 0.0
	for i in range(2):
		var ang: float = float(i) * PI * 0.5 + rng.randf_range(-0.2, 0.2)
		var right := Vector3(cos(ang), 0.0, sin(ang))
		card(st, Vector3.ZERO, right, rng.randf_range(1.05, 1.65), rng.randf_range(0.45, 0.62),
				lo, hi)
	return st.commit()

## A horizontal quad facing up. (bl, br, tl) / (br, tr, tl) wind so the
## geometric normal is -Y, which is what Godot wants for an upward face.
static func flat_quad(st: SurfaceTool, half_x: float, half_z: float, col: Color) -> void:
	var bl := Vector3(-half_x, 0.0, -half_z)
	var br := Vector3(half_x, 0.0, -half_z)
	var tl := Vector3(-half_x, 0.0, half_z)
	var tr := Vector3(half_x, 0.0, half_z)
	var nrm := Vector3.UP
	st.set_normal(nrm); st.set_color(col); st.set_uv(Vector2(0, 1)); st.add_vertex(bl)
	st.set_normal(nrm); st.set_color(col); st.set_uv(Vector2(1, 1)); st.add_vertex(br)
	st.set_normal(nrm); st.set_color(col); st.set_uv(Vector2(0, 0)); st.add_vertex(tl)
	st.set_normal(nrm); st.set_color(col); st.set_uv(Vector2(1, 1)); st.add_vertex(br)
	st.set_normal(nrm); st.set_color(col); st.set_uv(Vector2(1, 0)); st.add_vertex(tr)
	st.set_normal(nrm); st.set_color(col); st.set_uv(Vector2(0, 0)); st.add_vertex(tl)

## A lily pad: a flat disc that floats on the water surface.
static func lily_pad(seed_value: int) -> ArrayMesh:
	var st := _begin()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var col := Color(1.0, 1.0, 1.0)
	col.a = 0.0
	var r: float = rng.randf_range(0.30, 0.50)
	flat_quad(st, r, r, col)
	return st.commit()

# ---------------------------------------------------------------- textures --

static func _new_image(size: int) -> Image:
	var img := Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	return img

static func _tex(img: Image) -> ImageTexture:
	return ImageTexture.create_from_image(img)

## Seven blades of varying width, lean and height. Blades are drawn as tapered
## columns with a curved centre line, which reads far better than flat triangles.
static func grass_texture() -> ImageTexture:
	var s: int = 128
	var img := _new_image(s)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	var blades: Array[Dictionary] = []
	for i in range(7):
		blades.append({
			"x": rng.randf_range(0.10, 0.90),
			"w": rng.randf_range(0.030, 0.070),
			"h": rng.randf_range(0.55, 1.0),
			"lean": rng.randf_range(-0.26, 0.26),
			"tint": rng.randf(),
		})
	for b: Dictionary in blades:
		var bh: float = float(b["h"])
		for y in range(s):
			var v: float = float(y) / float(s - 1)
			if v < 1.0 - bh:
				continue
			var t: float = (1.0 - v) / bh
			var half: float = float(b["w"]) * (1.0 - pow(t, 1.5))
			if half <= 0.0:
				continue
			var cx: float = float(b["x"]) + float(b["lean"]) * t * t
			var tint: float = float(b["tint"])
			var shade: float = lerpf(0.42, 1.0, pow(t, 0.6)) * lerpf(0.85, 1.12, tint)
			var col := Color(0.72 * shade, 0.86 * shade, 0.50 * shade, 1.0)
			var x0: int = maxi(0, int((cx - half) * float(s)))
			var x1: int = mini(s - 1, int((cx + half) * float(s)))
			for x in range(x0, x1 + 1):
				var u: float = float(x) / float(s - 1)
				var edge: float = 1.0 - absf(u - cx) / maxf(half, 1e-4)
				col.a = clampf(edge * 2.4, 0.0, 1.0)
				img.set_pixel(x, y, col)
	return _tex(img)

## A single bloom on a stem: the whole flower fits in one card.
static func flower_texture(petal: Color, core: Color, seed_value: int) -> ImageTexture:
	var s: int = 128
	var img := _new_image(s)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	# stem
	for y in range(s):
		var v: float = float(y) / float(s - 1)      # 0 top, 1 bottom
		if v < 0.42:
			continue
		var cx: float = 0.5 + 0.06 * sin(v * 3.0)
		var half: float = 0.012
		for x in range(s):
			var u: float = float(x) / float(s - 1)
			if absf(u - cx) <= half:
				img.set_pixel(x, y, Color(0.30, 0.44, 0.20, 1.0))
	# petals
	var pc := Vector2(0.5, 0.30)
	var petals: int = rng.randi_range(5, 7)
	var pr: float = 0.135
	var pr_off: float = 0.115
	for i in range(petals):
		var ang: float = TAU * float(i) / float(petals) + rng.randf_range(-0.12, 0.12)
		var c := pc + Vector2(cos(ang), sin(ang)) * pr_off
		for y in range(s):
			for x in range(s):
				var p := Vector2(float(x) / float(s - 1), float(y) / float(s - 1))
				if p.distance_to(c) <= pr:
					var shade: float = 1.0 - 0.25 * p.distance_to(pc) / (pr + pr_off)
					var col := Color(petal.r * shade, petal.g * shade, petal.b * shade, 1.0)
					img.set_pixel(x, y, col)
	# core
	for y in range(s):
		for x in range(s):
			var p := Vector2(float(x) / float(s - 1), float(y) / float(s - 1))
			if p.distance_to(pc) <= 0.055:
				img.set_pixel(x, y, Color(core.r, core.g, core.b, 1.0))
	return _tex(img)

## A herb: pointed leaves fanning out from the base.
static func herb_texture() -> ImageTexture:
	var s: int = 128
	var img := _new_image(s)
	var rng := RandomNumberGenerator.new()
	rng.seed = 909
	var leaves: int = 6
	for i in range(leaves):
		var ang: float = -PI * 0.5 + (float(i) / float(leaves - 1) - 0.5) * 2.2
		var len_v: float = rng.randf_range(0.55, 0.92)
		var wid: float = rng.randf_range(0.055, 0.095)
		for t in range(64):
			var f: float = float(t) / 63.0
			var cx: float = 0.5 + cos(ang) * f * len_v * 0.55
			var cy: float = 0.96 + sin(ang) * f * len_v * 0.9
			var half: float = wid * (1.0 - f) * 0.5
			var shade: float = lerpf(0.55, 1.05, f)
			var col := Color(0.36 * shade, 0.52 * shade, 0.26 * shade, 1.0)
			for y in range(s):
				var v: float = float(y) / float(s - 1)
				if absf(v - cy) > half:
					continue
				for x in range(s):
					var u: float = float(x) / float(s - 1)
					if absf(u - cx) <= half:
						img.set_pixel(x, y, col)
	return _tex(img)

## Tall blades with a seed head, for the water's edge.
static func reed_texture() -> ImageTexture:
	var s: int = 128
	var img := _new_image(s)
	var rng := RandomNumberGenerator.new()
	rng.seed = 313
	for i in range(5):
		var x0: float = 0.18 + float(i) * 0.16 + rng.randf_range(-0.04, 0.04)
		var lean: float = rng.randf_range(-0.10, 0.10)
		var top: float = rng.randf_range(0.02, 0.22)
		for y in range(s):
			var v: float = float(y) / float(s - 1)
			if v < top:
				continue
			var t: float = 1.0 - v
			var cx: float = x0 + lean * t * t
			var half: float = 0.016 * (1.0 - pow(t, 2.0)) + 0.006
			var shade: float = lerpf(0.55, 1.05, pow(t, 0.7))
			var col := Color(0.50 * shade, 0.55 * shade, 0.30 * shade, 1.0)
			for x in range(s):
				var u: float = float(x) / float(s - 1)
				if absf(u - cx) <= half:
					img.set_pixel(x, y, col)
		# seed head
		var hy: float = top + 0.06
		for y in range(s):
			var v: float = float(y) / float(s - 1)
			if absf(v - hy) > 0.045:
				continue
			for x in range(s):
				var u: float = float(x) / float(s - 1)
				if absf(u - x0) <= 0.022:
					img.set_pixel(x, y, Color(0.38, 0.31, 0.19, 1.0))
	return _tex(img)

## A round pad with the classic wedge notch.
static func lily_texture() -> ImageTexture:
	var s: int = 96
	var img := _new_image(s)
	for y in range(s):
		for x in range(s):
			var p := Vector2(float(x) / float(s - 1), float(y) / float(s - 1))
			var d: float = p.distance_to(Vector2(0.5, 0.5))
			if d > 0.47:
				continue
			var ang: float = atan2(p.y - 0.5, p.x - 0.5)
			if absf(ang) < 0.22:      # the notch
				continue
			var rim: float = smoothstep(0.47, 0.40, d)
			var vein: float = 0.92 + 0.08 * sin(ang * 14.0)
			var col := Color(0.30 * vein, 0.46 * vein, 0.22 * vein, 1.0)
			col = col.lerp(Color(0.42, 0.58, 0.28, 1.0), rim * 0.35)
			img.set_pixel(x, y, col)
	return _tex(img)
