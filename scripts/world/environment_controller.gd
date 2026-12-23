class_name EnvironmentController
extends Node3D
## Sky, sun, moon, ground-to-sky fog, clouds and the day/night cycle.
##
## Fog is deliberately layered: a height fog that pools in the valleys (dense
## at ground level, thinning upwards), a distance fog that lifts the far
## mountains into haze, and volumetric fog on desktop for real light shafts.
## Together they read as "light fog from the ground up to the sky".

var world_env: WorldEnvironment
var environment: Environment
var sky: Sky
var sky_material: ProceduralSkyMaterial
var sun: DirectionalLight3D
var moon: DirectionalLight3D
var cloud_layer: MeshInstance3D
var cloud_material: ShaderMaterial

## Fog thickness at the top of the render budget. 0.0165 leaves ~16 % of the
## world visible at 100 m, which hides the far plane without looking like soup.
const BASE_FOG_DENSITY := 0.0165

var time_of_day := 9.0  # hours 0..24

var _last_day_factor := -1.0
var _sky_dirty := true


func _ready() -> void:
	_build_sky_and_environment()
	_build_lights()
	_build_clouds()
	GameSettings.settings_changed.connect(_on_settings_changed)
	time_of_day = GameSettings.time_of_day
	apply_settings()
	_update_lighting(true)


# ── Construction ────────────────────────────────────────────────────────────

func _build_sky_and_environment() -> void:
	sky_material = ProceduralSkyMaterial.new()
	sky_material.sky_top_color = Color(0.19, 0.35, 0.62)
	sky_material.sky_horizon_color = Color(0.69, 0.78, 0.86)
	sky_material.sky_curve = 0.13
	sky_material.sky_energy_multiplier = 1.0
	sky_material.ground_bottom_color = Color(0.10, 0.11, 0.12)
	sky_material.ground_horizon_color = Color(0.46, 0.50, 0.53)
	sky_material.ground_curve = 0.07
	sky_material.sun_angle_max = 14.0
	sky_material.sun_curve = 0.11
	sky_material.use_debanding = true

	sky = Sky.new()
	sky.sky_material = sky_material
	sky.process_mode = Sky.PROCESS_MODE_REALTIME
	sky.radiance_size = Sky.RADIANCE_SIZE_256

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.ambient_light_energy = 1.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.0
	env.tonemap_white = 6.0

	# ── Fog: height fog + distance haze + volumetric ──────────────────────────
	env.fog_enabled = true
	env.fog_light_color = Color(0.74, 0.81, 0.88)
	env.fog_light_energy = 1.0
	env.fog_sun_scatter = 0.28
	# Tuned for the ~100 m render budget: transmittance is ~16 % at 100 m, so
	# the far plane cut is never visible through the haze.
	env.fog_density = BASE_FOG_DENSITY
	env.fog_aerial_perspective = 0.55
	env.fog_sky_affect = 0.30
	env.fog_height = 52.0
	env.fog_height_density = 0.26
	env.fog_depth_curve = 1.4
	env.fog_depth_begin = 8.0
	env.fog_depth_end = 220.0

	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.016
	env.volumetric_fog_albedo = Color(0.88, 0.92, 0.97)
	env.volumetric_fog_emission = Color(0.0, 0.0, 0.0)
	env.volumetric_fog_emission_energy = 0.0
	env.volumetric_fog_gi_inject = 0.0
	env.volumetric_fog_anisotropy = 0.55
	env.volumetric_fog_length = 90.0
	env.volumetric_fog_detail_spread = 1.7
	env.volumetric_fog_ambient_inject = 0.45
	env.volumetric_fog_sky_affect = 0.3
	env.volumetric_fog_temporal_reprojection_enabled = true
	env.volumetric_fog_temporal_reprojection_amount = 0.9

	# ── Post ─────────────────────────────────────────────────────────────────
	env.glow_enabled = true
	env.glow_intensity = 0.45
	env.glow_strength = 1.0
	env.glow_bloom = 0.04
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	env.glow_hdr_threshold = 1.1
	for i in range(7):
		env.set_glow_level(i, 0.0)
	env.set_glow_level(1, 0.35)
	env.set_glow_level(2, 0.55)
	env.set_glow_level(3, 0.75)
	env.set_glow_level(4, 0.45)

	env.ssao_enabled = true
	env.ssao_radius = 1.6
	env.ssao_intensity = 1.7
	env.ssao_power = 1.5
	env.ssao_detail = 0.6
	env.ssao_light_affect = 0.15
	env.ssao_ao_channel_affect = 0.0
	env.ssil_enabled = false
	env.sdfgi_enabled = false

	env.adjustment_enabled = true
	env.adjustment_brightness = 1.02
	env.adjustment_contrast = 1.05
	env.adjustment_saturation = 1.08

	environment = env
	world_env = WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	world_env.environment = env
	add_child(world_env)


func _build_lights() -> void:
	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.light_color = Color(1.0, 0.96, 0.88)
	sun.light_energy = 1.35
	sun.light_angular_distance = 0.55
	sun.shadow_enabled = true
	sun.shadow_bias = 0.035
	sun.shadow_normal_bias = 1.5
	sun.shadow_blur = 1.2
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_split_1 = 0.06
	sun.directional_shadow_split_2 = 0.18
	sun.directional_shadow_split_3 = 0.45
	sun.directional_shadow_blend_splits = true
	sun.directional_shadow_max_distance = 520.0
	sun.directional_shadow_fade_start = 0.85
	sun.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_AND_SKY
	add_child(sun)

	moon = DirectionalLight3D.new()
	moon.name = "Moon"
	moon.light_color = Color(0.62, 0.72, 1.0)
	moon.light_energy = 0.0
	moon.shadow_enabled = false
	moon.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	add_child(moon)


func _build_clouds() -> void:
	cloud_material = ShaderMaterial.new()
	cloud_material.shader = preload("res://shaders/clouds.gdshader")
	cloud_material.set_shader_parameter("anim_speed", GameSettings.anim_factor())

	var plane := PlaneMesh.new()
	plane.size = Vector2(9000.0, 9000.0)
	plane.subdivide_width = 1
	plane.subdivide_depth = 1

	cloud_layer = MeshInstance3D.new()
	cloud_layer.name = "CloudLayer"
	cloud_layer.mesh = plane
	cloud_layer.material_override = cloud_material
	cloud_layer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	cloud_layer.position = Vector3(0.0, 900.0, 0.0)
	add_child(cloud_layer)


# ── Settings ────────────────────────────────────────────────────────────────

func _on_settings_changed(section: String) -> void:
	if section in ["graphics", "environment", "animation", "all", "controls"]:
		apply_settings()


func apply_settings() -> void:
	if environment == null:
		return
	time_of_day = fposmod(GameSettings.time_of_day, 24.0)
	environment.volumetric_fog_enabled = GameSettings.volumetric_fog
	environment.ssao_enabled = GameSettings.ssao
	environment.glow_enabled = GameSettings.glow
	environment.fog_density = BASE_FOG_DENSITY * clampf(GameSettings.fog_density, 0.0, 2.5)
	environment.volumetric_fog_density = 0.016 * clampf(GameSettings.fog_density, 0.0, 2.5)
	environment.fog_enabled = GameSettings.fog_density > 0.001

	sun.shadow_enabled = GameSettings.shadows
	if GameSettings.shadows:
		# Shadows past the render budget can never be seen.
		sun.directional_shadow_max_distance = clampf(float(GameSettings.render_distance) * 0.95, 50.0, 200.0)

	sky.process_mode = Sky.PROCESS_MODE_REALTIME if GameSettings.sky_realtime else Sky.PROCESS_MODE_INCREMENTAL
	if cloud_layer:
		cloud_layer.visible = GameSettings.clouds
	if cloud_material:
		cloud_material.set_shader_parameter("anim_speed", GameSettings.anim_factor())
	_sky_dirty = true
	_update_lighting(true)


func set_time_of_day(hours: float) -> void:
	time_of_day = fposmod(hours, 24.0)
	GameSettings.time_of_day = time_of_day
	_update_lighting(true)


# ── Day cycle ───────────────────────────────────────────────────────────────

func _process(delta: float) -> void:
	var factor := GameSettings.anim_factor()
	if GameSettings.day_cycle and factor > 0.0:
		var hours_per_second := 24.0 / maxf(GameSettings.day_length, 10.0)
		time_of_day = fposmod(time_of_day + delta * hours_per_second * factor, 24.0)
		GameSettings.time_of_day = time_of_day
	_update_lighting(false)

	# The cloud sheet follows the player so it always fills the sky.
	if cloud_layer and cloud_layer.visible:
		var cam := get_viewport().get_camera_3d()
		if cam:
			var p := cam.global_position
			cloud_layer.global_position = Vector3(p.x, 900.0, p.z)


func _update_lighting(force: bool) -> void:
	# Sun travels along a great circle: -PI at midnight, 0 at noon.
	var hour_angle := (time_of_day - 12.0) / 12.0 * PI
	var altitude := (PI * 0.5) - absf(hour_angle)
	var azimuth := -hour_angle
	var dir := Vector3(sin(azimuth) * cos(altitude), sin(altitude), cos(azimuth) * cos(altitude) * 0.6 - 0.32)
	dir = dir.normalized()

	_aim_light(sun, dir)
	_aim_light(moon, -dir)

	var day := clampf(dir.y * 3.2, 0.0, 1.0)      # 0 = night, 1 = full day
	var dusk := clampf(1.0 - absf(dir.y) * 4.0, 0.0, 1.0)  # horizon glow

	sun.light_energy = lerpf(0.0, 1.4, day)
	sun.light_color = Color(1.0, 0.72, 0.45).lerp(Color(1.0, 0.97, 0.92), clampf(day * 1.6, 0.0, 1.0))
	moon.light_energy = lerpf(0.22, 0.0, day)
	moon.visible = moon.light_energy > 0.01

	if environment:
		environment.ambient_light_energy = lerpf(0.22, 1.05, day)

	# Re-tinting the sky is comparatively expensive, so only do it when the
	# day factor actually moved (or when forced by a settings change).
	if force or absf(day - _last_day_factor) > 0.02 or _sky_dirty:
		_last_day_factor = day
		_sky_dirty = false
		if sky_material:
			sky_material.sky_top_color = Color(0.03, 0.05, 0.12).lerp(Color(0.19, 0.35, 0.62), day)
			sky_material.sky_horizon_color = Color(0.08, 0.10, 0.17).lerp(Color(0.70, 0.79, 0.87), day)
			sky_material.sky_horizon_color = sky_material.sky_horizon_color.lerp(
				Color(0.92, 0.62, 0.42), dusk * 0.55)
			sky_material.ground_horizon_color = Color(0.05, 0.06, 0.09).lerp(Color(0.46, 0.50, 0.53), day)
			sky_material.sky_energy_multiplier = lerpf(0.35, 1.0, day)
		if environment:
			var fog_col := Color(0.07, 0.09, 0.14).lerp(Color(0.76, 0.83, 0.90), day)
			fog_col = fog_col.lerp(Color(0.90, 0.66, 0.50), dusk * 0.5)
			environment.fog_light_color = fog_col
			if cloud_material:
				cloud_material.set_shader_parameter("sky_tint", fog_col)


func _aim_light(light: DirectionalLight3D, dir: Vector3) -> void:
	if light == null:
		return
	light.global_position = dir * 800.0
	var up := Vector3.UP
	if absf(dir.normalized().dot(Vector3.UP)) > 0.995:
		up = Vector3.FORWARD
	light.look_at(Vector3.ZERO, up)
