class_name HighlandAtmosphere
extends Node3D
## Pillar 2 — the atmosphere. Sun, moon, sky, fog, and the colour of the day.
##
## OWNER: pillar 2 agent. Contract:
##
##   signals   (none yet — add them here, wire them in main.gd)
##   methods   set_weather(cloud_cover, fog_amount)
##             on_world_ready()          connected by main.gd
##
## Everything is driven by `HighlandClock.hours`, so there is exactly one clock in
## the game. Move the clock and the sun moves, the fog changes colour, the sky
## warms at dusk and the stars come out — all from the same number.
##
## The "fog from the ground to the sky" the design asks for is three layers
## working together:
##   1. `Environment` height fog  — dense at y=0, thinning with altitude (cheap,
##      runs on every tier including Mobile).
##   2. Volumetric fog            — real light shafts through the valleys (High
##      and Ultra only; a tier switch turns it off).
##   3. A haze band in the sky shader — so the horizon itself is misty even
##      where no geometry exists to fog.

## How much haze sits at ground level. 1.0 = the default look.
const BASE_FOG_DENSITY := 0.0075
const BASE_FOG_HEIGHT_DENSITY := 0.042
const BASE_FOG_HEIGHT := 6.0

var sun: DirectionalLight3D
var moon: DirectionalLight3D
var world_environment: WorldEnvironment
var env: Environment
var sky_material: ShaderMaterial
var sky: Sky

var cloud_cover := 0.42
var fog_amount := 1.0

var _sun_to_light := Vector3.UP   # unit vector: ground -> sun


func _ready() -> void:
	_build_sky()
	_build_lights()
	_build_environment()

	HighlandClock.time_changed.connect(_on_time_changed)
	HighlandConfig.quality_changed.connect(_on_quality_changed)
	HighlandConfig.animations_changed.connect(_on_animations_changed)

	_on_quality_changed(HighlandConfig.quality)
	_on_animations_changed(HighlandConfig.animations)
	_update(HighlandClock.hours)


func _build_sky() -> void:
	sky_material = ShaderMaterial.new()
	sky_material.shader = load("res://shaders/highland_sky.gdshader")

	sky = Sky.new()
	sky.sky_material = sky_material
	sky.radiance_size = Sky.RADIANCE_SIZE_128
	sky.process_mode = Sky.PROCESS_MODE_REALTIME


func _build_lights() -> void:
	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.light_energy = 1.6
	sun.light_color = Color(1.0, 0.96, 0.88)
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 180.0
	sun.directional_shadow_split_1 = 0.06
	sun.directional_shadow_split_2 = 0.18
	sun.directional_shadow_split_3 = 0.45
	sun.shadow_bias = 0.05
	sun.shadow_normal_bias = 1.2
	sun.shadow_blur = 1.6
	sun.light_angular_distance = 0.6
	add_child(sun)

	moon = DirectionalLight3D.new()
	moon.name = "Moon"
	moon.light_energy = 0.0
	moon.light_color = Color(0.62, 0.72, 0.95)
	moon.shadow_enabled = false
	moon.directional_shadow_max_distance = 120.0
	add_child(moon)


func _build_environment() -> void:
	env = Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky

	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.ambient_light_energy = 1.0

	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.0
	env.tonemap_white = 6.0

	env.glow_enabled = true
	env.glow_intensity = 0.35
	env.glow_strength = 1.0
	env.glow_bloom = 0.05
	env.glow_hdr_threshold = 1.1
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT

	# --- fog layer 1: exponential height fog, always on --------------------
	env.fog_enabled = true
	env.fog_light_color = Color(0.66, 0.74, 0.82)
	env.fog_light_energy = 0.9
	env.fog_sun_scatter = 0.25
	env.fog_density = BASE_FOG_DENSITY
	env.fog_aerial_perspective = 0.35
	env.fog_sky_affect = 0.25
	env.fog_height = BASE_FOG_HEIGHT
	env.fog_height_density = BASE_FOG_HEIGHT_DENSITY

	# --- fog layer 2: volumetric, high tiers only --------------------------
	env.volumetric_fog_enabled = false
	env.volumetric_fog_density = 0.012
	env.volumetric_fog_albedo = Color(0.85, 0.89, 0.95)
	env.volumetric_fog_emission = Color(0.0, 0.0, 0.0)
	env.volumetric_fog_emission_energy = 0.0
	env.volumetric_fog_anisotropy = 0.35
	env.volumetric_fog_length = 260.0
	env.volumetric_fog_detail_spread = 1.6
	env.volumetric_fog_ambient_inject = 0.25
	env.volumetric_fog_sky_affect = 0.15
	env.volumetric_fog_temporal_reprojection_enabled = true

	env.ssao_enabled = false
	env.ssao_radius = 1.4
	env.ssao_intensity = 1.6
	env.ssao_power = 1.4
	env.ssil_enabled = false
	env.sdfgi_enabled = false

	env.adjustment_enabled = true
	env.adjustment_saturation = 1.16
	env.adjustment_contrast = 1.08
	env.adjustment_brightness = 1.0

	world_environment = WorldEnvironment.new()
	world_environment.name = "WorldEnvironment"
	world_environment.environment = env
	add_child(world_environment)


# --- per-frame ---------------------------------------------------------------

func _on_time_changed(hours: float) -> void:
	_update(hours)


func _update(hours: float) -> void:
	# Sun arc: rises in +X at 06:00, overhead at 12:00, sets at 18:00, with a
	# slight tilt so shadows never run perfectly north-south (looks staged).
	var t := (hours - 6.0) / 24.0 * TAU
	var arc := Vector3(cos(t), sin(t), 0.0)
	arc = Basis(Vector3.RIGHT, deg_to_rad(22.0)) * arc
	_sun_to_light = arc.normalized()

	_aim(sun, _sun_to_light)
	_aim(moon, -_sun_to_light)

	var elevation := _sun_to_light.y
	var day := smoothstep(-0.16, 0.20, elevation)
	var dusk := clampf(1.0 - absf(elevation) / 0.26, 0.0, 1.0)

	# Sun strength and colour: white overhead, orange at the horizon, gone at night.
	sun.visible = elevation > -0.10
	sun.light_energy = maxf(elevation, 0.0) * 1.35 + 0.10 * day
	sun.light_color = Color(1.0, 0.96, 0.88).lerp(Color(1.0, 0.62, 0.34), dusk * 0.85)
	sun.light_angular_distance = lerpf(1.2, 0.35, clampf(elevation * 3.0, 0.0, 1.0))

	moon.visible = elevation < 0.10
	moon.light_energy = maxf(-elevation, 0.0) * 0.35

	# Sky.
	sky_material.set_shader_parameter("sun_direction", _sun_to_light)
	sky_material.set_shader_parameter("day_amount", day)
	sky_material.set_shader_parameter("sunset_amount", dusk)
	sky_material.set_shader_parameter("cloud_cover", cloud_cover)
	sky_material.set_shader_parameter("star_amount", 1.0 - day)

	# Fog colour follows the sky: blue-grey by day, warm at dusk, cold at night.
	var fog_day := Color(0.68, 0.76, 0.84)
	var fog_dusk := Color(0.86, 0.68, 0.56)
	var fog_night := Color(0.10, 0.13, 0.19)
	var fog_col := fog_night.lerp(fog_day, day)
	fog_col = fog_col.lerp(fog_dusk, dusk * 0.55)
	env.fog_light_color = fog_col
	env.volumetric_fog_albedo = fog_col.lightened(0.15)

	# Fog density is tied to the render distance: the far plane has to be fully
	# hazed out, or the player watches the world end in a hard edge.
	var fog_base := float(HighlandConfig.q("fog_for_view", BASE_FOG_DENSITY))
	env.fog_density = fog_base * fog_amount * lerpf(1.30, 1.0, day)
	env.fog_light_energy = lerpf(0.35, 0.95, day)

	env.ambient_light_energy = lerpf(0.22, 0.95, day)
	env.tonemap_exposure = lerpf(1.25, 1.0, day)


## Point a DirectionalLight3D at the world from `to_light` (unit vector away
## from the ground toward the light source).
func _aim(light: DirectionalLight3D, to_light: Vector3) -> void:
	var up := Vector3.UP
	if absf(to_light.dot(Vector3.UP)) > 0.995:
		up = Vector3.FORWARD
	light.global_transform.basis = Basis.looking_at(-to_light, up)


# --- public API --------------------------------------------------------------

func set_weather(p_cloud_cover: float, p_fog_amount: float) -> void:
	cloud_cover = clampf(p_cloud_cover, 0.0, 1.0)
	fog_amount = clampf(p_fog_amount, 0.0, 3.0)
	sky_material.set_shader_parameter("cloud_cover", cloud_cover)
	_update(HighlandClock.hours)


## Called by main.gd once the terrain exists, so the sun's shadow range can be
## matched to the world size.
func on_world_ready() -> void:
	_update(HighlandClock.hours)


# --- quality / animation -----------------------------------------------------

func _on_quality_changed(_tier: int) -> void:
	var shadows: bool = bool(HighlandConfig.q("shadows_enabled", true))
	sun.shadow_enabled = shadows
	sun.directional_shadow_max_distance = float(HighlandConfig.q("shadow_distance", 180.0))
	sun.directional_shadow_mode = (
		DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS if int(HighlandConfig.q("shadow_size", 4096)) >= 4096
		else DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	)

	env.ssao_enabled = bool(HighlandConfig.q("ssao", false))
	env.ssil_enabled = bool(HighlandConfig.q("ssil", false))
	env.glow_enabled = bool(HighlandConfig.q("glow", true))
	env.volumetric_fog_enabled = bool(HighlandConfig.q("volumetric_fog", false))

	var fog_q := int(HighlandConfig.q("fog_quality", 2))
	env.volumetric_fog_length = lerpf(120.0, 320.0, clampf(float(fog_q) / 3.0, 0.0, 1.0))
	env.fog_aerial_perspective = 0.12 + 0.05 * float(fog_q)

	var cloud_q := int(HighlandConfig.q("cloud_quality", 2))
	sky.process_mode = Sky.PROCESS_MODE_REALTIME if cloud_q >= 3 else Sky.PROCESS_MODE_INCREMENTAL
	sky.radiance_size = Sky.RADIANCE_SIZE_256 if cloud_q >= 3 else Sky.RADIANCE_SIZE_128

	# Height fog is the cheap layer: it stays on even at Low.
	env.fog_enabled = bool(HighlandConfig.q("height_fog", true))

	_update(HighlandClock.hours)


func _on_animations_changed(enabled: bool) -> void:
	var value := 1.0 if enabled else 0.0
	sky_material.set_shader_parameter("animated", value)
	# With animation off the day stops advancing, which is the single biggest
	# saving in the atmosphere: no sky re-radiance, no shadow re-fit.
	HighlandClock.running = enabled
