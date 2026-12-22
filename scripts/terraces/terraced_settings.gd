class_name TS
extends RefCounted
## Settings for **World C — Terraces** (`scenes/terraced_world.tscn`).
##
## Deliberately self-contained and static: World C does not use the `GameSettings`
## autoload, so this world can be opened, changed or deleted without touching
## World A or World B. Every value lives here, the four quality presets live
## here, and persistence goes to its own file (`user://terraced_world.cfg`).
##
## Listeners replace signals (a static class cannot own a signal): call
## `TS.add_listener(callable)` once and your callable is invoked after every
## change. `terraced_world.gd` calls `TS.init()` once at startup to build the
## InputMap and load the saved values.

enum Quality { LOW, MEDIUM, HIGH, ULTRA }

const QUALITY_LABELS: Array[String] = ["Low", "Medium", "High", "Ultra"]
const CONFIG_PATH := "user://terraced_world.cfg"

## One dictionary per quality level, read through `TS.get_preset()`.
const PRESETS: Array[Dictionary] = [
	{ # LOW — older phones, integrated GPUs
		"view_distance": 700.0,
		"collision_distance": 150.0,
		"scatter_distance": 110.0,
		"grass_per_chunk": 450,
		"trees_per_chunk": 20,
		"rocks_per_chunk": 24,
		"logs_per_chunk": 0,
		"shrubs_per_chunk": 10,
		"herbs_per_chunk": 12,
		"flowers_per_chunk": 110,
		"reeds_per_chunk": 60,
		"lilies_per_chunk": 8,
		"lod_offset": 1,
		"shadow_size": 1024,
		"shadow_distance": 120.0,
		"shadow_softness": 1,
		"volumetric_fog": false,
		"volumetric_length": 90.0,
		"ssao": false,
		"ssil": false,
		"sdfgi": false,
		"glow": true,
		"msaa": 0,
		"clouds": false,
		"fog_density_scale": 1.35,
	},
	{ # MEDIUM — mainstream phones, laptops
		"view_distance": 1000.0,
		"collision_distance": 210.0,
		"scatter_distance": 175.0,
		"grass_per_chunk": 1000,
		"trees_per_chunk": 40,
		"rocks_per_chunk": 36,
		"logs_per_chunk": 1,
		"shrubs_per_chunk": 18,
		"herbs_per_chunk": 26,
		"flowers_per_chunk": 260,
		"reeds_per_chunk": 110,
		"lilies_per_chunk": 14,
		"lod_offset": 1,
		"shadow_size": 2048,
		"shadow_distance": 180.0,
		"shadow_softness": 2,
		"volumetric_fog": true,
		"volumetric_length": 150.0,
		"ssao": false,
		"ssil": false,
		"sdfgi": false,
		"glow": true,
		"msaa": 0,
		"clouds": true,
		"fog_density_scale": 1.0,
	},
	{ # HIGH — the intended look
		"view_distance": 1500.0,
		"collision_distance": 300.0,
		"scatter_distance": 265.0,
		"grass_per_chunk": 1900,
		"trees_per_chunk": 64,
		"rocks_per_chunk": 52,
		"logs_per_chunk": 2,
		"shrubs_per_chunk": 30,
		"herbs_per_chunk": 42,
		"flowers_per_chunk": 520,
		"reeds_per_chunk": 180,
		"lilies_per_chunk": 24,
		"lod_offset": 0,
		"shadow_size": 4096,
		"shadow_distance": 280.0,
		"shadow_softness": 3,
		"volumetric_fog": true,
		"volumetric_length": 260.0,
		"ssao": true,
		"ssil": false,
		"sdfgi": false,
		"glow": true,
		"msaa": 2,
		"clouds": true,
		"fog_density_scale": 1.0,
	},
	{ # ULTRA — desktop showcase
		"view_distance": 2200.0,
		"collision_distance": 400.0,
		"scatter_distance": 380.0,
		"grass_per_chunk": 3000,
		"trees_per_chunk": 84,
		"rocks_per_chunk": 70,
		"logs_per_chunk": 3,
		"shrubs_per_chunk": 42,
		"herbs_per_chunk": 58,
		"flowers_per_chunk": 800,
		"reeds_per_chunk": 240,
		"lilies_per_chunk": 34,
		"lod_offset": 0,
		"shadow_size": 4096,
		"shadow_distance": 420.0,
		"shadow_softness": 4,
		"volumetric_fog": true,
		"volumetric_length": 380.0,
		"ssao": true,
		"ssil": true,
		"sdfgi": true,
		"glow": true,
		"msaa": 4,
		"clouds": true,
		"fog_density_scale": 1.0,
	},
]

# --- user options -----------------------------------------------------------
static var quality: int = Quality.HIGH
static var animations_enabled: bool = true
static var touch_controls_enabled: bool = true
static var show_fps: bool = true
static var mouse_sensitivity: float = 0.22
static var invert_look_y: bool = false
static var fog_amount: float = 1.0
static var day_cycle_speed: float = 1.0
static var master_volume: float = 0.9
static var ambience_enabled: bool = true
static var third_person: bool = true

static var _listeners: Array[Callable] = []
static var _booted := false
static var _loading := false


## Call once, from the world root, before anything reads a setting.
static func init() -> void:
	if _booted:
		return
	_booted = true
	_ensure_input_actions()
	if not FileAccess.file_exists(CONFIG_PATH) and is_mobile_device():
		quality = Quality.MEDIUM
	load_settings()
	_apply_audio()


# --- public API -------------------------------------------------------------

static func get_preset() -> Dictionary:
	return PRESETS[clampi(quality, 0, PRESETS.size() - 1)]

static func quality_label() -> String:
	return QUALITY_LABELS[clampi(quality, 0, QUALITY_LABELS.size() - 1)]

static func set_quality(value: int) -> void:
	quality = clampi(value, 0, PRESETS.size() - 1)
	_notify()

static func set_animations(enabled: bool) -> void:
	animations_enabled = enabled
	_notify()

static func set_touch_controls(enabled: bool) -> void:
	touch_controls_enabled = enabled
	_notify()

static func set_fog_amount(value: float) -> void:
	fog_amount = clampf(value, 0.0, 2.5)
	_notify()

static func set_mouse_sensitivity(value: float) -> void:
	mouse_sensitivity = clampf(value, 0.02, 1.5)
	_notify()

static func set_invert_look_y(value: bool) -> void:
	invert_look_y = value
	_notify()

static func set_show_fps(value: bool) -> void:
	show_fps = value
	_notify()

static func set_day_cycle_speed(value: float) -> void:
	day_cycle_speed = clampf(value, 0.0, 20.0)
	_notify()

static func set_ambience(enabled: bool) -> void:
	ambience_enabled = enabled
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
	# ProjectSettings rather than RenderingServer.get_current_rendering_method():
	# the latter is not callable as a static on Godot 4.3 (see COORDINATION.md).
	return str(ProjectSettings.get_setting("rendering/renderer/rendering_method", "forward_plus")) == "forward_plus"


# --- listeners (stand-in for a signal) --------------------------------------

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


# --- persistence ------------------------------------------------------------

static func save_settings() -> void:
	if _loading:
		return
	var cfg := ConfigFile.new()
	cfg.set_value("graphics", "quality", quality)
	cfg.set_value("graphics", "fog_amount", fog_amount)
	cfg.set_value("graphics", "show_fps", show_fps)
	cfg.set_value("feel", "animations", animations_enabled)
	cfg.set_value("feel", "touch_controls", touch_controls_enabled)
	cfg.set_value("feel", "mouse_sensitivity", mouse_sensitivity)
	cfg.set_value("feel", "invert_look_y", invert_look_y)
	cfg.set_value("feel", "third_person", third_person)
	cfg.set_value("world", "day_cycle_speed", day_cycle_speed)
	cfg.set_value("audio", "master_volume", master_volume)
	cfg.set_value("audio", "ambience", ambience_enabled)
	cfg.save(CONFIG_PATH)

static func load_settings() -> void:
	_loading = true
	var cfg := ConfigFile.new()
	if cfg.load(CONFIG_PATH) != OK:
		_loading = false
		return
	quality = int(cfg.get_value("graphics", "quality", quality))
	fog_amount = float(cfg.get_value("graphics", "fog_amount", fog_amount))
	show_fps = bool(cfg.get_value("graphics", "show_fps", show_fps))
	animations_enabled = bool(cfg.get_value("feel", "animations", animations_enabled))
	touch_controls_enabled = bool(cfg.get_value("feel", "touch_controls", touch_controls_enabled))
	mouse_sensitivity = float(cfg.get_value("feel", "mouse_sensitivity", mouse_sensitivity))
	invert_look_y = bool(cfg.get_value("feel", "invert_look_y", invert_look_y))
	third_person = bool(cfg.get_value("feel", "third_person", third_person))
	day_cycle_speed = float(cfg.get_value("world", "day_cycle_speed", day_cycle_speed))
	master_volume = float(cfg.get_value("audio", "master_volume", master_volume))
	ambience_enabled = bool(cfg.get_value("audio", "ambience", ambience_enabled))
	quality = clampi(quality, 0, PRESETS.size() - 1)
	_loading = false

static func reset_to_defaults() -> void:
	quality = Quality.MEDIUM if is_mobile_device() else Quality.HIGH
	animations_enabled = true
	touch_controls_enabled = true
	show_fps = true
	mouse_sensitivity = 0.22
	invert_look_y = false
	fog_amount = 1.0
	day_cycle_speed = 1.0
	master_volume = 0.9
	ambience_enabled = true
	third_person = true
	_notify()

static func _apply_audio() -> void:
	var bus := AudioServer.get_bus_index("Master")
	if bus >= 0:
		AudioServer.set_bus_volume_db(bus, linear_to_db(maxf(master_volume, 0.0001)))
		AudioServer.set_bus_mute(bus, master_volume <= 0.001)


# --- input map --------------------------------------------------------------
# Built at runtime under World C's own action names (prefixed `terraced_`) so it
# can never clash with the actions World A or World B register.

static func _ensure_input_actions() -> void:
	_add_action("terraced_forward", [KEY_W, KEY_UP], JOY_AXIS_LEFT_Y, -1.0)
	_add_action("terraced_back", [KEY_S, KEY_DOWN], JOY_AXIS_LEFT_Y, 1.0)
	_add_action("terraced_left", [KEY_A, KEY_LEFT], JOY_AXIS_LEFT_X, -1.0)
	_add_action("terraced_right", [KEY_D, KEY_RIGHT], JOY_AXIS_LEFT_X, 1.0)
	_add_action("terraced_jump", [KEY_SPACE], -1, 0.0, [JOY_BUTTON_A])
	_add_action("terraced_sprint", [KEY_SHIFT], -1, 0.0, [JOY_BUTTON_X, JOY_BUTTON_LEFT_STICK])
	_add_action("terraced_menu", [KEY_ESCAPE], -1, 0.0, [JOY_BUTTON_START])
	_add_action("terraced_view", [KEY_V], -1, 0.0, [JOY_BUTTON_Y])
	_add_action("terraced_fullscreen", [KEY_F11], -1, 0.0, [])
	_add_action("terraced_touch_toggle", [KEY_T], -1, 0.0, [])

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
