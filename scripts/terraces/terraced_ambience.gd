class_name TerracedAmbience
extends Node
## Procedural ambience for World C: wind that grows with altitude, water noise
## that grows as you approach a river or lake.
##
## No audio files: one `AudioStreamGenerator` is filled every frame with two
## filtered noise sources mixed together, and the mix follows the player. Costs
## well under a millisecond. Silenced by the "Ambient sound" setting.

const MIX_RATE := 22050.0
const UPDATE_INTERVAL := 0.2
const MAX_FRAMES_PER_TICK := 1024

var field: TerracedField
var player: TerracedPlayer

var _player: AudioStreamPlayer
var _pb: AudioStreamGeneratorPlayback

var _rng := RandomNumberGenerator.new()
var _wind_lp := 0.0
var _water_lp := 0.0
var _wind_gain := 0.0
var _water_gain := 0.0
var _wind_target := 0.0
var _water_target := 0.0
var _timer := 0.0
var _phase := 0.0
var _enabled := true


func setup(p_field: TerracedField, p_player: TerracedPlayer) -> void:
	field = p_field
	player = p_player
	_rng.seed = 7717
	_build_stream()
	TS.add_listener(_apply_settings)
	_apply_settings()


func _build_stream() -> void:
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = MIX_RATE
	gen.buffer_length = 0.25

	_player = AudioStreamPlayer.new()
	_player.name = "Ambience"
	_player.stream = gen
	_player.volume_db = -4.0
	add_child(_player)
	_player.play()
	_pb = _player.get_stream_playback() as AudioStreamGeneratorPlayback


func _apply_settings() -> void:
	_enabled = TS.ambience_enabled
	if not _enabled:
		_wind_gain = 0.0
		_water_gain = 0.0
		_wind_target = 0.0
		_water_target = 0.0


func _process(delta: float) -> void:
	if _pb == null:
		return

	# --- follow the player ---------------------------------------------------
	_timer += delta
	if _timer >= UPDATE_INTERVAL:
		_timer = 0.0
		if _enabled and player != null and field != null:
			var pos := player.global_position
			# Wind: thin air up on the peaks, still air in the valleys.
			_wind_target = clampf(0.14 + pos.y / 900.0, 0.10, 0.70)
			_water_target = field.water_proximity(pos.x, pos.z)
		else:
			_wind_target = 0.0
			_water_target = 0.0

	var smooth := 1.0 - exp(-delta * 2.0)
	_wind_gain = lerpf(_wind_gain, _wind_target, smooth)
	_water_gain = lerpf(_water_gain, _water_target, smooth)

	# --- fill the buffer -----------------------------------------------------
	var frames := mini(_pb.get_frames_available(), MAX_FRAMES_PER_TICK)
	for i in range(frames):
		_phase += 0.0006
		if _phase > TAU:
			_phase -= TAU

		# Wind: heavily low-passed noise (a rumble) plus a little hiss, breathing
		# with a slow gust cycle so it does not sound like a flat noise bed.
		var n := _rng.randf_range(-1.0, 1.0)
		_wind_lp += (n - _wind_lp) * 0.020
		var gust := 0.70 + 0.30 * sin(_phase * 1.7)
		var wind := (_wind_lp * 2.6 + n * 0.05) * _wind_gain * gust

		# Water: high-passed noise, brighter, slightly wider in the right channel.
		var m := _rng.randf_range(-1.0, 1.0)
		_water_lp += (m - _water_lp) * 0.30
		var water := (m - _water_lp) * _water_gain * 0.55

		_pb.push_frame(Vector2(
			clampf(wind + water * 0.9, -1.0, 1.0),
			clampf(wind * 0.94 + water, -1.0, 1.0)))
