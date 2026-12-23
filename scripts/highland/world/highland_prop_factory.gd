class_name HighlandPropFactory
extends RefCounted
## Every plant in World F: conifers, broadleaves, birch, ferns, shrubs, herbs,
## flowers, fallen logs, boulders and grass.
##
## OWNER: pillar 1 (World / Terrain).
##
## Tuned against aerial and ground-level photographs of real boreal forest. What
## those photographs actually show, and what each of these builders does about it:
##
##   * The canopy is CLOSED. You are looking at a roof of trees, not a field with
##     trees in it. That is a scatter problem, solved in HighlandVegetation with a
##     forest-density noise, not a mesh problem.
##   * Conifers are TALL and mostly BARE below the crown — 14–26 m, with the first
##     living branches a third of the way up. A cone sitting on the ground is the
##     single clearest sign of a procedural forest; the bare trunk is what fixes it.
##   * Birch is everywhere between the conifers, pale and mossy.
##   * The ground is FERNS, not lawn. Big arching fronds in the shade, grass on the
##     banks, moss on every rock and log.
##   * Dead wood is on the ground, not standing about.
##
## All geometry is generated, so a whole forest costs nothing to ship.

const BARK := Color(0.275, 0.225, 0.185)
const BARK_LIGHT := Color(0.34, 0.27, 0.20)
const BIRCH_BARK := Color(0.80, 0.78, 0.72)
const NEEDLE_DARK := Color(0.125, 0.235, 0.125)
const NEEDLE_MID := Color(0.185, 0.315, 0.165)
const NEEDLE_LIGHT := Color(0.265, 0.405, 0.195)
const LEAF_A := Color(0.265, 0.395, 0.155)
const LEAF_B := Color(0.345, 0.475, 0.185)
const LEAF_C := Color(0.215, 0.325, 0.135)
const LEAF_D := Color(0.415, 0.505, 0.215)
const FERN := Color(0.195, 0.345, 0.145)
const FERN_LIGHT := Color(0.295, 0.445, 0.185)
const MOSS := Color(0.255, 0.365, 0.145)
const MOSS_DARK := Color(0.14, 0.22, 0.085)
const ROCK_A := Color(0.40, 0.39, 0.38)
const ROCK_B := Color(0.31, 0.30, 0.31)
const GRASS_A := Color(0.31, 0.44, 0.175)
const GRASS_B := Color(0.47, 0.49, 0.235)
const STEM := Color(0.25, 0.35, 0.15)
const BERRY_RED := Color(0.60, 0.13, 0.12)
const BERRY_BLUE := Color(0.18, 0.22, 0.42)
const PETAL_CORE := Color(0.95, 0.86, 0.35)

const FLOWER_PALETTES: Array[Color] = [
	Color(0.93, 0.93, 0.88),
	Color(0.90, 0.78, 0.16),
	Color(0.72, 0.33, 0.62),
	Color(0.55, 0.62, 0.90),
	Color(0.85, 0.34, 0.24),
]


# --- canopy ------------------------------------------------------------------

## Tall conifer. Bare trunk to about a third of its height, then whorls of
## drooping branches, with moss low on the bark.
static func conifer(rng: RandomNumberGenerator, variant: int) -> ArrayMesh:
	var b := HighlandMeshBuilder.new()
	var height := rng.randf_range(15.0, 26.0) if variant == 0 else rng.randf_range(9.0, 16.0)
	var trunk_r := height * 0.016
	var crown_start := height * rng.randf_range(0.30, 0.44)
	var lean := Vector3(rng.randf_range(-0.10, 0.10), 0.0, rng.randf_range(-0.10, 0.10)) * height * 0.08

	# Trunk: full height, tapering hard.
	b.add_limb(Vector3.ZERO, Vector3(lean.x, height * 0.55, lean.z), trunk_r * 2.1, trunk_r * 0.95, 6, BARK, 0.0, 0.25)
	b.add_limb(Vector3(lean.x, height * 0.55, lean.z), Vector3(lean.x * 1.8, height, lean.z * 1.8),
		trunk_r * 0.95, trunk_r * 0.22, 5, BARK.darkened(0.06), 0.25, 0.55)

	# Moss on the shaded lower bark — very visible in the reference photos.
	if rng.randf() < 0.75:
		for i in 2:
			var a := rng.randf() * TAU
			var y := rng.randf_range(0.4, crown_start * 0.85)
			var p := Vector3(cos(a) * trunk_r * 1.6, y, sin(a) * trunk_r * 1.6)
			b.add_blob(p, rng.randf_range(0.16, 0.34), 5, 2, 0.4, rng, MOSS, 0.05)

	# Crown: whorls of cones, shrinking and drifting slightly.
	var tiers := 5 if variant == 0 else 4
	var y := crown_start
	var radius := height * (0.20 if variant == 0 else 0.23)
	var remaining := height - crown_start
	for t in tiers:
		var tier_h := remaining * (0.62 if t == 0 else 0.55)
		var col := NEEDLE_DARK.lerp(NEEDLE_LIGHT, float(t) / float(tiers) * 0.85 + rng.randf_range(-0.08, 0.08))
		var off := Vector3(rng.randf_range(-0.3, 0.3), 0.0, rng.randf_range(-0.3, 0.3)) * radius
		var sway := 0.28 + 0.16 * float(t)
		b.add_cone(Vector3(off.x, y, off.z), radius, tier_h, 7, col, sway, sway + 0.26)
		y += tier_h * 0.46
		radius *= 0.70
		remaining *= 0.62

	# A few drooping limbs under the first whorl, so the silhouette is ragged.
	var limbs := 4 if variant == 0 else 3
	for i in limbs:
		var a := TAU * float(i) / float(limbs) + rng.randf_range(-0.35, 0.35)
		var from := Vector3(0.0, crown_start + height * 0.05, 0.0)
		var to := from + Vector3(cos(a), -0.30, sin(a)) * height * rng.randf_range(0.14, 0.22)
		b.add_limb(from, to, trunk_r * 0.7, trunk_r * 0.14, 4, BARK.darkened(0.08), 0.3, 0.34)
		b.add_blob(to, height * 0.035, 5, 2, 0.3, rng, NEEDLE_MID, 0.34)

	return b.commit()


## Round broadleaf: forking trunk, limbs, canopy blobs at the limb tips.
static func broadleaf(rng: RandomNumberGenerator, variant: int) -> ArrayMesh:
	var b := HighlandMeshBuilder.new()
	var height := rng.randf_range(9.0, 16.0) if variant == 0 else rng.randf_range(5.5, 10.0)
	var trunk_h := height * 0.46
	var trunk_r := height * 0.028

	b.add_limb(Vector3.ZERO, Vector3(0.0, trunk_h, 0.0), trunk_r * 1.9, trunk_r * 0.9, 6, BARK_LIGHT, 0.0, 0.28)
	if rng.randf() < 0.5:
		b.add_blob(Vector3(trunk_r * 1.2, trunk_h * 0.35, 0.0), trunk_r * 1.5, 5, 2, 0.45, rng, MOSS, 0.05)

	var limbs := 3 + (1 if rng.randf() < 0.5 else 0)
	var crown_r := height * 0.32
	var cols: Array[Color] = [LEAF_A, LEAF_B, LEAF_C, LEAF_D]
	for i in limbs:
		var a := TAU * float(i) / float(limbs) + rng.randf_range(-0.35, 0.35)
		var reach := rng.randf_range(0.45, 0.9) * crown_r
		var tip := Vector3(cos(a) * reach, trunk_h + rng.randf_range(0.30, 0.58) * height, sin(a) * reach)
		b.add_limb(Vector3(0.0, trunk_h, 0.0), tip, trunk_r * 0.65, trunk_r * 0.20, 4, BARK_LIGHT, 0.3, 0.70)
		b.add_blob(tip + Vector3(0.0, crown_r * 0.16, 0.0), crown_r * rng.randf_range(0.6, 0.85), 6, 3, 0.26, rng, cols[i % cols.size()], 0.8)

	b.add_blob(Vector3(0.0, trunk_h + height * 0.36, 0.0), crown_r * 0.98, 6, 3, 0.22, rng, LEAF_A, 0.78)
	return b.commit()


## Pale birch with dark scars and moss — the tree that breaks up a conifer stand.
static func birch(rng: RandomNumberGenerator) -> ArrayMesh:
	var b := HighlandMeshBuilder.new()
	var height := rng.randf_range(8.0, 15.0)
	var trunk_h := height * 0.56
	var r := height * 0.015
	b.add_limb(Vector3.ZERO, Vector3(0.0, trunk_h, 0.0), r * 2.0, r * 0.8, 5, BIRCH_BARK, 0.0, 0.3)
	# dark bark scars
	for i in 3:
		var a := rng.randf() * TAU
		var y := rng.randf_range(0.6, trunk_h * 0.9)
		b.add_blob(Vector3(cos(a) * r * 1.5, y, sin(a) * r * 1.5), r * 0.9, 4, 2, 0.3, rng,
			Color(0.28, 0.26, 0.24), 0.0)
	if rng.randf() < 0.6:
		b.add_blob(Vector3(r * 1.4, trunk_h * 0.3, 0.0), r * 2.2, 5, 2, 0.45, rng, MOSS, 0.05)

	for i in 2:
		var a := TAU * float(i) / 2.0 + rng.randf_range(-0.5, 0.5)
		var tip := Vector3(cos(a) * height * 0.13, trunk_h + height * 0.26, sin(a) * height * 0.13)
		b.add_limb(Vector3(0.0, trunk_h * 0.78, 0.0), tip, r * 0.55, r * 0.18, 4, BIRCH_BARK.darkened(0.15), 0.3, 0.68)
	var crown_r := height * 0.28
	for i in 3:
		b.add_blob(
			Vector3(rng.randf_range(-0.55, 0.55) * crown_r, trunk_h + height * rng.randf_range(0.22, 0.42),
				rng.randf_range(-0.55, 0.55) * crown_r),
			crown_r * rng.randf_range(0.7, 1.0), 6, 3, 0.28, rng, LEAF_D.lerp(LEAF_B, rng.randf()), 0.78
		)
	return b.commit()


## Bare standing snag. Every real stand has a few.
static func dead_tree(rng: RandomNumberGenerator) -> ArrayMesh:
	var b := HighlandMeshBuilder.new()
	var height := rng.randf_range(5.0, 11.0)
	var r := height * 0.024
	var col := BARK.darkened(0.12)
	b.add_limb(Vector3.ZERO, Vector3(0.0, height, 0.0), r * 1.9, r * 0.22, 5, col, 0.0, 0.36)
	for i in 4:
		var a := TAU * float(i) / 4.0 + rng.randf_range(-0.6, 0.6)
		var from := Vector3(0.0, height * rng.randf_range(0.42, 0.86), 0.0)
		var to := from + Vector3(cos(a), rng.randf_range(0.05, 0.45), sin(a)) * height * rng.randf_range(0.14, 0.30)
		b.add_limb(from, to, r * 0.5, r * 0.1, 4, col, 0.3, 0.46)
	return b.commit()


# --- understorey -------------------------------------------------------------

## Fern: a rosette of arching fronds. The defining plant of the reference
## photographs' forest floor — without it the ground reads as lawn.
static func fern(rng: RandomNumberGenerator, large: bool) -> ArrayMesh:
	var b := HighlandMeshBuilder.new()
	var fronds := 7 if large else 5
	var reach := rng.randf_range(0.7, 1.35) if large else rng.randf_range(0.35, 0.7)
	var rise := reach * rng.randf_range(0.55, 0.9)

	for i in fronds:
		var a := TAU * float(i) / float(fronds) + rng.randf_range(-0.25, 0.25)
		var dir := Vector3(cos(a), 0.0, sin(a))
		var col := FERN.lerp(FERN_LIGHT, rng.randf() * 0.7)
		# Three segments: up, over, and back down — the arch of a real frond.
		var p0 := Vector3(0.0, 0.04, 0.0)
		var p1 := p0 + dir * reach * 0.34 + Vector3(0.0, rise * 0.72, 0.0)
		var p2 := p1 + dir * reach * 0.38 + Vector3(0.0, rise * 0.24, 0.0)
		var p3 := p2 + dir * reach * 0.30 - Vector3(0.0, rise * 0.22, 0.0)
		var r0 := 0.030 * (1.6 if large else 1.0)
		b.add_limb(p0, p1, r0, r0 * 0.55, 3, col, 0.0, 0.5)
		b.add_limb(p1, p2, r0 * 0.55, r0 * 0.28, 3, col, 0.5, 0.8)
		b.add_limb(p2, p3, r0 * 0.28, r0 * 0.08, 3, col, 0.8, 1.0)
	return b.commit()


## Fallen log with moss — dead wood belongs on the ground in a real forest.
static func fallen_log(rng: RandomNumberGenerator) -> ArrayMesh:
	var b := HighlandMeshBuilder.new()
	var length := rng.randf_range(2.5, 6.5)
	var r := rng.randf_range(0.14, 0.34)
	var yaw := rng.randf() * TAU
	var dir := Vector3(cos(yaw), 0.0, sin(yaw))
	var a := Vector3(0.0, r * 0.85, 0.0)
	var c := a + dir * length
	b.add_limb(a, c, r, r * 0.7, 6, BARK.darkened(0.1), 0.0, 0.0)
	# moss along the top
	for i in 3:
		var t := rng.randf_range(0.15, 0.85)
		var p := a.lerp(c, t) + Vector3(0.0, r * 0.8, 0.0)
		b.add_blob(p, r * rng.randf_range(0.7, 1.1), 5, 2, 0.4, rng, MOSS.lerp(MOSS_DARK, rng.randf()), 0.0)
	# a broken stub
	b.add_limb(a.lerp(c, 0.55), a.lerp(c, 0.55) + dir.cross(Vector3.UP) * length * 0.16 + Vector3(0, r * 0.6, 0),
		r * 0.35, r * 0.08, 4, BARK.darkened(0.1), 0.0, 0.0)
	return b.commit()


## Leafy shrub with berries.
static func shrub(rng: RandomNumberGenerator, berried: bool) -> ArrayMesh:
	var b := HighlandMeshBuilder.new()
	var size := rng.randf_range(0.8, 2.0)
	b.add_limb(Vector3.ZERO, Vector3(0.0, size * 0.5, 0.0), size * 0.05, size * 0.03, 4, BARK.darkened(0.1), 0.0, 0.32)
	var blobs := 3 + (1 if rng.randf() < 0.5 else 0)
	for i in blobs:
		var a := TAU * float(i) / float(blobs)
		var off := Vector3(cos(a) * size * 0.32, size * rng.randf_range(0.45, 0.82), sin(a) * size * 0.32)
		b.add_blob(off, size * rng.randf_range(0.32, 0.52), 6, 3, 0.3, rng,
			LEAF_C.lerp(LEAF_A, rng.randf()), 0.42 + 0.3 * (off.y / size))
	if berried:
		var berry := BERRY_RED if rng.randf() < 0.6 else BERRY_BLUE
		for i in 5:
			var a := TAU * float(i) / 5.0 + rng.randf_range(-0.3, 0.3)
			var p := Vector3(cos(a) * size * 0.36, size * rng.randf_range(0.55, 0.88), sin(a) * size * 0.36)
			b.add_blob(p, size * 0.035, 4, 2, 0.15, rng, berry, 0.68)
	return b.commit()


## Low herb: fine stems with leaf blades and a small head.
static func herb(rng: RandomNumberGenerator, flowering: bool) -> ArrayMesh:
	var b := HighlandMeshBuilder.new()
	var stems := 3 + rng.randi_range(0, 3)
	for i in stems:
		var a := rng.randf() * TAU
		var h := rng.randf_range(0.22, 0.55)
		var lean := Vector3(cos(a), 0.0, sin(a)) * rng.randf_range(0.02, 0.10)
		var top := Vector3(lean.x, h, lean.z)
		b.add_limb(Vector3.ZERO, top, 0.012, 0.007, 3, STEM, 0.0, 0.85)
		var side := Vector3(-sin(a), 0.0, cos(a)) * 0.07
		b.add_quad(top - side, top + side, top + side * 0.5 + Vector3(0, 0.06, 0), top - side * 0.5 + Vector3(0, 0.06, 0),
			GRASS_A.lerp(GRASS_B, rng.randf()), 0.8, 1.0)
		if flowering:
			b.add_blob(top + Vector3(0, 0.02, 0), 0.022, 4, 2, 0.25, rng,
				FLOWER_PALETTES[rng.randi_range(0, FLOWER_PALETTES.size() - 1)], 1.0)
	return b.commit()


## A single flower: five petals around a bright core.
static func flower(rng: RandomNumberGenerator, palette: Color) -> ArrayMesh:
	var b := HighlandMeshBuilder.new()
	var h := rng.randf_range(0.26, 0.6)
	var top := Vector3(0.0, h, 0.0)
	b.add_limb(Vector3.ZERO, top, 0.011, 0.007, 3, STEM, 0.0, 0.9)
	var la := rng.randf() * TAU
	var ldir := Vector3(cos(la), 0.0, sin(la)) * 0.05
	var lmid := Vector3(0.0, h * 0.45, 0.0)
	b.add_quad(lmid - ldir, lmid + ldir, lmid + ldir * 0.4 + Vector3(0, 0.05, 0), lmid - ldir * 0.4 + Vector3(0, 0.05, 0),
		GRASS_A, 0.45, 0.6)
	for i in 5:
		var a := TAU * float(i) / 5.0
		var dir := Vector3(cos(a), 0.0, sin(a))
		var across := Vector3(-sin(a), 0.0, cos(a)) * 0.045
		var inner := top + dir * 0.012 + Vector3(0, 0.004, 0)
		var outer := top + dir * 0.10 + Vector3(0, 0.018, 0)
		b.add_quad(inner - across, inner + across, outer + across * 0.8, outer - across * 0.8, palette, 0.9, 1.0)
	b.add_blob(top + Vector3(0.0, 0.012, 0.0), 0.026, 5, 2, 0.15, rng, PETAL_CORE, 1.0)
	return b.commit()


# --- ground ------------------------------------------------------------------

## A boulder, mossy on top — the river stones in the reference are green.
static func rock(rng: RandomNumberGenerator) -> ArrayMesh:
	var b := HighlandMeshBuilder.new()
	var r := rng.randf_range(0.6, 2.6)
	var col := ROCK_A.lerp(ROCK_B, rng.randf())
	b.add_blob(Vector3(0.0, r * 0.42, 0.0), r, 5, 2, 0.44, rng, col, 0.0)
	b.add_blob(Vector3(r * 0.45, r * 0.30, -r * 0.3), r * 0.55, 5, 2, 0.46, rng, col.darkened(0.12), 0.0)
	if rng.randf() < 0.8:
		b.add_blob(Vector3(0.0, r * 0.88, 0.0), r * rng.randf_range(0.5, 0.75), 5, 2, 0.34, rng,
			MOSS.lerp(MOSS_DARK, rng.randf()), 0.0)
	return b.commit()


## A tuft of tapered blades. Cheap, double-sided, sways at the tip.
static func grass_tuft(rng: RandomNumberGenerator, tall: bool) -> ArrayMesh:
	var b := HighlandMeshBuilder.new()
	var blades := 5 + rng.randi_range(0, 3)
	var base_h := rng.randf_range(0.7, 1.4) if tall else rng.randf_range(0.3, 0.7)
	var hue := rng.randf()
	for i in blades:
		var a := TAU * float(i) / float(blades) + rng.randf_range(-0.35, 0.35)
		var dir := Vector3(cos(a), 0.0, sin(a))
		var side := Vector3(-dir.z, 0.0, dir.x)
		var w := rng.randf_range(0.018, 0.042)
		var h := base_h * rng.randf_range(0.72, 1.25)
		var lean := dir * h * rng.randf_range(0.10, 0.30)
		var root := dir * rng.randf_range(0.0, 0.05)
		var col := GRASS_A.lerp(GRASS_B, clampf(hue + rng.randf_range(-0.15, 0.15), 0.0, 1.0))
		b.add_blade(root - side * w, root + side * w, root + Vector3(0.0, h, 0.0) + lean, col, 1.0)
	return b.commit()
