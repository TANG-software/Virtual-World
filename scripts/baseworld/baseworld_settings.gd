## BaseWorldSettings — options, quality presets and input map for World E.
##
## Owner: agent-world-base (World E). No autoload, no project.godot edit: this is a
## static class, so `BaseWorldSettings.quality` works from anywhere in this world and
## cannot collide with the settings of Worlds A..D.
##
## Call `BaseWorldSettings.bootstrap()` once when the world boots. Nodes that care about
## changes call `BaseWorldSettings.add_listener(self)` and implement
## `on_baseworld_settings(kind: String)` where kind is one of
## "quality", "animations", "touch", "options".
class_name BaseWorldSettings
extends RefCounted

enum Quality { LOW = 0, MEDIUM = 1, HIGH = 2, ULTRA = 3 }

const QUALITY_NAMES := ["Low", "Medium", "High", "Ultra"]
const CONFIG_PATH := "user://baseworld_settings.cfg"

## Rendering features per preset. The world reads this dictionary and applies the
## parts it owns (Environment, terrain density, vegetation density, water quality).
const PRESETS := {
	Quality.LOW: {
		"msaa": 0,
		"screen_space_aa": 0,
		"render_scale": 0.7,
		"shadow_size": 2048,
		"shadow_quality": 1,
		"shadow_distance": 80.0,
		"ssao": false,
		"ssil": false,
		"ssr": false,
		"volumetric_fog": false,
		"fog_quality": 0,
		"terrain_chunk_res": 24,
		"grass_density": 0.0,
		"tree_density": 0.35,
		"rock_density": 0.5,
		"flower_density": 0.0,
		"herb_density": 0.0,
		"shrub_density": 0.30,
		"reed_density": 0.45,
		"water_refraction": false,
		"water_detail": 0.35,
		"view_distance": 900.0,
		"render_distance": 60.0,
		"anisotropic": 1,
	},
	Quality.MEDIUM: {
		"msaa": 1,
		"screen_space_aa": 0,
		"render_scale": 0.85,
		"shadow_size": 2048,
		"shadow_quality": 2,
		"shadow_distance": 140.0,
		"ssao": false,
		"ssil": false,
		"ssr": false,
		"volumetric_fog": false,
		"fog_quality": 1,
		"terrain_chunk_res": 32,
		"grass_density": 0.35,
		"tree_density": 0.7,
		"rock_density": 0.8,
		"flower_density": 0.35,
		"herb_density": 0.30,
		"shrub_density": 0.60,
		"reed_density": 0.70,
		"water_refraction": false,
		"water_detail": 0.6,
		"view_distance": 1400.0,
		"render_distance": 80.0,
		"anisotropic": 2,
	},
	Quality.HIGH: {
		"msaa": 2,
		"screen_space_aa": 0,
		"render_scale": 1.0,
		"shadow_size": 4096,
		"shadow_quality": 3,
		"shadow_distance": 220.0,
		"ssao": true,
		"ssil": false,
		"ssr": false,
		"volumetric_fog": true,
		"fog_quality": 2,
		"terrain_chunk_res": 48,
		"grass_density": 0.8,
		"tree_density": 1.0,
		"rock_density": 1.0,
		"flower_density": 0.80,
		"herb_density": 0.80,
		"shrub_density": 1.00,
		"reed_density": 1.00,
		"water_refraction": true,
		"water_detail": 0.85,
		"view_distance": 2000.0,
		"render_distance": 100.0,
		"anisotropic": 3,
	},
	Quality.ULTRA: {
		"msaa": 2,
		"screen_space_aa": 0,
		"render_scale": 1.0,
		"shadow_size": 8192,
		"shadow_quality": 4,
		"shadow_distance": 320.0,
		"ssao": true,
		"ssil": true,
		"ssr": false,
		"volumetric_fog": true,
		"fog_quality": 3,
		"terrain_chunk_res": 64,
		"grass_density": 1.0,
		"tree_density": 1.0,
		"rock_density": 1.0,
		"flower_density": 1.00,
		"herb_density": 1.00,
		"shrub_density": 1.00,
		"reed_density": 1.00,
		"water_refraction": true,
		"water_detail": 1.0,
		"view_distance": 2600.0,
		"render_distance": 130.0,
		"anisotropic": 4,
	},
}

static var quality: int = Quality.HIGH
static var animations_enabled: bool = true
static var touch_controls_enabled: bool = true
static var render_scale_override: float = -1.0   # < 0 means "use the preset"
## How far the world is allowed to draw, in metres. The owner's rule: about 100 m,
## nothing beyond it. 0 means "use the preset".
static var render_distance_override: float = 0.0
static var camera_sensitivity: float = 1.0
static var field_of_view: float = 75.0
static var day_length_minutes: float = 12.0
static var invert_look_y: bool = false
static var show_fps: bool = true

static var _listeners: Array[Node] = []
static var _booted := false
static var _renderer_method: String = "forward_plus"


# ---------------------------------------------------------------- lifecycle

## Called once by the world root. Safe to call twice.
static func bootstrap() -> void:
	if _booted:
		return
	_booted = true
	_detect_platform()
	_register_input_actions()
	load_settings()
	if not FileAccess.file_exists(CONFIG_PATH) and is_mobile_platform():
		quality = Quality.MEDIUM
		touch_controls_enabled = true
	apply_quality()


static func add_listener(node: Node) -> void:
	if node != null and not _listeners.has(node):
		_listeners.append(node)


static func remove_listener(node: Node) -> void:
	_listeners.erase(node)


static func _notify(kind: String) -> void:
	for node in _listeners.duplicate():
		if is_instance_valid(node) and node.has_method("on_baseworld_settings"):
			node.on_baseworld_settings(kind)


# ---------------------------------------------------------------- platform facts

static func _detect_platform() -> void:
	# RenderingServer.get_current_rendering_method() cannot be called as a static
	# on Godot 4.3: it fails to parse. ProjectSettings carries the same value.
	_renderer_method = str(ProjectSettings.get_setting(
			"rendering/renderer/rendering_method", "forward_plus"))


## True on the Mobile / Compatibility renderer, which cannot do volumetric fog,
## SSAO, SSIL or screen space refraction.
static func is_low_feature_renderer() -> bool:
	return _renderer_method != "forward_plus"


static func renderer_name() -> String:
	return _renderer_method


static func is_mobile_platform() -> bool:
	return OS.has_feature("mobile") or OS.has_feature("android") or OS.has_feature("ios")


static func volumetric_fog_available() -> bool:
	return not is_low_feature_renderer()


# ---------------------------------------------------------------- presets / apply

static func get_preset() -> Dictionary:
	return PRESETS.get(quality, PRESETS[Quality.HIGH])


static func preset_value(key: String, fallback: Variant = 0.0) -> Variant:
	var p: Dictionary = get_preset()
	return p.get(key, fallback)


static func set_quality(value: int) -> void:
	value = clampi(value, Quality.LOW, Quality.ULTRA)
	if value == quality:
		return
	quality = value
	apply_quality()
	save_settings()
	_notify("quality")


static func set_animations_enabled(value: bool) -> void:
	if value == animations_enabled:
		return
	animations_enabled = value
	save_settings()
	_notify("animations")


static func set_touch_controls_enabled(value: bool) -> void:
	if value == touch_controls_enabled:
		return
	touch_controls_enabled = value
	save_settings()
	_notify("touch")


## Pushes the current preset into the renderer. Environment features (fog, SSAO, ...)
## are applied by the sky when it receives the "quality" notification.
static func apply_quality() -> void:
	var p: Dictionary = get_preset()
	var vp := _root_viewport()

	if vp != null:
		vp.msaa_3d = int(p["msaa"])
		vp.screen_space_aa = int(p["screen_space_aa"])
		vp.use_taa = false
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		vp.scaling_3d_scale = render_scale_override if render_scale_override > 0.0 else float(p["render_scale"])
		vp.mesh_lod_threshold = 2.0 if quality >= Quality.HIGH else 4.0

	RenderingServer.directional_shadow_atlas_set_size(int(p["shadow_size"]), true)
	RenderingServer.directional_soft_shadow_filter_set_quality(int(p["shadow_quality"]))
	RenderingServer.positional_soft_shadow_filter_set_quality(int(p["shadow_quality"]))


static func _root_viewport() -> Viewport:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return null
	return tree.root


static func set_render_scale(value: float) -> void:
	render_scale_override = clampf(value, 0.5, 1.0)
	apply_quality()
	_notify("options")
	save_settings()


## Draw distance in metres. Everything the world draws — terrain chunks, trees, grass,
## water, the camera far plane — is clipped to this, and the fog is tuned so the edge is
## invisible instead of a hard cut.
static func render_distance() -> float:
	if render_distance_override > 0.0:
		return render_distance_override
	return float(preset_value("render_distance", 100.0))


static func set_render_distance(value: float) -> void:
	render_distance_override = clampf(value, 40.0, 260.0)
	apply_quality()
	save_settings()
	_notify("quality")


static func effective_render_scale() -> float:
	if render_scale_override > 0.0:
		return render_scale_override
	return float(preset_value("render_scale", 1.0))


static func set_camera_sensitivity(value: float) -> void:
	camera_sensitivity = clampf(value, 0.2, 3.0)
	_notify("options")
	save_settings()


static func set_field_of_view(value: float) -> void:
	field_of_view = clampf(value, 55.0, 105.0)
	_notify("options")
	save_settings()


static func set_day_length(minutes: float) -> void:
	day_length_minutes = clampf(minutes, 1.0, 120.0)
	_notify("options")
	save_settings()


static func set_show_fps(value: bool) -> void:
	show_fps = value
	_notify("options")
	save_settings()


static func set_invert_look_y(value: bool) -> void:
	invert_look_y = value
	_notify("options")
	save_settings()


# ---------------------------------------------------------------- persistence

static func save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("video", "quality", quality)
	cfg.set_value("video", "render_scale", render_scale_override)
	cfg.set_value("video", "render_distance", render_distance_override)
	cfg.set_value("video", "fov", field_of_view)
	cfg.set_value("video", "show_fps", show_fps)
	cfg.set_value("gameplay", "animations", animations_enabled)
	cfg.set_value("gameplay", "touch_controls", touch_controls_enabled)
	cfg.set_value("gameplay", "sensitivity", camera_sensitivity)
	cfg.set_value("gameplay", "invert_look_y", invert_look_y)
	cfg.set_value("world", "day_length", day_length_minutes)
	cfg.save(CONFIG_PATH)


static func load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(CONFIG_PATH) != OK:
		return
	quality = int(cfg.get_value("video", "quality", quality))
	render_scale_override = float(cfg.get_value("video", "render_scale", render_scale_override))
	render_distance_override = float(cfg.get_value("video", "render_distance", render_distance_override))
	field_of_view = float(cfg.get_value("video", "fov", field_of_view))
	show_fps = bool(cfg.get_value("video", "show_fps", show_fps))
	animations_enabled = bool(cfg.get_value("gameplay", "animations", animations_enabled))
	touch_controls_enabled = bool(cfg.get_value("gameplay", "touch_controls", touch_controls_enabled))
	camera_sensitivity = float(cfg.get_value("gameplay", "sensitivity", camera_sensitivity))
	invert_look_y = bool(cfg.get_value("gameplay", "invert_look_y", invert_look_y))
	day_length_minutes = float(cfg.get_value("world", "day_length", day_length_minutes))


static func reset_to_defaults() -> void:
	quality = Quality.HIGH if not is_mobile_platform() else Quality.MEDIUM
	render_scale_override = -1.0
	render_distance_override = 0.0
	field_of_view = 75.0
	camera_sensitivity = 1.0
	invert_look_y = false
	show_fps = true
	animations_enabled = true
	touch_controls_enabled = is_mobile_platform()
	day_length_minutes = 12.0
	apply_quality()
	save_settings()
	_notify("quality")
	_notify("animations")
	_notify("touch")
	_notify("options")


# ---------------------------------------------------------------- input map

## Registers the actions this world uses. Every name is prefixed so nothing here can
## shadow or disturb the input maps of the other worlds in this repository.
static func _register_input_actions() -> void:
	_action("baseworld_move_forward", [_key(KEY_W), _key(KEY_UP), _pad_axis(JOY_AXIS_LEFT_Y, -1.0)])
	_action("baseworld_move_back", [_key(KEY_S), _key(KEY_DOWN), _pad_axis(JOY_AXIS_LEFT_Y, 1.0)])
	_action("baseworld_move_left", [_key(KEY_A), _key(KEY_LEFT), _pad_axis(JOY_AXIS_LEFT_X, -1.0)])
	_action("baseworld_move_right", [_key(KEY_D), _key(KEY_RIGHT), _pad_axis(JOY_AXIS_LEFT_X, 1.0)])
	_action("baseworld_jump", [_key(KEY_SPACE), _button(JOY_BUTTON_A)])
	_action("baseworld_sprint", [_key(KEY_SHIFT), _button(JOY_BUTTON_LEFT_STICK)])
	_action("baseworld_crouch", [_key(KEY_CTRL), _button(JOY_BUTTON_B)])
	_action("baseworld_toggle_fly", [_key(KEY_F), _button(JOY_BUTTON_Y)])
	_action("baseworld_toggle_menu", [_key(KEY_ESCAPE), _button(JOY_BUTTON_START)])
	_action("baseworld_toggle_touch_ui", [_key(KEY_T)])


static func _action(name: String, events: Array) -> void:
	if not InputMap.has_action(name):
		InputMap.add_action(name, 0.25)
	for ev in events:
		InputMap.action_add_event(name, ev)


static func _key(code: Key) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.physical_keycode = code
	return ev


static func _button(index: JoyButton) -> InputEventJoypadButton:
	var ev := InputEventJoypadButton.new()
	ev.button_index = index
	return ev


static func _pad_axis(axis: JoyAxis, value: float) -> InputEventJoypadMotion:
	var ev := InputEventJoypadMotion.new()
	ev.axis = axis
	ev.axis_value = value
	return ev
