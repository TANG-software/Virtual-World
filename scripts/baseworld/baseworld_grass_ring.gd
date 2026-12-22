## BaseWorldGrassRing — the dense grass that follows the player.
##
## Owner: agent-world-base.
##
## Chunk based grass cannot be dense: covering 1536 m with one clump per square metre
## would be millions of instances. Real games stream a small, dense ring around the
## camera instead, and that is what this does — a single MultiMesh of ~7000 clumps in a
## 55 m disc that is re-filled whenever the player crosses an 8 m grid cell.
##
## The refill is spread over frames (a slice per frame), so walking never stutters: the
## old instances stay visible until their slot is overwritten, and the ring simply
## catches up over a few frames.
class_name BaseWorldGrassRing
extends MultiMeshInstance3D

const SLICE := 900            ## instances placed per frame while refilling

var data: BaseWorldTerrainData
var player: Node3D
var radius := 45.0
var target_count := 14000
var enabled := true

var _centre := Vector3(INF, INF, INF)
var _cell := 8.0
var _rng := RandomNumberGenerator.new()
var _cursor := 0
var _refilling := false
var _slope_limit := 0.40
var _snow_line := 240.0
var _attempts := 0


func setup(p_data: BaseWorldTerrainData, p_player: Node3D, mesh: ArrayMesh, mat: Material) -> void:
	data = p_data
	player = p_player
	_snow_line = clampf(data.max_height * 0.58, 150.0, 320.0)
	_rng.seed = data.seed_value * 17 + 3

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = target_count
	multimesh = mm
	material_override = mat
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gi_mode = GeometryInstance3D.GI_MODE_DISABLED

	_refill_now()


## The ring size follows the quality preset: 14 000 clumps at High, ~5 000 on Medium,
## nothing at Low.
func set_density(density: float) -> void:
	target_count = int(14000.0 * clampf(density, 0.0, 1.0))
	if multimesh != null:
		multimesh.instance_count = maxi(target_count, 1)
		multimesh.visible_instance_count = target_count
	_cursor = 0
	_refilling = true
	if target_count <= 0:
		visible = false
		_refilling = false
	else:
		visible = enabled


func set_enabled(value: bool) -> void:
	enabled = value
	visible = value
	if value and player != null:
		_refill_now()


func _process(_delta: float) -> void:
	if not enabled or player == null or data == null:
		return
	var pos := player.global_position
	var snapped := Vector3(
		round(pos.x / _cell) * _cell, 0.0, round(pos.z / _cell) * _cell
	)
	if snapped.distance_to(_centre) > _cell * 0.5:
		_centre = snapped
		_cursor = 0
		_refilling = true
	if _refilling:
		_place_slice()


func _refill_now() -> void:
	if player == null:
		return
	_centre = Vector3(
		round(player.global_position.x / _cell) * _cell, 0.0,
		round(player.global_position.z / _cell) * _cell
	)
	_cursor = 0
	_refilling = true
	while _refilling:
		_place_slice()


## Places up to SLICE instances, then returns. Called once per frame while refilling.
func _place_slice() -> void:
	if multimesh == null or data == null:
		_refilling = false
		return
	var limit: int = mini(_cursor + SLICE, target_count)
	var i := _cursor
	var attempts := 0
	var max_attempts := SLICE * 6

	while i < limit and attempts < max_attempts:
		attempts += 1
		var ang := _rng.randf() * TAU
		# sqrt keeps the scatter even across the disc instead of bunching at the centre
		var r: float = radius * sqrt(_rng.randf())
		var wx: float = _centre.x + cos(ang) * r
		var wz: float = _centre.z + sin(ang) * r
		if absf(wx) > data.half - 4.0 or absf(wz) > data.half - 4.0:
			continue
		var h: float = data.height_at(wx, wz)
		if h < BaseWorldTerrainData.SEA_LEVEL + 0.6 or h > _snow_line * 0.92:
			continue
		if data.slope_fast(wx, wz) > _slope_limit:
			continue
		if data.wetness_at(wx, wz) > 0.6:
			continue
		if data.water_level_at(wx, wz) > -INF:
			continue
		var scale_v := _rng.randf_range(0.75, 1.55)
		var basis := Basis(Vector3.UP, _rng.randf() * TAU).scaled(
			Vector3(scale_v * _rng.randf_range(0.9, 1.15), scale_v, scale_v * _rng.randf_range(0.9, 1.15))
		)
		multimesh.set_instance_transform(i, Transform3D(basis, Vector3(wx, h - 0.05, wz)))
		multimesh.set_instance_custom_data(i, Color(_rng.randf(), scale_v, _rng.randf(), 0.0))
		i += 1

	if i >= target_count:
		_refilling = false
		_cursor = 0
	else:
		_cursor = i
