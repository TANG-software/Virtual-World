extends Node
## HighlandConfig — single source of truth for settings and quality tiers.
##
## OWNER: architect (shared, read-only for pillar agents — extend, never rename).
##
## Every visual system in the game reads its budget from here. Nothing else is
## allowed to hard-code a shadow size, a draw distance or a particle count, so
## that one menu can turn the whole game from "Ultra desktop" to "runs on a
## five-year-old phone" without a single reload.
##
## Usage:
##   HighlandConfig.quality_changed.connect(_on_quality)   # react to tier changes
##   HighlandConfig.animations_changed.connect(_on_anim)   # freeze/allow motion
##   HighlandConfig.q("shadows", 4096)                     # read a tier value

signal quality_changed(tier: int)
signal animations_changed(enabled: bool)
signal touch_controls_changed(mode: int)
signal settings_changed

enum Quality { LOW, MEDIUM, HIGH, ULTRA }
## On-screen controls: AUTO shows them only on a touch device.
enum TouchMode { AUTO, ON, OFF }

const CONFIG_PATH := "user://settings.cfg"
const QUALITY_NAMES: PackedStringArray = ["Low", "Medium", "High", "Ultra"]
const TOUCH_NAMES: PackedStringArray = ["Auto", "Always on", "Always off"]

## Budget per quality tier. Shaders and pillars read these by key.
## Anything not listed here is a constant that is cheap enough at every tier.
const TIERS: Dictionary = {
	Quality.LOW: {
		"shadow_size": 2048,
		"shadow_soft": 1,
		"shadows_enabled": true,
		"msaa": Viewport.MSAA_DISABLED,
		"screen_space_aa": Viewport.SCREEN_SPACE_AA_DISABLED,
		"use_taa": false,
		"ssao": false,
		"ssil": false,
		"sdfgi": false,
		"glow": true,
		"volumetric_fog": false,
		"height_fog": true,
		"fog_quality": 0,
		"render_scale": 0.72,
		"terrain_view_distance": 1500.0,
		"terrain_lod_bias": 1.9,
		"view_distance": 100.0,
		"fog_for_view": 0.0105,
		"vegetation_density": 0.28,
		"grass_density": 0.0,
		"grass_radius": 34.0,
		"water_quality": 0,
		"cloud_quality": 0,
		"shadow_distance": 90.0,
		"anisotropic": 1,
		"detail_normal": 0.0,
	},
	Quality.MEDIUM: {
		"shadow_size": 2048,
		"shadow_soft": 2,
		"shadows_enabled": true,
		"msaa": Viewport.MSAA_2X,
		"screen_space_aa": Viewport.SCREEN_SPACE_AA_FXAA,
		"use_taa": false,
		"ssao": false,
		"ssil": false,
		"sdfgi": false,
		"glow": true,
		"volumetric_fog": false,
		"height_fog": true,
		"fog_quality": 1,
		"render_scale": 0.85,
		"terrain_view_distance": 2200.0,
		"terrain_lod_bias": 1.35,
		"view_distance": 120.0,
		"fog_for_view": 0.0018,
		"vegetation_density": 0.75,
		"grass_density": 0.85,
		"grass_radius": 46.0,
		"water_quality": 1,
		"cloud_quality": 1,
		"shadow_distance": 130.0,
		"anisotropic": 2,
		"detail_normal": 0.5,
	},
	Quality.HIGH: {
		"shadow_size": 4096,
		"shadow_soft": 3,
		"shadows_enabled": true,
		"msaa": Viewport.MSAA_2X,
		"screen_space_aa": Viewport.SCREEN_SPACE_AA_FXAA,
		"use_taa": false,
		"ssao": true,
		"ssil": false,
		"sdfgi": false,
		"glow": true,
		"volumetric_fog": true,
		"height_fog": true,
		"fog_quality": 2,
		"render_scale": 1.0,
		"terrain_view_distance": 3000.0,
		"terrain_lod_bias": 1.0,
		"view_distance": 320.0,
		"fog_for_view": 0.0062,
		"vegetation_density": 1.0,
		"grass_density": 1.0,
		"grass_radius": 52.0,
		"water_quality": 2,
		"cloud_quality": 2,
		"shadow_distance": 180.0,
		"anisotropic": 3,
		"detail_normal": 1.0,
	},
	Quality.ULTRA: {
		"shadow_size": 8192,
		"shadow_soft": 4,
		"shadows_enabled": true,
		"msaa": Viewport.MSAA_4X,
		"screen_space_aa": Viewport.SCREEN_SPACE_AA_FXAA,
		"use_taa": true,
		"ssao": true,
		"ssil": true,
		"sdfgi": false,
		"glow": true,
		"volumetric_fog": true,
		"height_fog": true,
		"fog_quality": 3,
		"render_scale": 1.0,
		"terrain_view_distance": 4096.0,
		"terrain_lod_bias": 0.8,
		"view_distance": 520.0,
		"fog_for_view": 0.0048,
		"vegetation_density": 1.7,
		"grass_density": 1.7,
		"grass_radius": 64.0,
		"water_quality": 3,
		"cloud_quality": 3,
		"shadow_distance": 240.0,
		"anisotropic": 4,
		"detail_normal": 1.0,
	},
}

# --- live settings -----------------------------------------------------------

var quality: int = Quality.HIGH:
	set(value):
		value = clampi(value, Quality.LOW, Quality.ULTRA)
		if quality == value:
			return
		quality = value
		apply_quality()
		quality_changed.emit(quality)
		_save_deferred()

var animations: bool = true:
	set(value):
		if animations == value:
			return
		animations = value
		animations_changed.emit(animations)
		_save_deferred()

var touch_controls: int = TouchMode.AUTO:
	set(value):
		value = clampi(value, TouchMode.AUTO, TouchMode.OFF)
		if touch_controls == value:
			return
		touch_controls = value
		touch_controls_changed.emit(touch_controls)
		_save_deferred()

var mouse_sensitivity: float = 1.0:
	set(value):
		mouse_sensitivity = clampf(value, 0.15, 4.0)
		_save_deferred()

var touch_sensitivity: float = 1.0:
	set(value):
		touch_sensitivity = clampf(value, 0.15, 4.0)
		_save_deferred()

var invert_look_y: bool = false:
	set(value):
		invert_look_y = value
		_save_deferred()

var camera_fov: float = 78.0:
	set(value):
		camera_fov = clampf(value, 60.0, 105.0)
		_save_deferred()

## Real-world minutes for one full in-game day.
var day_length_minutes: float = 18.0:
	set(value):
		day_length_minutes = clampf(value, 1.0, 120.0)
		_save_deferred()

var show_fps: bool = false:
	set(value):
		show_fps = value
		_save_deferred()

var master_volume: float = 0.85:
	set(value):
		master_volume = clampf(value, 0.0, 1.0)
		_apply_audio()
		_save_deferred()

var _save_queued := false
## This autoload is shared with four other worlds in this repository. Nothing
## it does may leak into them: no render-scale change, no extra input bindings,
## no volume change — until World F actually launches and calls activate().
var _active := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	load_settings()


## Called by the Highland world root once it is ready. Until then this script
## only holds numbers.
func activate() -> void:
	if _active:
		return
	_active = true
	_register_input_actions()
	apply_quality()
	_apply_audio()


# --- public API --------------------------------------------------------------

## Read a budget value for the current tier, with a fallback.
func q(key: String, fallback: Variant = 0) -> Variant:
	var tier: Dictionary = TIERS.get(quality, TIERS[Quality.HIGH])
	return tier.get(key, fallback)

## Animation multiplier for shaders: 1.0 when animation is on, 0.0 when off.
func anim() -> float:
	return 1.0 if animations else 0.0

## True when this build should show on-screen controls right now.
func wants_touch_controls() -> bool:
	match touch_controls:
		TouchMode.ON:
			return true
		TouchMode.OFF:
			return false
		_:
			return is_touch_device()

func is_touch_device() -> bool:
	return OS.has_feature("mobile") or DisplayServer.is_touchscreen_available()


func apply_quality() -> void:
	if not _active:
		return
	var tier: Dictionary = TIERS.get(quality, TIERS[Quality.HIGH])
	var root := get_tree().root if is_inside_tree() else null

	# Render scale + antialiasing live on the root viewport.
	if root:
		root.scaling_3d_scale = float(tier.get("render_scale", 1.0))
		root.msaa_3d = int(tier.get("msaa", Viewport.MSAA_2X))
		root.screen_space_aa = int(tier.get("screen_space_aa", Viewport.SCREEN_SPACE_AA_FXAA))
		root.use_taa = bool(tier.get("use_taa", false))

	# Shadow atlas. Indexed by directional shadow size.
	var shadow_size := int(tier.get("shadow_size", 4096))
	RenderingServer.directional_shadow_atlas_set_size(shadow_size, true)

	settings_changed.emit()


# --- persistence -------------------------------------------------------------

func save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("video", "quality", quality)
	cfg.set_value("video", "camera_fov", camera_fov)
	cfg.set_value("video", "show_fps", show_fps)
	cfg.set_value("feel", "animations", animations)
	cfg.set_value("feel", "touch_controls", touch_controls)
	cfg.set_value("feel", "mouse_sensitivity", mouse_sensitivity)
	cfg.set_value("feel", "touch_sensitivity", touch_sensitivity)
	cfg.set_value("feel", "invert_look_y", invert_look_y)
	cfg.set_value("world", "day_length_minutes", day_length_minutes)
	cfg.set_value("audio", "master_volume", master_volume)
	var err := cfg.save(CONFIG_PATH)
	if err != OK:
		push_warning("HighlandConfig: could not write %s (error %d)" % [CONFIG_PATH, err])


func load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(CONFIG_PATH) != OK:
		# First run: pick a sane default for the device we are on. A browser is
		# single-threaded WebGL2 — treat it like a phone, not like a desktop.
		quality = Quality.MEDIUM if (is_touch_device() or OS.has_feature("web")) else Quality.HIGH
		return

	# Assign through the setters so signals fire and values are clamped.
	quality = int(cfg.get_value("video", "quality", quality))
	camera_fov = float(cfg.get_value("video", "camera_fov", camera_fov))
	show_fps = bool(cfg.get_value("video", "show_fps", show_fps))
	animations = bool(cfg.get_value("feel", "animations", animations))
	touch_controls = int(cfg.get_value("feel", "touch_controls", touch_controls))
	mouse_sensitivity = float(cfg.get_value("feel", "mouse_sensitivity", mouse_sensitivity))
	touch_sensitivity = float(cfg.get_value("feel", "touch_sensitivity", touch_sensitivity))
	invert_look_y = bool(cfg.get_value("feel", "invert_look_y", invert_look_y))
	day_length_minutes = float(cfg.get_value("world", "day_length_minutes", day_length_minutes))
	master_volume = float(cfg.get_value("audio", "master_volume", master_volume))


func reset_settings() -> void:
	quality = Quality.MEDIUM if is_touch_device() else Quality.HIGH
	animations = true
	touch_controls = TouchMode.AUTO
	mouse_sensitivity = 1.0
	touch_sensitivity = 1.0
	invert_look_y = false
	camera_fov = 78.0
	day_length_minutes = 18.0
	show_fps = false
	master_volume = 0.85


func _save_deferred() -> void:
	if _save_queued:
		return
	_save_queued = true
	# Coalesce a burst of slider changes into one disk write.
	_save.call_deferred()


func _save() -> void:
	_save_queued = false
	if is_inside_tree():
		save_settings()


func _apply_audio() -> void:
	if not _active:
		return
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(master_volume, 0.0001)))


# --- input map ---------------------------------------------------------------
# Registered in code so the input map is one readable table instead of 200
# lines of project.godot, and so a new action never conflicts in a merge.

func _register_input_actions() -> void:
	_action("move_forward", [_key(KEY_W), _key(KEY_UP), _axis(JOY_AXIS_LEFT_Y, -1.0)])
	_action("move_back", [_key(KEY_S), _key(KEY_DOWN), _axis(JOY_AXIS_LEFT_Y, 1.0)])
	_action("move_left", [_key(KEY_A), _key(KEY_LEFT), _axis(JOY_AXIS_LEFT_X, -1.0)])
	_action("move_right", [_key(KEY_D), _key(KEY_RIGHT), _axis(JOY_AXIS_LEFT_X, 1.0)])
	_action("look_left", [_axis(JOY_AXIS_RIGHT_X, -1.0)])
	_action("look_right", [_axis(JOY_AXIS_RIGHT_X, 1.0)])
	_action("look_up", [_axis(JOY_AXIS_RIGHT_Y, -1.0)])
	_action("look_down", [_axis(JOY_AXIS_RIGHT_Y, 1.0)])
	_action("jump", [_key(KEY_SPACE), _button(JOY_BUTTON_A)])
	_action("sprint", [_key(KEY_SHIFT), _button(JOY_BUTTON_LEFT_STICK)])
	_action("crouch", [_key(KEY_CTRL), _button(JOY_BUTTON_B)])
	_action("interact", [_key(KEY_E), _button(JOY_BUTTON_X)])
	_action("toggle_camera", [_key(KEY_V), _button(JOY_BUTTON_Y)])
	_action("toggle_fly", [_key(KEY_F), _button(JOY_BUTTON_BACK)])
	_action("fly_up", [_key(KEY_Q), _button(JOY_BUTTON_RIGHT_SHOULDER)])
	_action("fly_down", [_key(KEY_Z), _button(JOY_BUTTON_LEFT_SHOULDER)])
	_action("pause_menu", [_key(KEY_ESCAPE), _button(JOY_BUTTON_START)])
	_action("toggle_hud", [_key(KEY_F1)])
	_action("cycle_quality", [_key(KEY_F3)])


func _action(name: String, events: Array) -> void:
	if not InputMap.has_action(name):
		InputMap.add_action(name, 0.25)
	for ev in events:
		InputMap.action_add_event(name, ev)


func _key(code: Key) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.physical_keycode = code
	return ev


func _button(index: JoyButton) -> InputEventJoypadButton:
	var ev := InputEventJoypadButton.new()
	ev.button_index = index
	return ev


func _axis(axis: JoyAxis, value: float) -> InputEventJoypadMotion:
	var ev := InputEventJoypadMotion.new()
	ev.axis = axis
	ev.axis_value = value
	return ev
