extends Node
## GameSettings — autoload singleton.
##
## Single source of truth for every user option: graphics quality, animation
## switches and on-screen (touch) controls. Any system that cares listens to
## [signal settings_changed] and re-applies itself, so options take effect live
## without a restart.
##
## Saved to user://settings.cfg.

signal settings_changed(section: String)
signal quality_changed()

enum Quality { LOW = 0, MEDIUM = 1, HIGH = 2, ULTRA = 3 }

const CONFIG_PATH := "user://settings.cfg"
const QUALITY_NAMES := ["Low", "Medium", "High", "Ultra"]

## Each preset is a full description of what the renderer should do.
## Terrain resolution / chunk radius / tree density are read by TerrainWorld.
const PRESETS := {
	Quality.LOW: {
		"render_scale": 0.65,
		"shadows": false,
		"volumetric_fog": false,
		"ssao": false,
		"glow": false,
		"clouds": false,
		"msaa": 0,
		"shadow_size": 1024,
		"sky_realtime": false,
		"view_distance": 0.55,
		"terrain_resolution": 33,
		"chunk_radius": 2,
		"render_distance": 70,
		"tree_density": 0.30,
		"grass_density": 0.60,
		"water_detail": 0.0,
	},
	Quality.MEDIUM: {
		"render_scale": 0.80,
		"shadows": true,
		"volumetric_fog": false,
		"ssao": false,
		"glow": true,
		"clouds": true,
		"msaa": 0,
		"shadow_size": 2048,
		"sky_realtime": false,
		"view_distance": 0.75,
		"terrain_resolution": 49,
		"chunk_radius": 3,
		"render_distance": 90,
		"tree_density": 0.60,
		"grass_density": 0.85,
		"water_detail": 0.5,
	},
	Quality.HIGH: {
		"render_scale": 1.0,
		"shadows": true,
		"volumetric_fog": true,
		"ssao": true,
		"glow": true,
		"clouds": true,
		"msaa": 1,
		"shadow_size": 4096,
		"sky_realtime": true,
		"view_distance": 1.0,
		"terrain_resolution": 65,
		"chunk_radius": 4,
		"render_distance": 100,
		"tree_density": 1.0,
		"grass_density": 1.05,
		"water_detail": 1.0,
	},
	Quality.ULTRA: {
		"render_scale": 1.0,
		"shadows": true,
		"volumetric_fog": true,
		"ssao": true,
		"glow": true,
		"clouds": true,
		"msaa": 2,
		"shadow_size": 8192,
		"sky_realtime": true,
		"view_distance": 1.35,
		"terrain_resolution": 81,
		"chunk_radius": 5,
		"render_distance": 140,
		"tree_density": 1.35,
		"grass_density": 1.35,
		"water_detail": 1.0,
	},
}

# ── Graphics ────────────────────────────────────────────────────────────────
var quality: int = Quality.HIGH
var render_scale := 1.0
var shadows := true
var volumetric_fog := true
var ssao := true
var glow := true
var clouds := true
var msaa := 1
var shadow_size := 4096
var sky_realtime := true
var view_distance := 1.0
var terrain_resolution := 65
var chunk_radius := 4
## Render budget in metres: nothing past this is drawn (fog closes before it).
var render_distance := 100
var tree_density := 1.0
var grass_density := 1.0
var water_detail := 1.0
var fog_density := 1.0
var world_seed := 20241222

# ── Animation ───────────────────────────────────────────────────────────────
var animations_enabled := true
var animation_speed := 1.0
var day_cycle := true
var day_length := 300.0
var time_of_day := 9.0  # hours, 0..24

# ── Controls ────────────────────────────────────────────────────────────────
var touch_controls := true
var look_sensitivity := 1.0
var invert_look := false
var third_person := true

var _loaded := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_register_input_actions()
	touch_controls = is_touch_device()
	quality = Quality.MEDIUM if is_touch_device() else Quality.HIGH
	load_settings()
	_apply_preset(quality)
	call_deferred("_apply_viewport_settings")


# ── Platform ────────────────────────────────────────────────────────────────

func is_touch_device() -> bool:
	if OS.has_feature("mobile") or OS.has_feature("android") or OS.has_feature("ios"):
		return true
	return DisplayServer.is_touchscreen_available()


func is_forward_plus() -> bool:
	return str(ProjectSettings.get_setting(
			"rendering/renderer/rendering_method", "forward_plus")) == "forward_plus"


func quality_name() -> String:
	return QUALITY_NAMES[clampi(quality, 0, 3)]


# ── Applying settings ───────────────────────────────────────────────────────

func set_quality(value: int, save := true) -> void:
	quality = clampi(value, 0, 3)
	_apply_preset(quality)
	_apply_viewport_settings()
	quality_changed.emit()
	settings_changed.emit("graphics")
	if save:
		save_settings()


func _apply_preset(q: int) -> void:
	var p: Dictionary = PRESETS[q]
	render_scale = p["render_scale"]
	shadows = p["shadows"]
	volumetric_fog = p["volumetric_fog"] and is_forward_plus()
	ssao = p["ssao"] and is_forward_plus()
	glow = p["glow"]
	clouds = p["clouds"]
	msaa = p["msaa"]
	shadow_size = p["shadow_size"]
	sky_realtime = p["sky_realtime"]
	view_distance = p["view_distance"]
	terrain_resolution = p["terrain_resolution"]
	chunk_radius = p["chunk_radius"]
	render_distance = int(p["render_distance"])
	tree_density = p["tree_density"]
	grass_density = p["grass_density"]
	water_detail = p["water_detail"]


## Public hook used by the settings UI after changing render scale / MSAA.
func apply_viewport() -> void:
	_apply_viewport_settings()


## Viewport-level renderer knobs (resolution scale, MSAA, FXAA).
func _apply_viewport_settings() -> void:
	var vp := get_viewport()
	if vp == null:
		return
	vp.scaling_3d_scale = clampf(render_scale, 0.4, 2.0)
	vp.msaa_3d = msaa as Viewport.MSAA
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if render_scale < 0.85 else Viewport.SCREEN_SPACE_AA_DISABLED
	RenderingServer.directional_shadow_atlas_set_size(shadow_size, true)


func set_animations_enabled(value: bool) -> void:
	animations_enabled = value
	settings_changed.emit("animation")
	save_settings()


func set_animation_speed(value: float) -> void:
	animation_speed = clampf(value, 0.0, 3.0)
	settings_changed.emit("animation")
	save_settings()


func set_touch_controls(value: bool) -> void:
	touch_controls = value
	settings_changed.emit("controls")
	save_settings()


## Render budget in metres. 60 = phone battery saver, 200 = desktop.
func set_render_distance(value: int) -> void:
	render_distance = clampi(value, 60, 220)
	settings_changed.emit("graphics")
	save_settings()


## Grass and ground-cover density multiplier (0 = off, 1.5 = lush).
func set_grass_density(value: float) -> void:
	grass_density = clampf(value, 0.0, 1.5)
	settings_changed.emit("graphics")
	save_settings()


func set_fog_density(value: float) -> void:
	fog_density = clampf(value, 0.0, 2.5)
	settings_changed.emit("environment")
	save_settings()


## Global animation clock multiplier used by shaders and the day cycle.
func anim_factor() -> float:
	return animation_speed if animations_enabled else 0.0


# ── Persistence ─────────────────────────────────────────────────────────────

func save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("graphics", "quality", quality)
	cfg.set_value("graphics", "render_scale", render_scale)
	cfg.set_value("graphics", "view_distance", view_distance)
	cfg.set_value("graphics", "fog_density", fog_density)
	cfg.set_value("graphics", "world_seed", world_seed)
	cfg.set_value("graphics", "grass_density", grass_density)
	cfg.set_value("graphics", "render_distance", render_distance)
	cfg.set_value("graphics", "volumetric_fog", volumetric_fog)
	cfg.set_value("graphics", "shadows", shadows)
	cfg.set_value("graphics", "ssao", ssao)
	cfg.set_value("graphics", "glow", glow)
	cfg.set_value("graphics", "clouds", clouds)
	cfg.set_value("graphics", "msaa", msaa)
	cfg.set_value("animation", "enabled", animations_enabled)
	cfg.set_value("animation", "speed", animation_speed)
	cfg.set_value("animation", "day_cycle", day_cycle)
	cfg.set_value("animation", "day_length", day_length)
	cfg.set_value("animation", "time_of_day", time_of_day)
	cfg.set_value("controls", "touch_controls", touch_controls)
	cfg.set_value("controls", "look_sensitivity", look_sensitivity)
	cfg.set_value("controls", "invert_look", invert_look)
	cfg.set_value("controls", "third_person", third_person)
	cfg.save(CONFIG_PATH)


func load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(CONFIG_PATH) != OK:
		return
	_loaded = true
	quality = int(cfg.get_value("graphics", "quality", quality))
	fog_density = float(cfg.get_value("graphics", "fog_density", fog_density))
	world_seed = int(cfg.get_value("graphics", "world_seed", world_seed))
	grass_density = float(cfg.get_value("graphics", "grass_density", grass_density))
	render_distance = int(cfg.get_value("graphics", "render_distance", render_distance))
	animations_enabled = bool(cfg.get_value("animation", "enabled", animations_enabled))
	animation_speed = float(cfg.get_value("animation", "speed", animation_speed))
	day_cycle = bool(cfg.get_value("animation", "day_cycle", day_cycle))
	day_length = float(cfg.get_value("animation", "day_length", day_length))
	time_of_day = float(cfg.get_value("animation", "time_of_day", time_of_day))
	touch_controls = bool(cfg.get_value("controls", "touch_controls", touch_controls))
	look_sensitivity = float(cfg.get_value("controls", "look_sensitivity", look_sensitivity))
	invert_look = bool(cfg.get_value("controls", "invert_look", invert_look))
	third_person = bool(cfg.get_value("controls", "third_person", third_person))
	# Per-knob overrides win over the preset, so a user's fine tuning survives.
	if cfg.has_section_key("graphics", "render_scale"):
		render_scale = float(cfg.get_value("graphics", "render_scale", render_scale))
	if cfg.has_section_key("graphics", "view_distance"):
		view_distance = float(cfg.get_value("graphics", "view_distance", view_distance))
	if cfg.has_section_key("graphics", "volumetric_fog"):
		volumetric_fog = bool(cfg.get_value("graphics", "volumetric_fog", volumetric_fog)) and is_forward_plus()
	if cfg.has_section_key("graphics", "shadows"):
		shadows = bool(cfg.get_value("graphics", "shadows", shadows))
	if cfg.has_section_key("graphics", "ssao"):
		ssao = bool(cfg.get_value("graphics", "ssao", ssao)) and is_forward_plus()
	if cfg.has_section_key("graphics", "glow"):
		glow = bool(cfg.get_value("graphics", "glow", glow))
	if cfg.has_section_key("graphics", "clouds"):
		clouds = bool(cfg.get_value("graphics", "clouds", clouds))
	if cfg.has_section_key("graphics", "msaa"):
		msaa = int(cfg.get_value("graphics", "msaa", msaa))
	_apply_preset(quality)
	# Re-apply the user's overrides on top of the preset.
	if cfg.has_section_key("graphics", "render_scale"):
		render_scale = float(cfg.get_value("graphics", "render_scale", render_scale))
	if cfg.has_section_key("graphics", "view_distance"):
		view_distance = float(cfg.get_value("graphics", "view_distance", view_distance))


func reset_to_defaults() -> void:
	quality = Quality.MEDIUM if is_touch_device() else Quality.HIGH
	_apply_preset(quality)
	fog_density = 1.0
	animations_enabled = true
	animation_speed = 1.0
	day_cycle = true
	day_length = 300.0
	time_of_day = 9.0
	touch_controls = is_touch_device()
	look_sensitivity = 1.0
	invert_look = false
	third_person = true
	_apply_viewport_settings()
	quality_changed.emit()
	settings_changed.emit("all")
	save_settings()


# ── Input map (built at runtime so the project has no fragile input section) ─

func _register_input_actions() -> void:
	_add_action("move_forward", [KEY_W, KEY_UP])
	_add_action("move_back", [KEY_S, KEY_DOWN])
	_add_action("move_left", [KEY_A, KEY_LEFT])
	_add_action("move_right", [KEY_D, KEY_RIGHT])
	_add_action("jump", [KEY_SPACE])
	_add_action("sprint", [KEY_SHIFT])
	_add_action("crouch", [KEY_CTRL])
	_add_action("toggle_camera", [KEY_V])
	_add_action("toggle_fly", [KEY_F])
	_add_action("toggle_settings", [KEY_ESCAPE, KEY_P])
	_add_action("toggle_fullscreen", [KEY_F11])
	_add_action("toggle_hud", [KEY_F1])


func _add_action(action: StringName, keys: Array) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action)
	for k in keys:
		var ev := InputEventKey.new()
		ev.physical_keycode = k
		InputMap.action_add_event(action, ev)
