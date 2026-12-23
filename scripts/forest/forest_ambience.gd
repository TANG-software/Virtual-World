class_name ForestAmbience
extends Node
## Sound for World G, synthesised at runtime — no audio files.
##
## Three layers mixed into one `AudioStreamGenerator`:
##   wind    low-passed noise, breathing slowly, louder up high
##   river   band-passed noise, rising as you approach the water
##   birds   short pitch-gliding chirps at random intervals, in the daytime
##
## Costs well under a millisecond a frame and can be switched off in Settings.

const MIX_RATE := 22050.0
const MAX_FRAMES := 1024
const UPDATE_INTERVAL := 0.2

var field: ForestField
var player: ForestPlayer

var _player: AudioStreamPlayer
var _pb: AudioStreamGeneratorPlayback

var _rng := RandomNumberGenerator.new()
var _wind_lp := 0.0
var _river_lp := 0.0
var _wind_gain := 0.0
var _river_gain := 0.0
var _wind_target := 0.0
var _river_target := 0.0
var _timer := 0.0
var _phase := 0.0
var _enabled := true

# bird state
var _chirp_wait := 2.0
var _chirp_left := 0.0
var _chirp_freq := 2400.0
var _chirp_sweep := 0.0
var _chirp_phase := 0.0
var _chirp_amp := 0.0


func setup(p_field: ForestField, p_player: ForestPlayer) -> void:
	field = p_field
	player = p_player
	_rng.seed = 90210
	_build()
	FC.add_listener(_apply_settings)
	_apply_settings()


func _build() -> void:
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = MIX_RATE
	gen.buffer_length = 0.25

	_player = AudioStreamPlayer.new()
	_player.name = "ForestAmbience"
	_player.stream = gen
	_player.volume_db = -5.0
	add_child(_player)
	_player.play()
	_pb = _player.get_stream_playback() as AudioStreamGeneratorPlayback


func _apply_settings() -> void:
	_enabled = FC.animations_enabled
	if not _enabled:
		_wind_target = 0.0
		_river_target = 0.0


func _process(delta: float) -> void:
	if _pb == null:
		return

	_timer += delta
	if _timer >= UPDATE_INTERVAL:
		_timer = 0.0
		if _enabled and player != null and field != null:
			var pos := player.global_position
			# Wind is stronger above the valley floor.
			_wind_target = clampf(0.10 + pos.y / 260.0, 0.08, 0.55)
			_river_target = _river_proximity(pos)
		else:
			_wind_target = 0.0
			_river_target = 0.0

	var smooth := 1.0 - exp(-delta * 2.5)
	_wind_gain = lerpf(_wind_gain, _wind_target, smooth)
	_river_gain = lerpf(_river_gain, _river_target, smooth)

	var frames := mini(_pb.get_frames_available(), MAX_FRAMES)
	for i in range(frames):
		_phase += 0.0005
		if _phase > TAU:
			_phase -= TAU

		# --- wind: heavily low-passed noise with a slow gust -------------
		var n := _rng.randf_range(-1.0, 1.0)
		_wind_lp += (n - _wind_lp) * 0.018
		var gust := 0.65 + 0.35 * sin(_phase * 1.3)
		var wind := (_wind_lp * 2.8 + n * 0.03) * _wind_gain * gust

		# --- river: high-passed noise, brighter --------------------------
		var m := _rng.randf_range(-1.0, 1.0)
		_river_lp += (m - _river_lp) * 0.28
		var river := (m - _river_lp) * _river_gain * 0.62

		# --- birds: short gliding chirps ---------------------------------
		var bird := _chirp_sample(delta, frames)

		_pb.push_frame(Vector2(
			clampf(wind + river * 0.85 + bird * 0.9, -1.0, 1.0),
			clampf(wind * 0.95 + river + bird * 0.7, -1.0, 1.0)))


## One sample of the bird layer: a sine that glides in pitch under a fast
## attack / slow release envelope, fired every few seconds in the daytime.
func _chirp_sample(delta: float, frames: int) -> float:
	if not _enabled:
		return 0.0
	var step := delta / float(maxi(frames, 1))

	if _chirp_left <= 0.0:
		_chirp_wait -= step
		if _chirp_wait <= 0.0:
			_chirp_wait = _rng.randf_range(1.6, 5.5)
			_chirp_left = _rng.randf_range(0.06, 0.16)
			_chirp_freq = _rng.randf_range(1900.0, 3600.0)
			_chirp_sweep = _rng.randf_range(-900.0, 1400.0)
			_chirp_phase = 0.0
			_chirp_amp = _rng.randf_range(0.25, 0.6)
		return 0.0

	_chirp_left -= step
	_chirp_freq += _chirp_sweep * step
	_chirp_phase += TAU * _chirp_freq * step
	if _chirp_phase > TAU:
		_chirp_phase -= TAU

	# Attack over the first 20 %, release over the rest.
	var t := clampf(_chirp_left / 0.12, 0.0, 1.0)
	var env := t * t * (3.0 - 2.0 * t)
	return sin(_chirp_phase) * env * _chirp_amp * 0.22


## How close the player is to the river, 0..1, with a gentle curve.
func _river_proximity(pos: Vector3) -> float:
	var surf := field.water_surface_at(pos.x, pos.z)
	if surf > -1000.0 and pos.y < surf + 2.0:
		return 1.0
	var best := 1.0e9
	var n: int = field.river.size()
	var stride := maxi(1, n / 60)
	var i := 0
	while i < n:
		var node: Dictionary = field.river[i]
		var p: Vector2 = node.pos
		var d := Vector2(pos.x - p.x, pos.z - p.y).length() - float(node.width)
		if d < best:
			best = d
		i += stride
	if best > 90.0:
		return 0.0
	return clampf(1.0 - best / 90.0, 0.0, 1.0)
