class_name ForestAtmosphere
extends Node3D
## Light and air for World G — Cedar.
##
## The look being chased is the reference photographs: a low, warm sun coming
## through a closed canopy (so the ground is dappled, not evenly lit), green
## bounce in the shadows, and enough haze that the 100 m render wall disappears
## into mist instead of showing as an edge.
##
## Three fog layers, same idea as the other worlds but tuned for a forest:
##   1. depth fog      — hides the render wall, tinted to the sky horizon
##   2. volumetric fog — low density, high anisotropy, so sun shafts appear
##   3. ground mist    — a FogVolume hugging the river valley

const FOG_DENSITY := 0.0110

var world_env: WorldEnvironment
var env: Environment
var sky: Sky
var sky_mat: ProceduralSkyMaterial
var sun: DirectionalLight3D
var fill: DirectionalLight3D
var mist: FogVolume
var mist_mat: FogMaterial

var time_of_day := 8.3
var _preset: Dictionary = {}


func _ready() -> void:
	_preset = FC.get_preset()
	_build_environment()
	_build_sun()
	_build_mist()
	FC.add_listener(_apply_settings)
	_apply_settings()
	_update_lighting()


func _process(delta: float) -> void:
	if FC.animations_enabled:
		time_of_day = fmod(time_of_day + delta * 0.02, 24.0)
		_update_lighting()


# ---------------------------------------------------------------------------

func _build_environment() -> void:
	env = Environment.new()
	env.background_mode = Environment.BG_SKY

	sky_mat = ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.33, 0.53, 0.80)
	sky_mat.sky_horizon_color = Color(0.79, 0.85, 0.90)
	sky_mat.sky_curve = 0.12
	sky_mat.sky_energy_multiplier = 1.05
	sky_mat.ground_bottom_color = Color(0.20, 0.22, 0.20)
	sky_mat.ground_horizon_color = Color(0.66, 0.70, 0.68)
	sky_mat.ground_curve = 0.03
	sky_mat.sun_angle_max = 20.0
	sky_mat.sun_curve = 0.08
	sky_mat.use_debanding = true

	sky = Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	env.sky = sky

	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.ambient_light_energy = 1.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY

	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.05
	env.tonemap_white = 6.0

	env.glow_enabled = true
	env.glow_intensity = 0.35
	env.glow_strength = 0.9
	env.glow_bloom = 0.05
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	env.glow_hdr_threshold = 1.15

	env.adjustment_enabled = true
	env.adjustment_brightness = 1.0
	env.adjustment_contrast = 1.05
	env.adjustment_saturation = 1.10

	# --- depth fog: hides the render wall --------------------------------
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color(0.74, 0.79, 0.79)
	env.fog_light_energy = 1.0
	env.fog_sun_scatter = 0.28
	env.fog_density = FOG_DENSITY
	env.fog_aerial_perspective = 0.45
	env.fog_sky_affect = 0.30
	env.fog_height = 30.0
	env.fog_height_density = 0.12

	# --- volumetric fog: sun shafts through the canopy --------------------
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.012
	env.volumetric_fog_albedo = Color(0.86, 0.90, 0.90)
	env.volumetric_fog_emission = Color(0.05, 0.06, 0.05)
	env.volumetric_fog_emission_energy = 0.8
	env.volumetric_fog_anisotropy = 0.62
	env.volumetric_fog_length = 110.0
	env.volumetric_fog_detail_spread = 1.4
	env.volumetric_fog_ambient_inject = 0.55
	env.volumetric_fog_sky_affect = 0.20

	env.ssao_enabled = true
	env.ssao_radius = 1.1
	env.ssao_intensity = 2.2
	env.ssao_power = 1.8
	env.ssao_detail = 0.6
	env.ssao_light_affect = 0.15

	env.ssil_enabled = false
	env.sdfgi_enabled = false

	world_env = WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	world_env.environment = env
	add_child(world_env)


func _build_sun() -> void:
	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.light_energy = 1.55
	sun.light_color = Color(1.0, 0.945, 0.855)
	sun.light_angular_distance = 0.7
	sun.shadow_enabled = true
	sun.shadow_bias = 0.03
	sun.shadow_normal_bias = 1.0
	sun.shadow_blur = 1.25
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	sun.directional_shadow_max_distance = 100.0
	sun.directional_shadow_split_1 = 0.18
	sun.directional_shadow_fade_start = 0.9
	sun.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_AND_SKY
	add_child(sun)

	# A weak cool fill from the opposite side keeps the shadow side readable
	# without flattening the dappling.
	fill = DirectionalLight3D.new()
	fill.name = "Fill"
	fill.light_energy = 0.18
	fill.light_color = Color(0.62, 0.74, 0.92)
	fill.shadow_enabled = false
	fill.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	fill.rotation_degrees = Vector3(-35.0, 150.0, 0.0)
	add_child(fill)


func _build_mist() -> void:
	mist_mat = FogMaterial.new()
	mist_mat.density = 0.02
	mist_mat.albedo = Color(0.90, 0.93, 0.92)
	mist_mat.emission = Color(0.02, 0.025, 0.02)
	mist_mat.edge_fade = 0.15
	mist_mat.height_falloff = 0.55

	mist = FogVolume.new()
	mist.name = "ValleyMist"
	mist.material = mist_mat
	mist.size = Vector3(ForestField.WORLD_SIZE, 220.0, ForestField.WORLD_SIZE)
	mist.position = Vector3(0.0, 40.0, 0.0)
	add_child(mist)


func _apply_settings() -> void:
	_preset = FC.get_preset()
	var fog_scale := FC.fog_amount

	env.fog_density = FOG_DENSITY * fog_scale
	env.volumetric_fog_enabled = bool(_preset.volumetric_fog) and FC.is_forward_plus()
	env.volumetric_fog_density = 0.012 * fog_scale
	env.ssao_enabled = bool(_preset.ssao)
	env.ssil_enabled = bool(_preset.ssil)
	env.glow_enabled = true
	mist.visible = env.volumetric_fog_enabled
	mist_mat.density = 0.02 * fog_scale

	sun.shadow_enabled = bool(_preset.shadows)
	sun.directional_shadow_max_distance = minf(FC.render_distance + 20.0, 140.0)
	# Shadow atlas size is a project setting, but RenderingServer can resize it
	# at runtime — which is what makes the quality preset actually change cost.
	RenderingServer.directional_shadow_atlas_set_size(int(_preset.shadow_size), true)
	_update_lighting()


func _update_lighting() -> void:
	var ang := (time_of_day / 24.0) * TAU - PI * 0.5
	var up_amount := sin(ang)
	var east_west := cos(ang)

	var dir := Vector3(east_west, up_amount, 0.42).normalized()
	if absf(up_amount) > 0.99:
		dir.z = 0.08
	sun.look_at_from_position(Vector3.ZERO, -dir * 1000.0, Vector3.UP)

	var day_f := smoothstep(-0.05, 0.28, up_amount)
	var dusk_f := (1.0 - smoothstep(0.02, 0.30, absf(up_amount))) * day_f

	sun.light_energy = clampf(day_f * 1.75, 0.0, 2.2)
	sun.light_color = Color(1.0, 0.945, 0.855).lerp(Color(1.0, 0.70, 0.44), dusk_f * 0.8)

	var top := Color(0.045, 0.070, 0.130).lerp(Color(0.33, 0.53, 0.80), day_f)
	var horizon := Color(0.090, 0.115, 0.160).lerp(Color(0.79, 0.85, 0.90), day_f)
	horizon = horizon.lerp(Color(0.92, 0.72, 0.52), dusk_f * 0.7)

	sky_mat.sky_top_color = top
	sky_mat.sky_horizon_color = horizon
	sky_mat.ground_horizon_color = horizon.darkened(0.18)
	sky_mat.sky_energy_multiplier = lerpf(0.5, 1.05, day_f)

	env.fog_light_color = horizon.lerp(Color(0.82, 0.86, 0.84), 0.4)
	env.volumetric_fog_albedo = env.fog_light_color
	mist_mat.albedo = env.fog_light_color
	env.ambient_light_energy = lerpf(0.42, 1.0, day_f)
	fill.light_energy = lerpf(0.05, 0.18, day_f)


func set_time_of_day(hours: float) -> void:
	time_of_day = fmod(maxf(hours, 0.0), 24.0)
	_update_lighting()
