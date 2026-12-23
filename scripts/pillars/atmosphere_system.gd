extends Node3D
class_name AtmosphereSystem
##
## PILLAR 3 of 4 — VIRTUAL WORLD
## -----------------------------------------------------------------------------
## Sky, sun, moon, weather and the signature "light fog from the ground to the
## sky" look.
##
## The fog is built from four cooperating layers, which is what makes it read as
## real atmosphere instead of a flat grey wash:
##
##   1. HEIGHT FOG      - volumetric fog whose density falls off with altitude.
##                        Dense in the valleys, gone above the peaks. This is the
##                        literal "ground to sky" gradient.
##   2. DEPTH FOG       - aerial perspective: distant ridges fade into haze while
##                        the sky above them stays clear (fog_sky_affect = 0).
##   3. GROUND MIST     - soft billboard puffs drifting in the low ground, so the
##                        fog has visible movement near the camera.
##   4. SKY GRADIENT    - a physically based sky whose horizon warms and cools
##                        with the sun, giving the fog something to be coloured by.
##
## The renderer is detected at runtime: volumetric fog only exists on Forward+,
## so on the Mobile renderer layer 1 is skipped and layers 2-4 carry the look.
##
## PUBLIC API (stable for other agents):
##   setup(world_environment, sun, terrain)  -> wire up, or let it build its own
##   set_quality(tier, animations)           -> graphics tier + animation switch
##   set_time_of_day(hours)                  -> 0..24
##   get_time_of_day()                       -> float
##   set_fog_density(0..2)                   -> player-facing fog slider
##   get_wind_direction() / get_wind_strength()
##   follow(target)                          -> keep mist centred on the player
## -----------------------------------------------------------------------------

signal time_changed(hours: float)

@export_group("Sky")
## Sun elevation at noon, in degrees. 68 gives long dramatic shadows.
@export var max_sun_elevation: float = 66.0
## Hours of game time that pass per real minute. 0 freezes the cycle.
@export var day_cycle_speed: float = 1.5
## Time of day the world starts at (0-24).
@export var start_hour: float = 7.6
@export var sun_energy: float = 2.1
@export var moon_energy: float = 0.24
@export var sky_energy: float = 1.0

@export_group("Fog")
## Master fog strength multiplier, 0..2. This is what the player slider drives.
@export var fog_density_scale: float = 1.0
## Ground-level volumetric fog density.
@export var volumetric_density: float = 0.016
## Altitude (metres) above which the volumetric fog has fully thinned out.
@export var fog_ceiling: float = 120.0
## How fast density falls off above `fog_ceiling`. Higher = sharper ceiling.
@export var fog_falloff: float = 0.055
## Depth-fog density: the haze that swallows distant ridges.
## Tuned for the 100 m render distance: at 100 m about three quarters of the
## view is fog, so the terrain cut-off dissolves instead of showing an edge.
@export var depth_fog_density: float = 0.0135
## Height where depth fog starts thinning.
@export var depth_fog_height: float = 55.0
@export var depth_fog_height_density: float = 0.012
@export var fog_anisotropy: float = 0.35

@export_group("Ground Mist")
@export var mist_enabled: bool = true
@export var mist_amount: int = 110
@export var mist_lifetime: float = 26.0
@export var mist_extent: float = 190.0
@export var mist_height: float = 26.0
@export var mist_opacity: float = 0.16

@export_group("Wind")
@export var wind_direction: Vector2 = Vector2(0.92, 0.39)
@export var wind_strength: float = 1.0

# -----------------------------------------------------------------------------
var world_environment: WorldEnvironment
var environment: Environment
var sky: Sky
var sky_material: PhysicalSkyMaterial
var sun: DirectionalLight3D
var moon: DirectionalLight3D
var mist: GPUParticles3D

var _time_of_day: float = 8.0
var _quality_tier: int = 2
var _animations: bool = true
var _supports_volumetric: bool = true
var _render_method: String = "forward_plus"
var _terrain: TerrainSystem
var _mist_texture: GradientTexture2D
var _mist_pivot: Node3D
var _has_height_fog: bool = false
var _has_vol_height: bool = false

const HOURS_PER_DAY := 24.0


# -----------------------------------------------------------------------------
# SETUP
# -----------------------------------------------------------------------------
## Build (or adopt) the world environment, sky, sun, moon and mist.
## Pass null for anything you already have in your own scene.
func setup(p_world_environment: WorldEnvironment = null,
		p_sun: DirectionalLight3D = null,
		p_terrain: TerrainSystem = null) -> void:
	_terrain = p_terrain
	_render_method = _detect_render_method()
	_supports_volumetric = (_render_method == "forward_plus")

	world_environment = p_world_environment
	if world_environment == null:
		world_environment = WorldEnvironment.new()
		world_environment.name = "WorldEnvironment"
		add_child(world_environment)

	_build_environment()
	_build_sky()

	sun = p_sun
	if sun == null:
		sun = DirectionalLight3D.new()
		sun.name = "Sun"
		add_child(sun)
	_configure_sun()

	_build_moon()
	_build_mist()

	set_time_of_day(start_hour)
	apply_quality(_quality_tier, _animations)


func _detect_render_method() -> String:
	# Godot applies the platform override (rendering_method.mobile) to the base
	# setting at boot, so this returns the method actually in use. Volumetric fog
	# only exists on Forward+, so everything else has to fall back to depth fog.
	var method := str(ProjectSettings.get_setting(
			"rendering/renderer/rendering_method", "forward_plus"))
	if method.is_empty():
		return "forward_plus"
	return method


func _build_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY

	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.0
	env.tonemap_white = 6.0

	# --- depth fog: aerial perspective on distant terrain -------------------
	env.fog_enabled = true
	env.fog_light_color = Color(0.70, 0.78, 0.86)
	env.fog_light_energy = 0.85
	env.fog_sun_scatter = 0.28
	env.fog_density = depth_fog_density
	env.fog_aerial_perspective = 0.35
	env.fog_sky_affect = 0.0
	_has_height_fog = _has_prop(env, "fog_height")
	if _has_height_fog:
		env.set("fog_height", depth_fog_height)
		env.set("fog_height_density", depth_fog_height_density)

	# --- volumetric fog: the ground-to-sky gradient ------------------------
	if _supports_volumetric:
		env.volumetric_fog_enabled = true
		env.volumetric_fog_density = volumetric_density
		env.volumetric_fog_albedo = Color(0.94, 0.96, 1.0)
		env.volumetric_fog_emission = Color(0.0, 0.0, 0.0)
		env.volumetric_fog_emission_energy = 0.0
		env.volumetric_fog_anisotropy = fog_anisotropy
		env.volumetric_fog_length = 260.0
		env.volumetric_fog_detail_spread = 1.6
		env.volumetric_fog_ambient_inject = 0.55
		env.volumetric_fog_sky_affect = 0.0
		env.volumetric_fog_temporal_reprojection_enabled = true
		env.volumetric_fog_temporal_reprojection_amount = 0.9
		_has_vol_height = _has_prop(env, "volumetric_fog_height")
		if _has_vol_height:
			env.set("volumetric_fog_height", fog_ceiling)
			env.set("volumetric_fog_height_density", fog_falloff)

	# --- post ---------------------------------------------------------------
	env.glow_enabled = true
	env.glow_intensity = 0.42
	env.glow_bloom = 0.06
	env.glow_hdr_threshold = 1.15
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT

	env.adjustment_enabled = true
	env.adjustment_brightness = 1.0
	env.adjustment_contrast = 1.04
	env.adjustment_saturation = 1.06

	world_environment.environment = env
	environment = env


func _build_sky() -> void:
	sky = Sky.new()
	sky_material = PhysicalSkyMaterial.new()
	sky_material.rayleigh_coefficient = 2.2
	sky_material.rayleigh_color = Color(0.30, 0.44, 0.72)
	sky_material.mie_coefficient = 0.004
	sky_material.mie_eccentricity = 0.82
	sky_material.mie_color = Color(1.0, 0.94, 0.86)
	sky_material.turbidity = 5.2
	sky_material.sun_disk_scale = 1.4
	sky_material.ground_color = Color(0.18, 0.20, 0.17)
	sky_material.energy_multiplier = sky_energy
	sky_material.use_debanding = true
	sky.sky_material = sky_material
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	sky.process_mode = Sky.PROCESS_MODE_AUTOMATIC
	environment.sky = sky
	environment.background_mode = Environment.BG_SKY


func _configure_sun() -> void:
	sun.light_energy = sun_energy
	sun.light_color = Color(1.0, 0.97, 0.92)
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 420.0
	sun.directional_shadow_split_1 = 0.06
	sun.directional_shadow_split_2 = 0.18
	sun.directional_shadow_split_3 = 0.45
	sun.directional_shadow_blend_splits = true
	sun.shadow_bias = 0.035
	sun.shadow_normal_bias = 1.4
	sun.shadow_blur = 1.1
	sun.light_angular_distance = 0.6
	sun.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_AND_SKY


func _build_moon() -> void:
	moon = DirectionalLight3D.new()
	moon.name = "Moon"
	moon.light_energy = 0.0
	moon.light_color = Color(0.62, 0.72, 1.0)
	moon.shadow_enabled = false
	moon.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	add_child(moon)


# -----------------------------------------------------------------------------
# GROUND MIST
# -----------------------------------------------------------------------------
func _build_mist() -> void:
	_mist_pivot = Node3D.new()
	_mist_pivot.name = "MistPivot"
	add_child(_mist_pivot)

	_mist_texture = _make_puff_texture()

	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)

	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_MIX
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.billboard_keep_scale = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.disable_receive_shadows = true
	mat.vertex_color_use_as_albedo = true
	mat.albedo_texture = _mist_texture
	mat.albedo_color = Color(1, 1, 1, 1)
	quad.material = mat

	mist = GPUParticles3D.new()
	mist.name = "GroundMist"
	mist.amount = mist_amount
	mist.lifetime = mist_lifetime
	mist.preprocess = mist_lifetime * 0.5
	mist.fixed_fps = 30
	mist.interpolate = true
	mist.draw_pass_1 = quad
	mist.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mist.visibility_aabb = AABB(Vector3(-mist_extent, -60.0, -mist_extent),
			Vector3(mist_extent * 2.0, mist_height + 80.0, mist_extent * 2.0))

	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(mist_extent, 6.0, mist_extent)
	pm.direction = Vector3(1.0, 0.0, 0.2)
	pm.spread = 35.0
	pm.initial_velocity_min = 0.25
	pm.initial_velocity_max = 1.15
	pm.gravity = Vector3(0.0, 0.06, 0.0)
	pm.damping_min = 0.05
	pm.damping_max = 0.2
	pm.scale_min = 16.0
	pm.scale_max = 44.0
	pm.scale_curve = _make_scale_curve()
	pm.color = Color(1.0, 1.0, 1.0, mist_opacity)
	pm.color_ramp = _make_fade_ramp()
	pm.particle_flag_align_y = false
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 0.6
	pm.turbulence_noise_scale = 3.2
	pm.turbulence_influence_min = 0.03
	pm.turbulence_influence_max = 0.09
	mist.process_material = pm

	_mist_pivot.add_child(mist)


func _make_puff_texture() -> GradientTexture2D:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.55, 1.0])
	g.colors = PackedColorArray([
		Color(1, 1, 1, 1.0),
		Color(1, 1, 1, 0.55),
		Color(1, 1, 1, 0.0),
	])
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	tex.width = 128
	tex.height = 128
	return tex


func _make_scale_curve() -> CurveTexture:
	var c := Curve.new()
	c.add_point(Vector2(0.0, 0.45))
	c.add_point(Vector2(0.3, 1.0))
	c.add_point(Vector2(1.0, 1.35))
	var ct := CurveTexture.new()
	ct.curve = c
	return ct


func _make_fade_ramp() -> GradientTexture1D:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.18, 0.72, 1.0])
	g.colors = PackedColorArray([
		Color(1, 1, 1, 0.0),
		Color(1, 1, 1, 1.0),
		Color(1, 1, 1, 1.0),
		Color(1, 1, 1, 0.0),
	])
	var t := GradientTexture1D.new()
	t.gradient = g
	return t


# -----------------------------------------------------------------------------
# PER FRAME
# -----------------------------------------------------------------------------
func _process(delta: float) -> void:
	if day_cycle_speed > 0.0 and _animations:
		_time_of_day = fposmod(_time_of_day + day_cycle_speed * delta / 60.0, HOURS_PER_DAY)
		_apply_sun()
		time_changed.emit(_time_of_day)


## Keep the mist volume around the player so it never runs out.
func follow(target: Vector3) -> void:
	if _mist_pivot != null:
		_mist_pivot.global_position = Vector3(target.x, target.y, target.z)


# -----------------------------------------------------------------------------
# TIME OF DAY
# -----------------------------------------------------------------------------
func set_time_of_day(hours: float) -> void:
	_time_of_day = fposmod(hours, HOURS_PER_DAY)
	_apply_sun()
	time_changed.emit(_time_of_day)


func get_time_of_day() -> float:
	return _time_of_day


func _apply_sun() -> void:
	if sun == null:
		return
	# 06:00 -> sunrise on the east horizon, 12:00 -> zenith-ish, 18:00 -> sunset.
	var t := (_time_of_day - 6.0) / 12.0
	var elev := sin(t * PI) * max_sun_elevation
	var azim := lerpf(-98.0, 98.0, clampf(t, -0.35, 1.35))
	sun.rotation_degrees = Vector3(-elev, azim, 0.0)

	var day := clampf(elev / maxf(max_sun_elevation * 0.55, 1.0), 0.0, 1.0)
	var golden := clampf(1.0 - absf(elev) / 26.0, 0.0, 1.0)
	if elev < -4.0:
		golden = 0.0

	# Warm at the horizon, neutral at noon, off at night.
	var warm := Color(1.0, 0.50, 0.24)
	var neutral := Color(1.0, 0.975, 0.93)
	sun.light_color = warm.lerp(neutral, smoothstep(0.0, 0.85, day))
	sun.light_energy = sun_energy * smoothstep(-2.0, 12.0, elev) * (0.55 + 0.45 * day)
	# The light node stays in the tree even at night: the sky material reads its
	# direction to place the sun disk, so hiding it would break the sky.

	# Moon: opposite the sun, cool and faint.
	if moon != null:
		moon.rotation_degrees = Vector3(-(-elev), azim + 180.0, 0.0)
		var night := clampf(-elev / 30.0, 0.0, 1.0)
		moon.light_energy = moon_energy * night

	# Ambient: bright blue day, deep blue night, warm at dusk.
	var night_amb := Color(0.10, 0.13, 0.22)
	var day_amb := Color(0.72, 0.82, 0.95)
	var dusk_amb := Color(0.42, 0.32, 0.30)
	var amb := night_amb.lerp(day_amb, smoothstep(-6.0, 22.0, elev))
	amb = amb.lerp(dusk_amb, golden * 0.45)
	if environment != null:
		environment.ambient_light_energy = lerpf(0.22, 1.0, smoothstep(-8.0, 18.0, elev))
		# Fog takes the colour of the air, so it must follow the sun too.
		var fog_col := Color(0.14, 0.17, 0.26).lerp(Color(0.72, 0.80, 0.88),
				smoothstep(-6.0, 20.0, elev))
		fog_col = fog_col.lerp(Color(0.86, 0.62, 0.45), golden * 0.55)
		environment.fog_light_color = fog_col
		environment.fog_sun_scatter = lerpf(0.05, 0.32, day)
		if environment.volumetric_fog_enabled:
			environment.volumetric_fog_albedo = Color(0.92, 0.95, 1.0)
	if sky_material != null:
		sky_material.rayleigh_color = Color(0.16, 0.22, 0.42).lerp(
				Color(0.32, 0.47, 0.78), smoothstep(-4.0, 20.0, elev))
		sky_material.turbidity = lerpf(7.5, 4.2, smoothstep(-4.0, 24.0, elev))
		sky_material.mie_color = Color(1.0, 0.72, 0.46).lerp(
				Color(1.0, 0.95, 0.88), smoothstep(0.0, 18.0, elev))
		sky_material.ground_color = amb * 0.6
		sky_material.energy_multiplier = lerpf(0.35, sky_energy, smoothstep(-8.0, 14.0, elev))


# -----------------------------------------------------------------------------
# QUALITY
# -----------------------------------------------------------------------------
## tier: 0 low, 1 medium, 2 high, 3 ultra. `animations` gates the day cycle.
func apply_quality(tier: int, animations: bool) -> void:
	_quality_tier = clampi(tier, 0, 3)
	_animations = animations
	if environment == null:
		return

	var vol_on := false
	var ssao := false
	var glow := false
	var shadow := false

	match _quality_tier:
		0:
			vol_on = false
			ssao = false
			glow = false
			shadow = false
		1:
			vol_on = false
			ssao = false
			glow = true
			shadow = true
		2:
			vol_on = _supports_volumetric
			ssao = true
			glow = true
			shadow = true
		_:
			vol_on = _supports_volumetric
			ssao = true
			glow = true
			shadow = true

	# --- volumetric (ground-to-sky) fog ------------------------------------
	if _has_prop(environment, "volumetric_fog_enabled"):
		environment.volumetric_fog_enabled = vol_on
	if vol_on:
		environment.volumetric_fog_density = volumetric_density * fog_density_scale
		environment.volumetric_fog_length = 260.0 if _quality_tier >= 2 else 160.0
		if _has_vol_height:
			environment.set("volumetric_fog_height", fog_ceiling)
			environment.set("volumetric_fog_height_density", fog_falloff)

	# --- depth fog always carries at least some of the look ----------------
	environment.fog_enabled = true
	environment.fog_density = depth_fog_density * fog_density_scale
	if _has_height_fog:
		environment.set("fog_height", depth_fog_height)
		environment.set("fog_height_density", depth_fog_height_density)
	# Without volumetric fog the depth fog must do more work.
	if not vol_on:
		environment.fog_density = depth_fog_density * fog_density_scale * 2.6
		environment.fog_aerial_perspective = 0.55

	# --- SSAO --------------------------------------------------------------
	if _has_prop(environment, "ssao_enabled"):
		environment.ssao_enabled = ssao
		if ssao:
			environment.ssao_radius = 1.4
			environment.ssao_intensity = 1.6
			environment.ssao_power = 1.5
			environment.ssao_detail = 0.5

	if _has_prop(environment, "ssil_enabled"):
		environment.ssil_enabled = (_quality_tier >= 3)

	if _has_prop(environment, "glow_enabled"):
		environment.glow_enabled = glow
		environment.glow_intensity = 0.42 if _quality_tier >= 2 else 0.30

	# --- sun shadows -------------------------------------------------------
	if sun != null:
		sun.shadow_enabled = shadow
		sun.directional_shadow_max_distance = 420.0 if _quality_tier >= 2 else 200.0
		sun.directional_shadow_mode = (DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
				if _quality_tier >= 2 else DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS)

	# --- mist --------------------------------------------------------------
	if mist != null:
		mist.emitting = mist_enabled and _quality_tier >= 1
		mist.amount = mist_amount if _quality_tier >= 2 else int(mist_amount * 0.45)
		mist.speed_scale = 1.0 if _animations else 0.0


func set_fog_density(scale: float) -> void:
	fog_density_scale = clampf(scale, 0.0, 2.0)
	apply_quality(_quality_tier, _animations)


func set_animations_enabled(enabled: bool) -> void:
	_animations = enabled
	apply_quality(_quality_tier, enabled)


func get_wind_direction() -> Vector2:
	return wind_direction.normalized()


func get_wind_strength() -> float:
	return wind_strength


func get_stats() -> Dictionary:
	return {
		"render_method": _render_method,
		"volumetric": environment.volumetric_fog_enabled if environment != null else false,
		"height_fog": _has_height_fog,
		"time": _time_of_day,
		"quality": _quality_tier,
	}


# -----------------------------------------------------------------------------
# HELPERS
# -----------------------------------------------------------------------------
static func _has_prop(obj: Object, prop: String) -> bool:
	if obj == null:
		return false
	for p in obj.get_property_list():
		if p["name"] == prop:
			return true
	return false
