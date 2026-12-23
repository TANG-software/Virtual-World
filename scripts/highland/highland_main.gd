extends Node3D
## main.gd — boots the four pillars and wires them together. Nothing else.
##
## OWNER: architect. Pillar agents should not need to edit this file: add your
## node inside your own pillar and it appears here automatically.
##
## The whole project is one acyclic graph:
##
##   HighlandAtmosphere ──reads──> HighlandClock
##   HighlandTerrainWorld ──emits──> spawn_ready / world_ready / progress_changed
##   HighlandPlayer ──moved──> HighlandTerrainWorld.update_focus   (LOD + grass follow the player)
##   HighlandCameraRig ──follows──> HighlandPlayer
##   HighlandTouchControls ──signals──> HighlandPlayer + HighlandCameraRig
##   HighlandSettingsMenu ──writes──> HighlandConfig ──signals──> everyone
##
## No pillar holds a reference to another pillar. They are wired here, once.

const TOUCH_LOOK_SENSITIVITY := 0.0030

var terrain: HighlandTerrainWorld
var atmosphere: HighlandAtmosphere
var player: HighlandPlayer
var camera_rig: HighlandCameraRig
var touch: HighlandTouchControls
var hud: HighlandHUD
var settings: HighlandSettingsMenu
var loading: HighlandLoadingScreen
var ui_layer: CanvasLayer

var _world_ready := false


func _ready() -> void:
	# Take over the shared autoload only now that World F is the running world.
	HighlandConfig.activate()
	Engine.max_fps = 0
	DisplayServer.screen_set_orientation(DisplayServer.SCREEN_SENSOR_LANDSCAPE)

	loading = HighlandLoadingScreen.new()
	loading.name = "HighlandLoadingScreen"
	add_child(loading)

	# HighlandAtmosphere first: the world should be lit while it is still being built.
	atmosphere = HighlandAtmosphere.new()
	atmosphere.name = "HighlandAtmosphere"
	add_child(atmosphere)

	terrain = HighlandTerrainWorld.new()
	terrain.name = "HighlandTerrainWorld"
	add_child(terrain)
	terrain.spawn_ready.connect(_on_spawn_ready)
	terrain.progress_changed.connect(_on_progress)
	terrain.world_ready.connect(_on_world_ready)

	_setup_player()
	_setup_ui()

	HighlandConfig.touch_controls_changed.connect(_refresh_touch_visibility)
	_refresh_touch_visibility(HighlandConfig.touch_controls)

	hud.set_hint("Loading the island — mountains, plateaus and rivers are being raised.", 9.0)


func _setup_player() -> void:
	player = HighlandPlayer.new()
	player.name = "HighlandPlayer"
	player.process_mode = Node.PROCESS_MODE_DISABLED
	add_child(player)

	camera_rig = HighlandCameraRig.new()
	camera_rig.name = "HighlandCameraRig"
	add_child(camera_rig)
	camera_rig.follow(player)
	player.camera_rig = camera_rig

	player.moved.connect(_on_player_moved)
	player.landed.connect(_on_player_landed)


func _setup_ui() -> void:
	ui_layer = CanvasLayer.new()
	ui_layer.name = "UI"
	ui_layer.layer = 5
	add_child(ui_layer)

	touch = HighlandTouchControls.new()
	touch.name = "HighlandTouchControls"
	ui_layer.add_child(touch)
	touch.move_changed.connect(_on_touch_move)
	touch.look_changed.connect(_on_touch_look)
	touch.jump_pressed.connect(_on_touch_jump)
	touch.sprint_changed.connect(_on_touch_sprint)
	touch.camera_pressed.connect(_on_touch_camera)
	touch.fly_pressed.connect(_on_touch_fly)
	touch.menu_pressed.connect(_open_settings)

	hud = HighlandHUD.new()
	hud.name = "HighlandHUD"
	add_child(hud)
	hud.set_player(player)

	settings = HighlandSettingsMenu.new()
	settings.name = "Settings"
	add_child(settings)
	settings.closed.connect(_on_settings_closed)


func _process(_delta: float) -> void:
	if player and terrain:
		terrain.update_focus(player.global_position)


# --- world events ------------------------------------------------------------

func _on_progress(fraction: float, label: String) -> void:
	if loading:
		loading.set_progress(fraction, label)


func _on_spawn_ready(position: Vector3) -> void:
	player.teleport(position + Vector3(0.0, 4.0, 0.0))
	player.process_mode = Node.PROCESS_MODE_INHERIT
	camera_rig.follow(player)


func _on_world_ready() -> void:
	_world_ready = true
	atmosphere.on_world_ready()
	if loading:
		loading.finish()

	_boot_summary()
	if _has_flag("--boot-check"):
		await get_tree().create_timer(1.5).timeout
		get_tree().quit()
	elif _has_flag("--quality-cycle"):
		# Dev check: walk every tier and make sure nothing leaks or errors.
		for tier in HighlandConfig.TIERS.size():
			HighlandConfig.quality = tier
			await get_tree().process_frame
			await get_tree().create_timer(0.5).timeout
			print("[Virtual World] tier %s ok" % HighlandConfig.QUALITY_NAMES[tier])
		await get_tree().create_timer(0.5).timeout
		get_tree().quit()

	if HighlandConfig.is_touch_device():
		hud.set_hint("Left stick to walk · drag the right side to look · JUMP to jump.", 10.0)
	else:
		hud.set_hint("WASD to walk · Shift to sprint · Space to jump · V camera · F fly · Esc settings.", 11.0)
		if not HighlandConfig.wants_touch_controls():
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## Command-line flags after `--` arrive as "user args", so check both lists.
func _has_flag(flag: String) -> bool:
	return flag in OS.get_cmdline_args() or flag in OS.get_cmdline_user_args()


## One line in the log that proves the whole pipeline came up. Handy on a
## phone, where attaching a debugger is not an option.
func _boot_summary() -> void:
	var chunks := 0
	var colliders := 0
	if terrain:
		for child in terrain.get_children():
			if child is HighlandTerrainChunk:
				chunks += 1
				if (child as HighlandTerrainChunk).has_collision:
					colliders += 1
	var props := 0
	var instances := 0
	if terrain and terrain.vegetation:
		var stack: Array[Node] = [terrain.vegetation]
		while not stack.is_empty():
			var node: Node = stack.pop_back()
			if node is MultiMeshInstance3D:
				props += 1
				var mm := (node as MultiMeshInstance3D).multimesh
				if mm:
					instances += mm.instance_count
			for child in node.get_children():
				stack.append(child)
	var ponds := 0
	var rivers := 0
	if terrain and terrain.water:
		if terrain.water.pond_root:
			ponds = terrain.water.pond_root.get_child_count()
		if terrain.water.river_root:
			rivers = terrain.water.river_root.get_child_count()
	var near_trees := 0
	var near_ferns := 0
	if terrain and terrain.vegetation:
		var sp := terrain.get_spawn_point()
		near_trees = terrain.vegetation.count_near(HighlandVegetation.Kind.CONIFER_A, sp, 150.0) 			+ terrain.vegetation.count_near(HighlandVegetation.Kind.CONIFER_B, sp, 150.0) 			+ terrain.vegetation.count_near(HighlandVegetation.Kind.BROADLEAF_A, sp, 150.0) 			+ terrain.vegetation.count_near(HighlandVegetation.Kind.BROADLEAF_B, sp, 150.0) 			+ terrain.vegetation.count_near(HighlandVegetation.Kind.BIRCH, sp, 150.0)
		near_ferns = terrain.vegetation.count_near(HighlandVegetation.Kind.FERN_LARGE, sp, 150.0)
	var sp2 := terrain.get_spawn_point() if terrain else Vector3.ZERO
	var all_con := terrain.vegetation.count_near(HighlandVegetation.Kind.CONIFER_A, sp2, 1.0e6) if terrain and terrain.vegetation else -1
	var dens := terrain.get_generator().moisture_at(sp2.x, sp2.z) if terrain and terrain.get_generator() else -1.0
	if terrain and terrain.vegetation:
		var c := terrain.vegetation.counts
		print("[Virtual World] species: " + ", ".join(PackedStringArray([
			"conifer=%d" % int(c.get(HighlandVegetation.Kind.CONIFER_A,0) + c.get(HighlandVegetation.Kind.CONIFER_B,0)),
			"broadleaf=%d" % int(c.get(HighlandVegetation.Kind.BROADLEAF_A,0) + c.get(HighlandVegetation.Kind.BROADLEAF_B,0)),
			"birch=%d" % int(c.get(HighlandVegetation.Kind.BIRCH,0)),
			"fern=%d" % int(c.get(HighlandVegetation.Kind.FERN_LARGE,0) + c.get(HighlandVegetation.Kind.FERN_SMALL,0)),
			"shrub=%d" % int(c.get(HighlandVegetation.Kind.SHRUB_BARE,0) + c.get(HighlandVegetation.Kind.SHRUB_BERRY,0)),
			"log=%d" % int(c.get(HighlandVegetation.Kind.LOG,0)),
		])))
	print("[Virtual World] near spawn: %d trees, %d ferns within 150 m" % [near_trees, near_ferns])
	print("[Virtual World] ready · %d chunks (%d with collision) · %d prop batches / %d instances · %d rivers / %d ponds · spawn %s · quality %s · touch %s" % [
		chunks,
		colliders,
		props,
		instances,
		rivers,
		ponds,
		str(terrain.get_spawn_point().round()) if terrain else "?",
		HighlandConfig.QUALITY_NAMES[HighlandConfig.quality],
		str(HighlandConfig.wants_touch_controls()),
	])


func _on_player_moved(position: Vector3) -> void:
	if terrain:
		terrain.update_focus(position)


func _on_player_landed(impact: float) -> void:
	camera_rig.shake(clampf(impact / 22.0, 0.05, 0.55))


# --- touch input -------------------------------------------------------------

func _on_touch_move(value: Vector2) -> void:
	player.set_touch_move(value)


func _on_touch_look(delta: Vector2) -> void:
	var s := TOUCH_LOOK_SENSITIVITY * HighlandConfig.touch_sensitivity
	camera_rig.apply_look(delta.x * s, delta.y * s)


func _on_touch_jump() -> void:
	player.request_jump()


func _on_touch_sprint(on: bool) -> void:
	player.set_sprinting(on)


func _on_touch_camera() -> void:
	camera_rig.toggle_first_person()


func _on_touch_fly() -> void:
	player.set_mode(HighlandPlayer.Mode.GROUND if player.mode == HighlandPlayer.Mode.FLY else HighlandPlayer.Mode.FLY)
	hud.set_hint("Fly mode: stick to move, JUMP up, RUN for speed.", 4.0)


func _refresh_touch_visibility(_mode: int = 0) -> void:
	if touch == null:
		return
	var show := HighlandConfig.wants_touch_controls()
	touch.visible = show
	if not show:
		touch.release_all()


# --- menus -------------------------------------------------------------------

func _open_settings() -> void:
	if settings.visible:
		return
	settings.open()
	if touch:
		touch.release_all()
		touch.visible = false


func _on_settings_closed() -> void:
	_refresh_touch_visibility(HighlandConfig.touch_controls)
	if not HighlandConfig.is_touch_device() and not HighlandConfig.wants_touch_controls():
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _unhandled_input(event: InputEvent) -> void:
	# The pause action is owned by HighlandSettingsMenu, not here — see its
	# _unhandled_input. Handling it in both places opens and closes at once.
	if event.is_action_pressed("cycle_quality"):
		HighlandConfig.quality = (HighlandConfig.quality + 1) % HighlandConfig.TIERS.size()
		hud.set_hint("Quality: %s" % HighlandConfig.QUALITY_NAMES[HighlandConfig.quality], 2.5)
	elif event.is_action_pressed("toggle_hud"):
		hud.visible = not hud.visible
