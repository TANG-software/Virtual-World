extends Node3D
class_name GameShell
##
## PILLAR 4 of 4 — VIRTUAL WORLD
## -----------------------------------------------------------------------------
## The shell that turns four systems into a playable game.
##
## Responsibilities
##   * builds the world in the correct order (terrain -> hydrology -> atmosphere
##     -> props -> player -> streaming) so nothing samples a half-built surface
##   * owns the SETTINGS MODEL: quality preset, graphics toggles, animation
##     toggles, control toggles. Persisted to user://virtual_world.cfg.
##   * owns the ON-SCREEN CONTROLS for mobile: virtual joystick, drag-to-look,
##     jump / sprint / crouch buttons - all toggleable from settings.
##   * owns the HUD and the settings panel (built entirely in code, so there are
##     no fragile .tscn files to break when another agent edits the project).
##
## QUALITY MODEL
##   Tier 0 Low     - no volumetric fog, no shadows, 0.72 render scale, sparse props
##   Tier 1 Medium  - depth fog + mist, 2-split shadows, 0.85 render scale
##   Tier 2 High    - volumetric height fog, SSAO, 4-split shadows, full props
##   Tier 3 Ultra   - + SSIL, 4x MSAA, longer draw distance, denser props
## -----------------------------------------------------------------------------

const SETTINGS_PATH := "user://virtual_world.cfg"
const DEFAULT_SEED := 20261222

## Preset table. Index == preset id. Index 4 is "Custom" and is not listed here.
const PRESETS := [
	{"name": "Low", "tier": 0, "view": 70.0, "lod": 0.55, "msaa": 0,
		"render": 0.72, "fog": 0.90, "grass": 0.40},
	{"name": "Medium", "tier": 1, "view": 85.0, "lod": 0.78, "msaa": 0,
		"render": 0.85, "fog": 0.95, "grass": 0.70},
	{"name": "High", "tier": 2, "view": 100.0, "lod": 1.00, "msaa": 1,
		"render": 1.00, "fog": 1.00, "grass": 1.00},
	{"name": "Ultra", "tier": 3, "view": 100.0, "lod": 1.25, "msaa": 2,
		"render": 1.00, "fog": 1.05, "grass": 1.20},
]
const PRESET_CUSTOM := 4

# --- world --------------------------------------------------------------------
var terrain: TerrainSystem
var hydrology: HydrologySystem
var atmosphere: AtmosphereSystem
var flora: FloraSystem
var props: PropScatterer
var player: PillarPlayer
var world_seed: int = DEFAULT_SEED

# --- settings -----------------------------------------------------------------
var settings: Dictionary = {
	"preset": 2,
	"quality_tier": 2,
	"view_distance": 100.0,
	"lod_bias": 1.0,
	"msaa": 1,
	"render_scale": 1.0,
	"fog_density": 1.0,
	"grass_density": 1.0,
	"shadows": true,
	"touch_controls": true,
	"touch_opacity": 0.55,
	"animations": true,
	"day_cycle": true,
	"wind": true,
	"water_flow": true,
	"head_bob": true,
	"look_sensitivity": 1.0,
	"invert_y": false,
	"show_fps": true,
}

# --- ui -----------------------------------------------------------------------
var _ui: CanvasLayer
var _hud: Control
var _touch_layer: Control
var _look_area: Control
var _joystick
var _jump_button: Button
var _sprint_button: Button
var _crouch_button: Button
var _gear_button: Button
var _info_label: Label
var _panel: PanelContainer
var _panel_open: bool = false
var _hint_label: Label
var _hint_timer: float = 8.0
var _info_timer: float = 0.0
var _is_touch_device: bool = false


# =============================================================================
# LIFECYCLE
# =============================================================================
func _ready() -> void:
	randomize()
	_is_touch_device = _detect_touch()
	_load_settings()
	_build_world()
	_build_ui()
	_apply_all_settings()
	print("[VirtualWorld] ready | seed=%d | touch=%s | render=%s" % [
		world_seed, str(_is_touch_device), str(atmosphere.get_stats())])


func _process(delta: float) -> void:
	if player == null:
		return
	player.check_bounds()

	if atmosphere != null:
		atmosphere.follow(player.global_position)

	# Props and flora are stable per location, so these are cheap distance tests
	# on most frames; the actual work is spread over many frames by each system.
	if props != null:
		props.scatter(player.global_position)
	if flora != null:
		flora.populate(player.global_position)

	_info_timer -= delta
	if _info_timer <= 0.0:
		_info_timer = 0.35
		_update_info()

	if _hint_timer > 0.0:
		_hint_timer -= delta
		if _hint_timer <= 0.0 and _hint_label != null:
			_hint_label.modulate.a = 0.0


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		if _panel_open:
			_close_panel()
		else:
			_open_panel()
		get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.pressed and not event.echo:
		var key := (event as InputEventKey).keycode
		if key == KEY_ESCAPE:
			pass
		elif key == KEY_F1:
			_toggle_touch_controls()
		elif key == KEY_F2:
			_open_panel()


# =============================================================================
# WORLD
# =============================================================================
func _build_world() -> void:
	# --- 1. Terrain: noise stack first, meshes stream later -------------------
	terrain = TerrainSystem.new()
	terrain.name = "Terrain"
	terrain.world_seed = world_seed
	add_child(terrain)
	terrain.setup(world_seed)

	var terrain_mat := ShaderMaterial.new()
	var terrain_shader: Shader = load("res://shaders/pillar_terrain.gdshader")
	if terrain_shader != null:
		terrain_mat.shader = terrain_shader
		terrain_mat.set_shader_parameter("water_level", terrain.sea_level)
		terrain_mat.set_shader_parameter("snow_start", 168.0)
		terrain_mat.set_shader_parameter("tree_line", 132.0)
	terrain.set_material(terrain_mat)

	# --- 2. Hydrology: trace rivers on the uncarved surface, then carve ------
	hydrology = HydrologySystem.new()
	hydrology.name = "Hydrology"
	add_child(hydrology)
	hydrology.generate(terrain)

	# --- 3. Atmosphere: sky, sun, fog, mist ---------------------------------
	atmosphere = AtmosphereSystem.new()
	atmosphere.name = "Atmosphere"
	add_child(atmosphere)
	atmosphere.setup(null, null, terrain)

	# --- 4. Flora: trees, shrubs, herbs, flowers, grass, reeds, lily pads ----
	#        This is the living layer. PropScatterer keeps only the rocks, so
	#        vegetation is authored in one place instead of two.
	flora = FloraSystem.new()
	flora.name = "Flora"
	add_child(flora)
	flora.setup(terrain, atmosphere, hydrology)

	# --- 5. Props (rocks only; vegetation belongs to the flora layer) -------
	props = PropScatterer.new()
	props.name = "Props"
	props.tree_count = 0
	props.grass_count = 0
	# Rocks live inside the same 100 m bubble as everything else.
	props.scatter_radius = 115.0
	props.grass_radius = 60.0
	props.refresh_distance = 55.0
	add_child(props)
	props.setup(terrain, atmosphere)

	# --- 6. Player, placed on dry flat ground -------------------------------
	var spawn := terrain.find_spawn_point()
	player = PillarPlayer.new()
	player.name = "Player"
	add_child(player)
	player.teleport_to(spawn + Vector3.UP * 1.5)

	# --- 7. Only now start streaming meshes: the camera exists, so the LOD
	#        rings centre on the player instead of the world origin.
	terrain.begin_streaming()
	props.scatter(spawn)
	flora.populate(spawn)


func _regenerate(new_seed: int) -> void:
	world_seed = new_seed
	for node in [player, props, flora, atmosphere, hydrology, terrain]:
		if node != null:
			remove_child(node)
			node.queue_free()
	player = null
	props = null
	flora = null
	atmosphere = null
	hydrology = null
	terrain = null
	_build_world()
	_apply_all_settings()
	_show_hint("New world generated - seed %d" % world_seed)


# =============================================================================
# SETTINGS
# =============================================================================
func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		# First run: match the controls to the device instead of guessing.
		settings["touch_controls"] = _is_touch_device
		return
	for key in settings.keys():
		var v: Variant = cfg.get_value("settings", key, settings[key])
		if typeof(v) == typeof(settings[key]) or (settings[key] is float and v is int):
			settings[key] = v


func _save_settings() -> void:
	var cfg := ConfigFile.new()
	for key in settings.keys():
		cfg.set_value("settings", key, settings[key])
	cfg.save(SETTINGS_PATH)


func _apply_all_settings() -> void:
	_apply_preset_values(false)
	_apply_graphics()
	_apply_animations()
	_apply_controls()


func _apply_preset_values(update_tier: bool = true) -> void:
	var idx: int = clampi(int(settings["preset"]), 0, PRESET_CUSTOM)
	if idx >= PRESETS.size():
		return    # Custom: leave the individual values alone.
	var p: Dictionary = PRESETS[idx]
	settings["quality_tier"] = p["tier"]
	settings["view_distance"] = p["view"]
	settings["lod_bias"] = p["lod"]
	settings["msaa"] = p["msaa"]
	settings["render_scale"] = p["render"]
	settings["fog_density"] = p["fog"]
	settings["grass_density"] = p["grass"]
	if update_tier:
		_apply_graphics()


func _apply_graphics() -> void:
	var tier: int = clampi(int(settings["quality_tier"]), 0, 3)

	# --- viewport ------------------------------------------------------------
	var vp := get_viewport()
	if vp != null:
		match int(settings["msaa"]):
			0:
				vp.msaa_3d = Viewport.MSAA_DISABLED
			1:
				vp.msaa_3d = Viewport.MSAA_2X
			2:
				vp.msaa_3d = Viewport.MSAA_4X
			_:
				vp.msaa_3d = Viewport.MSAA_8X
		vp.scaling_3d_scale = clampf(float(settings["render_scale"]), 0.5, 1.0)
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR

	# --- terrain streaming ---------------------------------------------------
	if terrain != null:
		terrain.set_quality(float(settings["view_distance"]),
				float(settings["lod_bias"]),
				minf(float(settings["view_distance"]) * 0.35, 260.0),
				4.0 if tier >= 2 else 6.5)

	# --- atmosphere ----------------------------------------------------------
	if atmosphere != null:
		atmosphere.apply_quality(tier, bool(settings["animations"]))
		atmosphere.set_fog_density(float(settings["fog_density"]))
		if not bool(settings["shadows"]) and atmosphere.sun != null:
			atmosphere.sun.shadow_enabled = false

	# --- water ---------------------------------------------------------------
	if hydrology != null:
		hydrology.set_quality(tier, bool(settings["animations"]) and bool(settings["water_flow"]))

	# --- vegetation ----------------------------------------------------------
	# One slider drives both the flora layer and the rock scatterer, so the
	# player sees a single "vegetation density" control. The flora culls at the
	# same distance as the terrain, which is what keeps the two edges aligned.
	if flora != null:
		flora.set_view_distance(float(settings["view_distance"]))
		flora.set_quality(tier, bool(settings["animations"]),
				float(settings["grass_density"]))
	if props != null:
		props.set_quality(tier, bool(settings["animations"]),
				float(settings["grass_density"]))


func _apply_animations() -> void:
	var anim: bool = bool(settings["animations"])
	if atmosphere != null:
		atmosphere.set_animations_enabled(anim)
		atmosphere.day_cycle_speed = 1.5 if (anim and bool(settings["day_cycle"])) else 0.0
	if hydrology != null:
		hydrology.set_animations_enabled(anim and bool(settings["water_flow"]))
	if props != null:
		props.set_animations_enabled(anim and bool(settings["wind"]))
	if flora != null:
		flora.set_animations_enabled(anim and bool(settings["wind"]))
	if player != null:
		player.set_animations_enabled(anim and bool(settings["head_bob"]))
		player.invert_y = bool(settings["invert_y"])
		player.set_look_sensitivity(0.0055 * float(settings["look_sensitivity"]))


func _apply_controls() -> void:
	var want: bool = bool(settings["touch_controls"])
	if _touch_layer != null:
		_touch_layer.visible = want and not _panel_open
	if _touch_layer != null:
		_touch_layer.modulate.a = clampf(float(settings["touch_opacity"]) / 0.55, 0.25, 1.0)
	if player != null:
		player.set_input_enabled(not _panel_open)
		# On a phone there is no mouse to capture.
		if _is_touch_device:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _toggle_touch_controls() -> void:
	settings["touch_controls"] = not bool(settings["touch_controls"])
	_apply_controls()
	_save_settings()
	_show_hint("On-screen controls %s" % ("ON" if settings["touch_controls"] else "OFF"))


# =============================================================================
# UI
# =============================================================================
func _build_ui() -> void:
	_ui = CanvasLayer.new()
	_ui.name = "UI"
	_ui.layer = 10
	add_child(_ui)

	_hud = Control.new()
	_hud.name = "HUD"
	_hud.set_anchors_preset(Control.PRESET_FULL_RECT)
	_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui.add_child(_hud)

	_build_look_area()
	_build_touch_controls()
	_build_info()
	_build_gear_button()
	_build_hint()
	_build_settings_panel()


# --- drag to look -------------------------------------------------------------
func _build_look_area() -> void:
	_look_area = Control.new()
	_look_area.name = "LookArea"
	_look_area.set_anchors_preset(Control.PRESET_FULL_RECT)
	_look_area.mouse_filter = Control.MOUSE_FILTER_STOP
	_look_area.gui_input.connect(_on_look_input)
	_hud.add_child(_look_area)


var _look_touches: Dictionary = {}
var _look_mouse_down: bool = false

func _on_look_input(event: InputEvent) -> void:
	if not bool(settings["touch_controls"]) or _panel_open:
		return
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.pressed:
			_look_touches[t.index] = true
		else:
			_look_touches.erase(t.index)
	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		if _look_touches.has(d.index) and player != null:
			player.virtual_look += d.relative
	elif event is InputEventMouseButton:
		# Fallback for platforms that route touch through emulated mouse events.
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_look_mouse_down = mb.pressed
	elif event is InputEventMouseMotion:
		if _look_mouse_down and player != null:
			player.virtual_look += (event as InputEventMouseMotion).relative


# --- joystick + buttons -------------------------------------------------------
func _build_touch_controls() -> void:
	_touch_layer = Control.new()
	_touch_layer.name = "TouchControls"
	_touch_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_touch_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.add_child(_touch_layer)

	# --- joystick (bottom left) ---------------------------------------------
	_joystick = PillarJoystick.new()
	_joystick.name = "Joystick"
	_joystick.radius = 88.0
	_joystick.anchor_left = 0.0
	_joystick.anchor_top = 1.0
	_joystick.anchor_right = 0.0
	_joystick.anchor_bottom = 1.0
	_joystick.offset_left = 36.0
	_joystick.offset_top = -272.0
	_joystick.offset_right = 256.0
	_joystick.offset_bottom = -52.0
	_joystick.moved.connect(_on_joystick_moved)
	_touch_layer.add_child(_joystick)

	# --- action buttons (bottom right) --------------------------------------
	_jump_button = _make_action_button("JUMP", 116.0, Color(0.32, 0.62, 0.92, 0.34))
	_anchor(_jump_button, 1.0, 1.0, -168.0, -172.0, -52.0, -56.0)
	_jump_button.pressed.connect(_on_jump)
	_touch_layer.add_child(_jump_button)

	_sprint_button = _make_action_button("RUN", 92.0, Color(0.92, 0.62, 0.24, 0.30))
	_anchor(_sprint_button, 1.0, 1.0, -284.0, -120.0, -192.0, -28.0)
	_sprint_button.button_down.connect(_on_sprint.bind(true))
	_sprint_button.button_up.connect(_on_sprint.bind(false))
	_touch_layer.add_child(_sprint_button)

	_crouch_button = _make_action_button("CROUCH", 92.0, Color(0.55, 0.42, 0.85, 0.30))
	_anchor(_crouch_button, 1.0, 1.0, -300.0, -232.0, -208.0, -140.0)
	_crouch_button.button_down.connect(_on_crouch.bind(true))
	_crouch_button.button_up.connect(_on_crouch.bind(false))
	_touch_layer.add_child(_crouch_button)

	_touch_layer.visible = bool(settings["touch_controls"])


func _anchor(c: Control, ax: float, ay: float, l: float, t: float, r: float, b: float) -> void:
	c.anchor_left = ax
	c.anchor_top = ay
	c.anchor_right = ax
	c.anchor_bottom = ay
	c.offset_left = l
	c.offset_top = t
	c.offset_right = r
	c.offset_bottom = b


func _make_action_button(text: String, size_px: float, tint: Color) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 17)
	b.add_theme_color_override("font_color", Color(1, 1, 1, 0.95))
	b.add_theme_color_override("font_pressed_color", Color(1, 1, 1, 1))
	var sb := _round_box(tint, int(size_px * 0.5))
	var sb_hover := _round_box(tint.lightened(0.15), int(size_px * 0.5))
	var sb_press := _round_box(tint.lightened(0.3), int(size_px * 0.5))
	b.add_theme_stylebox_override("normal", sb)
	b.add_theme_stylebox_override("hover", sb_hover)
	b.add_theme_stylebox_override("pressed", sb_press)
	b.add_theme_stylebox_override("focus", sb)
	return b


func _round_box(color: Color, radius: int) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = color
	s.corner_radius_top_left = radius
	s.corner_radius_top_right = radius
	s.corner_radius_bottom_left = radius
	s.corner_radius_bottom_right = radius
	s.border_width_left = 2
	s.border_width_top = 2
	s.border_width_right = 2
	s.border_width_bottom = 2
	s.border_color = Color(1, 1, 1, 0.28)
	s.content_margin_left = 8
	s.content_margin_right = 8
	return s


func _on_joystick_moved(v: Vector2) -> void:
	if player != null:
		player.virtual_move = v


func _on_jump() -> void:
	if player != null:
		player.virtual_jump = true


func _on_sprint(down: bool) -> void:
	if player != null:
		player.sprint_held = down


func _on_crouch(down: bool) -> void:
	if player != null:
		player.crouch_held = down


# --- info / gear / hint -------------------------------------------------------
func _build_info() -> void:
	_info_label = Label.new()
	_info_label.name = "Info"
	_info_label.anchor_left = 0.0
	_info_label.anchor_top = 0.0
	_info_label.anchor_right = 0.0
	_info_label.anchor_bottom = 0.0
	_info_label.offset_left = 18.0
	_info_label.offset_top = 14.0
	_info_label.offset_right = 460.0
	_info_label.offset_bottom = 100.0
	_info_label.add_theme_font_size_override("font_size", 15)
	_info_label.add_theme_color_override("font_color", Color(1, 1, 1, 0.86))
	_info_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.75))
	_info_label.add_theme_constant_override("shadow_offset_x", 1)
	_info_label.add_theme_constant_override("shadow_offset_y", 1)
	_info_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.add_child(_info_label)


func _build_gear_button() -> void:
	_gear_button = _make_action_button("SETTINGS", 96.0, Color(0.14, 0.17, 0.22, 0.55))
	_anchor(_gear_button, 1.0, 0.0, -206.0, 16.0, -18.0, 68.0)
	_gear_button.add_theme_font_size_override("font_size", 16)
	_gear_button.pressed.connect(_open_panel)
	_hud.add_child(_gear_button)


func _build_hint() -> void:
	_hint_label = Label.new()
	_hint_label.name = "Hint"
	_hint_label.anchor_left = 0.0
	_hint_label.anchor_top = 1.0
	_hint_label.anchor_right = 1.0
	_hint_label.anchor_bottom = 1.0
	_hint_label.offset_left = 0.0
	_hint_label.offset_top = -128.0
	_hint_label.offset_right = 0.0
	_hint_label.offset_bottom = -96.0
	_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint_label.add_theme_font_size_override("font_size", 15)
	_hint_label.add_theme_color_override("font_color", Color(1, 1, 1, 0.9))
	_hint_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	_hint_label.add_theme_constant_override("shadow_offset_x", 1)
	_hint_label.add_theme_constant_override("shadow_offset_y", 1)
	_hint_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint_label.text = _control_hint()
	_hud.add_child(_hint_label)


func _control_hint() -> String:
	if _is_touch_device:
		return "Left stick to move  |  Drag anywhere to look  |  RUN / JUMP / CROUCH"
	return "WASD move  |  Mouse look  |  Shift run  |  Space jump  |  Esc settings  |  F1 touch controls"


func _show_hint(text: String) -> void:
	if _hint_label != null:
		_hint_label.text = text
		_hint_label.modulate.a = 1.0
		_hint_timer = 3.5


func _update_info() -> void:
	if _info_label == null:
		return
	var parts: PackedStringArray = []
	if bool(settings["show_fps"]):
		parts.append("%d fps" % Engine.get_frames_per_second())
	var preset_name: String = "Custom"
	var pi: int = int(settings["preset"])
	if pi < PRESETS.size():
		preset_name = PRESETS[pi]["name"]
	parts.append(preset_name)
	if atmosphere != null:
		var st := atmosphere.get_stats()
		var h := int(atmosphere.get_time_of_day())
		var m := int(fmod(atmosphere.get_time_of_day(), 1.0) * 60.0)
		parts.append("%02d:%02d" % [h, m])
		if bool(st["volumetric"]):
			parts.append("vol fog")
		else:
			parts.append("depth fog")
	if terrain != null:
		var ts := terrain.get_stats()
		parts.append("%d/%d chunks" % [int(ts["visible"]), int(ts["chunks"])])
	if hydrology != null:
		var hs := hydrology.get_stats()
		parts.append("%d rivers" % int(hs["rivers"]))
	if flora != null:
		var fs: Dictionary = flora.get_stats()
		parts.append("%d plants" % int(fs.get("total", 0)))
	_info_label.text = "  |  ".join(parts)


# =============================================================================
# SETTINGS PANEL
# =============================================================================
func _build_settings_panel() -> void:
	_panel = PanelContainer.new()
	_panel.name = "SettingsPanel"
	_panel.anchor_left = 0.5
	_panel.anchor_top = 0.5
	_panel.anchor_right = 0.5
	_panel.anchor_bottom = 0.5
	_panel.offset_left = -290.0
	_panel.offset_top = -300.0
	_panel.offset_right = 290.0
	_panel.offset_bottom = 300.0
	_panel.visible = false
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.055, 0.070, 0.090, 0.94)
	style.border_color = Color(1, 1, 1, 0.14)
	style.set_border_width_all(1)
	style.set_corner_radius_all(16)
	style.content_margin_left = 22
	style.content_margin_right = 22
	style.content_margin_top = 18
	style.content_margin_bottom = 18
	_panel.add_theme_stylebox_override("panel", style)
	_hud.add_child(_panel)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	_panel.add_child(root)

	var title := Label.new()
	title.text = "VIRTUAL WORLD  -  SETTINGS"
	title.add_theme_font_size_override("font_size", 20)
	title.add_theme_color_override("font_color", Color(1, 1, 1, 0.96))
	root.add_child(title)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(scroll)

	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 8)
	scroll.add_child(col)

	# ---- graphics ----------------------------------------------------------
	_add_section(col, "GRAPHICS")
	_add_option(col, "Quality preset", ["Low", "Medium", "High", "Ultra", "Custom"],
			int(settings["preset"]), _on_preset_selected)
	_add_slider(col, "Render scale", 0.5, 1.0, 0.05, float(settings["render_scale"]),
			_on_render_scale)
	_add_slider(col, "Render distance", 50.0, 140.0, 5.0, float(settings["view_distance"]),
			_on_view_distance)
	_add_slider(col, "Fog density", 0.0, 2.0, 0.05, float(settings["fog_density"]),
			_on_fog_density)
	_add_slider(col, "Vegetation density", 0.0, 2.0, 0.05, float(settings["grass_density"]),
			_on_grass_density)
	_add_toggle(col, "Shadows", bool(settings["shadows"]), _on_shadows)
	_add_option(col, "Anti-aliasing", ["Off", "2x MSAA", "4x MSAA", "8x MSAA"],
			int(settings["msaa"]), _on_msaa)

	# ---- animation ---------------------------------------------------------
	_add_section(col, "ANIMATION")
	_add_toggle(col, "All animations", bool(settings["animations"]), _on_animations)
	_add_toggle(col, "Day / night cycle", bool(settings["day_cycle"]), _on_day_cycle)
	_add_toggle(col, "Wind and grass sway", bool(settings["wind"]), _on_wind)
	_add_toggle(col, "Flowing water", bool(settings["water_flow"]), _on_water_flow)
	_add_toggle(col, "Camera head bob", bool(settings["head_bob"]), _on_head_bob)

	# ---- controls ----------------------------------------------------------
	_add_section(col, "CONTROLS")
	_add_toggle(col, "On-screen touch controls", bool(settings["touch_controls"]),
			_on_touch_toggle)
	_add_slider(col, "Touch opacity", 0.25, 1.0, 0.05, float(settings["touch_opacity"]),
			_on_touch_opacity)
	_add_slider(col, "Look sensitivity", 0.3, 3.0, 0.05, float(settings["look_sensitivity"]),
			_on_look_sensitivity)
	_add_toggle(col, "Invert look Y", bool(settings["invert_y"]), _on_invert_y)
	_add_toggle(col, "Show FPS / stats", bool(settings["show_fps"]), _on_show_fps)

	# ---- world -------------------------------------------------------------
	_add_section(col, "WORLD")
	var seed_row := HBoxContainer.new()
	var seed_label := Label.new()
	seed_label.text = "Seed: %d" % world_seed
	seed_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	seed_row.add_child(seed_label)
	var new_seed_btn := Button.new()
	new_seed_btn.text = "Generate new world"
	new_seed_btn.focus_mode = Control.FOCUS_NONE
	new_seed_btn.pressed.connect(_on_new_seed)
	seed_row.add_child(new_seed_btn)
	col.add_child(seed_row)

	var reset_row := HBoxContainer.new()
	var reset_btn := Button.new()
	reset_btn.text = "Reset to defaults"
	reset_btn.focus_mode = Control.FOCUS_NONE
	reset_btn.pressed.connect(_on_reset)
	reset_row.add_child(reset_btn)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	reset_row.add_child(spacer)
	col.add_child(reset_row)

	# ---- close -------------------------------------------------------------
	var close := Button.new()
	close.text = "CLOSE"
	close.focus_mode = Control.FOCUS_NONE
	close.custom_minimum_size = Vector2(0, 42)
	close.pressed.connect(_close_panel)
	root.add_child(close)


func _add_section(parent: VBoxContainer, title: String) -> void:
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 8)
	parent.add_child(spacer)
	var l := Label.new()
	l.text = title
	l.add_theme_font_size_override("font_size", 13)
	l.add_theme_color_override("font_color", Color(0.55, 0.78, 1.0, 0.95))
	parent.add_child(l)
	var line := HSeparator.new()
	parent.add_child(line)


func _add_toggle(parent: VBoxContainer, label: String, value: bool,
		cb: Callable) -> CheckBox:
	var cbx := CheckBox.new()
	cbx.text = label
	cbx.button_pressed = value
	cbx.focus_mode = Control.FOCUS_NONE
	cbx.toggled.connect(cb)
	parent.add_child(cbx)
	return cbx


func _add_slider(parent: VBoxContainer, label: String, min_v: float, max_v: float,
		step: float, value: float, cb: Callable) -> HSlider:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	var l := Label.new()
	l.text = "%s: %.2f" % [label, value]
	l.add_theme_font_size_override("font_size", 14)
	box.add_child(l)
	var s := HSlider.new()
	s.min_value = min_v
	s.max_value = max_v
	s.step = step
	s.value = value
	s.focus_mode = Control.FOCUS_NONE
	s.custom_minimum_size = Vector2(0, 24)
	s.value_changed.connect(func(v: float):
		l.text = "%s: %.2f" % [label, v]
		cb.call(v))
	box.add_child(s)
	parent.add_child(box)
	return s


func _add_option(parent: VBoxContainer, label: String, items: Array, selected: int,
		cb: Callable) -> OptionButton:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	var l := Label.new()
	l.text = label
	l.add_theme_font_size_override("font_size", 14)
	box.add_child(l)
	var ob := OptionButton.new()
	ob.focus_mode = Control.FOCUS_NONE
	for it in items:
		ob.add_item(str(it))
	ob.selected = clampi(selected, 0, items.size() - 1)
	ob.item_selected.connect(cb)
	box.add_child(ob)
	parent.add_child(box)
	return ob


# --- panel callbacks ----------------------------------------------------------
func _open_panel() -> void:
	_panel_open = true
	_panel.visible = true
	if _touch_layer != null:
		_touch_layer.visible = false
	if player != null:
		player.set_input_enabled(false)
		player.virtual_move = Vector2.ZERO
		player.sprint_held = false
		player.crouch_held = false
	if not _is_touch_device:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _close_panel() -> void:
	_panel_open = false
	_panel.visible = false
	_apply_controls()
	if player != null:
		player.set_input_enabled(true)
	if not _is_touch_device:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_save_settings()


func _on_preset_selected(index: int) -> void:
	settings["preset"] = index
	_apply_preset_values(true)
	_save_settings()
	_show_hint("Quality: %s" % (PRESETS[index]["name"] if index < PRESETS.size() else "Custom"))


func _mark_custom() -> void:
	if int(settings["preset"]) != PRESET_CUSTOM:
		settings["preset"] = PRESET_CUSTOM


func _on_render_scale(v: float) -> void:
	settings["render_scale"] = v
	_mark_custom()
	_apply_graphics()
	_save_settings()


func _on_view_distance(v: float) -> void:
	settings["view_distance"] = v
	_mark_custom()
	_apply_graphics()
	_save_settings()


func _on_fog_density(v: float) -> void:
	settings["fog_density"] = v
	_mark_custom()
	if atmosphere != null:
		atmosphere.set_fog_density(v)
	_save_settings()


func _on_grass_density(v: float) -> void:
	settings["grass_density"] = v
	_mark_custom()
	if props != null:
		props.set_quality(int(settings["quality_tier"]), bool(settings["animations"]), v)
	_save_settings()


func _on_shadows(on: bool) -> void:
	settings["shadows"] = on
	_mark_custom()
	if atmosphere != null and atmosphere.sun != null:
		atmosphere.sun.shadow_enabled = on
	_save_settings()


func _on_msaa(index: int) -> void:
	settings["msaa"] = index
	_mark_custom()
	_apply_graphics()
	_save_settings()


func _on_animations(on: bool) -> void:
	settings["animations"] = on
	_apply_animations()
	_apply_graphics()
	_save_settings()


func _on_day_cycle(on: bool) -> void:
	settings["day_cycle"] = on
	_apply_animations()
	_save_settings()


func _on_wind(on: bool) -> void:
	settings["wind"] = on
	_apply_animations()
	_save_settings()


func _on_water_flow(on: bool) -> void:
	settings["water_flow"] = on
	_apply_animations()
	_save_settings()


func _on_head_bob(on: bool) -> void:
	settings["head_bob"] = on
	_apply_animations()
	_save_settings()


func _on_touch_toggle(on: bool) -> void:
	settings["touch_controls"] = on
	_apply_controls()
	_save_settings()
	_show_hint("On-screen controls %s" % ("ON" if on else "OFF"))


func _on_touch_opacity(v: float) -> void:
	settings["touch_opacity"] = v
	_apply_controls()
	_save_settings()


func _on_look_sensitivity(v: float) -> void:
	settings["look_sensitivity"] = v
	_apply_animations()
	_save_settings()


func _on_invert_y(on: bool) -> void:
	settings["invert_y"] = on
	_apply_animations()
	_save_settings()


func _on_show_fps(on: bool) -> void:
	settings["show_fps"] = on
	_save_settings()


func _on_new_seed() -> void:
	var s := int(Time.get_unix_time_from_system()) ^ randi()
	if s < 0:
		s = -s
	_close_panel()
	_regenerate(s)


func _on_reset() -> void:
	settings = {
		"preset": 2, "quality_tier": 2, "view_distance": 100.0, "lod_bias": 1.0,
		"msaa": 1, "render_scale": 1.0, "fog_density": 1.0, "grass_density": 1.0,
		"shadows": true, "touch_controls": _is_touch_device, "touch_opacity": 0.55,
		"animations": true, "day_cycle": true, "wind": true, "water_flow": true,
		"head_bob": true, "look_sensitivity": 1.0, "invert_y": false, "show_fps": true,
	}
	_apply_all_settings()
	_save_settings()
	_show_hint("Settings reset to defaults")


# =============================================================================
# HELPERS
# =============================================================================
func _detect_touch() -> bool:
	if OS.has_feature("mobile") or OS.has_feature("web_android") or OS.has_feature("web_ios"):
		return true
	if DisplayServer.is_touchscreen_available():
		return true
	return false


# =============================================================================
# VIRTUAL JOYSTICK
# =============================================================================
class PillarJoystick extends Control:
	signal moved(vec: Vector2)

	var radius: float = 88.0
	var base_color: Color = Color(1, 1, 1, 0.16)
	var ring_color: Color = Color(1, 1, 1, 0.34)
	var knob_color: Color = Color(0.85, 0.92, 1.0, 0.55)

	var _touch_index: int = -1
	var _center: Vector2 = Vector2.ZERO
	var _knob: Vector2 = Vector2.ZERO
	var _active: bool = false

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_STOP
		_center = size * 0.5
		_knob = _center

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventScreenTouch:
			var t := event as InputEventScreenTouch
			if t.pressed and not _active:
				_active = true
				_touch_index = t.index
				_center = t.position
				_knob = t.position
				queue_redraw()
			elif not t.pressed and t.index == _touch_index:
				_release()
		elif event is InputEventScreenDrag:
			var d := event as InputEventScreenDrag
			if d.index == _touch_index:
				_knob = d.position
				var v: Vector2 = (_knob - _center) / radius
				if v.length() > 1.0:
					v = v.normalized()
				moved.emit(v)
				queue_redraw()
		elif event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if mb.button_index == MOUSE_BUTTON_LEFT:
				if mb.pressed:
					_active = true
					_center = mb.position
					_knob = mb.position
					queue_redraw()
				else:
					_release()
		elif event is InputEventMouseMotion:
			if _active:
				_knob = (event as InputEventMouseMotion).position
				var v2: Vector2 = (_knob - _center) / radius
				if v2.length() > 1.0:
					v2 = v2.normalized()
				moved.emit(v2)
				queue_redraw()

	func _release() -> void:
		_active = false
		_touch_index = -1
		_knob = size * 0.5
		_center = size * 0.5
		moved.emit(Vector2.ZERO)
		queue_redraw()

	func _draw() -> void:
		var c := _center if _active else size * 0.5
		draw_circle(c, radius, base_color)
		draw_arc(c, radius, 0.0, TAU, 48, ring_color, 2.0, true)
		var knob := _knob if _active else size * 0.5
		var dir := knob - c
		if dir.length() > radius:
			knob = c + dir.normalized() * radius
		draw_circle(knob, radius * 0.42, knob_color)
		draw_arc(knob, radius * 0.42, 0.0, TAU, 32, Color(1, 1, 1, 0.6), 1.5, true)
