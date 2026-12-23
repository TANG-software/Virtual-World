extends Node
## Global settings, quality tiers, input map and persistence.
## Autoloaded as `Settings` (see project.godot).
##
## Every visual system in the game reads its budget from here, so a single
## change of quality tier re-tunes terrain density, lighting, fog, vegetation
## and view distance at once. Nothing else in the project hard-codes a budget.

signal quality_changed(tier: int)
signal animation_changed(mode: int)
signal touch_controls_changed(enabled: bool)
signal display_changed()          ## fog / fov / camera related
signal regenerate_requested(new_seed: int)
signal flora_changed(level: int)

enum Quality { LOW = 0, MEDIUM = 1, HIGH = 2, ULTRA = 3 }
enum AnimMode { OFF = 0, REDUCED = 1, FULL = 2 }
## How much of the world's plant life to grow. A multiplier on every scatter
## budget, so it works with the quality tier instead of replacing it.
enum Flora { SPARSE = 0, NORMAL = 1, LUSH = 2, WILD = 3 }
const FLORA_SCALE := [0.55, 1.0, 1.45, 2.0]

const CONFIG_PATH := "user://vista_settings.cfg"

## Quality budgets. Keys are read by Terrain, Atmosphere, Vegetation and Player.
##   grid        chunks per world side          quads  LOD0 quads per chunk edge
##   lods        how many LOD levels exist      render_scale  3D resolution scale
##   veg/grass   scatter density multipliers    water  0 = off, 1 = cheap, 2 = full
const TIERS := {
	Quality.LOW: {
		"name": "Low",
		"grid": 6,
		"quads": 48,
		"lods": 2,
		"render_scale": 0.7,
		"msaa": 0,
		"aa": 1,
		"shadow_size": 1024,
		"shadow_quality": 1,
		"shadow_distance": 70.0,
		"ssao": false,
		"ssil": false,
		"ssr": false,
		"sdfgi": false,
		"glow": false,
		"vol_fog": false,
		"mist": false,
		"veg": 0.32,
		"grass": 0.18,
		"herbs": 0.0,
		"flowers": 0.0,
		"reeds": 0.35,
		"ponds": 3,
		"water": 1,
		"aniso": 1,
		"far": 120.0,
		"lod_range": 45.0,
		"fog": 0.020,
	},
	Quality.MEDIUM: {
		"name": "Medium",
		"grid": 8,
		"quads": 56,
		"lods": 3,
		"render_scale": 0.85,
		"msaa": 1,
		"aa": 1,
		"shadow_size": 2048,
		"shadow_quality": 2,
		"shadow_distance": 110.0,
		"ssao": true,
		"ssil": false,
		"ssr": false,
		"sdfgi": false,
		"glow": true,
		"vol_fog": false,
		"mist": true,
		"veg": 0.55,
		"grass": 0.40,
		"herbs": 0.35,
		"flowers": 0.40,
		"reeds": 0.70,
		"ponds": 6,
		"water": 2,
		"aniso": 2,
		"far": 135.0,
		"lod_range": 62.0,
		"fog": 0.016,
	},
	Quality.HIGH: {
		"name": "High",
		"grid": 10,
		"quads": 64,
		"lods": 3,
		"render_scale": 1.0,
		"msaa": 2,
		"aa": 1,
		"shadow_size": 4096,
		"shadow_quality": 3,
		"shadow_distance": 160.0,
		"ssao": true,
		"ssil": true,
		"ssr": true,
		"sdfgi": false,
		"glow": true,
		"vol_fog": true,
		"mist": true,
		"veg": 0.80,
		"grass": 0.70,
		"herbs": 0.70,
		"flowers": 0.80,
		"reeds": 1.00,
		"ponds": 9,
		"water": 2,
		"aniso": 3,
		"far": 2000.0,
		"lod_range": 220.0,
		"fog": 0.0021,
	},
	Quality.ULTRA: {
		"name": "Ultra",
		"grid": 12,
		"quads": 80,
		"lods": 4,
		"render_scale": 1.0,
		"msaa": 2,
		"aa": 1,
		"shadow_size": 8192,
		"shadow_quality": 4,
		"shadow_distance": 240.0,
		"ssao": true,
		"ssil": true,
		"ssr": true,
		"sdfgi": true,
		"glow": true,
		"vol_fog": true,
		"mist": true,
		"veg": 1.00,
		"grass": 1.00,
		"herbs": 1.00,
		"flowers": 1.00,
		"reeds": 1.00,
		"ponds": 12,
		"water": 2,
		"aniso": 4,
		"far": 2600.0,
		"lod_range": 280.0,
		"fog": 0.0018,
	},
}

# --- persisted values -------------------------------------------------------
var _quality: int = Quality.HIGH
var _animations: int = AnimMode.FULL
var _touch_controls: bool = false
var _render_scale: float = 1.0
var _fog_density: float = 1.0
var _day_length: float = 12.0
var _fov: float = 75.0
var _sensitivity: float = 1.0
var _invert_y: bool = false
var _show_stats: bool = false
var _world_seed: int = 0
var _flora: int = Flora.NORMAL

var _loaded := false
## World A and World B live in this same project and have their own settings.
## This autoload only touches the renderer while a World C scene is running, so
## switching to another world can never inherit our MSAA, shadow or fog values.
var _active := false

func activate(value: bool = true) -> void:
	_active = value
	if value:
		_apply_all()

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_register_actions()
	_load()
	_apply_all()
	_loaded = true

# --- public properties ------------------------------------------------------
var quality: int:
	get: return _quality
	set(value):
		value = clampi(value, 0, Quality.size() - 1)
		if value == _quality and _loaded:
			return
		_quality = value
		_render_scale = float(tier()["render_scale"])
		_apply_all()
		quality_changed.emit(_quality)
		if _loaded:
			save_deferred()

var animations: int:
	get: return _animations
	set(value):
		value = clampi(value, 0, AnimMode.size() - 1)
		if value == _animations:
			return
		_animations = value
		animation_changed.emit(_animations)
		if _loaded:
			save_deferred()

var touch_controls: bool:
	get: return _touch_controls
	set(value):
		if value == _touch_controls:
			return
		_touch_controls = value
		touch_controls_changed.emit(_touch_controls)
		if _loaded:
			save_deferred()

var render_scale: float:
	get: return _render_scale
	set(value):
		_render_scale = clampf(value, 0.5, 1.0)
		_apply_resolution()
		if _loaded:
			save_deferred()

var fog_density: float:
	get: return _fog_density
	set(value):
		_fog_density = clampf(value, 0.0, 2.0)
		display_changed.emit()
		if _loaded:
			save_deferred()

var day_length: float:
	get: return _day_length
	set(value):
		_day_length = clampf(value, 0.0, 120.0)
		if _loaded:
			save_deferred()

var fov: float:
	get: return _fov
	set(value):
		_fov = clampf(value, 55.0, 110.0)
		display_changed.emit()
		if _loaded:
			save_deferred()

var sensitivity: float:
	get: return _sensitivity
	set(value):
		_sensitivity = clampf(value, 0.15, 4.0)
		if _loaded:
			save_deferred()

var invert_y: bool:
	get: return _invert_y
	set(value):
		_invert_y = value
		if _loaded:
			save_deferred()

var show_stats: bool:
	get: return _show_stats
	set(value):
		_show_stats = value
		if _loaded:
			save_deferred()

var flora: int:
	get: return _flora
	set(value):
		value = clampi(value, 0, Flora.size() - 1)
		if value == _flora:
			return
		_flora = value
		flora_changed.emit(_flora)
		if _loaded:
			save_deferred()

## Multiplier applied to every vegetation budget.
func flora_scale() -> float:
	return float(FLORA_SCALE[_flora])

func flora_name() -> String:
	match _flora:
		Flora.SPARSE: return "Sparse"
		Flora.LUSH: return "Lush"
		Flora.WILD: return "Wild"
		_: return "Normal"

var world_seed: int:
	get: return _world_seed
	set(value):
		_world_seed = value
		if _loaded:
			save_deferred()

# --- helpers ----------------------------------------------------------------
func tier() -> Dictionary:
	return TIERS[_quality]

func tier_value(key: String) -> Variant:
	return TIERS[_quality][key]

func animations_active() -> bool:
	return _animations != AnimMode.OFF

func animation_scale() -> float:
	## 0.0 off, 0.5 reduced, 1.0 full — multiply every animated amplitude by this.
	match _animations:
		AnimMode.OFF: return 0.0
		AnimMode.REDUCED: return 0.5
		_: return 1.0

func is_high_end() -> bool:
	return _quality >= Quality.HIGH

func is_mobile_device() -> bool:
	# OS.has_feature("mobile") is false inside a browser, so a phone running the
	# web build would otherwise be treated as a desktop: no on-screen controls,
	# and the High quality tier on a device that cannot afford it.
	if OS.has_feature("mobile") or OS.has_feature("web_android") or OS.has_feature("web_ios"):
		return true
	if DisplayServer.is_touchscreen_available():
		return true
	# Last resort for any other touch browser: ask the page directly.
	if Engine.has_singleton("JavaScriptBridge"):
		var jb: Object = Engine.get_singleton("JavaScriptBridge")
		if jb != null:
			var touch: Variant = jb.call("eval", "(navigator.maxTouchPoints||0)>0")
			if touch is bool and bool(touch):
				return true
	return false

func quality_name() -> String:
	return String(tier()["name"])

func animation_name() -> String:
	match _animations:
		AnimMode.OFF: return "Off"
		AnimMode.REDUCED: return "Reduced"
		_: return "Full"

# --- apply ------------------------------------------------------------------
func _apply_all() -> void:
	if _active:
		_apply_resolution()
		var t := tier()
		var vp := get_viewport()
		if vp:
			vp.msaa_3d = int(t["msaa"])
			vp.screen_space_aa = int(t["aa"])
			vp.use_debanding = _quality >= Quality.HIGH
			vp.use_taa = false
		RenderingServer.directional_shadow_atlas_set_size(int(t["shadow_size"]), true)
	quality_changed.emit(_quality)
	animation_changed.emit(_animations)
	touch_controls_changed.emit(_touch_controls)
	display_changed.emit()

func _apply_resolution() -> void:
	if not _active:
		return
	var vp := get_viewport()
	if vp == null:
		return
	if _render_scale >= 0.999:
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		vp.scaling_3d_scale = 1.0
	else:
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		vp.scaling_3d_scale = _render_scale

# --- input map --------------------------------------------------------------
func _register_actions() -> void:
	var keys := {
		"vista_move_forward": [KEY_W, KEY_UP],
		"vista_move_back": [KEY_S, KEY_DOWN],
		"vista_move_left": [KEY_A, KEY_LEFT],
		"vista_move_right": [KEY_D, KEY_RIGHT],
		"vista_jump": [KEY_SPACE],
		"vista_sprint": [KEY_SHIFT],
		"vista_toggle_fly": [KEY_F],
		"vista_toggle_pause": [KEY_ESCAPE],
		"vista_toggle_stats": [KEY_F3],
		"vista_cycle_quality": [KEY_F1],
		"vista_respawn": [KEY_R],
	}
	for action: String in keys:
		if not InputMap.has_action(action):
			InputMap.add_action(action, 0.2)
		for k: int in keys[action]:
			var ev := InputEventKey.new()
			ev.physical_keycode = k
			InputMap.action_add_event(action, ev)

# --- persistence ------------------------------------------------------------
func _load() -> void:
	var cfg := ConfigFile.new()
	var err := cfg.load(CONFIG_PATH)
	if err != OK:
		# First run: pick sane defaults for the device we are on.
		_quality = Quality.MEDIUM if is_mobile_device() else Quality.HIGH
		_touch_controls = is_mobile_device()
		_render_scale = float(tier()["render_scale"])
		_world_seed = randi()
		return
	_quality = clampi(int(cfg.get_value("video", "quality", _quality)), 0, Quality.size() - 1)
	_animations = clampi(int(cfg.get_value("video", "animations", _animations)), 0, AnimMode.size() - 1)
	_touch_controls = bool(cfg.get_value("input", "touch_controls", is_mobile_device()))
	_render_scale = clampf(float(cfg.get_value("video", "render_scale", tier()["render_scale"])), 0.5, 1.0)
	_fog_density = clampf(float(cfg.get_value("video", "fog_density", 1.0)), 0.0, 2.0)
	_day_length = clampf(float(cfg.get_value("world", "day_length", 12.0)), 0.0, 120.0)
	_fov = clampf(float(cfg.get_value("camera", "fov", 75.0)), 55.0, 110.0)
	_sensitivity = clampf(float(cfg.get_value("input", "sensitivity", 1.0)), 0.15, 4.0)
	_invert_y = bool(cfg.get_value("input", "invert_y", false))
	_show_stats = bool(cfg.get_value("ui", "show_stats", false))
	_flora = clampi(int(cfg.get_value("world", "flora", Flora.NORMAL)), 0, Flora.size() - 1)
	_world_seed = int(cfg.get_value("world", "seed", randi()))
	if _world_seed == 0:
		_world_seed = randi()

var _save_queued := false

func save_deferred() -> void:
	if _save_queued:
		return
	_save_queued = true
	call_deferred("save")

func save() -> void:
	_save_queued = false
	var cfg := ConfigFile.new()
	cfg.set_value("video", "quality", _quality)
	cfg.set_value("video", "animations", _animations)
	cfg.set_value("video", "render_scale", _render_scale)
	cfg.set_value("video", "fog_density", _fog_density)
	cfg.set_value("input", "touch_controls", _touch_controls)
	cfg.set_value("input", "sensitivity", _sensitivity)
	cfg.set_value("input", "invert_y", _invert_y)
	cfg.set_value("camera", "fov", _fov)
	cfg.set_value("world", "day_length", _day_length)
	cfg.set_value("world", "seed", _world_seed)
	cfg.set_value("ui", "show_stats", _show_stats)
	cfg.set_value("world", "flora", _flora)
	cfg.save(CONFIG_PATH)
