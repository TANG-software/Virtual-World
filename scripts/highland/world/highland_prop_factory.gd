class_name HighlandPropFactory
extends RefCounted
## Builds every plant in World F: trees, shrubs, herbs, flowers, rocks, grass.
##
## OWNER: pillar 1 (World / Terrain).
##
## All geometry is generated, so a whole forest costs nothing to ship. Sizes are
## metres — a person is 1.8 m, a conifer 9–17 m — so silhouettes read correctly
## against the terrain.
##
## The realism here comes from three things, not from triangle count:
##   1. **Branches.** `MeshBuilder.add_limb` lets a trunk fork. A tree that is a
##      cone on a stick reads as a placeholder; a tree with four angled limbs and
##      canopy blobs at their tips reads as a tree.
##   2. **Per-instance variation.** Colour, scale and sway phase differ per
##      instance (via INSTANCE_CUSTOM), so a stand of one mesh is not a clone farm.
##   3. **Understorey.** Shrubs, herbs and flowers fill the ground layer. Real
##      ground is never a uniform carpet of grass.

const BARK := Color(0.24, 0.19, 0.15)
const BARK_LIGHT := Color(0.36, 0.29, 0.21)
const BIRCH_BARK := Color(0.78, 0.76, 0.70)
const NEEDLE_DARK := Color(0.11, 0.22, 0.12)
const NEEDLE_LIGHT := Color(0.19, 0.32, 0.16)
const LEAF_A := Color(0.23, 0.35, 0.14)
const LEAF_B := Color(0.31, 0.43, 0.17)
const LEAF_C := Color(0.19, 0.29, 0.12)
const LEAF_D := Color(0.38, 0.44, 0.20)
const ROCK_A := Color(0.42, 0.41, 0.40)
const ROCK_B := Color(0.33, 0.32, 0.33)
const MOSS := Color(0.26, 0.34, 0.17)
const GRASS_A := Color(0.34, 0.48, 0.20)
const GRASS_B := Color(0.50, 0.52, 0.25)
const STEM := Color(0.27, 0.38, 0.17)
const BERRY_RED := Color(0.62, 0.14, 0.13)
const BERRY_BLUE := Color(0.20, 0.24, 0.44)
const PETAL_CORE := Color(0.95, 0.86, 0.35)

## Flower palettes. Each is a separate mesh so a meadow is not one flat colour.
const FLOWER_PALETTES: Array[Color] = [
	Color(0.93, 0.93, 0.88),   # white
	Color(0.90, 0.78, 0.16),   # buttercup yellow
	Color(0.72, 0.33, 0.62),   # pink
	Color(0.55, 0.62, 0.90),   # pale blue
	Color(0.85, 0.34, 0.24),   # poppy red
]


# --- trees -------------------------------------------------------------------

## Tall, narrow conifer: tapered trunk, drooping branch limbs, stacked crowns.
static func conifer(rng: RandomNumberGenerator, variant: int) -> ArrayMesh:
	var b := HighlandMeshBuilder.new()
	var height := rng.randf_range(10.0, 18.0) if variant == 0 else rng.randf_range(6.5, 11.0)
	var trunk_h := height * 0.94
	var trunk_r := height * 0.021

	# Tapered trunk, very slightly leaning.
	var lean := Vector3(rng.randf_range(-0.12, 0.12), 0.0, rng.randf_range(-0.12, 0.12)) * height * 0.1
	b.add_limb(Vector3.ZERO, Vector3(lean.x, trunk_h * 0.62, lean.z), trunk_r * 1.5, trunk_r * 0.55, 6, BARK, 0.0, 0.35)
	b.add_limb(Vector3(lean.x, trunk_h * 0.62, lean.z), Vector3(lean.x * 2.0, trunk_h, lean.z * 2.0), trunk_r * 0.55, trunk_r * 0.18, 5, BARK, 0.35, 0.75)

	# Crowns: cones stacked and shrinking, with a little sideways offset so the
	# silhouette is ragged rather than a perfect triangle.
	var tiers := 4 if variant == 0 else 3
	var y := height * 0.20
	var radius := height * (0.21 if variant == 0 else 0.18)
	var remaining := height - y
	for t in tiers:
		var tier_h := remaining * (0.66 if t == 0 else 0.56)
		var col := NEEDLE_DARK.lerp(NEEDLE_LIGHT, float(t) / float(tiers) * 0.9 + rng.randf_range(-0.1, 0.1))
		var off := Vector3(rng.randf_range(-0.25, 0.25), 0.0, rng.randf_range(-0.25, 0.25)) * radius
		var sway_base := 0.30 + 0.18 * float(t)
		b.add_cone(Vector3(off.x, y, off.z), radius, tier_h, 7, col, sway_base, sway_base + 0.28)
		y += tier_h * 0.44
		radius *= 0.70
		remaining *= 0.66

	# A few drooping limbs poking out of the lowest tier.
	for i in 3:
		var a := TAU * float(i) / 3.0 + rng.randf_range(-0.4, 0.4)
		var from := Vector3(0.0, height * 0.34, 0.0)
		var to := from + Vector3(cos(a), -0.22, sin(a)) * height * 0.19
		b.add_limb(from, to, trunk_r * 0.5, trunk_r * 0.12, 4, BARK.darkened(0.1), 0.45, 0.5)

	return b.commit()


## Round broadleaf: forking trunk, limbs, canopy blobs at the limb tips.
static func broadleaf(rng: RandomNumberGenerator, variant: int) -> ArrayMesh:
	var b := HighlandMeshBuilder.new()
	var height := rng.randf_range(7.0, 13.0) if variant == 0 else rng.randf_range(5.0, 9.0)
	var trunk_h := height * 0.42
	var trunk_r := height * 0.034

	b.add_limb(Vector3.ZERO, Vector3(0.0, trunk_h, 0.0), trunk_r * 1.6, trunk_r * 0.85, 6, BARK_LIGHT, 0.0, 0.30)

	# 3–4 limbs forking upward and outward; canopy sits at each tip.
	var limbs := 3 + (1 if rng.randf() < 0.5 else 0)
	var crown_r := height * 0.30
	var cols: Array[Color] = [LEAF_A, LEAF_B, LEAF_C, LEAF_D]
	for i in limbs:
		var a := TAU * float(i) / float(limbs) + rng.randf_range(-0.35, 0.35)
		var reach := rng.randf_range(0.45, 0.85) * crown_r
		var tip := Vector3(cos(a) * reach, trunk_h + rng.randf_range(0.35, 0.62) * height, sin(a) * reach)
		b.add_limb(Vector3(0.0, trunk_h, 0.0), tip, trunk_r * 0.62, trunk_r * 0.22, 4, BARK_LIGHT, 0.3, 0.72)
		b.add_blob(tip + Vector3(0.0, crown_r * 0.18, 0.0), crown_r * rng.randf_range(0.62, 0.86), 6, 3, 0.24, rng, cols[i % cols.size()], 0.82)

	# A central crown so the tree is not a ring of separate blobs.
	b.add_blob(Vector3(0.0, trunk_h + height * 0.34, 0.0), crown_r * 0.95, 6, 3, 0.2, rng, LEAF_A, 0.8)
	return b.commit()


## Pale thin-trunked birch for river valleys.
static func birch(rng: RandomNumberGenerator) -> ArrayMesh:
	var b := HighlandMeshBuilder.new()
	var height := rng.randf_range(6.0, 10.5)
	var trunk_h := height * 0.5
	var r := height * 0.019
	b.add_limb(Vector3.ZERO, Vector3(0.0, trunk_h, 0.0), r * 1.5, r * 0.7, 5, BIRCH_BARK, 0.0, 0.32)
	for i in 2:
		var a := TAU * float(i) / 2.0 + rng.randf_range(-0.5, 0.5)
		var tip := Vector3(cos(a) * height * 0.12, trunk_h + height * 0.30, sin(a) * height * 0.12)
		b.add_limb(Vector3(0.0, trunk_h * 0.8, 0.0), tip, r * 0.6, r * 0.2, 4, BIRCH_BARK.darkened(0.12), 0.3, 0.7)
	var crown_r := height * 0.26
	for i in 3:
		b.add_blob(
			Vector3(rng.randf_range(-0.5, 0.5) * crown_r, trunk_h + height * rng.randf_range(0.24, 0.44), rng.randf_range(-0.5, 0.5) * crown_r),
			crown_r * rng.randf_range(0.7, 1.0), 6, 3, 0.26, rng, LEAF_D.lerp(LEAF_B, rng.randf()), 0.8
		)
	return b.commit()


## Bare snag — dead standing wood. Every real forest has a few.
static func dead_tree(rng: RandomNumberGenerator) -> ArrayMesh:
	var b := HighlandMeshBuilder.new()
	var height := rng.randf_range(4.0, 9.0)
	var r := height * 0.028
	var col := BARK.darkened(0.15)
	b.add_limb(Vector3.ZERO, Vector3(0.0, height, 0.0), r * 1.6, r * 0.25, 5, col, 0.0, 0.4)
	for i in 4:
		var a := TAU * float(i) / 4.0 + rng.randf_range(-0.6, 0.6)
		var from := Vector3(0.0, height * rng.randf_range(0.45, 0.85), 0.0)
		var to := from + Vector3(cos(a), rng.randf_range(0.1, 0.5), sin(a)) * height * rng.randf_range(0.16, 0.32)
		b.add_limb(from, to, r * 0.45, r * 0.1, 4, col, 0.35, 0.5)
	return b.commit()


# --- understorey -------------------------------------------------------------

## Leafy shrub with berries. The ground layer that makes a forest read as alive.
static func shrub(rng: RandomNumberGenerator, berried: bool) -> ArrayMesh:
	var b := HighlandMeshBuilder.new()
	var size := rng.randf_range(0.7, 1.7)
	b.add_limb(Vector3.ZERO, Vector3(0.0, size * 0.5, 0.0), size * 0.05, size * 0.03, 4, BARK.darkened(0.1), 0.0, 0.35)
	var blobs := 3 + (1 if rng.randf() < 0.5 else 0)
	for i in blobs:
		var a := TAU * float(i) / float(blobs)
		var off := Vector3(cos(a) * size * 0.32, size * rng.randf_range(0.45, 0.8), sin(a) * size * 0.32)
		b.add_blob(off, size * rng.randf_range(0.32, 0.5), 6, 3, 0.3, rng,
			LEAF_C.lerp(LEAF_A, rng.randf()), 0.45 + 0.3 * (off.y / size))
	if berried:
		var berry := BERRY_RED if rng.randf() < 0.6 else BERRY_BLUE
		for i in 5:
			var a := TAU * float(i) / 5.0 + rng.randf_range(-0.3, 0.3)
			var p := Vector3(cos(a) * size * 0.36, size * rng.randf_range(0.55, 0.85), sin(a) * size * 0.36)
			b.add_blob(p, size * 0.035, 4, 2, 0.15, rng, berry, 0.7)
	return b.commit()


## Low herb: a few fine stems with leaf blades and a small head.
static func herb(rng: RandomNumberGenerator, flowering: bool) -> ArrayMesh:
	var b := HighlandMeshBuilder.new()
	var stems := 3 + rng.randi_range(0, 3)
	for i in stems:
		var a := rng.randf() * TAU
		var h := rng.randf_range(0.22, 0.55)
		var lean := Vector3(cos(a), 0.0, sin(a)) * rng.randf_range(0.02, 0.10)
		var top := Vector3(lean.x, h, lean.z)
		b.add_limb(Vector3.ZERO, top, 0.012, 0.007, 3, STEM, 0.0, 0.85)
		# one leaf blade per stem
		var side := Vector3(-sin(a), 0.0, cos(a)) * 0.07
		b.add_quad(
			top - side, top + side, top + side * 0.5 + Vector3(0, 0.06, 0), top - side * 0.5 + Vector3(0, 0.06, 0),
			GRASS_A.lerp(GRASS_B, rng.randf()), 0.8, 1.0
		)
		if flowering:
			b.add_blob(top + Vector3(0, 0.02, 0), 0.022, 4, 2, 0.25, rng,
				FLOWER_PALETTES[rng.randi_range(0, FLOWER_PALETTES.size() - 1)], 1.0)
	return b.commit()


## A single flower on a stem: five petals around a bright core.
static func flower(rng: RandomNumberGenerator, palette: Color) -> ArrayMesh:
	var b := HighlandMeshBuilder.new()
	var h := rng.randf_range(0.26, 0.6)
	var top := Vector3(0.0, h, 0.0)
	b.add_limb(Vector3.ZERO, top, 0.011, 0.007, 3, STEM, 0.0, 0.9)

	# a leaf on the stem
	var la := rng.randf() * TAU
	var ldir := Vector3(cos(la), 0.0, sin(la)) * 0.05
	var lmid := Vector3(0.0, h * 0.45, 0.0)
	b.add_quad(lmid - ldir, lmid + ldir, lmid + ldir * 0.4 + Vector3(0, 0.05, 0), lmid - ldir * 0.4 + Vector3(0, 0.05, 0),
		GRASS_A, 0.45, 0.6)

	var petals := 5
	for i in petals:
		var a := TAU * float(i) / float(petals)
		var dir := Vector3(cos(a), 0.0, sin(a))
		var across := Vector3(-sin(a), 0.0, cos(a)) * 0.045
		var inner := top + dir * 0.012 + Vector3(0, 0.004, 0)
		var outer := top + dir * 0.10 + Vector3(0, 0.018, 0)
		b.add_quad(inner - across, inner + across, outer + across * 0.8, outer - across * 0.8, palette, 0.9, 1.0)
	b.add_blob(top + Vector3(0.0, 0.012, 0.0), 0.026, 5, 2, 0.15, rng, PETAL_CORE, 1.0)
	return b.commit()


# --- ground ------------------------------------------------------------------

## A boulder. Angular, not round — high jitter, few rings, with moss on top.
static func rock(rng: RandomNumberGenerator) -> ArrayMesh:
	var b := HighlandMeshBuilder.new()
	var r := rng.randf_range(0.7, 2.8)
	var col := ROCK_A.lerp(ROCK_B, rng.randf())
	b.add_blob(Vector3(0.0, r * 0.42, 0.0), r, 5, 2, 0.44, rng, col, 0.0)
	b.add_blob(Vector3(r * 0.45, r * 0.30, -r * 0.3), r * 0.55, 5, 2, 0.46, rng, col.darkened(0.12), 0.0)
	if rng.randf() < 0.55:
		# mossy cap — a flattened blob sitting on the crown
		b.add_blob(Vector3(0.0, r * 0.86, 0.0), r * 0.62, 5, 2, 0.3, rng, MOSS, 0.0)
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
		b.add_blade(
			root - side * w,
			root + side * w,
			root + Vector3(0.0, h, 0.0) + lean,
			col,
			1.0
		)
	return b.commit()
