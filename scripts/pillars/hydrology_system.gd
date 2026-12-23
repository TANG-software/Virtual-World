extends Node3D
class_name HydrologySystem
##
## PILLAR 2 of 4 — VIRTUAL WORLD
## -----------------------------------------------------------------------------
## Water for the world: rivers traced by gradient descent from the mountain
## peaks, lakes pooled in basins, and the ocean that rings the map.
##
## The pipeline is deliberately two-phase, because rivers and terrain are
## mutually dependent:
##
##   PHASE A (trace)  - walk downhill over terrain.get_base_height() (pre-carve)
##                      and record the water surface. Terrain must NOT be carved
##                      yet, or the flow would read its own channel.
##   PHASE B (carve)  - push every channel disc into terrain.push_carve(), then
##                      build the water ribbons on top of the carved bed.
##
## Terrain chunk meshes are streamed after this finishes, so they already see
## the carved surface.
##
## PUBLIC API (stable for other agents):
##   generate(terrain)                 -> trace + carve + build all water
##   get_rivers()                      -> Array[River]
##   get_water_surface_at(x, z)        -> float (y of water, or NAN if dry)
##   is_water(x, z)                    -> bool
##   set_quality(tier, anim)           -> water detail / animation toggle
##   set_animations_enabled(bool)      -> freeze or resume flow
## -----------------------------------------------------------------------------

signal hydrology_ready

@export_group("Rivers")
## How many rivers to attempt. Some attempts die out on ridges - that is fine.
@export var river_attempts: int = 26
## Longest a single river may run before it is cut off (metres).
@export var river_max_length: float = 950.0
## Sampling step while walking downhill (metres).
@export var trace_step: float = 6.0
## Spacing of the final carved / meshed polyline (metres).
@export var polyline_spacing: float = 3.2
## Narrowest river at its source (metres).
@export var min_width: float = 1.5
## Widest river at its mouth (metres).
@export var max_width: float = 6.6
## Channel is carved this many times wider than the water ribbon.
@export var carve_width_ratio: float = 1.7
## Channel depth as a fraction of the river width.
@export var carve_depth_ratio: float = 0.55
## Water surface sits this far below the pre-carve ground.
@export var surface_drop: float = 0.18

@export_group("Lakes")
@export var lake_attempts: int = 90
@export var lake_min_radius: float = 16.0
@export var lake_max_radius: float = 44.0
@export var max_lakes: int = 7

@export_group("Ocean")
## Water stops drawing here, matching the terrain and flora cull. The ocean is
## the backdrop and keeps going a little further so the coast never shows a seam.
@export var water_cull_distance: float = 130.0
@export var ocean_cull_distance: float = 320.0

@export var ocean_enabled: bool = true
## Ocean plane edge length as a multiple of the world size.
@export var ocean_extent: float = 3.2

@export_group("Ponds")
## Small still-water bodies: the little pools a real landscape is full of.
@export var ponds_enabled: bool = true
@export var pond_attempts: int = 400
@export var max_ponds: int = 22
@export var pond_min_radius: float = 6.0
@export var pond_max_radius: float = 17.0

@export_group("Materials")
@export var water_material: ShaderMaterial
@export var ocean_material: ShaderMaterial
var pond_material: ShaderMaterial

# -----------------------------------------------------------------------------
class River:
	var points: PackedVector3Array = PackedVector3Array()
	var widths: PackedFloat32Array = PackedFloat32Array()
	## Per-point channel depth. Derived from the water surface so the carved bed is
	## ALWAYS below the water, even where the ground rises under the river.
	var depths: PackedFloat32Array = PackedFloat32Array()
	var length: float = 0.0
	var node: MeshInstance3D
	var is_major: bool = false

var _terrain: TerrainSystem
var _rivers: Array = []            # Array[River]
var _lakes: Array = []             # Array[Dictionary]
var _ponds: Array = []             # Array[Dictionary] {center, radius}
var _ocean: MeshInstance3D
var _rng := RandomNumberGenerator.new()
var _water_quality: int = 2
var _animations: bool = true
var _ready_flag: bool = false

## A river is cut off rather than cut a canyon deeper than this.
const MAX_GORGE_DEPTH := 30.0
## Below this many points a river is not worth drawing.
const MIN_RIVER_POINTS := 10

const UP := Vector3.UP


# -----------------------------------------------------------------------------
# PUBLIC API
# -----------------------------------------------------------------------------
## Full water pass. Call AFTER terrain.setup() and BEFORE terrain.begin_streaming().
func generate(p_terrain: TerrainSystem) -> void:
	_terrain = p_terrain
	if _terrain == null:
		push_error("HydrologySystem.generate(): terrain is null")
		return
	_rng.seed = _terrain.world_seed + 9001
	_ready_flag = false

	_ensure_materials()
	_clear_water()

	# --- PHASE A: trace every channel on the UNCARVED surface ---------------
	var traces := _trace_all_rivers()

	# --- carve the channels into the terrain --------------------------------
	_terrain.clear_carves()
	for trace in traces:
		_carve_trace(trace)

	# --- lakes (also carve their beds) --------------------------------------
	_place_lakes()

	# --- ponds: small still pools in the low ground -------------------------
	if ponds_enabled:
		_place_ponds()

	# --- PHASE B: build the water surfaces on the carved bed ----------------
	for trace in traces:
		_build_river_mesh(trace)

	if ocean_enabled:
		_build_ocean()

	_ready_flag = true
	hydrology_ready.emit()


func get_rivers() -> Array:
	return _rivers


func get_lakes() -> Array:
	return _lakes


## Ponds are exposed so the flora layer can put reeds and lily pads on them.
func get_ponds() -> Array:
	return _ponds


## Height of the water surface at a world position, or NAN when there is none.
func get_water_surface_at(x: float, z: float) -> float:
	var best := NAN
	var best_d := INF
	for r in _rivers:
		var river: River = r
		for i in range(river.points.size()):
			var p := river.points[i]
			var dx := p.x - x
			var dz := p.z - z
			var d := dx * dx + dz * dz
			if d < best_d:
				best_d = d
				best = p.y
	if best_d > 400.0:
		return NAN
	return best


func is_water(x: float, z: float) -> bool:
	if not _ready_flag or _terrain == null:
		return false
	if _terrain.sea_level > _terrain.get_height(x, z):
		return true
	var surf := get_water_surface_at(x, z)
	if is_nan(surf):
		return false
	return surf > _terrain.get_height(x, z)


## Called by GameShell. tier: 0 = low, 1 = medium, 2 = high, 3 = ultra.
func set_quality(tier: int, p_animations: bool) -> void:
	_water_quality = clampi(tier, 0, 3)
	_animations = p_animations
	_apply_material_quality()


func set_animations_enabled(enabled: bool) -> void:
	_animations = enabled
	_apply_material_quality()


func set_flow_speed(speed: float) -> void:
	_set_uniform_all("flow_speed", speed)


func get_stats() -> Dictionary:
	var points := 0
	for r in _rivers:
		points += r.points.size()
	return {
		"rivers": _rivers.size(),
		"lakes": _lakes.size(),
		"ponds": _ponds.size(),
		"river_points": points,
		"ocean": _ocean != null,
		"carves": _terrain.get_carve_count() if _terrain != null else 0,
	}


# -----------------------------------------------------------------------------
# MATERIALS
# -----------------------------------------------------------------------------
func _ensure_materials() -> void:
	if water_material == null:
		water_material = _make_material(0.0)
	if ocean_material == null:
		ocean_material = _make_material(1.0)
	if pond_material == null:
		pond_material = _make_material(0.0)
	_apply_material_quality()


func _make_material(world_uv: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	var sh: Shader = load("res://shaders/pillar_water.gdshader")
	if sh != null:
		m.shader = sh
	m.set_shader_parameter("world_uv", world_uv)
	return m


func _apply_material_quality() -> void:
	var detail := 1.0
	var depth_fx := 1.0
	var waves := 1.0
	match _water_quality:
		0:
			detail = 0.0
			depth_fx = 0.0
			waves = 0.45
		1:
			detail = 0.6
			depth_fx = 1.0
			waves = 0.7
		2:
			detail = 1.0
			depth_fx = 1.0
			waves = 1.0
		_:
			detail = 1.0
			depth_fx = 1.0
			waves = 1.0

	_set_uniform_all("wave_strength", waves)
	_set_uniform_all("use_scene_depth", depth_fx)
	_set_uniform_all("detail_amount", detail)
	_set_uniform_all("anim", 1.0 if _animations else 0.0)

	# Ponds are still water: barely any swell, no current, and you can see the
	# bottom through them. Tuned separately from rivers and the ocean.
	if pond_material != null:
		pond_material.set_shader_parameter("wave_strength", 0.22 * waves)
		pond_material.set_shader_parameter("flow_speed", 0.12)
		pond_material.set_shader_parameter("clarity", 1.5)
		pond_material.set_shader_parameter("foam_amount", 0.55)
		pond_material.set_shader_parameter("foam_distance", 1.0)
		pond_material.set_shader_parameter("roughness_min", 0.03)
		pond_material.set_shader_parameter("shallow_color", Color(0.30, 0.44, 0.34))
		pond_material.set_shader_parameter("deep_color", Color(0.07, 0.16, 0.14))

	# Rivers in the reference photographs are shallow and clear: you read the
	# gravel through the water. Higher clarity, lower absorption.
	if water_material != null:
		water_material.set_shader_parameter("clarity", 1.35)
		water_material.set_shader_parameter("shallow_color", Color(0.34, 0.50, 0.44))
		water_material.set_shader_parameter("deep_color", Color(0.09, 0.20, 0.20))


func _set_uniform_all(param: String, value: Variant) -> void:
	if water_material != null:
		water_material.set_shader_parameter(param, value)
	if ocean_material != null:
		ocean_material.set_shader_parameter(param, value)


# -----------------------------------------------------------------------------
# PHASE A — TRACE
# -----------------------------------------------------------------------------
func _trace_all_rivers() -> Array:
	var traces: Array = []
	var spawned := 0
	var guard := 0

	while spawned < river_attempts and guard < river_attempts * 8:
		guard += 1
		var src_v: Variant = _pick_source()
		if src_v == null:
			continue
		var src: Vector3 = src_v
		var path := _descend(src)
		if path.size() < 14:
			continue
		var world_path := _smooth_and_resample(path)
		if world_path.size() < 8:
			continue
		var total := _path_length(world_path)
		if total < 55.0:
			continue
		var river := _make_river(world_path, total)
		if river == null:
			continue
		traces.append(river)
		_rivers.append(river)
		spawned += 1

	# Mark the longest third as major rivers (wider, more foam, more mist).
	_rivers.sort_custom(func(a, b): return a.length > b.length)
	for i in range(_rivers.size()):
		_rivers[i].is_major = i < maxi(1, int(_rivers.size() / 3.0))

	return traces


## Pick a spring: high, on a slope, not already inside a channel.
func _pick_source() -> Variant:
	var half: float = _terrain.half_world
	var min_h: float = _terrain.sea_level + 85.0
	for attempt in range(64):
		var x := _rng.randf_range(-half * 0.78, half * 0.78)
		var z := _rng.randf_range(-half * 0.78, half * 0.78)
		var h: float = _terrain.get_base_height(x, z)
		if h < min_h:
			continue
		# Springs start on the flank of a mountain, not on the summit.
		var slope: float = _terrain.get_slope(x, z)
		if slope < 0.10 or slope > 0.62:
			continue
		# Avoid stacking rivers on top of each other.
		var too_close := false
		for r in _rivers:
			var river: River = r
			if river.points.is_empty():
				continue
			var head := river.points[0]
			if Vector2(head.x - x, head.z - z).length() < 90.0:
				too_close = true
				break
		if too_close:
			continue
		return Vector3(x, h, z)
	return null


## Gradient descent with momentum. Escapes shallow pits by looking further ahead.
func _descend(start: Vector3) -> PackedVector3Array:
	var path := PackedVector3Array()
	var pos := start
	var prev_dir := Vector3.ZERO
	var travelled := 0.0
	var step := trace_step
	var stalls := 0

	path.append(pos)

	while travelled < river_max_length:
		var best_pos := pos
		var best_h: float = _terrain.get_base_height(pos.x, pos.z)
		var found := false
		var dirs := 20

		for i in range(dirs):
			var ang := TAU * float(i) / float(dirs)
			var dir := Vector3(cos(ang), 0.0, sin(ang))
			# Momentum: favour continuing roughly the way we were already going.
			var bias := 1.0
			if prev_dir != Vector3.ZERO:
				bias = 1.0 + 0.42 * dir.dot(prev_dir)
			var probe := pos + dir * (step * bias)
			var h: float = _terrain.get_base_height(probe.x, probe.z)
			# Tiny lateral wobble so rivers meander instead of running straight.
			h += _rng.randf_range(-0.28, 0.28)
			if h < best_h - 0.02:
				best_h = h
				best_pos = probe
				found = true

		if not found:
			# Local minimum: look further out to hop the lip of a pool.
			var escaped := false
			for reach in [step * 2.5, step * 5.0, step * 9.0]:
				var reach_f := float(reach)
				for i in range(12):
					var ang := TAU * float(i) / 12.0
					var probe := pos + Vector3(cos(ang), 0.0, sin(ang)) * reach_f
					var h: float = _terrain.get_base_height(probe.x, probe.z)
					if h < best_h - 0.6:
						best_h = h
						best_pos = probe
						escaped = true
						break
				if escaped:
					break
			if not escaped:
				stalls += 1
				if stalls >= 2:
					break
				# Nudge sideways and keep trying.
				pos += Vector3(_rng.randf_range(-step, step), 0.0, _rng.randf_range(-step, step))
				continue

		var move := Vector3(best_pos.x - pos.x, 0.0, best_pos.z - pos.z)
		if move.length() < 0.001:
			break
		travelled += move.length()
		prev_dir = move.normalized()
		pos = Vector3(best_pos.x, _terrain.get_base_height(best_pos.x, best_pos.z), best_pos.z)

		# End when the river reaches the sea or leaves the map.
		if pos.y <= _terrain.sea_level + 0.6:
			path.append(pos)
			break
		if absf(pos.x) > _terrain.half_world * 0.97 or absf(pos.z) > _terrain.half_world * 0.97:
			path.append(pos)
			break

		path.append(pos)
		if path.size() > 900:
			break

	return path


## Chaikin corner cutting -> organic curves, then constant-spacing resample.
func _smooth_and_resample(path: PackedVector3Array) -> PackedVector3Array:
	if path.size() < 3:
		return path
	var pts := path
	for iteration in range(2):
		var out := PackedVector3Array()
		out.append(pts[0])
		for i in range(pts.size() - 1):
			var a := pts[i]
			var b := pts[i + 1]
			out.append(a.lerp(b, 0.25))
			out.append(a.lerp(b, 0.75))
		out.append(pts[pts.size() - 1])
		pts = out
	return _resample(pts, polyline_spacing)


func _resample(pts: PackedVector3Array, spacing: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	if pts.size() < 2 or spacing <= 0.0001:
		return pts
	out.append(pts[0])
	var target := spacing
	var acc := 0.0
	for i in range(pts.size() - 1):
		var a := pts[i]
		var b := pts[i + 1]
		var seg := a.distance_to(b)
		if seg <= 0.00001:
			continue
		# Walk the segment emitting a point every `spacing` metres of arc length.
		# `target` strictly increases, so this can never loop forever.
		while acc + seg >= target:
			var t := (target - acc) / seg
			out.append(a.lerp(b, t))
			target += spacing
		acc += seg
	out.append(pts[pts.size() - 1])
	return out


func _path_length(pts: PackedVector3Array) -> float:
	var total := 0.0
	for i in range(pts.size() - 1):
		total += pts[i].distance_to(pts[i + 1])
	return total


## Build the River record: enforce a monotonic water surface and per-point width.
func _make_river(world_path: PackedVector3Array, total: float) -> River:
	var river := River.new()
	river.length = total

	var n := world_path.size()
	var y_prev := INF
	var widths := PackedFloat32Array()
	var points := PackedVector3Array()
	var depths := PackedFloat32Array()
	widths.resize(n)
	points.resize(n)
	depths.resize(n)

	for i in range(n):
		var p := world_path[i]
		var base_h := _terrain.get_base_height(p.x, p.z)
		var target_y := base_h - surface_drop

		# The surface may follow gentle ground (a few centimetres per sample) but it
		# must never run uphill: water that climbs would look wrong from any angle.
		var y: float
		if i == 0:
			y = target_y
		else:
			y = clampf(target_y, y_prev - 4.0, y_prev + 0.12)
		y_prev = y

		# Width grows downstream with a gentle ease so sources stay thin.
		var t := float(i) / float(maxi(n - 1, 1))
		var w := lerpf(min_width, max_width, pow(t, 0.65))
		# Widening pulses - rivers braid and pool.
		w *= 1.0 + 0.22 * sin(t * 11.0 + _rng.randf() * 0.2)
		widths[i] = w
		points[i] = Vector3(p.x, y, p.z)

		# Depth must clear the gap between the bed and the surface. The 1.3 factor
		# and the +1.2 m margin cover the fact that neighbouring carve discs blend
		# down to roughly 80% of their centre depth between samples.
		var need := (base_h - y) * 1.3 + 1.2
		if need > MAX_GORGE_DEPTH:
			# The ground rises under the river faster than a natural channel could
			# cut it. Cutting a 30 m slot canyon looks wrong, so the river simply
			# ends here (a spring that sinks back into the mountain).
			if i >= MIN_RIVER_POINTS:
				points = points.slice(0, i)
				widths = widths.slice(0, i)
				depths = depths.slice(0, i)
				river.length = _path_length(points)
				river.points = points
				river.widths = widths
				river.depths = depths
				return river
			return null
		depths[i] = maxf(w * carve_depth_ratio + 0.7, need)

	river.points = points
	river.widths = widths
	river.depths = depths
	return river


# -----------------------------------------------------------------------------
# CARVE
# -----------------------------------------------------------------------------
func _carve_trace(river: River) -> void:
	var pts := river.points
	var n := pts.size()
	for i in range(n):
		var p := pts[i]
		var w := river.widths[i]
		var radius := w * carve_width_ratio
		var depth := river.depths[i] if i < river.depths.size() else w * carve_depth_ratio + 0.7
		_terrain.push_carve(p.x, p.z, radius, depth)
		# Densify: the carve hash needs overlapping discs to stay watertight.
		if i < n - 1:
			var q := pts[i + 1]
			var gap := Vector2(q.x - p.x, q.z - p.z).length()
			var subs := int(ceil(gap / (radius * 0.55)))
			for s in range(1, subs):
				var t := float(s) / float(subs)
				var wp := w * carve_width_ratio
				_terrain.push_carve(lerpf(p.x, q.x, t), lerpf(p.z, q.z, t), wp, depth)


# -----------------------------------------------------------------------------
# LAKES
# -----------------------------------------------------------------------------
func _place_lakes() -> void:
	var half: float = _terrain.half_world
	for attempt in range(lake_attempts):
		if _lakes.size() >= max_lakes:
			break
		var x := _rng.randf_range(-half * 0.72, half * 0.72)
		var z := _rng.randf_range(-half * 0.72, half * 0.72)
		var h: float = _terrain.get_base_height(x, z)
		if h < _terrain.sea_level + 4.0:
			continue
		# Basin test: the ground must rise on every side.
		var radius := _rng.randf_range(lake_min_radius, lake_max_radius)
		var higher := 0
		for i in range(10):
			var ang := TAU * float(i) / 10.0
			var px := x + cos(ang) * radius * 1.5
			var pz := z + sin(ang) * radius * 1.5
			if _terrain.get_base_height(px, pz) > h + 1.2:
				higher += 1
		if higher < 7:
			continue
		# Not on top of a river.
		var clash := false
		for r in _rivers:
			var river: River = r
			for p in river.points:
				if Vector2(p.x - x, p.z - z).length() < radius * 1.8:
					clash = true
					break
			if clash:
				break
		if clash:
			continue

		_lakes.append({"center": Vector3(x, h, z), "radius": radius})
		_carve_lake(x, z, radius, h)
		_build_lake_mesh(x, z, radius, h)


func _carve_lake(x: float, z: float, radius: float, surface_h: float) -> void:
	var step := radius * 0.35
	var rings := int(radius / step) + 1
	for j in range(-rings, rings + 1):
		for i in range(-rings, rings + 1):
			var px := x + float(i) * step
			var pz := z + float(j) * step
			var d := Vector2(px - x, pz - z).length()
			if d > radius * 1.05:
				continue
			var t := 1.0 - clampf(d / (radius * 1.05), 0.0, 1.0)
			var depth := (surface_h - _terrain.get_base_height(px, pz)) + 2.2 * t * t
			_terrain.push_carve(px, pz, step * 1.15, maxf(depth, 0.0))


func _build_lake_mesh(x: float, z: float, radius: float, surface_h: float) -> void:
	var rings := 10
	var segs := 28
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()

	verts.append(Vector3(x, surface_h - 0.35, z))
	normals.append(UP)
	uvs.append(Vector2(0.5, 0.5))

	for r in range(1, rings + 1):
		var rr := radius * 1.15 * float(r) / float(rings)
		for s in range(segs):
			var ang := TAU * float(s) / float(segs)
			var px := x + cos(ang) * rr
			var pz := z + sin(ang) * rr
			verts.append(Vector3(px, surface_h - 0.35, pz))
			normals.append(UP)
			uvs.append(Vector2(px, pz) * 0.05)

	for s in range(segs):
		var a := 1 + s
		var b := 1 + (s + 1) % segs
		indices.append(0)
		indices.append(a)
		indices.append(b)

	for r in range(rings - 1):
		var base_a := 1 + r * segs
		var base_b := 1 + (r + 1) * segs
		for s in range(segs):
			var s2 := (s + 1) % segs
			var a := base_a + s
			var b := base_a + s2
			var c := base_b + s
			var d := base_b + s2
			indices.append(a)
			indices.append(c)
			indices.append(b)
			indices.append(b)
			indices.append(c)
			indices.append(d)

	var mesh := _finish_mesh(verts, normals, uvs, indices)
	var mi := MeshInstance3D.new()
	mi.name = "Lake_%d" % _lakes.size()
	mi.mesh = mesh
	mi.material_override = water_material
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	mi.visibility_range_end = water_cull_distance
	add_child(mi)


# -----------------------------------------------------------------------------
# RIVER MESH
# -----------------------------------------------------------------------------
func _build_river_mesh(river: River) -> void:
	var pts := river.points
	var n := pts.size()
	if n < 2:
		return

	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()

	var accum := 0.0
	for i in range(n):
		var p := pts[i]
		var w := river.widths[i]

		var dir: Vector3
		if i == 0:
			dir = (pts[1] - pts[0])
		elif i == n - 1:
			dir = (pts[n - 1] - pts[n - 2])
		else:
			dir = (pts[i + 1] - pts[i - 1])
		dir.y = 0.0
		if dir.length() < 0.0001:
			dir = Vector3.FORWARD
		dir = dir.normalized()
		var perp := Vector3(-dir.z, 0.0, dir.x)

		# Ribbon is a touch wider than the visible channel so its edge is buried
		# inside the carved bank instead of floating above it.
		var half := w * 1.55

		if i > 0:
			accum += pts[i].distance_to(pts[i - 1])

		verts.append(p + perp * half)
		verts.append(p - perp * half)
		normals.append(UP)
		normals.append(UP)
		uvs.append(Vector2(0.0, accum / 9.0))
		uvs.append(Vector2(1.0, accum / 9.0))

	for i in range(n - 1):
		var a := i * 2
		var b := i * 2 + 1
		var c := (i + 1) * 2
		var d := (i + 1) * 2 + 1
		indices.append(a)
		indices.append(c)
		indices.append(b)
		indices.append(b)
		indices.append(c)
		indices.append(d)

	var mesh := _finish_mesh(verts, normals, uvs, indices)
	var mi := MeshInstance3D.new()
	mi.name = "River_%d" % _rivers.find(river)
	mi.mesh = mesh
	mi.material_override = water_material
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	mi.visibility_range_end = water_cull_distance
	add_child(mi)
	river.node = mi


# -----------------------------------------------------------------------------
# PONDS
# -----------------------------------------------------------------------------
## Small still pools. A real landscape is dotted with them, and they are what
## makes a meadow feel alive: reeds on the margin, lily pads on the surface.
func _place_ponds() -> void:
	var half: float = _terrain.half_world
	for attempt in range(pond_attempts):
		if _ponds.size() >= max_ponds:
			break
		var x := _rng.randf_range(-half * 0.80, half * 0.80)
		var z := _rng.randf_range(-half * 0.80, half * 0.80)
		var h: float = _terrain.get_base_height(x, z)
		if h < _terrain.sea_level + 1.0 or h > _terrain.sea_level + 95.0:
			continue

		# Ponds sit in flat, low ground. The carve below does the rest: real
		# landscapes have far more hollows than noise alone produces, so a pond
		# digs its own basin instead of hunting for a perfect one.
		if _terrain.get_slope(x, z) > 0.16:
			continue

		var radius := _rng.randf_range(pond_min_radius, pond_max_radius)

		# Soft preference for ground that already rises around the point.
		var higher := 0
		for i in range(8):
			var ang := TAU * float(i) / 8.0
			var px := x + cos(ang) * radius * 1.3
			var pz := z + sin(ang) * radius * 1.3
			if _terrain.get_base_height(px, pz) > h:
				higher += 1
		if higher < 4:
			continue

		if _pond_clashes(x, z, radius):
			continue

		# Surface sits just under the surrounding ground so the rim hides the edge.
		var surface := h - 0.55
		_ponds.append({"center": Vector3(x, surface, z), "radius": radius})
		_carve_pond(x, z, radius, h)
		_build_pond_mesh(x, z, radius, surface)


func _pond_clashes(x: float, z: float, radius: float) -> bool:
	for r in _rivers:
		var river: River = r
		for p in river.points:
			if Vector2(p.x - x, p.z - z).length() < radius * 1.6:
				return true
	for l in _lakes:
		var c: Vector3 = l["center"]
		if Vector2(c.x - x, c.z - z).length() < radius + float(l["radius"]):
			return true
	for pd in _ponds:
		var c2: Vector3 = pd["center"]
		if Vector2(c2.x - x, c2.z - z).length() < radius + float(pd["radius"]) * 1.4:
			return true
	return false


## Dig a shallow bowl. The rim is carved slightly below the water surface so the
## shoreline reads as a gradual wet margin rather than a cut edge.
func _carve_pond(x: float, z: float, radius: float, ground_h: float) -> void:
	var step := radius * 0.30
	var rings := int(radius / step) + 1
	for j in range(-rings, rings + 1):
		for i in range(-rings, rings + 1):
			var px := x + float(i) * step
			var pz := z + float(j) * step
			var d := Vector2(px - x, pz - z).length()
			if d > radius * 1.02:
				continue
			var t := 1.0 - clampf(d / (radius * 1.02), 0.0, 1.0)
			# Shallow at the rim (so the ground rises above the water and hides the
			# disc edge) deepening to a proper bowl in the middle.
			var bowl := 0.35 + 2.0 * pow(t, 1.4)
			var local := _terrain.get_base_height(px, pz)
			var depth := local - (ground_h - bowl)
			depth = maxf(depth, bowl - 0.35)
			_terrain.push_carve(px, pz, step * 1.2, maxf(depth, 0.0))


func _build_pond_mesh(x: float, z: float, radius: float, surface_h: float) -> void:
	var rings := 6
	var segs := 20
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()

	verts.append(Vector3(x, surface_h, z))
	normals.append(UP)
	uvs.append(Vector2(x, z) * 0.05)

	for r in range(1, rings + 1):
		var rr := radius * 0.95 * float(r) / float(rings)
		for s in range(segs):
			var ang := TAU * float(s) / float(segs)
			var px := x + cos(ang) * rr
			var pz := z + sin(ang) * rr
			verts.append(Vector3(px, surface_h, pz))
			normals.append(UP)
			uvs.append(Vector2(px, pz) * 0.05)

	for s in range(segs):
		indices.append(0)
		indices.append(1 + s)
		indices.append(1 + (s + 1) % segs)

	for r in range(rings - 1):
		var base_a := 1 + r * segs
		var base_b := 1 + (r + 1) * segs
		for s in range(segs):
			var s2 := (s + 1) % segs
			var a := base_a + s
			var b := base_a + s2
			var c := base_b + s
			var d := base_b + s2
			indices.append(a)
			indices.append(c)
			indices.append(b)
			indices.append(b)
			indices.append(c)
			indices.append(d)

	var mesh := _finish_mesh(verts, normals, uvs, indices)
	var mi := MeshInstance3D.new()
	mi.name = "Pond_%d" % _ponds.size()
	mi.mesh = mesh
	mi.material_override = pond_material if pond_material != null else water_material
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	mi.visibility_range_end = water_cull_distance
	add_child(mi)


# -----------------------------------------------------------------------------
# OCEAN
# -----------------------------------------------------------------------------
func _build_ocean() -> void:
	var extent: float = _terrain.world_size * ocean_extent
	var segs := 1
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()

	var y: float = _terrain.sea_level - 0.05
	var h := extent * 0.5
	for j in range(segs + 1):
		for i in range(segs + 1):
			var px := -h + extent * float(i) / float(segs)
			var pz := -h + extent * float(j) / float(segs)
			verts.append(Vector3(px, y, pz))
			normals.append(UP)
			uvs.append(Vector2(px, pz) * 0.02)

	for j in range(segs):
		for i in range(segs):
			var a := j * (segs + 1) + i
			var b := a + 1
			var c := a + (segs + 1)
			var d := c + 1
			indices.append(a)
			indices.append(c)
			indices.append(b)
			indices.append(b)
			indices.append(c)
			indices.append(d)

	var mesh := _finish_mesh(verts, normals, uvs, indices)
	_ocean = MeshInstance3D.new()
	_ocean.name = "Ocean"
	_ocean.mesh = mesh
	_ocean.material_override = ocean_material
	_ocean.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ocean.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_ocean.visibility_range_end = ocean_cull_distance
	add_child(_ocean)


# -----------------------------------------------------------------------------
# HELPERS
# -----------------------------------------------------------------------------
func _finish_mesh(verts: PackedVector3Array, normals: PackedVector3Array,
		uvs: PackedVector2Array, indices: PackedInt32Array) -> ArrayMesh:
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _clear_water() -> void:
	for child in get_children():
		child.queue_free()
	_rivers.clear()
	_lakes.clear()
	_ponds.clear()
	_ocean = null
