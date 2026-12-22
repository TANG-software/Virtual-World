class_name TerracedAtmosphere
extends Node3D
## Sky, sun, ground-to-sky fog and the cloud deck.
##
## The fog is built in three layers that stack into the requested look:
##   1. height fog      — `Environment` depth fog with `fog_height`, hugging the
##                        ground and thinning with altitude.
##   2. volumetric fog  — a world-sized `FogVolume` with `height_falloff`, so
##                        the fog literally rises from the ground into the sky
##                        and picks up the sun's shafts. Forward+ only.
##   3. sky affect      — fog colour is driven by the sky horizon colour, so the
##                        fog and the sky meet with no seam on the horizon.
##
## A slow day cycle drives the sun angle, sky palette and fog tint. It freezes
## when the "animations" setting is off.

const CLOUD_HEIGHT := 1180.0
const CLOUD_SIZE := 22000.0
const WORLD_FOG_SIZE := 4200.0

var world_env: WorldEnvironment
var env: Environment
var sky: Sky
var sky_mat: ProceduralSkyMaterial
var sun: DirectionalLight3D
var moon: DirectionalLight3D
var fog_volume: FogVolume
var fog_mat: FogMaterial
var clouds: MeshInstance3D
var cloud_mat: ShaderMaterial

## 24h clock. 6.0 = sunrise, 12.0 = noon, 18.0 = sunset.
var time_of_day := 7.4
var _preset: Dictionary = {}
var _cloud_visible := true


func _ready() -> void:
	_preset = TS.get_preset()
	_build_environment()
	_build_sun()
	_build_fog_volume()
	_build_clouds()
	TS.add_listener(_apply_settings)
	_apply_settings()
	_update_lighting(0.0)


func _process(delta: float) -> void:
	if TS.animations_enabled and TS.day_cycle_speed > 0.0:
		time_of_day = fmod(time_of_day + delta * TS.day_cycle_speed * 0.045, 24.0)
		_update_lighting(delta)


# ---------------------------------------------------------------------------
# Construction
# ---------------------------------------------------------------------------

func _build_environment() -> void:
	env = Environment.new()
	env.background_mode = Environment.BG_SKY

	sky_mat = ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.235, 0.415, 0.735)
	sky_mat.sky_horizon_color = Color(0.700, 0.790, 0.885)
	sky_mat.sky_curve = 0.145
	sky_mat.sky_energy_multiplier = 1.0
	sky_mat.ground_bottom_color = Color(0.165, 0.180, 0.200)
	sky_mat.ground_horizon_color = Color(0.640, 0.680, 0.720)
	sky_mat.ground_curve = 0.04
	sky_mat.sun_angle_max = 22.0
	sky_mat.sun_curve = 0.10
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
	env.tonemap_exposure = 1.02
	env.tonemap_white = 6.0

	env.glow_enabled = true
	env.glow_intensity = 0.42
	env.glow_strength = 0.95
	env.glow_bloom = 0.06
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	env.glow_hdr_threshold = 1.05
	env.glow_hdr_scale = 1.6

	env.adjustment_enabled = true
	env.adjustment_brightness = 1.0
	env.adjustment_contrast = 1.04
	env.adjustment_saturation = 1.06

	# --- fog: layer 1, the height fog -------------------------------------
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color(0.760, 0.815, 0.885)
	env.fog_light_energy = 1.0
	env.fog_sun_scatter = 0.22
	env.fog_density = 0.0010
	env.fog_aerial_perspective = 0.45
	env.fog_sky_affect = 0.42
	env.fog_height = 55.0
	env.fog_height_density = 0.22

	# --- fog: layer 2, the volumetric body ---------------------------------
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.0042
	env.volumetric_fog_albedo = Color(0.86, 0.90, 0.96)
	env.volumetric_fog_emission = Color(0.045, 0.055, 0.075)
	env.volumetric_fog_emission_energy = 0.9
	env.volumetric_fog_anisotropy = 0.35
	env.volumetric_fog_length = 260.0
	env.volumetric_fog_detail_spread = 1.6
	env.volumetric_fog_ambient_inject = 0.45
	env.volumetric_fog_sky_affect = 0.35
	env.volumetric_fog_gi_inject = 0.35

	env.ssao_enabled = true
	env.ssao_radius = 1.6
	env.ssao_intensity = 1.8
	env.ssao_power = 1.6
	env.ssao_detail = 0.5
	env.ssao_horizon = 0.06
	env.ssao_sharpness = 0.98
	env.ssao_light_affect = 0.12

	env.ssil_enabled = false
	env.ssil_radius = 5.0
	env.ssil_intensity = 0.8
	env.ssil_sharpness = 0.98
	env.ssil_normal_rejection = 1.0

	env.sdfgi_enabled = false
	env.sdfgi_cascades = 4
	env.sdfgi_min_cell_size = 0.25
	env.sdfgi_use_occlusion = true
	env.sdfgi_energy = 1.0

	world_env = WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	world_env.environment = env
	add_child(world_env)


func _build_sun() -> void:
	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.light_energy = 1.45
	sun.light_color = Color(1.0, 0.955, 0.895)
	sun.light_angular_distance = 0.85
	sun.shadow_enabled = true
	sun.shadow_bias = 0.035
	sun.shadow_normal_bias = 1.1
	sun.shadow_blur = 1.15
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 280.0
	sun.directional_shadow_split_1 = 0.055
	sun.directional_shadow_split_2 = 0.16
	sun.directional_shadow_split_3 = 0.42
	sun.directional_shadow_blend_splits = true
	sun.directional_shadow_fade_start = 0.85
	sun.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_AND_SKY
	add_child(sun)

	moon = DirectionalLight3D.new()
	moon.name = "Moon"
	moon.light_energy = 0.0
	moon.light_color = Color(0.62, 0.72, 1.0)
	moon.shadow_enabled = false
	moon.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	add_child(moon)


func _build_fog_volume() -> void:
	fog_mat = FogMaterial.new()
	fog_mat.density = 0.019
	fog_mat.albedo = Color(0.90, 0.93, 0.98)
	fog_mat.emission = Color(0.02, 0.025, 0.035)
	fog_mat.edge_fade = 0.12
	fog_mat.height_falloff = 0.42

	fog_volume = FogVolume.new()
	fog_volume.name = "GroundFog"
	fog_volume.material = fog_mat
	fog_volume.size = Vector3(WORLD_FOG_SIZE, 900.0, WORLD_FOG_SIZE)
	fog_volume.position = Vector3(0.0, 380.0, 0.0)
	add_child(fog_volume)


func _build_clouds() -> void:
	var noise := FastNoiseLite.new()
	noise.seed = 4242
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.006
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 5
	noise.fractal_gain = 0.55

	var tex := NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.noise = noise

	cloud_mat = ShaderMaterial.new()
	cloud_mat.shader = load("res://shaders/terraced_clouds.gdshader")
	cloud_mat.set_shader_parameter("cloud_noise", tex)

	var plane := PlaneMesh.new()
	plane.size = Vector2(CLOUD_SIZE, CLOUD_SIZE)
	plane.subdivide_width = 1
	plane.subdivide_depth = 1

	clouds = MeshInstance3D.new()
	clouds.name = "CloudDeck"
	clouds.mesh = plane
	clouds.material_override = cloud_mat
	clouds.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	clouds.position = Vector3(0.0, CLOUD_HEIGHT, 0.0)
	clouds.extra_cull_margin = 4096.0
	add_child(clouds)


# ---------------------------------------------------------------------------
# Settings
# ---------------------------------------------------------------------------

func _apply_settings() -> void:
	_preset = TS.get_preset()
	var fog_scale := TS.fog_amount * float(_preset.fog_density_scale)

	env.fog_density = 0.0010 * fog_scale
	env.volumetric_fog_enabled = bool(_preset.volumetric_fog) and TS.is_forward_plus()
	env.volumetric_fog_density = 0.0042 * fog_scale
	env.volumetric_fog_length = float(_preset.volumetric_length)
	fog_volume.visible = env.volumetric_fog_enabled
	fog_mat.density = 0.019 * fog_scale

	env.ssao_enabled = bool(_preset.ssao)
	env.ssil_enabled = bool(_preset.ssil)
	env.sdfgi_enabled = bool(_preset.sdfgi) and TS.is_forward_plus()
	env.glow_enabled = bool(_preset.glow)

	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = float(_preset.shadow_distance)
	sun.shadow_blur = 0.55 + 0.2 * float(_preset.shadow_softness)

	_cloud_visible = bool(_preset.clouds)
	clouds.visible = _cloud_visible

	cloud_mat.set_shader_parameter("anim", 1.0 if TS.animations_enabled else 0.0)
	_update_lighting(0.0)


# ---------------------------------------------------------------------------
# Day cycle
# ---------------------------------------------------------------------------

func _update_lighting(_delta: float) -> void:
	var ang := (time_of_day / 24.0) * TAU - PI * 0.5
	var up_amount := sin(ang)
	var east_west := cos(ang)

	var dir := Vector3(east_west, up_amount, 0.34).normalized()
	if absf(up_amount) > 0.995:
		dir.z = 0.05
	sun.look_at_from_position(Vector3.ZERO, -dir * 1000.0, Vector3.UP)

	var day_f := smoothstep(-0.02, 0.30, up_amount)
	var night_f := 1.0 - smoothstep(-0.14, 0.06, up_amount)
	var dusk_f := (1.0 - smoothstep(0.02, 0.34, absf(up_amount))) * (1.0 - night_f)

	# --- sun / moon energy -------------------------------------------------
	sun.light_energy = clampf(day_f * 1.65, 0.0, 2.2)
	sun.light_color = Color(1.0, 0.955, 0.895).lerp(Color(1.0, 0.62, 0.36), dusk_f * 0.85)
	sun.visible = sun.light_energy > 0.02

	moon.light_energy = clampf(night_f * 0.22, 0.0, 0.5)
	moon.visible = moon.light_energy > 0.005
	if moon.visible:
		moon.look_at_from_position(Vector3.ZERO, dir * 1000.0, Vector3.UP)

	# --- sky palette -------------------------------------------------------
	var day_top := Color(0.235, 0.415, 0.735)
	var day_horizon := Color(0.700, 0.790, 0.885)
	var dusk_top := Color(0.245, 0.245, 0.470)
	var dusk_horizon := Color(0.960, 0.560, 0.330)
	var night_top := Color(0.014, 0.022, 0.055)
	var night_horizon := Color(0.055, 0.075, 0.135)

	var top := night_top.lerp(day_top, day_f)
	top = top.lerp(dusk_top, dusk_f * 0.75)
	var horizon := night_horizon.lerp(day_horizon, day_f)
	horizon = horizon.lerp(dusk_horizon, dusk_f * 0.9)

	sky_mat.sky_top_color = top
	sky_mat.sky_horizon_color = horizon
	sky_mat.ground_horizon_color = horizon.darkened(0.12)
	sky_mat.ground_bottom_color = top.darkened(0.55)
	sky_mat.sky_energy_multiplier = lerpf(0.55, 1.0, day_f)

	# --- fog tint follows the sky so there is no seam on the horizon -------
	var fog_col := horizon.lerp(Color(0.82, 0.86, 0.93), 0.35)
	env.fog_light_color = fog_col
	fog_mat.albedo = fog_col
	env.volumetric_fog_albedo = fog_col
	env.ambient_light_energy = lerpf(0.34, 1.0, day_f)

	if cloud_mat != null:
		cloud_mat.set_shader_parameter("cloud_color", horizon.lerp(Color(1, 1, 1), 0.55))
		cloud_mat.set_shader_parameter("shadow_color", horizon.lerp(Color(0.42, 0.46, 0.56), 0.5))


func set_time_of_day(hours: float) -> void:
	time_of_day = fmod(maxf(hours, 0.0), 24.0)
	_update_lighting(0.0)


func is_night() -> bool:
	var ang := (time_of_day / 24.0) * TAU - PI * 0.5
	return sin(ang) < -0.02
