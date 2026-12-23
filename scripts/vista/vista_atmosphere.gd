class_name VistaAtmosphere
extends Node3D
## Sky, sun, moon, fog and mist.
##
## The "ground to sky" fog is built from four layers that share one colour
## ramp so they blend into a single body of air:
##   1. exponential depth fog          (air you look through)
##   2. height fog                     (dense at the valley floor, thinning up)
##   3. volumetric fog + FogVolume     (light shafts between the ridges)
##   4. drifting mist sheets           (the low, moving layer near the ground)
## The sky shader adds the matching horizon haze so the terrain fog has
## something to dissolve into instead of ending at a hard line.

signal time_changed(hours: float)

const DAY_HOURS := 24.0
const MIST_HEIGHTS := [3.0, 22.0, 55.0]

var env: Environment
var world_env: WorldEnvironment
var sun: DirectionalLight3D
var moon: DirectionalLight3D
var sky_material: ShaderMaterial
var fog_volume: FogVolume
var fog_material: FogMaterial

var time_of_day: float = 8.6          ## hours, 0..24
var _cloud_offset := Vector2.ZERO
## The web build runs on the Compatibility renderer, which has no SSAO, SSIL,
## SSR or volumetric fog. Without those, the same ambient level reads flat and
## washed out, so the exposure is pulled down and the contrast pushed up.
var _compat := false
var base_height: float = 0.0          ## altitude the fog sits on
var _mist: Array[MeshInstance3D] = []
var _seed_phase: float = 1.7
var _mist_material: ShaderMaterial
var _camera: Camera3D

func _ready() -> void:
	_compat = OS.has_feature("web")
	_build_environment()
	_build_lights()
	_build_mist()
	VistaSettings.quality_changed.connect(func(_t: int) -> void: apply_tier())
	VistaSettings.display_changed.connect(_apply_display)
	apply_tier()

# ------------------------------------------------------------ environment ---

func _build_environment() -> void:
	env = Environment.new()
	env.background_mode = Environment.BG_SKY

	sky_material = ShaderMaterial.new()
	sky_material.shader = load("res://shaders/vista_sky.gdshader")
	var sky := Sky.new()
	sky.sky_material = sky_material
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	env.sky = sky

	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.ambient_light_energy = 0.9
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY

	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 0.95
	env.tonemap_white = 6.0

	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color(0.70, 0.78, 0.87)
	env.fog_light_energy = 1.0
	env.fog_sun_scatter = 0.22
	env.fog_aerial_perspective = 0.55
	env.fog_sky_affect = 0.32
	env.fog_height = 40.0
	env.fog_height_density = 0.035

	env.glow_enabled = true
	env.glow_intensity = 0.55
	env.glow_strength = 1.0
	env.glow_bloom = 0.05
	env.glow_hdr_threshold = 1.15
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT

	env.adjustment_enabled = true
	env.adjustment_brightness = 1.0
	env.adjustment_contrast = 1.04 if not _compat else 1.18
	env.adjustment_saturation = 1.06 if not _compat else 1.12

	env.ssao_enabled = true
	env.ssao_radius = 1.4
	env.ssao_intensity = 2.2
	env.ssao_power = 1.6
	env.ssao_detail = 0.6
	env.ssao_horizon = 0.06
	env.ssao_sharpness = 0.98
	env.ssao_light_affect = 0.15

	env.ssil_enabled = true
	env.ssil_radius = 5.0
	env.ssil_intensity = 1.0
	env.ssil_sharpness = 0.98
	env.ssil_normal_rejection = 1.0

	env.ssr_enabled = true
	env.ssr_max_steps = 56
	env.ssr_fade_in = 0.12
	env.ssr_fade_out = 1.6
	env.ssr_depth_tolerance = 0.25

	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.012
	env.volumetric_fog_albedo = Color(0.86, 0.90, 0.95)
	env.volumetric_fog_emission = Color(0.0, 0.0, 0.0)
	env.volumetric_fog_anisotropy = 0.35
	env.volumetric_fog_length = 110.0
	env.volumetric_fog_gi_inject = 0.6
	env.volumetric_fog_ambient_inject = 0.12
	env.volumetric_fog_sky_affect = 0.25

	world_env = WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	world_env.environment = env
	add_child(world_env)

func _build_lights() -> void:
	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.light_energy = 1.35
	sun.light_color = Color(1.0, 0.96, 0.90)
	sun.light_angular_distance = 0.6
	sun.shadow_enabled = true
	sun.shadow_bias = 0.045
	sun.shadow_normal_bias = 1.4
	sun.shadow_blur = 1.1
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_split_1 = 0.06
	sun.directional_shadow_split_2 = 0.16
	sun.directional_shadow_split_3 = 0.42
	sun.directional_shadow_blend_splits = true
	sun.directional_shadow_fade_start = 0.85
	sun.directional_shadow_pancake_size = 60.0
	sun.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_AND_SKY
	add_child(sun)

	moon = DirectionalLight3D.new()
	moon.name = "Moon"
	moon.light_energy = 0.0
	moon.light_color = Color(0.62, 0.72, 0.95)
	moon.light_angular_distance = 0.4
	moon.shadow_enabled = false
	moon.sky_mode = DirectionalLight3D.SKY_MODE_SKY_ONLY
	add_child(moon)

	fog_volume = FogVolume.new()
	fog_volume.name = "GroundFog"
	fog_material = FogMaterial.new()
	fog_material.density = 0.02
	fog_material.albedo = Color(0.88, 0.92, 0.97)
	fog_material.height_falloff = 0.055
	fog_material.edge_fade = 0.35
	fog_volume.material = fog_material
	fog_volume.shape = RenderingServer.FOG_VOLUME_SHAPE_BOX
	fog_volume.size = Vector3(1400.0, 130.0, 1400.0)
	fog_volume.position = Vector3(0.0, 70.0, 0.0)
	add_child(fog_volume)

# ------------------------------------------------------------------ mist ---

func _build_mist() -> void:
	_mist_material = ShaderMaterial.new()
	_mist_material.shader = load("res://shaders/vista_mist.gdshader")
	var nz := FastNoiseLite.new()
	nz.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	nz.seed = 4711
	nz.frequency = 0.045
	nz.fractal_octaves = 4
	var tex := NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.noise = nz
	_mist_material.set_shader_parameter("mist_tex", tex)

	var alphas := [0.16, 0.11, 0.07]
	var scales := [0.012, 0.006, 0.003]
	for i in range(3):
		var plane := PlaneMesh.new()
		plane.size = Vector2(2600.0, 2600.0)
		plane.subdivide_width = 0
		plane.subdivide_depth = 0
		var mi := MeshInstance3D.new()
		mi.name = "MistLayer%d" % i
		mi.mesh = plane
		var mat: ShaderMaterial = _mist_material.duplicate() as ShaderMaterial
		mat.set_shader_parameter("layer_alpha", alphas[i])
		mat.set_shader_parameter("uv_scale", scales[i])
		mat.set_shader_parameter("layer_seed", float(i) * 13.7)
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		mi.extra_cull_margin = 4000.0
		mi.visible = false
		mi.position = Vector3(0.0, MIST_HEIGHTS[i], 0.0)
		add_child(mi)
		_mist.append(mi)

# ----------------------------------------------------------------- apply ---

func apply_tier() -> void:
	var t: Dictionary = VistaSettings.tier()
	env.ssao_enabled = bool(t["ssao"])
	env.ssil_enabled = bool(t["ssil"]) and bool(t["ssao"])
	env.ssr_enabled = bool(t["ssr"])
	env.glow_enabled = bool(t["glow"])
	env.volumetric_fog_enabled = bool(t["vol_fog"])
	env.sdfgi_enabled = bool(t["sdfgi"])
	if env.sdfgi_enabled:
		env.sdfgi_cascades = 4
		env.sdfgi_min_cell_size = 0.4
		env.sdfgi_max_distance = 320.0
		env.sdfgi_energy = 1.0
		env.sdfgi_use_occlusion = true
	fog_volume.visible = bool(t["vol_fog"])
	for m in _mist:
		m.visible = bool(t["mist"])
	sun.directional_shadow_max_distance = float(t["shadow_distance"])
	sun.shadow_blur = 1.0 + float(t["shadow_quality"]) * 0.15
	sky_material.set_shader_parameter("cloud_quality", 1.0 if VistaSettings.is_high_end() else 0.0)
	_apply_display()

func _apply_display() -> void:
	if env == null:
		return
	var s: float = VistaSettings.fog_density
	env.fog_density = float(VistaSettings.tier_value("fog")) * s
	env.fog_height_density = 0.035 * s
	env.fog_aerial_perspective = 0.55 * clampf(s, 0.0, 1.4)
	env.volumetric_fog_density = 0.012 * s
	fog_material.density = 0.02 * s
	for m in _mist:
		m.visible = m.visible and s > 0.02

# ------------------------------------------------------------- lifecycle ---

func set_base_height(h: float) -> void:
	base_height = h
	env.fog_height = h + 42.0
	fog_volume.position = Vector3(0.0, h + 70.0, 0.0)

func attach_camera(cam: Camera3D) -> void:
	_camera = cam
	_apply_camera()

func _apply_camera() -> void:
	if _camera != null:
		_camera.fov = VistaSettings.fov
		_camera.far = float(VistaSettings.tier_value("far"))

func _process(delta: float) -> void:
	if VistaSettings.day_length > 0.01 and VistaSettings.animations_active():
		time_of_day = fmod(time_of_day + delta * DAY_HOURS / (VistaSettings.day_length * 60.0), DAY_HOURS)
		if time_of_day < 0.0:
			time_of_day += DAY_HOURS
	if VistaSettings.animations_active():
		_cloud_offset += Vector2(0.0035, 0.0016) * delta * VistaSettings.animation_scale()
	sky_material.set_shader_parameter("cloud_offset", _cloud_offset)
	_update_sun()
	_update_mist(delta)

func set_time(hours: float) -> void:
	time_of_day = fmod(hours + DAY_HOURS, DAY_HOURS)
	_update_sun()

func _update_sun() -> void:
	var a: float = (time_of_day - 6.0) / 12.0 * PI
	var elev: float = sin(a)
	var dir := Vector3(cos(a) * 0.86, elev, 0.44).normalized()
	var day: float = clampf(smoothstep(-0.08, 0.22, elev), 0.0, 1.0)
	var dusk: float = clampf(1.0 - absf(elev) * 4.5, 0.0, 1.0)

	# Warm, low sun near the horizon; neutral and strong overhead.
	var warm := Color(1.0, 0.52, 0.26)
	var noon := Color(1.0, 0.97, 0.92)
	sun.light_color = warm.lerp(noon, clampf(smoothstep(0.0, 0.45, elev), 0.0, 1.0))
	sun.light_energy = maxf(0.0, lerpf(0.15, 1.45, day)) * (1.0 - 0.25 * dusk)
	sun.shadow_enabled = day > 0.02
	sun.visible = day > 0.005
	if sun.visible:
		sun.transform = Transform3D(Basis.looking_at(-dir, Vector3.UP), Vector3.ZERO)

	moon.light_energy = (1.0 - day) * 0.22
	moon.visible = moon.light_energy > 0.01
	if moon.visible:
		var mdir: Vector3 = -dir
		moon.transform = Transform3D(Basis.looking_at(-mdir, Vector3.UP), Vector3.ZERO)

	env.ambient_light_energy = lerpf(0.30, 0.95 if not _compat else 0.52, day)
	env.fog_light_color = Color(0.42, 0.50, 0.62).lerp(Color(0.72, 0.79, 0.88), day)
	env.fog_sun_scatter = lerpf(0.05, 0.24, day)
	env.tonemap_exposure = lerpf(1.55, 0.95 if not _compat else 0.78, day)

	sky_material.set_shader_parameter("sun_dir", dir)
	sky_material.set_shader_parameter("sun_color", sun.light_color)
	sky_material.set_shader_parameter("sun_energy", maxf(0.05, day))
	sky_material.set_shader_parameter("night_factor", 1.0 - day)
	sky_material.set_shader_parameter("dusk_factor", dusk)
	sky_material.set_shader_parameter("moon_dir", -dir)
	sky_material.set_shader_parameter("haze_strength", clampf(0.75 + VistaSettings.fog_density * 0.45, 0.2, 1.6))
	sky_material.set_shader_parameter("cloud_cover", clampf(0.36 + 0.16 * sin(float(_seed_phase)), 0.2, 0.72))
	time_changed.emit(time_of_day)

func _update_mist(delta: float) -> void:
	if _camera == null:
		return
	var base := Vector3(_camera.global_position.x, 0.0, _camera.global_position.z)
	for i in range(_mist.size()):
		var m: MeshInstance3D = _mist[i]
		if not m.visible:
			continue
		m.global_position = Vector3(base.x, base_height + float(MIST_HEIGHTS[i]), base.z)
		if VistaSettings.animations_active():
			var drift: float = delta * (0.6 + 0.4 * float(i)) * VistaSettings.animation_scale()
			m.rotate_y(drift * 0.004)
		var mat: ShaderMaterial = m.material_override as ShaderMaterial
		if mat == null:
			continue
		mat.set_shader_parameter("cam_pos", _camera.global_position)
		mat.set_shader_parameter("mist_alpha", VistaSettings.fog_density)
