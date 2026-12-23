class_name FC
extends RefCounted
## Settings for **World G — Cedar** (`scenes/forest_world.tscn`).
##
## Static class, no autoload: World G adds nothing to `project.godot`, so it
## cannot collide with the other worlds. Values persist to
## `user://forest_world.cfg`. Listeners replace signals.
##
## The render distance is a *hard* budget, not a suggestion: terrain chunks and
## every instance beyond it are freed, and the camera's far plane sits just past
## the fog wall, so nothing outside the radius is ever drawn. 100 m is the
## default the owner asked for; 60 m is the phone-safe floor.

enum Quality { LOW, MEDIUM, HIGH, ULTRA }

const QUALITY_LABELS: Array[String] = ["Low", "Medium", "High", "Ultra"]
const CONFIG_PATH := "user://forest_world.cfg"

## Render distance choices offered in the settings panel (metres).
const DISTANCE_CHOICES: Array[float] = [60.0, 80.0, 100.0, 120.0, 150.0]

## Everything is per 50 m chunk unless noted.
const PRESETS: Array[Dictionary] = [
	{ # LOW — older phones. Still a closed canopy, just fewer stems and no mist.
		"trees_per_chunk": 90,
		"ferns_per_chunk": 55,
		"grass_per_chunk": 190,
		"bushes_per_chunk": 12,
		"saplings_per_chunk": 6,
		"rocks_per_chunk": 8,
		"pebbles_per_chunk": 40,
		"logs_per_chunk": 0,
		"lod_bias": 1,
		"shadows": false,
		"shadow_size": 1024,
		"volumetric_fog": false,
		"ssao": false,
		"ssil": false,
		"msaa": 0,
		"billboard_distance": 34.0,
		"render_scale": 0.75,
	},
	{ # MEDIUM — mainstream phones
		"trees_per_chunk": 130,
		"ferns_per_chunk": 100,
		"grass_per_chunk": 320,
		"bushes_per_chunk": 20,
		"saplings_per_chunk": 10,
		"rocks_per_chunk": 10,
		"pebbles_per_chunk": 80,
		"logs_per_chunk": 1,
		"lod_bias": 1,
		"shadows": true,
		"shadow_size": 2048,
		"volumetric_fog": true,
		"ssao": false,
		"ssil": false,
		"msaa": 0,
		"billboard_distance": 40.0,
		"render_scale": 0.9,
	},
	{ # HIGH — the intended look
		"trees_per_chunk": 175,
		"ferns_per_chunk": 130,
		"grass_per_chunk": 380,
		"bushes_per_chunk": 26,
		"saplings_per_chunk": 14,
		"rocks_per_chunk": 12,
		"pebbles_per_chunk": 120,
		"logs_per_chunk": 1,
		"lod_bias": 0,
		"shadows": true,
		"shadow_size": 4096,
		"volumetric_fog": true,
		"ssao": true,
		"ssil": false,
		"msaa": 2,
		"billboard_distance": 46.0,
		"render_scale": 1.0,
	},
	{ # ULTRA — desktop showcase
		"trees_per_chunk": 225,
		"ferns_per_chunk": 165,
		"grass_per_chunk": 500,
		"bushes_per_chunk": 34,
		"saplings_per_chunk": 18,
		"rocks_per_chunk": 16,
		"pebbles_per_chunk": 160,
		"logs_per_chunk": 2,
		"lod_bias": 0,
		"shadows": true,
		"shadow_size": 4096,
		"volumetric_fog": true,
		"ssao": true,
		"ssil": true,
		"msaa": 4,
		"billboard_distance": 52.0,
		"render_scale": 1.0,
	},
]

static var quality: int = Quality.HIGH
static var render_distance: float = 100.0
static var animations_enabled: bool = true
static var touch_controls_enabled: bool = true
static var show_fps := true
static var mouse_sensitivity := 0.22
static var invert_look_y := false
static var fog_amount := 1.0
static var master_volume := 0.9
static var third_person := false   # a closed canopy is better walked through in first person

static var _listeners: Array[Callable] = []
static var _booted := false
static var _loading := false


static func init() -> void:
	if _booted:
		return
	_booted = true
	_ensure_input_actions()
	if not FileAccess.file_exists(CONFIG_PATH) and is_mobile_device():
		quality = Quality.MEDIUM
		render_distance = 80.0
	load_settings()
	_apply_audio()


# --- presets ---------------------------------------------------------------

static func get_preset() -> Dictionary:
	return PRESETS[clampi(quality, 0, PRESETS.size() - 1)]

static func quality_label() -> String:
	return QUALITY_LABELS[clampi(quality, 0, QUALITY_LABELS.size() - 1)]

static func set_quality(value: int) -> void:
	quality = clampi(value, 0, PRESETS.size() - 1)
	_notify()

static func set_render_distance(value: float) -> void:
	render_distance = clampf(value, 50.0, 200.0)
	_notify()

static func set_animations(enabled: bool) -> void:
	animations_enabled = enabled
	_notify()

static func set_touch_controls(enabled: bool) -> void:
	touch_controls_enabled = enabled
	_notify()

static func set_show_fps(value: bool) -> void:
	show_fps = value
	_notify()

static func set_mouse_sensitivity(value: float) -> void:
	mouse_sensitivity = clampf(value, 0.02, 1.5)
	_notify()

static func set_invert_look_y(value: bool) -> void:
	invert_look_y = value
	_notify()

static func set_fog_amount(value: float) -> void:
	fog_amount = clampf(value, 0.0, 2.5)
	_notify()

static func set_master_volume(value: float) -> void:
	master_volume = clampf(value, 0.0, 1.0)
	_apply_audio()
	_notify()

static func set_third_person(value: bool) -> void:
	third_person = value
	_notify()

static func is_mobile_device() -> bool:
	return OS.has_feature("mobile") or DisplayServer.is_touchscreen_available()

static func is_forward_plus() -> bool:
	return str(ProjectSettings.get_setting("rendering/renderer/rendering_method", "forward_plus")) == "forward_plus"


# --- listeners -------------------------------------------------------------

static func add_listener(cb: Callable) -> void:
	if not _listeners.has(cb):
		_listeners.append(cb)

static func has_listener(cb: Callable) -> bool:
	return _listeners.has(cb)

static func remove_listener(cb: Callable) -> void:
	_listeners.erase(cb)

static func _notify() -> void:
	save_settings()
	for cb in _listeners.duplicate():
		if cb.is_valid():
			cb.call()


# --- persistence -----------------------------------------------------------

static func save_settings() -> void:
	if _loading:
		return
	var cfg := ConfigFile.new()
	cfg.set_value("graphics", "quality", quality)
	cfg.set_value("graphics", "render_distance", render_distance)
	cfg.set_value("graphics", "fog_amount", fog_amount)
	cfg.set_value("graphics", "show_fps", show_fps)
	cfg.set_value("feel", "animations", animations_enabled)
	cfg.set_value("feel", "touch_controls", touch_controls_enabled)
	cfg.set_value("feel", "mouse_sensitivity", mouse_sensitivity)
	cfg.set_value("feel", "invert_look_y", invert_look_y)
	cfg.set_value("feel", "third_person", third_person)
	cfg.set_value("audio", "master_volume", master_volume)
	cfg.save(CONFIG_PATH)

static func load_settings() -> void:
	_loading = true
	var cfg := ConfigFile.new()
	if cfg.load(CONFIG_PATH) != OK:
		_loading = false
		return
	quality = int(cfg.get_value("graphics", "quality", quality))
	render_distance = float(cfg.get_value("graphics", "render_distance", render_distance))
	fog_amount = float(cfg.get_value("graphics", "fog_amount", fog_amount))
	show_fps = bool(cfg.get_value("graphics", "show_fps", show_fps))
	animations_enabled = bool(cfg.get_value("feel", "animations", animations_enabled))
	touch_controls_enabled = bool(cfg.get_value("feel", "touch_controls", touch_controls_enabled))
	mouse_sensitivity = float(cfg.get_value("feel", "mouse_sensitivity", mouse_sensitivity))
	invert_look_y = bool(cfg.get_value("feel", "invert_look_y", invert_look_y))
	third_person = bool(cfg.get_value("feel", "third_person", third_person))
	master_volume = float(cfg.get_value("audio", "master_volume", master_volume))
	quality = clampi(quality, 0, PRESETS.size() - 1)
	render_distance = clampf(render_distance, 50.0, 200.0)
	_loading = false

static func reset_to_defaults() -> void:
	quality = Quality.MEDIUM if is_mobile_device() else Quality.HIGH
	render_distance = 80.0 if is_mobile_device() else 100.0
	animations_enabled = true
	touch_controls_enabled = true
	show_fps = true
	mouse_sensitivity = 0.22
	invert_look_y = false
	fog_amount = 1.0
	master_volume = 0.9
	third_person = true
	_notify()

static func _apply_audio() -> void:
	var bus := AudioServer.get_bus_index("Master")
	if bus >= 0:
		AudioServer.set_bus_volume_db(bus, linear_to_db(maxf(master_volume, 0.0001)))
		AudioServer.set_bus_mute(bus, master_volume <= 0.001)


# --- input map (prefixed, so it cannot clash) ------------------------------

static func _ensure_input_actions() -> void:
	_add_action("forest_forward", [KEY_W, KEY_UP], JOY_AXIS_LEFT_Y, -1.0)
	_add_action("forest_back", [KEY_S, KEY_DOWN], JOY_AXIS_LEFT_Y, 1.0)
	_add_action("forest_left", [KEY_A, KEY_LEFT], JOY_AXIS_LEFT_X, -1.0)
	_add_action("forest_right", [KEY_D, KEY_RIGHT], JOY_AXIS_LEFT_X, 1.0)
	_add_action("forest_jump", [KEY_SPACE], -1, 0.0, [JOY_BUTTON_A])
	_add_action("forest_run", [KEY_SHIFT], -1, 0.0, [JOY_BUTTON_X, JOY_BUTTON_LEFT_STICK])
	_add_action("forest_menu", [KEY_ESCAPE], -1, 0.0, [JOY_BUTTON_START])
	_add_action("forest_view", [KEY_V], -1, 0.0, [JOY_BUTTON_Y])
	_add_action("forest_fullscreen", [KEY_F11], -1, 0.0, [])
	_add_action("forest_touch_toggle", [KEY_T], -1, 0.0, [])

static func _add_action(action: String, keys: Array, joy_axis: int, axis_value: float,
		buttons: Array = []) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action, 0.2)
	else:
		InputMap.action_erase_events(action)
	for k in keys:
		var ev := InputEventKey.new()
		ev.physical_keycode = k
		InputMap.action_add_event(action, ev)
	if joy_axis >= 0:
		var motion := InputEventJoypadMotion.new()
		motion.axis = joy_axis
		motion.axis_value = axis_value
		InputMap.action_add_event(action, motion)
	for b in buttons:
		var jb := InputEventJoypadButton.new()
		jb.button_index = b
		InputMap.action_add_event(action, jb)
