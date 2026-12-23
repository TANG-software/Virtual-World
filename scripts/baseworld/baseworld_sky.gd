## BaseWorldSky — atmosphere, lighting and the day/night animation.
##
## Owner: agent-world-base.
##
## Owns the WorldEnvironment and the DirectionalLight3D. Two layers of fog are used:
##   * depth fog with a height falloff — cheap, works on every renderer, gives the
##     "fog lying in the valleys" look even on a phone
##   * volumetric fog with height density — Forward+ only, gives true fog that rises
##     from the ground into the sky and catches the light shafts
## Both are driven from the same preset so quality changes stay coherent.
class_name BaseWorldSky
extends Node3D

const SKY_SHADER := "res://shaders/baseworld_sky.gdshader"

@export var start_hour: float = 8.5
@export var day_night_enabled: bool = true

var environment: Environment
var sky_material: ShaderMaterial
var sun: DirectionalLight3D
var fog_volume: FogVolume

var time_of_day: float = 8.5       ## hours, 0..24
var _night_factor: float = 0.0
var _warmth: float = 0.0

# palette
const DAY_ZENITH := Color(0.157, 0.353, 0.612)
const DAY_HORIZON := Color(0.706, 0.796, 0.878)
const DUSK_ZENITH := Color(0.129, 0.153, 0.318)
const DUSK_HORIZON := Color(0.918, 0.494, 0.263)
const NIGHT_ZENITH := Color(0.016, 0.027, 0.075)
const NIGHT_HORIZON := Color(0.055, 0.082, 0.145)
const DAY_FOG := Color(0.729, 0.788, 0.839)
const DUSK_FOG := Color(0.741, 0.541, 0.396)
const NIGHT_FOG := Color(0.055, 0.075, 0.114)


func _ready() -> void:
	time_of_day = start_hour
	_build_environment()
	_build_sun()
	_build_fog_volume()
	BaseWorldSettings.add_listener(self)
	apply_preset()
	update_atmosphere()


func _build_environment() -> void:
	environment = Environment.new()
	environment.background_mode = Environment.BG_SKY

	var sky := Sky.new()
	sky_material = ShaderMaterial.new()
	sky_material.shader = load(SKY_SHADER)
	sky.sky_material = sky_material
	sky.process_mode = Sky.PROCESS_MODE_REALTIME
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	environment.sky = sky

	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	environment.ambient_light_sky_contribution = 1.0
	environment.ambient_light_energy = 1.0
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_SKY

	environment.tonemap_mode = Environment.TONE_MAPPER_ACES
	environment.tonemap_exposure = 1.0
	environment.tonemap_white = 6.0

	environment.glow_enabled = true
	environment.glow_intensity = 0.32
	environment.glow_strength = 1.0
	environment.glow_bloom = 0.04
	environment.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	environment.glow_hdr_threshold = 1.05

	# depth fog with a height falloff: the cheap half of the ground-to-sky fog
	environment.fog_enabled = true
	environment.fog_light_color = DAY_FOG
	environment.fog_light_energy = 1.0
	environment.fog_sun_scatter = 0.22
	environment.fog_density = 0.0011
	environment.fog_aerial_perspective = 0.42
	environment.fog_sky_affect = 0.35
	# fog_height_density is exponential: 0.02 means "about a fifth as thick 80 m up"
	environment.fog_height = 0.0
	environment.fog_height_density = 0.02

	# volumetric fog: the expensive, beautiful half
	environment.volumetric_fog_enabled = false
	environment.volumetric_fog_density = 0.014
	environment.volumetric_fog_albedo = Color(0.86, 0.90, 0.95)
	environment.volumetric_fog_emission = Color(0.0, 0.0, 0.0)
	environment.volumetric_fog_emission_energy = 0.0
	environment.volumetric_fog_anisotropy = 0.35
	environment.volumetric_fog_length = 260.0
	environment.volumetric_fog_detail_spread = 2.0
	environment.volumetric_fog_ambient_inject = 0.25
	environment.volumetric_fog_sky_affect = 0.25
	environment.volumetric_fog_temporal_reprojection_enabled = true
	environment.volumetric_fog_temporal_reprojection_amount = 0.9
	# Godot 4.4 has no height falloff on volumetric fog, so the ground hugging layer
	# is a FogVolume with a FogMaterial.height_falloff below (see _build_fog_volume).

	environment.adjustment_enabled = true
	environment.adjustment_brightness = 1.0
	environment.adjustment_contrast = 1.06
	environment.adjustment_saturation = 1.08

	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	we.environment = environment
	add_child(we)


## The "fog that starts at the ground and thins towards the sky" layer.
## A FogVolume whose density falls off with height does exactly that, and it still
## catches the sun for real light shafts. Only rendered by Forward+.
func _build_fog_volume() -> void:
	fog_volume = FogVolume.new()
	fog_volume.name = "GroundFog"
	fog_volume.size = Vector3(2600.0, 260.0, 2600.0)
	fog_volume.position = Vector3(0.0, 70.0, 0.0)

	var fm := FogMaterial.new()
	fm.density = 0.055
	fm.albedo = Color(0.90, 0.94, 1.0)
	fm.height_falloff = 0.42
	fm.edge_fade = 0.30
	fm.emission = Color(0.0, 0.0, 0.0)
	fog_volume.material = fm
	add_child(fog_volume)


func _build_sun() -> void:
	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.light_color = Color(1.0, 0.96, 0.90)
	sun.light_energy = 1.25
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 220.0
	sun.directional_shadow_split_1 = 0.08
	sun.directional_shadow_split_2 = 0.22
	sun.directional_shadow_split_3 = 0.5
	sun.shadow_bias = 0.045
	sun.shadow_normal_bias = 1.6
	sun.shadow_blur = 1.1
	sun.light_angular_distance = 0.35
	add_child(sun)


# ------------------------------------------------------------------ animation

func _process(delta: float) -> void:
	if day_night_enabled and BaseWorldSettings.animations_enabled:
		var minutes: float = maxf(0.5, BaseWorldSettings.day_length_minutes)
		time_of_day = fmod(time_of_day + delta * (24.0 / (minutes * 60.0)), 24.0)
		update_atmosphere()


func set_time_of_day(hours: float) -> void:
	time_of_day = fmod(maxf(hours, 0.0), 24.0)
	update_atmosphere()


## Places the sun, tints the sky and fog. Cheap enough to run every frame.
func update_atmosphere() -> void:
	if sun == null or sky_material == null:
		return

	# 6:00 sunrise in the east, 12:00 overhead, 18:00 sunset in the west
	var day_t: float = clampf((time_of_day - 6.0) / 12.0, 0.0, 1.0)
	var ang: float = day_t * PI
	var elevation: float = sin(ang)
	var sun_dir := Vector3(cos(ang), elevation * 0.98, 0.42).normalized()
	sun.look_at_from_position(sun_dir * 600.0, Vector3.ZERO, Vector3.UP)

	_night_factor = 1.0 - smoothstep(-0.18, 0.10, elevation)
	_warmth = smoothstep(0.0, 0.22, elevation) * (1.0 - smoothstep(0.22, 0.55, elevation))

	# ---- sun light
	var sun_color := Color(1.0, 0.96, 0.90).lerp(Color(1.0, 0.66, 0.38), _warmth)
	sun_color = sun_color.lerp(Color(0.55, 0.66, 0.95), _night_factor)
	sun.light_color = sun_color
	var energy: float = lerpf(1.35, 0.0, _night_factor)
	energy = maxf(energy, 0.06)
	sun.light_energy = energy
	sun.visible = elevation > -0.25

	# ---- sky
	var zenith: Color = DAY_ZENITH.lerp(DUSK_ZENITH, _warmth).lerp(NIGHT_ZENITH, _night_factor)
	var horizon: Color = DAY_HORIZON.lerp(DUSK_HORIZON, _warmth).lerp(NIGHT_HORIZON, _night_factor)
	sky_material.set_shader_parameter("zenith_color", zenith)
	sky_material.set_shader_parameter("horizon_color", horizon)
	sky_material.set_shader_parameter("ground_color", horizon.darkened(0.55))
	sky_material.set_shader_parameter("sun_color", sun_color)
	sky_material.set_shader_parameter("cloud_light", horizon.lightened(0.25))
	sky_material.set_shader_parameter("cloud_dark", zenith.darkened(0.15))
	sky_material.set_shader_parameter("star_amount", _night_factor)
	sky_material.set_shader_parameter("horizon_haze", lerpf(0.30, 0.55, _night_factor))
	sky_material.set_shader_parameter("animated", BaseWorldSettings.animations_enabled)

	# ---- fog follows the sky so the horizon always dissolves into it
	var fog_color: Color = DAY_FOG.lerp(DUSK_FOG, _warmth * 0.85).lerp(NIGHT_FOG, _night_factor)
	environment.fog_light_color = fog_color
	environment.fog_light_energy = lerpf(1.0, 0.55, _night_factor)
	environment.volumetric_fog_albedo = fog_color.lightened(0.15)
	environment.ambient_light_energy = lerpf(1.0, 0.35, _night_factor)


# ------------------------------------------------------------------ settings

func apply_preset() -> void:
	var preset := BaseWorldSettings.quality
	var forward := not BaseWorldSettings.is_low_feature_renderer()
	var rd := BaseWorldSettings.render_distance()

	# volumetric fog needs Forward+; everywhere else the height fog carries the look
	var want_volumetric: bool = bool(BaseWorldSettings.preset_value("volumetric_fog", true)) and forward
	environment.volumetric_fog_enabled = want_volumetric
	environment.volumetric_fog_length = rd * 1.25
	environment.volumetric_fog_density = 0.008 if want_volumetric else 0.0
	if fog_volume != null:
		fog_volume.visible = want_volumetric

	# The fog is tied to the draw distance: by the time the world stops drawing, the
	# haze has already eaten it, so the edge is never visible.
	var fog_quality := int(BaseWorldSettings.preset_value("fog_quality", 2))
	var base_density: float = [1.05, 0.92, 0.85, 0.78][clampi(fog_quality, 0, 3)]
	environment.fog_density = base_density / maxf(40.0, rd)
	environment.fog_height_density = [0.034, 0.026, 0.020, 0.016][clampi(fog_quality, 0, 3)]
	environment.fog_aerial_perspective = 0.55
	if fog_volume != null and fog_volume.material is FogMaterial:
		var fm := fog_volume.material as FogMaterial
		fm.density = [0.030, 0.042, 0.055, 0.070][clampi(fog_quality, 0, 3)]

	environment.ssao_enabled = bool(BaseWorldSettings.preset_value("ssao", false)) and forward
	environment.ssil_enabled = bool(BaseWorldSettings.preset_value("ssil", false)) and forward
	environment.ssr_enabled = bool(BaseWorldSettings.preset_value("ssr", false)) and forward
	if environment.ssao_enabled:
		environment.ssao_radius = 1.4
		environment.ssao_intensity = 1.6
		environment.ssao_power = 1.4
		environment.ssao_detail = 0.6
		environment.ssao_light_affect = 0.15

	environment.glow_enabled = preset >= BaseWorldSettings.Quality.MEDIUM
	environment.glow_intensity = 0.32 if preset >= BaseWorldSettings.Quality.HIGH else 0.22

	# shadows
	sun.shadow_enabled = preset >= BaseWorldSettings.Quality.MEDIUM
	sun.directional_shadow_max_distance = minf(float(BaseWorldSettings.preset_value("shadow_distance", 220.0)), rd * 1.5)
	sun.directional_shadow_mode = (
		DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS if preset >= BaseWorldSettings.Quality.HIGH
		else DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	)
	if BaseWorldSettings.is_mobile_platform() and preset <= BaseWorldSettings.Quality.LOW:
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL

	sky_material.set_shader_parameter("animated", BaseWorldSettings.animations_enabled)
	sky_material.set_shader_parameter("cloud_coverage", 0.42)
	sky_material.set_shader_parameter("cloud_scale", 2.6)


func _on_quality_changed(_preset: int) -> void:
	apply_preset()


func _on_animations_changed(_enabled: bool) -> void:
	sky_material.set_shader_parameter("animated", _enabled)


func _on_options_changed() -> void:
	update_atmosphere()

## Reactions to the shared options (see BaseWorldSettings.add_listener).
func on_baseworld_settings(kind: String) -> void:
	match kind:
		"quality":
			_on_quality_changed(BaseWorldSettings.quality)
		"animations":
			_on_animations_changed(BaseWorldSettings.animations_enabled)
		"options":
			_on_options_changed()
