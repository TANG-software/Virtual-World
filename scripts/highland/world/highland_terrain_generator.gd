class_name HighlandTerrainGenerator
extends RefCounted
## HighlandTerrainGenerator — turns a seed into a whole island's worth of heightfield.
##
## OWNER: pillar 1 (World / Terrain).
##
## This class holds *data*, not nodes. It is created on a worker thread, fills
## three parallel grids (height, moisture, river masks), and is then read-only.
## Everything downstream — chunk meshes, collision, water, trees, the player's
## spawn point — samples it through the read-only functions at the bottom.
##
## The shape of the world
## ----------------------
## One island, 4 km across, ringed by ocean. The elevation model is built in
## layers, and the order matters:
##
##   1. domain warp   bends everything downstream into snaking ranges
##   2. plains fbm    the rolling lowland floor
##   3. range mask    where mountains are allowed to exist at all
##   4. ridged noise  the actual peaks (1 - |fbm|, powered to sharpen)
##   5. mesa uplift   broad blocks raised off the plains — the plateaus
##   6. surface noise added BEFORE terracing, so benches stay genuinely flat
##   7. terracing     snaps those blocks and the mountain shoulders to benches
##   8. island mask   sinks everything into the sea near the rim
##
## Rivers are not painted on: they are *found*. The heightfield is blurred
## first — water follows the shape of the land, not every 8 m bump — then we
## pick the highest local maxima, walk downhill to the sea, smooth the path and
## carve a U-shaped channel that can never run uphill. That is why they look
## like they drained the mountain instead of being drawn over it.

const MAP: int = 513                                  ## height samples per side
const WORLD_SIZE: float = 4096.0                      ## metres across
const HALF_WORLD: float = WORLD_SIZE * 0.5
const SPACING: float = WORLD_SIZE / float(MAP - 1)    ## 8.0 m
const SEA_LEVEL: float = 0.0
const MAX_HEIGHT: float = 430.0
const SNOW_LINE: float = 300.0
const RIVER_COUNT: int = 18
const RIVER_MIN_HEIGHT: float = 135.0
const RIVER_MIN_POINTS: int = 14
const MIN_POND_CELLS: int = 16
const MAX_PONDS: int = 48
const MAX_POND_SEARCH: int = 34
const MAX_POND_CELLS: int = 2600
const WORLD_SEED: int = 20261222

## Grid data, filled by generate().
var heights: PackedFloat32Array = PackedFloat32Array()
var moisture: PackedFloat32Array = PackedFloat32Array()
var river_mask: PackedByteArray = PackedByteArray()
## river_mask dilated by 2 cells: the damp banks, used for colour and scatter.
var bank_mask: PackedByteArray = PackedByteArray()

## River polylines: points are (x, water_level, z) in world space.
var rivers: Array = []
var river_widths: Array = []

## Standing water found by the depression fill, as
## {x, z, level, radius} in world space / metres.
var ponds: Array = []

## The blurred drainage field *before* the flood raised it. A cell where the
## filled height exceeds this one is a place water would actually stand.
var _blur: PackedFloat32Array = PackedFloat32Array()
var _row := 0

var generated: bool = false

var _n_warp: FastNoiseLite
var _n_warp2: FastNoiseLite
var _n_plains: FastNoiseLite
var _n_broad: FastNoiseLite
var _n_mount: FastNoiseLite
var _n_plateau: FastNoiseLite
var _n_moist: FastNoiseLite
var _n_detail: FastNoiseLite
var _n_micro: FastNoiseLite
var _n_forest: FastNoiseLite
## Elevation WITHOUT terracing. Rivers are traced on this so they follow the
## large-scale drainage and cut canyons through the benches, instead of stalling
## on a flat plateau top.
var _drain: PackedFloat32Array = PackedFloat32Array()
## Drainage field after depression filling: every cell has a downhill path to
## the sea, so no river can ever dead-end in a basin.
var _smooth: PackedFloat32Array = PackedFloat32Array()
var _pf_filled: PackedFloat32Array = PackedFloat32Array()
var _pf_heap: PackedInt32Array = PackedInt32Array()
var _pf_count := 0


# --- generation --------------------------------------------------------------

## Everything at once. Use this off the main thread (desktop).
func generate() -> void:
	begin()
	while not step(64):
		pass
	finish()


## Step-wise generation, for the web build where `Thread` is a no-op and a
## multi-second block would freeze the tab.
##   begin() -> step(rows) until true -> finish()
func begin() -> void:
	_build_noise()
	var total := MAP * MAP
	heights.resize(total)
	_drain.resize(total)
	moisture.resize(total)
	river_mask.resize(total)
	river_mask.fill(0)
	_row = 0
	generated = false


## Sample up to `rows` rows of the heightfield. Returns true when all are done.
func step(rows: int) -> bool:
	var end := mini(_row + rows, MAP)
	while _row < end:
		var wz := -HALF_WORLD + float(_row) * SPACING
		var base := _row * MAP
		for i in MAP:
			var wx := -HALF_WORLD + float(i) * SPACING
			var e := _sample_elevation(wx, wz)
			heights[base + i] = e.x
			_drain[base + i] = e.y
			moisture[base + i] = _moisture_at(wx, wz)
		_row += 1
	return _row >= MAP


## 0..1 while stepping, for a progress bar.
func step_progress() -> float:
	return float(_row) / float(MAP)


## The expensive second half: rivers, carving, banks, ponds. One block.
func finish() -> void:
	_trace_rivers()
	_carve_rivers()
	_build_bank_mask()
	_build_ponds()
	generated = true


func _build_noise() -> void:
	_n_warp = _mk(FastNoiseLite.TYPE_SIMPLEX_SMOOTH, WORLD_SEED + 11, 0.0013, 2)
	_n_warp2 = _mk(FastNoiseLite.TYPE_SIMPLEX_SMOOTH, WORLD_SEED + 12, 0.0013, 2)
	_n_plains = _mk(FastNoiseLite.TYPE_SIMPLEX_SMOOTH, WORLD_SEED + 21, 0.0011, 4)
	_n_broad = _mk(FastNoiseLite.TYPE_SIMPLEX_SMOOTH, WORLD_SEED + 31, 0.00072, 3)
	_n_mount = _mk(FastNoiseLite.TYPE_SIMPLEX_SMOOTH, WORLD_SEED + 41, 0.0011, 5)
	_n_plateau = _mk(FastNoiseLite.TYPE_SIMPLEX_SMOOTH, WORLD_SEED + 51, 0.00088, 3)
	_n_moist = _mk(FastNoiseLite.TYPE_SIMPLEX_SMOOTH, WORLD_SEED + 61, 0.0016, 4)
	_n_detail = _mk(FastNoiseLite.TYPE_SIMPLEX_SMOOTH, WORLD_SEED + 71, 0.02, 2)
	_n_micro = _mk(FastNoiseLite.TYPE_SIMPLEX_SMOOTH, WORLD_SEED + 81, 0.085, 2)
	_n_forest = _mk(FastNoiseLite.TYPE_SIMPLEX_SMOOTH, WORLD_SEED + 91, 0.0021, 3)


func _mk(type: int, noise_seed: int, freq: float, octaves: int) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.noise_type = type
	n.seed = noise_seed
	n.frequency = freq
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = octaves
	n.fractal_lacunarity = 2.0
	n.fractal_gain = 0.5
	return n


## The elevation model. Returns (surface height, drainage height).
##
## The surface is what you see — terraced benches and all. The drainage is the
## same land with the benches smoothed away, and it exists only so rivers can
## find a downhill path across a plateau. Carving the drainage level back into
## the terraced surface is what produces canyons instead of puddles.
func _sample_elevation(wx: float, wz: float) -> Vector2:
	# 1. Domain warp: bends every layer downstream into snaking ranges.
	var x := wx + _n_warp.get_noise_2d(wx, wz) * 180.0
	var z := wz + _n_warp2.get_noise_2d(wx, wz) * 180.0

	var plains := _n_plains.get_noise_2d(x, z)             # -1 .. 1
	var broad := _n_broad.get_noise_2d(x, z) * 0.5 + 0.5   #  0 .. 1
	var ridged := 1.0 - absf(_n_mount.get_noise_2d(x, z))  #  0 .. 1, sharp
	var bench := _n_plateau.get_noise_2d(x, z) * 0.5 + 0.5 #  0 .. 1

	# 2. Plains floor with gentle relief.
	var h := 22.0 + plains * 34.0

	# 3. Mountain ranges: only where the broad mask allows, then ridged peaks.
	var range_mask := smoothstep(0.30, 0.74, broad)
	h += range_mask * pow(ridged, 2.1) * MAX_HEIGHT

	# 4. Mesa uplift: broad blocks lifted off the plains. These become the
	#    plateaus once terracing snaps their tops flat.
	var mesa_mask := smoothstep(0.44, 0.66, bench) * (1.0 - range_mask)
	h += mesa_mask * 96.0

	# 5. Surface roughness, added BEFORE terracing so bench tops stay flat.
	h += _n_detail.get_noise_2d(wx, wz) * 2.4

	var drainage := h
	var surface := h

	# 6. Terracing: snap benches to dead-flat steps with steep risers. 82% of
	#    every 30 m band is flat; the rest is the cliff between bands.
	var bench_mask := maxf(mesa_mask, smoothstep(0.55, 0.80, bench) * (1.0 - range_mask * 0.88))
	if bench_mask > 0.002:
		var step := 30.0
		var t := h / step
		var frac := t - floorf(t)
		var terraced := (floorf(t) + smoothstep(0.0, 0.18, frac)) * step
		var apply := smoothstep(0.12, 0.86, bench_mask)
		surface = lerpf(h, terraced, apply)

	# 7. Island falloff: everything sinks into the sea near the rim.
	var d := Vector2(wx, wz).length() / HALF_WORLD
	var island := 1.0 - smoothstep(0.62, 1.00, d)
	surface = lerpf(-150.0, surface, island)
	drainage = lerpf(-150.0, drainage, island)

	return Vector2(surface, drainage)


func _moisture_at(wx: float, wz: float) -> float:
	return clampf(_n_moist.get_noise_2d(wx, wz) * 0.5 + 0.5, 0.0, 1.0)


## Dilate the river mask once so the per-vertex colour pass is a single lookup.
func _build_bank_mask() -> void:
	bank_mask.resize(MAP * MAP)
	bank_mask.fill(0)
	const R := 2
	for j in MAP:
		var row := j * MAP
		for i in MAP:
			if river_mask[row + i] != 1:
				continue
			for dj in range(-R, R + 1):
				var nj := j + dj
				if nj < 0 or nj >= MAP:
					continue
				var nrow := nj * MAP
				for di in range(-R, R + 1):
					var ni := i + di
					if ni < 0 or ni >= MAP:
						continue
					bank_mask[nrow + ni] = 1


# --- rivers ------------------------------------------------------------------

## Two box-blur passes, then a priority-flood.
##
## The blur makes water follow the large shape of the land instead of every 8 m
## bump. The flood is the important part: it fills every closed basin up to its
## spill height, which guarantees that from any cell you can walk downhill all
## the way to the sea. Without it, steepest descent stalls in the first hollow
## and you get rivers that stop in the middle of a meadow.
func _build_smoothed() -> void:
	_smooth = _drain.duplicate()
	var src := _smooth.duplicate()
	for pass_index in 2:
		for j in range(1, MAP - 1):
			var row := j * MAP
			for i in range(1, MAP - 1):
				var s := 0.0
				for dj: int in [-1, 0, 1]:
					var r2: int = row + dj * MAP
					s += src[r2 + i - 1] + src[r2 + i] + src[r2 + i + 1]
				_smooth[row + i] = s / 9.0
		src = _smooth.duplicate()

	_fill_depressions()


func _fill_depressions() -> void:
	var n := MAP * MAP
	_blur = _smooth.duplicate()
	_pf_filled = _blur.duplicate()
	_pf_heap = PackedInt32Array()
	_pf_heap.resize(n + 1)
	_pf_count = 0

	var closed := PackedByteArray()
	closed.resize(n)
	closed.fill(0)

	# Seed the map border: the ocean is the outlet for the whole island.
	for i in MAP:
		var last_row := (MAP - 1) * MAP
		for idx: int in [i, last_row + i, i * MAP, i * MAP + MAP - 1]:
			if closed[idx] == 0:
				closed[idx] = 1
				_pf_push(idx)

	while _pf_count > 0:
		var c := _pf_pop()
		var ch := _pf_filled[c]
		var ci := c % MAP
		var cj: int = c / MAP
		for dj: int in [-1, 0, 1]:
			var nj := cj + dj
			if nj < 0 or nj >= MAP:
				continue
			var nrow := nj * MAP
			for di: int in [-1, 0, 1]:
				if di == 0 and dj == 0:
					continue
				var ni := ci + di
				if ni < 0 or ni >= MAP:
					continue
				var k := nrow + ni
				if closed[k] == 1:
					continue
				closed[k] = 1
				# Raise the cell just enough that it drains to this one.
				if _pf_filled[k] <= ch:
					_pf_filled[k] = ch + 0.002
				_pf_push(k)

	_smooth = _pf_filled


func _pf_push(idx: int) -> void:
	var c := _pf_count
	_pf_heap[c] = idx
	_pf_count = c + 1
	var i := c
	while i > 0:
		var parent := (i - 1) >> 1
		if _pf_filled[_pf_heap[parent]] <= _pf_filled[_pf_heap[i]]:
			break
		var t := _pf_heap[parent]
		_pf_heap[parent] = _pf_heap[i]
		_pf_heap[i] = t
		i = parent


func _pf_pop() -> int:
	var top := _pf_heap[0]
	_pf_count -= 1
	_pf_heap[0] = _pf_heap[_pf_count]
	var i := 0
	while true:
		var l := i * 2 + 1
		var r := l + 1
		var smallest := i
		if l < _pf_count and _pf_filled[_pf_heap[l]] < _pf_filled[_pf_heap[smallest]]:
			smallest = l
		if r < _pf_count and _pf_filled[_pf_heap[r]] < _pf_filled[_pf_heap[smallest]]:
			smallest = r
		if smallest == i:
			break
		var t := _pf_heap[smallest]
		_pf_heap[smallest] = _pf_heap[i]
		_pf_heap[i] = t
		i = smallest
	return top


func _trace_rivers() -> void:
	_build_smoothed()

	var candidates: Array[Vector2i] = []

	# Sources are local maxima of the *smoothed* field, above the foothills.
	for j in range(5, MAP - 5, 4):
		for i in range(5, MAP - 5, 4):
			var h := _smooth[j * MAP + i]
			if h < RIVER_MIN_HEIGHT or h > 400.0:
				continue
			var is_max := true
			for dj: int in [-4, 0, 4]:
				for di: int in [-4, 0, 4]:
					if di == 0 and dj == 0:
						continue
					if _smooth[(j + dj) * MAP + (i + di)] > h:
						is_max = false
						break
				if not is_max:
					break
			if is_max:
				candidates.append(Vector2i(i, j))

	if candidates.is_empty():
		return

	candidates.sort_custom(
		func(a: Vector2i, b: Vector2i) -> bool:
			return _smooth[a.y * MAP + a.x] > _smooth[b.y * MAP + b.x]
	)

	# Keep sources apart so we do not get six rivers down one valley.
	var chosen: Array[Vector2i] = []
	for c in candidates:
		var ok := true
		for o in chosen:
			if Vector2(c - o).length() * SPACING < 210.0:
				ok = false
				break
		if ok:
			chosen.append(c)
		if chosen.size() >= RIVER_COUNT:
			break

	for src in chosen:
		var raw := _trace_path(src)
		if raw.size() < RIVER_MIN_POINTS:
			continue
		var path := _extend_to_sea(_smooth_path(raw))
		if path.size() < RIVER_MIN_POINTS:
			continue
		rivers.append(path)
		river_widths.append(_width_for(path))


## Walk downhill from a source until we hit the sea or a real basin.
func _trace_path(start: Vector2i) -> PackedVector3Array:
	var pts := PackedVector3Array()
	var ci := start.x
	var cj := start.y
	var dir := Vector2.ZERO
	var visited := {}
	var steps := 0
	var stuck := 0

	while steps < 3000:
		steps += 1
		var key := cj * MAP + ci
		if visited.has(key):
			break
		visited[key] = true

		var h := _smooth[key]
		pts.append(Vector3(-HALF_WORLD + float(ci) * SPACING, h, -HALF_WORLD + float(cj) * SPACING))
		if h <= SEA_LEVEL + 1.0:
			break

		var found := false
		# Widen the search only when stuck, so the path stays a river and not a
		# diagonal shortcut across the map.
		for radius: int in [1, 2, 3]:
			var best_i := -1
			var best_j := -1
			var best_score := INF
			for dj in range(-radius, radius + 1, radius):
				for di in range(-radius, radius + 1, radius):
					if di == 0 and dj == 0:
						continue
					var ni := ci + di
					var nj := cj + dj
					if ni < 1 or nj < 1 or ni >= MAP - 1 or nj >= MAP - 1:
						continue
					var nh := _smooth[nj * MAP + ni]
					var straight := 0.0
					if dir != Vector2.ZERO:
						straight = Vector2(di, dj).normalized().dot(dir)
					var score := nh + float(radius) * 0.9 - straight * 1.4
					if score < best_score:
						best_score = score
						best_i = ni
						best_j = nj

			if best_i < 0:
				continue
			if _smooth[best_j * MAP + best_i] > h:
				continue
			dir = Vector2(best_i - ci, best_j - cj).normalized()
			ci = best_i
			cj = best_j
			found = true
			break

		if not found:
			# A basin. Real water fills it and spills over the lowest lip, so the
			# river carries on at a flat level and becomes a lake on the way.
			stuck += 1
			if stuck > 40:
				break
			var spill_i := -1
			var spill_j := -1
			var spill_h := INF
			for radius: int in [2, 3, 4]:
				for dj in range(-radius, radius + 1, radius):
					for di in range(-radius, radius + 1, radius):
						var ni := ci + di
						var nj := cj + dj
						if ni < 1 or nj < 1 or ni >= MAP - 1 or nj >= MAP - 1:
							continue
						var nh := _smooth[nj * MAP + ni]
						if visited.has(nj * MAP + ni):
							nh += 400.0   # never spill backwards over our own path
						if nh < spill_h:
							spill_h = nh
							spill_i = ni
							spill_j = nj
			if spill_i < 0:
				break
			dir = Vector2(spill_i - ci, spill_j - cj).normalized()
			ci = spill_i
			cj = spill_j
		else:
			stuck = 0

	return pts


func _smooth_path(path: PackedVector3Array) -> PackedVector3Array:
	var n := path.size()
	var out := PackedVector3Array()
	out.resize(n)

	for i in n:
		var a := path[maxi(i - 1, 0)]
		var b := path[i]
		var c := path[mini(i + 1, n - 1)]
		out[i] = Vector3((a.x + b.x * 2.0 + c.x) * 0.25, b.y, (a.z + b.z * 2.0 + c.z) * 0.25)

	# Water can never run uphill, and it can never float above the ground it is
	# flowing over: clamp each level to the minimum of (itself, the surface).
	var level := out[0].y
	for i in n:
		var ground := height_at(out[i].x, out[i].z)
		level = minf(level, minf(out[i].y, ground))
		out[i].y = level

	return out


## Walk the last stretch to the shoreline. A river that stops 10 m short of the
## sea looks like a bug, so from the end of the traced path we keep descending
## with a five-way fan — always toward the lowest ground ahead — until we either
## reach the sea or run out of downhill.
func _extend_to_sea(path: PackedVector3Array) -> PackedVector3Array:
	var n := path.size()
	if n < 2:
		return path
	var last := path[n - 1]
	if last.y <= SEA_LEVEL + 0.5:
		return path

	var back := path[n - 2]
	var dir := Vector2(last.x - back.x, last.z - back.z)
	if dir.length_squared() < 1e-6:
		return path
	dir = dir.normalized()

	var p := Vector2(last.x, last.z)
	var level := last.y
	var fans := [-0.7, -0.35, 0.0, 0.35, 0.7]

	for step in 240:
		var best := p
		var best_h := INF
		var best_dir := dir
		for angle: float in fans:
			var d := dir.rotated(angle)
			var q := p + d * SPACING
			if absf(q.x) > HALF_WORLD or absf(q.y) > HALF_WORLD:
				continue
			var gh := height_at(q.x, q.y)
			if gh < best_h:
				best_h = gh
				best = q
				best_dir = d
		if best == p:
			break

		p = best
		dir = best_dir
		level = minf(level, best_h)
		path.append(Vector3(p.x, level, p.y))
		if best_h <= SEA_LEVEL:
			break

	return path


func _width_for(path: PackedVector3Array) -> float:
	var drop := maxf(path[0].y - path[path.size() - 1].y, 1.0)
	var w := 4.5 + clampf(float(path.size()) * 0.13, 0.0, 16.0) + drop * 0.02
	return clampf(w, 4.5, 34.0)


## Cut a U-shaped channel along every river. Never raises ground.
func _carve_rivers() -> void:
	for r in rivers.size():
		var path: PackedVector3Array = rivers[r]
		var base_w: float = river_widths[r]
		var n := path.size()

		for i in n:
			var p := path[i]
			var t := float(i) / maxf(float(n - 1), 1.0)
			var half_w := base_w * lerpf(0.55, 1.4, t)
			var depth := 1.7 + half_w * 0.22
			var bed := p.y - depth

			var ci := int(round((p.x + HALF_WORLD) / SPACING))
			var cj := int(round((p.z + HALF_WORLD) / SPACING))
			var cells := int(ceil((half_w + SPACING * 2.0) / SPACING))

			for dj in range(-cells, cells + 1):
				var nj := cj + dj
				if nj < 0 or nj >= MAP:
					continue
				for di in range(-cells, cells + 1):
					var ni := ci + di
					if ni < 0 or ni >= MAP:
						continue
					var dist := Vector2(float(di), float(dj)).length() * SPACING
					if dist > half_w + SPACING * 2.0:
						continue
					var w := 1.0 - smoothstep(half_w * 0.5, half_w + SPACING * 2.0, dist)
					if w <= 0.002:
						continue
					var k := nj * MAP + ni
					var target := lerpf(heights[k], bed, w)
					if target < heights[k]:
						heights[k] = target
						river_mask[k] = 1


# --- ponds -------------------------------------------------------------------

## Where did the depression fill have to raise the ground? Those are exactly the
## places water would stand, so the flood already solved pond placement for us:
## no separate basin hunt, no hand-placed lakes.
func _build_ponds() -> void:
	ponds.clear()
	var n := MAP * MAP
	var wet := PackedByteArray()
	wet.resize(n)
	wet.fill(0)
	for i in n:
		if _pf_filled[i] > _blur[i] + 0.30:
			wet[i] = 1

	var seen := PackedByteArray()
	seen.resize(n)
	seen.fill(0)
	var stack := PackedInt32Array()

	for start in n:
		if wet[start] == 0 or seen[start] == 1:
			continue
		seen[start] = 1
		stack.clear()
		stack.push_back(start)
		var cells := PackedInt32Array()
		while stack.size() > 0:
			var c := stack[stack.size() - 1]
			stack.remove_at(stack.size() - 1)
			cells.push_back(c)
			var ci := c % MAP
			var cj := int(c / MAP)
			for dj: int in [-1, 0, 1]:
				for di: int in [-1, 0, 1]:
					if di == 0 and dj == 0:
						continue
					var ni := ci + di
					var nj := cj + dj
					if ni < 0 or nj < 0 or ni >= MAP or nj >= MAP:
						continue
					var k := nj * MAP + ni
					if wet[k] == 1 and seen[k] == 0:
						seen[k] = 1
						stack.push_back(k)

		if cells.size() < MIN_POND_CELLS:
			continue

		# Centroid and extent of the basin.
		var cx := 0.0
		var cz := 0.0
		for c in cells:
			cx += float(c % MAP)
			cz += float(int(c / MAP))
		cx /= float(cells.size())
		cz /= float(cells.size())

		var level := INF
		var deepest := INF
		var span := 0.0
		for c in cells:
			level = minf(level, _pf_filled[c])
			deepest = minf(deepest, _blur[c])
			var dx := float(c % MAP) - cx
			var dz := float(int(c / MAP)) - cz
			span = maxf(span, sqrt(dx * dx + dz * dz))

		# The water plane must sit below the rim that holds it back.
		var rim := INF
		for c in cells:
			var ci := c % MAP
			var cj := int(c / MAP)
			for dj: int in [-1, 0, 1]:
				for di: int in [-1, 0, 1]:
					var ni := ci + di
					var nj := cj + dj
					if ni < 0 or nj < 0 or ni >= MAP or nj >= MAP:
						continue
					if wet[nj * MAP + ni] == 1:
						continue
					rim = minf(rim, heights[nj * MAP + ni])
		if rim < INF:
			level = minf(level, rim - 0.06)

		if level - deepest < 0.45:
			continue   # a puddle, not a pond

		# Terracing can open a drainage basin, so a pond is only real if the
		# *visible* surface still holds the water. Flood the surface from its
		# lowest cell: if the fill escapes the search box, the basin leaks and
		# there is no pond here.
		var seed := -1
		var seed_h := INF
		for c in cells:
			if heights[c] < seed_h:
				seed_h = heights[c]
				seed = c
		if seed < 0 or seed_h >= level - 0.2:
			continue

		var limit := mini(int(ceil(span)) + 6, MAX_POND_SEARCH)
		var ci0 := seed % MAP
		var cj0 := int(seed / MAP)
		var flooded := {}
		var stack2 := PackedInt32Array()
		stack2.push_back(seed)
		var footprint := 0.0
		var sealed := true

		while stack2.size() > 0:
			var c := stack2[stack2.size() - 1]
			stack2.remove_at(stack2.size() - 1)
			if flooded.has(c):
				continue
			flooded[c] = true
			if flooded.size() > MAX_POND_CELLS:
				sealed = false
				break
			var ci := c % MAP
			var cj := int(c / MAP)
			var di := ci - ci0
			var dj := cj - cj0
			if absi(di) > limit or absi(dj) > limit:
				sealed = false
				break
			var d := Vector2(float(di), float(dj)).length()
			if d > footprint:
				footprint = d
			for ndj: int in [-1, 0, 1]:
				for ndi: int in [-1, 0, 1]:
					if ndi == 0 and ndj == 0:
						continue
					var ni := ci + ndi
					var nj := cj + ndj
					if ni < 0 or nj < 0 or ni >= MAP or nj >= MAP:
						continue
					var k := nj * MAP + ni
					if heights[k] < level and not flooded.has(k):
						stack2.push_back(k)

		if not sealed or footprint < 1.0:
			continue

		ponds.append({
			"x": -HALF_WORLD + float(ci0) * SPACING,
			"z": -HALF_WORLD + float(cj0) * SPACING,
			"level": level,
			"radius": (footprint + 2.0) * SPACING,
		})
		if ponds.size() >= MAX_PONDS:
			break


# --- read-only sampling (safe from any thread once generated) ----------------

func height_at(x: float, z: float) -> float:
	var fx := (x + HALF_WORLD) / SPACING
	var fz := (z + HALF_WORLD) / SPACING
	if fx < 0.0 or fz < 0.0 or fx > float(MAP - 2) or fz > float(MAP - 2):
		return -170.0
	var i := int(fx)
	var j := int(fz)
	var tx := fx - float(i)
	var tz := fz - float(j)
	var row := j * MAP
	var h00 := heights[row + i]
	var h10 := heights[row + i + 1]
	var h01 := heights[row + MAP + i]
	var h11 := heights[row + MAP + i + 1]
	return lerpf(lerpf(h00, h10, tx), lerpf(h01, h11, tx), tz)


## Surface normal from central differences on the 8 m grid.
func normal_at(x: float, z: float) -> Vector3:
	var e := SPACING * 0.5
	var dx := height_at(x + e, z) - height_at(x - e, z)
	var dz := height_at(x, z + e) - height_at(x, z - e)
	return Vector3(-dx, 2.0 * e, -dz).normalized()


func moisture_at(x: float, z: float) -> float:
	var i := clampi(int(round((x + HALF_WORLD) / SPACING)), 0, MAP - 1)
	var j := clampi(int(round((z + HALF_WORLD) / SPACING)), 0, MAP - 1)
	return moisture[j * MAP + i]


func near_river_at(x: float, z: float, radius_cells: int = 2) -> bool:
	var ci := int(round((x + HALF_WORLD) / SPACING))
	var cj := int(round((z + HALF_WORLD) / SPACING))
	for dj in range(-radius_cells, radius_cells + 1):
		for di in range(-radius_cells, radius_cells + 1):
			var ni := ci + di
			var nj := cj + dj
			if ni < 0 or nj < 0 or ni >= MAP or nj >= MAP:
				continue
			if river_mask[nj * MAP + ni] == 1:
				return true
	return false


func is_water(x: float, z: float) -> bool:
	return height_at(x, z) < SEA_LEVEL


## True on the damp strip either side of a river.
func is_bank(x: float, z: float) -> bool:
	var i := int(round((x + HALF_WORLD) / SPACING))
	var j := int(round((z + HALF_WORLD) / SPACING))
	if i < 0 or j < 0 or i >= MAP or j >= MAP:
		return false
	return bank_mask[j * MAP + i] == 1


## Where woodland stands, 0..1. A low-frequency field, so trees arrive in stands
## with clearings between them instead of being sprinkled like confetti — which
## is the difference between a forest and a scattering of trees.
func forest_at(x: float, z: float) -> float:
	return clampf(_n_forest.get_noise_2d(x, z) * 0.5 + 0.5, 0.0, 1.0)


## True on the pale gravel and shingle bars the river drops beside itself.
func is_gravel(x: float, z: float) -> bool:
	var i := int(round((x + HALF_WORLD) / SPACING))
	var j := int(round((z + HALF_WORLD) / SPACING))
	if i < 0 or j < 0 or i >= MAP or j >= MAP:
		return false
	if river_mask[j * MAP + i] == 1:
		return false
	if bank_mask[j * MAP + i] != 1:
		return false
	return heights[j * MAP + i] < SEA_LEVEL + 60.0


## High-frequency roughness, applied per vertex on close chunks only.
func micro_at(x: float, z: float) -> float:
	return _n_micro.get_noise_2d(x, z)


## Slope as a 0..1 "steepness" value (0 = flat, 1 = vertical).
func slope_at(x: float, z: float) -> float:
	return clampf(1.0 - normal_at(x, z).y, 0.0, 1.0)


## A dry, flat, low, non-river spot near the middle of the map — where the
## player starts.
func find_spawn_point() -> Vector3:
	var best := Vector3(0.0, 0.0, 0.0)
	var best_score := -INF
	for j in range(48, MAP - 48, 6):
		for i in range(48, MAP - 48, 6):
			var x := -HALF_WORLD + float(i) * SPACING
			var z := -HALF_WORLD + float(j) * SPACING
			var h := heights[j * MAP + i]
			if h < 4.0 or h > 90.0:
				continue
			if bank_mask[j * MAP + i] == 1:
				continue
			if height_at(x, z) < SEA_LEVEL + 2.5:
				continue
			var flat := normal_at(x, z).y
			var centre := 1.0 - Vector2(x, z).length() / HALF_WORLD
			# Start at the edge of a stand: trees in front of you, a clearing to
			# walk into. Dropping the player in open grass makes a forest world
			# look like an empty field on the first frame.
			var edge := 1.0 - absf(forest_at(x, z) - 0.62) * 2.6
			var score := flat * 3.0 + centre * 2.0 + clampf(edge, 0.0, 1.0) * 3.5 - absf(h - 26.0) * 0.01
			if score > best_score:
				best_score = score
				best = Vector3(x, h, z)
	return best
