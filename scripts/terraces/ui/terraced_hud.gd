class_name TerracedHud
extends Control
## Lightweight overlay: FPS, world readout, and the settings button.
## Everything is optional and can be switched off from TS.

signal settings_requested

var player: TerracedPlayer = null
var terrain: TerracedTerrain = null
var atmosphere: TerracedAtmosphere = null

var _stats: Label
var _readout: Label
var _gear: Button
var _acc := 0.0


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	process_mode = Node.PROCESS_MODE_ALWAYS

	_stats = Label.new()
	_stats.position = Vector2(20, 14)
	_stats.add_theme_font_size_override("font_size", 14)
	_stats.add_theme_color_override("font_color", Color(1, 1, 1, 0.82))
	_stats.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.65))
	_stats.add_theme_constant_override("shadow_offset_x", 1)
	_stats.add_theme_constant_override("shadow_offset_y", 1)
	add_child(_stats)

	_readout = Label.new()
	_readout.position = Vector2(20, 36)
	_readout.add_theme_font_size_override("font_size", 13)
	_readout.add_theme_color_override("font_color", Color(0.85, 0.92, 1.0, 0.72))
	_readout.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.65))
	_readout.add_theme_constant_override("shadow_offset_x", 1)
	_readout.add_theme_constant_override("shadow_offset_y", 1)
	add_child(_readout)

	_gear = Button.new()
	_gear.text = "MENU"
	_gear.flat = false
	_gear.custom_minimum_size = Vector2(66, 34)
	_gear.size = Vector2(66, 34)
	_gear.add_theme_font_size_override("font_size", 12)
	_gear.focus_mode = Control.FOCUS_NONE
	_gear.pressed.connect(func() -> void: settings_requested.emit())
	add_child(_gear)

	get_viewport().size_changed.connect(_layout)
	_layout()

	TS.add_listener(_apply_settings)
	_apply_settings()


func _layout() -> void:
	if _gear == null:
		return
	var size := get_viewport_rect().size
	_gear.position = Vector2(size.x - 82.0, 12.0)


func _apply_settings() -> void:
	visible = true
	_stats.visible = TS.show_fps
	_readout.visible = TS.show_fps


func _process(delta: float) -> void:
	_acc += delta
	if _acc < 0.25:
		return
	_acc = 0.0
	if not TS.show_fps:
		return
	var fps := Engine.get_frames_per_second()
	_stats.text = "%d fps  ·  %s  ·  %d chunks" % [fps, TS.quality_label(), terrain.chunk_count() if terrain else 0]
	if player != null:
		var pos := player.global_position
		var biome := _biome_name(pos.y)
		var clock := _clock(atmosphere.time_of_day if atmosphere else 0.0)
		_readout.text = "%s   x %.0f  y %.0f  z %.0f   %s" % [biome, pos.x, pos.y, pos.z, clock]


func _biome_name(height: float) -> String:
	if height > 380.0:
		return "Alpine peaks"
	if height > 210.0:
		return "High plateau"
	if height > 95.0:
		return "Plateau / foothills"
	if height < 16.0:
		return "River valley"
	return "Plains"


func _clock(hours: float) -> String:
	var h := int(hours) % 24
	var m := int(fmod(hours, 1.0) * 60.0)
	return "%02d:%02d" % [h, m]
