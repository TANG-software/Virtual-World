class_name ForestField
extends RefCounted
## Terrain for World G — Cedar: a shallow forested river valley.
##
## Shape, from the reference photographs: a wide, gently meandering river in a
## shallow valley, banks of gravel and silt, and forest floor that rolls only a
## few metres before the valley walls lift into wooded hills.
##
##   1. forest floor   — low fbm plus a mid-frequency roll (14–50 m)
##   2. valley walls   — the ground lifts toward the edges of the map
##   3. river valley   — carved: channel bed, gravel banks, valley floor
##
## Everything the mesh builder, the colliders, the water, the scatter and the
## player ask for comes from `get_height()`, so they can never disagree.

const WORLD_SIZE := 1400.0
const HALF_SIZE := 700.0

## Carve field: 2.7 m cells over the whole map.
const CARVE_RES := 512
const CARVE_CELL := WORLD_SIZE / float(CARVE_RES)

var seed_value: int = 5150123
var river: Array = []          # Array[Dictionary] { pos, bed, width, t }
var water_level := 0.0         # river surface at the spawn reach

var _n_floor: FastNoiseLite
var _n_roll: FastNoiseLite
var _n_rough: FastNoiseLite
var _n_hill: FastNoiseLite
var _n_patch: FastNoiseLite
var _n_meander: FastNoiseLite

var _carve_h: PackedFloat32Array = PackedFloat32Array()
var _carve_w: PackedFloat32Array = PackedFloat32Array()
var _carve_s: PackedFloat32Array = PackedFloat32Array()
## Distance to the nearest river sample per cell. Nearest-wins splatting keeps
## the channel continuous where two bends of the river pass close to each other;
## min-blending the target height instead leaves a jagged seam along the bisector.
var _carve_d: PackedFloat32Array = PackedFloat32Array()
var _carve_ready := false


func _init(p_seed: int = 5150123) -> void:
	seed_value = p_seed
	_build_noise()


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

func generate() -> void:
	_generate_river()
	_splat_carve()
	if river.size() > 0:
		water_level = float(river[0].bed) + 1.05


func get_height(x: float, z: float) -> float:
	var h := _raw_height(x, z)
	if not _carve_ready:
		return h
	var c := _sample_carve(x, z)
	if c.y <= 0.001:
		return h
	return lerpf(h, minf(h, c.x), clampf(c.y, 0.0, 1.0))


func get_raw_height(x: float, z: float) -> float:
	return _raw_height(x, z)


func get_normal(x: float, z: float, e: float = 1.2) -> Vector3:
	var hl := get_height(x - e, z)
	var hr := get_height(x + e, z)
	var hd := get_height(x, z - e)
	var hu := get_height(x, z + e)
	return Vector3(hl - hr, 2.0 * e, hd - hu).normalized()


func get_slope(x: float, z: float) -> float:
	return 1.0 - clampf(get_normal(x, z).y, 0.0, 1.0)


## Carve field lookup: (target height, weight). Cheap, no noise evaluation.
func carve_sample(x: float, z: float) -> Vector2:
	if not _carve_ready:
		return Vector2(0.0, 0.0)
	return _sample_carve(x, z)


## Water surface height, or -10000.0 where there is no water.
func water_surface_at(x: float, z: float) -> float:
	if not _carve_ready:
		return -10000.0
	var fx := (x + HALF_SIZE) / CARVE_CELL - 0.5
	var fz := (z + HALF_SIZE) / CARVE_CELL - 0.5
	var i0 := int(floor(fx))
	var j0 := int(floor(fz))
	var tx := fx - float(i0)
	var tz := fz - float(j0)
	var best_w := 0.0
	var best_s := -10000.0
	for dj in range(2):
		for di in range(2):
			var i := clampi(i0 + di, 0, CARVE_RES - 1)
			var j := clampi(j0 + dj, 0, CARVE_RES - 1)
			var idx := j * CARVE_RES + i
			var w := _carve_w[idx]
			if w <= 0.0 or _carve_s[idx] < -1000.0:
				continue
			var bil := (tx if di == 1 else 1.0 - tx) * (tz if dj == 1 else 1.0 - tz)
			var ww := w * bil
			if ww > best_w:
				best_w = ww
				best_s = _carve_s[idx]
	if best_w <= 0.0001:
		return -10000.0
	return best_s


func is_underwater(x: float, z: float, margin: float = 0.0) -> bool:
	var surf := water_surface_at(x, z)
	if surf < -1000.0:
		return false
	return get_height(x, z) < surf + margin


## 0..1 gravel-bank weight: high on the bars just above the water, zero away
## from the river. Used for the terrain colour and to keep plants off the bars.
func gravel_at(x: float, z: float) -> float:
	# Only inside the channel and the lower bank: the carve field reports a
	# surface far out into the valley, and gravel there would look like sand
	# patches in the middle of the forest.
	if carve_sample(x, z).y < 0.50:
		return 0.0
	var surf := water_surface_at(x, z)
	if surf < -1000.0:
		return 0.0
	var above := get_height(x, z) - surf
	if above < -0.4 or above > 3.2:
		return 0.0
	# The bar runs from the waterline up to about 3 m above it, which is the
	# wide dry gravel shelf in the reference photographs.
	return 1.0 - smoothstep(1.4, 3.2, above)


## Slow 0..1 variation for clumping plants into stands.
func sample_patch(x: float, z: float) -> float:
	return _n_patch.get_noise_2d(x, z) * 0.5 + 0.5


## A spawn on the river bank, looking down the reach — the view in the photos.
func find_spawn() -> Vector3:
	if river.is_empty():
		return Vector3(0.0, 30.0, 0.0)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value + 31
	var best := Vector3.ZERO
	var best_score := -1e9

	for attempt in range(90):
		var t := 0.22 + rng.randf() * 0.56
		var node: Dictionary = river[int(t * float(river.size() - 1))]
		var p: Vector2 = node.pos
		var w: float = node.width
		var ang := rng.randf() * TAU
		var dist := w * 1.35 + rng.randf() * 10.0
		var x := p.x + cos(ang) * dist
		var z := p.y + sin(ang) * dist
		var h := get_height(x, z)
		var surf := water_surface_at(x, z)
		if surf > -1000.0 and h < surf + 0.35:
			continue                      # too wet to stand on
		var slope := get_slope(x, z)
		if slope > 0.30:
			continue
		var score := 30.0 - absf(h - (surf + 1.4)) - slope * 60.0
		if score > best_score:
			best_score = score
			best = Vector3(x, h + 0.2, z)
	return best


# ---------------------------------------------------------------------------
# Noise
# ---------------------------------------------------------------------------

func _build_noise() -> void:
	var s := seed_value
	_n_floor = _noise(s + 1, 0.0026, 4, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.5)
	_n_roll = _noise(s + 2, 0.0110, 3, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.48)
	_n_rough = _noise(s + 3, 0.0420, 3, FastNoiseLite.TYPE_SIMPLEX, 0.42)
	_n_hill = _noise(s + 4, 0.0016, 3, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.5)
	_n_patch = _noise(s + 5, 0.0135, 3, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.5)
	_n_meander = _noise(s + 6, 0.0032, 2, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 0.5)


func _noise(s: int, freq: float, octaves: int, type: int, gain: float) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.seed = s
	n.noise_type = type
	n.frequency = freq
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = octaves
	n.fractal_gain = gain
	n.fractal_lacunarity = 2.05
	return n


# ---------------------------------------------------------------------------
# Height
# ---------------------------------------------------------------------------

func _raw_height(x: float, z: float) -> float:
	# Forest floor: broad rolls with a few metres of roughness on top.
	var h := 26.0 + _n_floor.get_noise_2d(x, z) * 11.0
	h += _n_roll.get_noise_2d(x, z) * 4.2
	h += _n_rough.get_noise_2d(x, z) * 0.85

	# Valley walls: the ground lifts toward the edges of the map so the horizon
	# is forested hills rather than a cliff.
	var rim := maxf(absf(x), absf(z)) / HALF_SIZE
	h += smoothstep(0.52, 1.0, rim) * (58.0 + _n_hill.get_noise_2d(x, z) * 34.0)

	return h


# ---------------------------------------------------------------------------
# River
# ---------------------------------------------------------------------------

func _generate_river() -> void:
	river.clear()
	var steps := 300
	var pts: Array[Vector2] = []
	var widths: Array[float] = []

	for i in range(steps + 1):
		var t := float(i) / float(steps)
		var z := lerpf(-HALF_SIZE * 0.94, HALF_SIZE * 0.94, t)
		# Two meander lobes plus a slow noise wander, as in the reference.
		var x := sin(t * TAU * 1.35 + 0.55) * 118.0
		x += sin(t * TAU * 3.10 + 1.20) * 34.0
		x += _n_meander.get_noise_2d(t * 900.0, 13.0) * 22.0
		x = clampf(x, -HALF_SIZE * 0.62, HALF_SIZE * 0.62)
		pts.append(Vector2(x, z))

		# The channel widens through the bends and narrows between them.
		var width := 9.5 + 6.0 * (sin(t * TAU * 2.6 + 0.9) * 0.5 + 0.5)
		width += _n_rough.get_noise_2d(t * 500.0, 41.0) * 1.6
		widths.append(width)

	# The bed follows the ground the river runs over, not an independent ramp:
	# an invented profile drifts above the terrain in places and the water ends
	# up flooding the forest floor instead of sitting in a channel.
	var ground: Array[float] = []
	for p in pts:
		ground.append(_raw_height(p.x, p.y))

	# Water flows downhill: never let the bed climb.
	for i in range(1, ground.size()):
		ground[i] = minf(ground[i], ground[i - 1])

	# Smooth the descent, then re-enforce it (smoothing can lift a sample).
	var smooth: Array[float] = []
	for i in range(ground.size()):
		var a := ground[maxi(i - 1, 0)]
		var b := ground[i]
		var c := ground[mini(i + 1, ground.size() - 1)]
		smooth.append((a + b * 2.0 + c) * 0.25)
	for i in range(1, smooth.size()):
		smooth[i] = minf(smooth[i], smooth[i - 1])

	# Cut the channel 1.3 m below the natural ground, so the waterline sits just
	# under the bank and the river is genuinely incised.
	for i in range(pts.size()):
		river.append({
			"pos": pts[i],
			"bed": smooth[i] - 1.3,
			"width": widths[i],
			"t": float(i) / float(steps),
		})


func _splat_carve() -> void:
	var n := CARVE_RES
	_carve_h.resize(n * n)
	_carve_w.resize(n * n)
	_carve_s.resize(n * n)
	_carve_d.resize(n * n)
	_carve_h.fill(1.0e9)
	_carve_w.fill(0.0)
	_carve_s.fill(-10000.0)
	_carve_d.fill(1.0e9)

	for node in river:
		_splat_node(node)
	_carve_ready = true


func _splat_node(node: Dictionary) -> void:
	var n := CARVE_RES
	var p: Vector2 = node.pos
	var bed: float = node.bed
	var w: float = node.width
	var surface: float = bed + 1.05

	var valley_floor: float = bed + 6.7
	var valley_r: float = w * 3.0 + 24.0
	var bank_inner: float = w * 1.0
	var bank_outer: float = w * 1.90

	var cells := int(ceil(valley_r / CARVE_CELL)) + 1
	var cx := int(floor((p.x + HALF_SIZE) / CARVE_CELL))
	var cz := int(floor((p.y + HALF_SIZE) / CARVE_CELL))

	for j in range(cz - cells, cz + cells + 1):
		if j < 0 or j >= n:
			continue
		var wz := -HALF_SIZE + (float(j) + 0.5) * CARVE_CELL
		for i in range(cx - cells, cx + cells + 1):
			if i < 0 or i >= n:
				continue
			var wx := -HALF_SIZE + (float(i) + 0.5) * CARVE_CELL
			var d := Vector2(wx - p.x, wz - p.y).length()
			if d >= valley_r:
				continue

			var target: float
			var weight: float
			if d <= bank_inner:
				# Flat channel bed, 1.05 m under the water surface.
				target = bed
				weight = 1.0
			elif d <= bank_outer:
				# Gravel bank climbing steeply out of the water. The waterline
				# lands at about 1.24 w, just inside the edge of the water mesh,
				# so the mesh ends under the bank instead of in mid-air.
				var t := (d - bank_inner) / maxf(bank_outer - bank_inner, 0.01)
				t = t * t * (3.0 - 2.0 * t)
				target = lerpf(bed, bed + 3.40, t)
				weight = 1.0
			else:
				# Valley floor and wall, fading back into the natural ground.
				var t2 := (d - bank_outer) / maxf(valley_r - bank_outer, 0.01)
				t2 = clampf(t2, 0.0, 1.0)
				var flat := smoothstep(0.0, 0.5, t2)
				target = lerpf(bed + 3.40, valley_floor, flat)
				weight = 1.0 - smoothstep(0.45, 1.0, t2)

			var idx := j * n + i
			# Nearest sample wins: continuous along the channel, and a seam can
			# only appear on the bisector between two adjacent samples, whose
			# beds differ by a few centimetres.
			if d < _carve_d[idx]:
				_carve_d[idx] = d
				_carve_h[idx] = target
				_carve_w[idx] = weight
				_carve_s[idx] = surface


func _sample_carve(x: float, z: float) -> Vector2:
	var fx := (x + HALF_SIZE) / CARVE_CELL - 0.5
	var fz := (z + HALF_SIZE) / CARVE_CELL - 0.5
	var i0 := int(floor(fx))
	var j0 := int(floor(fz))
	var tx := fx - float(i0)
	var tz := fz - float(j0)

	var sum_w := 0.0
	var sum_hw := 0.0
	for dj in range(2):
		for di in range(2):
			var i := clampi(i0 + di, 0, CARVE_RES - 1)
			var j := clampi(j0 + dj, 0, CARVE_RES - 1)
			var idx := j * CARVE_RES + i
			var w := _carve_w[idx]
			if w <= 0.0:
				continue
			var bil := (tx if di == 1 else 1.0 - tx) * (tz if dj == 1 else 1.0 - tz)
			var ww := w * bil
			sum_w += ww
			sum_hw += _carve_h[idx] * ww

	if sum_w <= 0.0001:
		return Vector2(0.0, 0.0)
	return Vector2(sum_hw / sum_w, clampf(sum_w, 0.0, 1.0))
