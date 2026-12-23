extends Control
## World selector — one entry point for every world in this repository.
##
## OWNER: shared. Add your world to the WORLDS table below; nothing else here
## needs to change. Entries whose scene file is missing are skipped, so a
## half-merged branch still launches.
##
##   godot --path . scenes/world_select.tscn
##
## To make this the thing that opens on F5, change one line in project.godot:
##   run/main_scene="res://scenes/world_select.tscn"

const WORLDS: Array[Dictionary] = [
	{
		"title": "A — Endless",
		"subtitle": "Threaded endless chunks, single water plane",
		"scene": "res://scenes/main.tscn",
	},
	{
		"title": "B — Pillars",
		"subtitle": "Finite 1024 m world, carved river ribbons and lakes",
		"scene": "res://scenes/pillar_world.tscn",
	},
	{
		"title": "C — Terraces",
		"subtitle": "250 m chunks, irregular lakes, static settings class",
		"scene": "res://scenes/terraced_world.tscn",
	},
	{
		"title": "D — Vista",
		"subtitle": "Fourth procedural world",
		"scene": "res://scenes/vista_world.tscn",
	},
	{
		"title": "E — Base Terrain",
		"subtitle": "1536 m landmass, slope relaxation, 6–7 rivers",
		"scene": "res://scenes/baseworld_world.tscn",
	},
	{
		"title": "F — Highland",
		"subtitle": "4 km island: priority-flood rivers, terraced mesas, 3-layer fog",
		"scene": "res://scenes/highland_world.tscn",
	},
	{
		"title": "G — Cedar",
		"subtitle": "Closed-canopy forest valley, gravel bars, 100 m render wall",
		"scene": "res://scenes/forest_world.tscn",
	},
]

const BG := Color(0.045, 0.058, 0.078)
const ACCENT := Color(0.55, 0.78, 1.0)


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build()


func _build() -> void:
	var bg := ColorRect.new()
	bg.color = BG
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.088, 0.115, 0.98)
	style.set_corner_radius_all(18)
	style.set_content_margin_all(20)
	style.border_color = Color(0.26, 0.38, 0.52, 0.7)
	style.set_border_width_all(1)
	panel.add_theme_stylebox_override("panel", style)
	center.add_child(panel)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(560.0, 480.0)
	panel.add_child(scroll)

	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 10)
	scroll.add_child(column)

	var title := Label.new()
	title.text = "VIRTUAL WORLD"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 30)
	title.add_theme_color_override("font_color", ACCENT)
	column.add_child(title)

	var blurb := Label.new()
	blurb.text = "Six independent takes on the same brief. Pick one."
	blurb.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	blurb.add_theme_font_size_override("font_size", 13)
	blurb.add_theme_color_override("font_color", Color(0.62, 0.72, 0.82))
	column.add_child(blurb)

	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0.0, 8.0)
	column.add_child(gap)

	var shown := 0
	for entry in WORLDS:
		var path: String = entry["scene"]
		if not ResourceLoader.exists(path):
			continue
		shown += 1
		column.add_child(_make_button(entry["title"], entry["subtitle"], path))

	if shown == 0:
		var none := Label.new()
		none.text = "No world scenes found."
		none.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		column.add_child(none)

	var footer := Label.new()
	footer.text = "Esc / MENU inside a world opens its own settings."
	footer.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	footer.add_theme_font_size_override("font_size", 11)
	footer.add_theme_color_override("font_color", Color(0.48, 0.58, 0.68))
	column.add_child(footer)


func _make_button(title: String, subtitle: String, scene_path: String) -> Button:
	var button := Button.new()
	button.custom_minimum_size = Vector2(0.0, 54.0)
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.text = "%s\n%s" % [title, subtitle]
	button.add_theme_font_size_override("font_size", 14)
	button.pressed.connect(func() -> void:
		get_tree().change_scene_to_file(scene_path)
	)
	return button
