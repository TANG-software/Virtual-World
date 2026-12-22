class_name HighlandPropFactory
extends RefCounted
## Builds the actual props: conifers, broadleaf trees, bushes, rocks, grass.
##
## OWNER: pillar 1 (World / Terrain).
##
## All geometry is generated, so a tree is ~40 triangles and costs nothing to
## ship. Sizes are metres: a conifer is 8-16 m, a person is 1.8 m, so the
## silhouettes read correctly against the terrain.

const BARK := Color(0.24, 0.19, 0.15)
const BARK_LIGHT := Color(0.34, 0.27, 0.20)
const NEEDLE_DARK := Color(0.13, 0.24, 0.13)
const NEEDLE_LIGHT := Color(0.20, 0.33, 0.17)
const LEAF_A := Color(0.24, 0.36, 0.15)
const LEAF_B := Color(0.31, 0.42, 0.18)
const LEAF_C := Color(0.20, 0.30, 0.13)
const ROCK_A := Color(0.42, 0.41, 0.40)
const ROCK_B := Color(0.34, 0.33, 0.34)
const GRASS_A := Color(0.30, 0.42, 0.18)
const GRASS_B := Color(0.42, 0.44, 0.22)


## Tall, narrow, snow-country conifer. `variant` changes the proportions.
static func conifer(rng: RandomNumberGenerator, variant: int) -> ArrayMesh:
	var b := HighlandMeshBuilder.new()
	var height := rng.randf_range(9.0, 17.0) if variant == 0 else rng.randf_range(7.0, 12.0)
	var trunk_h := height * 0.28
	var trunk_r := height * 0.022

	b.add_cylinder(Vector3.ZERO, trunk_r * 1.35, trunk_r * 0.8, trunk_h, 5, BARK, 0.0, 0.25)

	var tiers := 3 if variant == 0 else 4
	var y := trunk_h * 0.55
	var radius := height * (0.20 if variant == 0 else 0.17)
	var remaining := height - y
	for t in tiers:
		var tier_h := remaining * (0.62 if t == 0 else 0.52)
		var col := NEEDLE_DARK.lerp(NEEDLE_LIGHT, float(t) / float(tiers) * 0.8 + rng.randf_range(-0.08, 0.08))
		b.add_cone(Vector3(0.0, y, 0.0), radius, tier_h, 7, col, 0.30 + 0.2 * float(t), 0.55 + 0.15 * float(t))
		y += tier_h * 0.42
		radius *= 0.72
		remaining *= 0.68

	return b.commit()


## Rounder, softer broadleaf tree for the lowlands and river valleys.
static func broadleaf(rng: RandomNumberGenerator) -> ArrayMesh:
	var b := HighlandMeshBuilder.new()
	var height := rng.randf_range(6.0, 11.0)
	var trunk_h := height * 0.45
	var trunk_r := height * 0.035

	b.add_cylinder(Vector3.ZERO, trunk_r * 1.5, trunk_r * 0.9, trunk_h, 6, BARK_LIGHT, 0.0, 0.30)

	var crown_c := Vector3(0.0, trunk_h + height * 0.26, 0.0)
	var crown_r := height * 0.34
	var cols: Array[Color] = [LEAF_A, LEAF_B, LEAF_C]
	var blobs := 3
	for i in blobs:
		var off := Vector3(
			rng.randf_range(-crown_r * 0.55, crown_r * 0.55),
			rng.randf_range(-crown_r * 0.30, crown_r * 0.45),
			rng.randf_range(-crown_r * 0.55, crown_r * 0.55)
		)
		b.add_blob(
			crown_c + off,
			crown_r * rng.randf_range(0.62, 0.92),
			6,
			3,
			0.22,
			rng,
			cols[i % cols.size()],
			0.75
		)

	return b.commit()


## Scrub for the plains and river banks.
static func bush(rng: RandomNumberGenerator) -> ArrayMesh:
	var b := HighlandMeshBuilder.new()
	var r := rng.randf_range(0.6, 1.5)
	b.add_blob(Vector3(0.0, r * 0.75, 0.0), r, 6, 3, 0.28, rng, LEAF_C.lerp(LEAF_A, rng.randf()), 0.45)
	b.add_blob(Vector3(r * 0.5, r * 0.55, r * 0.3), r * 0.62, 5, 3, 0.3, rng, LEAF_B, 0.5)
	return b.commit()


## A boulder. Angular, not round — `add_blob` with high jitter and low rings.
static func rock(rng: RandomNumberGenerator) -> ArrayMesh:
	var b := HighlandMeshBuilder.new()
	var r := rng.randf_range(0.7, 2.6)
	var col := ROCK_A.lerp(ROCK_B, rng.randf())
	b.add_blob(Vector3(0.0, r * 0.42, 0.0), r, 5, 2, 0.42, rng, col, 0.0)
	b.add_blob(Vector3(r * 0.45, r * 0.30, -r * 0.3), r * 0.55, 5, 2, 0.45, rng, col.darkened(0.12), 0.0)
	return b.commit()


## Three crossed blades. Cheap, double-sided, sways at the tip.
static func grass_tuft(rng: RandomNumberGenerator) -> ArrayMesh:
	var b := HighlandMeshBuilder.new()
	var h := rng.randf_range(0.45, 1.05)
	var w := rng.randf_range(0.07, 0.14)
	var col := GRASS_A.lerp(GRASS_B, rng.randf())
	for i in 3:
		var a := TAU * float(i) / 3.0 + rng.randf_range(-0.3, 0.3)
		var dir := Vector3(cos(a), 0.0, sin(a)) * w
		var lean := Vector3(cos(a), 0.0, sin(a)) * h * 0.18
		b.add_quad(
			Vector3(-dir.x, 0.0, -dir.z),
			Vector3(dir.x, 0.0, dir.z),
			Vector3(dir.x, h, dir.z) + lean,
			Vector3(-dir.x, h, -dir.z) + lean,
			col,
			0.0,
			1.0
		)
	return b.commit()
