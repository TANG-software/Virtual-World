extends Node3D
## WorldRoot — builds the whole world and owns the systems.
##
## Generation is a coroutine so the loading screen can report progress. Every
## stage awaits between slices, which keeps the window responsive on mobile.
## Re-running `build_world()` with a new seed (or a new quality tier, which
## changes terrain density) rebuilds everything cleanly.

const PLAYER_SCENE := preload("res://scenes/vista_player.tscn")

var terrain: VistaTerrain
var hydrology: VistaHydrology
var atmosphere: VistaAtmosphere
var vegetation: VistaVegetation
## The shared vegetation module (scripts/flora/). World D uses it for the forest
## rather than growing its own: it already has spruce, pine, oak, birch, hazel,
## fern, herb, wildflower, reed and lily pads with ecology-driven placement.
var flora: FloraSystem
var player: CharacterBody3D
var hud: VistaHud
var touch: VistaTouchControls
var menu: VistaSettingsMenu

var _world_root: Node3D
var _building: bool = false
var _pending_rebuild: bool = false

func _ready() -> void:
	randomize()
	VistaSettings.activate(true)
	if VistaSettings.world_seed == 0:
		VistaSettings.world_seed = randi()
	hud = VistaHud.new()
	hud.name = "HUD"
	add_child(hud)
	VistaSettings.regenerate_requested.connect(_on_regenerate)
	VistaSettings.quality_changed.connect(_on_quality_changed)
	build_world(VistaSettings.world_seed)

func _exit_tree() -> void:
	VistaSettings.activate(false)

# ---------------------------------------------------------------- build -----

func build_world(seed_value: int) -> void:
	if _building:
		_pending_rebuild = true
		return
	_building = true
	hud.show_loading("Preparing the world", 0.0)
	await get_tree().process_frame

	_teardown()
	_world_root = Node3D.new()
	_world_root.name = "World"
	add_child(_world_root)

	atmosphere = VistaAtmosphere.new()
	atmosphere.name = "VistaAtmosphere"
	_world_root.add_child(atmosphere)
	hud.set_progress(0.03, "Painting the sky")

	terrain = VistaTerrain.new()
	terrain.name = "VistaTerrain"
	_world_root.add_child(terrain)
	terrain.prepare(seed_value)
	hud.set_progress(0.05, "Carving the landform")
	await terrain.build_heightmap(func(p: float, label: String) -> void: hud.set_progress(p, label))

	hydrology = VistaHydrology.new()
	hydrology.name = "VistaHydrology"
	hydrology.terrain = terrain
	_world_root.add_child(hydrology)
	await hydrology.carve(func(p: float, label: String) -> void: hud.set_progress(p, label))

	hud.set_progress(0.56, "Building terrain mesh")
	await terrain.build_meshes(func(p: float, label: String) -> void: hud.set_progress(p, label))
	terrain.build_collision()

	atmosphere.set_base_height(terrain.min_h)
	atmosphere.env.fog_height = terrain.min_h + 42.0

	var spawn := _find_spawn()
	player = PLAYER_SCENE.instantiate()
	player.name = "VistaPlayer"
	player.position = spawn + Vector3(0.0, 2.0, 0.0)
	_world_root.add_child(player)
	player.setup(self, terrain)

	# Rocks and fallen logs stay with World D's own scatterer; every living plant
	# comes from the shared flora module (see CONTACT.md section 3).
	vegetation = VistaVegetation.new()
	vegetation.name = "VistaProps"
	vegetation.props_only = true
	_world_root.add_child(vegetation)
	await vegetation.build(terrain, hydrology, player, func(p: float, label: String) -> void: hud.set_progress(p, label))

	terrain.water_lookup = hydrology
	flora = FloraSystem.new()
	flora.name = "VistaFlora"
	_world_root.add_child(flora)
	flora.setup(terrain, atmosphere, hydrology)
	var view: float = float(VistaSettings.tier_value("far"))
	flora.tree_line = terrain.tree_line
	# The flora module is tuned around a 420 m tree disc and a 145 m ground disc.
	# On a phone the view distance is ~120 m, so the same budget fills a much
	# smaller disc and the near forest gets dense; on desktop the cap stops 5000
	# trees being spread so thin that the wood looks like scattered sticks.
	flora.tree_radius = clampf(view + 15.0, 120.0, 420.0)
	flora.ground_radius = clampf(view, 110.0, 145.0)
	flora.refresh_distance = clampf(view * 0.45, 45.0, 220.0)
	flora.set_quality(VistaSettings.quality, VistaSettings.animations_active(),
			VistaSettings.flora_scale())
	flora.populate(player.global_position)
	hud.set_progress(0.97, "Growing the forest")

	atmosphere.attach_camera(player.camera)

	touch = VistaTouchControls.new()
	touch.name = "VistaTouchControls"
	add_child(touch)
	touch.player = player
	touch.setup()

	menu = VistaSettingsMenu.new()
	menu.name = "VistaSettingsMenu"
	add_child(menu)
	menu.setup(self)

	hud.attach(self)
	hud.set_progress(1.0, "Welcome to Virtual World")
	await get_tree().create_timer(0.35).timeout
	hud.hide_loading()

	_building = false
	if _pending_rebuild:
		_pending_rebuild = false
		build_world(VistaSettings.world_seed)

func _teardown() -> void:
	if touch != null:
		touch.queue_free()
		touch = null
	if menu != null:
		menu.queue_free()
		menu = null
	if _world_root != null:
		_world_root.queue_free()
		_world_root = null
	terrain = null
	hydrology = null
	atmosphere = null
	vegetation = null
	flora = null
	player = null

# ---------------------------------------------------------------- spawn -----

func _find_spawn() -> Vector3:
	var span: float = maxf(terrain.max_h - terrain.min_h, 1.0)
	var low_band: float = terrain.min_h + span * 0.42
	var rng := RandomNumberGenerator.new()
	rng.seed = 20250101 + VistaSettings.world_seed
	var best := Vector3.ZERO
	var best_score := -INF
	for _i in range(320):
		var x: float = rng.randf_range(-terrain.half * 0.82, terrain.half * 0.82)
		var z: float = rng.randf_range(-terrain.half * 0.82, terrain.half * 0.82)
		var h: float = terrain.height_at(x, z)
		if h > low_band:
			continue
		var slope: float = terrain.slope_at(x, z)
		if slope > 0.13:
			continue
		var score: float = 6.0 - slope * 22.0 - absf(h - (terrain.min_h + span * 0.12)) * 0.05
		var wy: float = hydrology.water_y_near(x, z)
		if wy > -INF + 1.0:
			var d: float = absf(h - wy)
			if d < 2.0:
				score -= 4.0            # do not spawn in the river
			else:
				score += 3.0 - minf(d, 40.0) * 0.05
		score += rng.randf() * 0.8
		if score > best_score:
			best_score = score
			best = Vector3(x, h, z)
	if best_score == -INF:
		best = Vector3(0.0, terrain.height_at(0.0, 0.0), 0.0)
	return best

# --------------------------------------------------------------- events -----

func _process(_delta: float) -> void:
	# FloraSystem re-scatters in stages around the player; populate() is a cheap
	# distance test on most frames and only rebuilds when you have moved far
	# enough, which is what keeps the near forest dense and the far field free.
	if flora != null and player != null and not _building:
		flora.populate(player.global_position)

func _on_regenerate(new_seed: int) -> void:
	VistaSettings.world_seed = new_seed
	build_world(new_seed)

func _on_quality_changed(_tier: int) -> void:
	if terrain == null:
		return
	var t: Dictionary = VistaSettings.tier()
	if int(t["grid"]) != terrain.grid or int(t["quads"]) != terrain.quads:
		build_world(VistaSettings.world_seed)

func _on_flora_changed(_level: int) -> void:
	# Plant density is baked into the per-chunk MultiMeshes, so it needs a
	# rebuild rather than a live toggle.
	if terrain != null:
		build_world(VistaSettings.world_seed)

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("vista_toggle_stats"):
		VistaSettings.show_stats = not VistaSettings.show_stats
	elif event.is_action_pressed("vista_cycle_quality"):
		VistaSettings.quality = (VistaSettings.quality + 1) % 4
	elif event.is_action_pressed("vista_respawn") and player != null:
		player.global_position = _find_spawn() + Vector3(0.0, 2.0, 0.0)
		player.velocity = Vector3.ZERO
