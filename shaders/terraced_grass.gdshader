shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;

// Instanced grass blades. INSTANCE_CUSTOM.x is a per-blade phase so the whole
// field does not sway in lockstep. `anim` = 0 freezes the wind.

uniform vec3 base_color : source_color = vec3(0.086, 0.145, 0.055);
uniform vec3 tip_color : source_color = vec3(0.447, 0.529, 0.216);
uniform vec3 dry_color : source_color = vec3(0.560, 0.494, 0.239);
uniform float blade_height = 1.0;
uniform float wind_strength = 0.42;
uniform float wind_speed = 1.7;
uniform float anim = 1.0;
uniform float backlight_amount = 0.45;
uniform float dry_mix : hint_range(0.0, 1.0) = 0.25;

varying float v_h;
varying float v_phase;
varying float v_dry;

void vertex() {
	float height_norm = clamp(VERTEX.y / max(blade_height, 0.001), 0.0, 1.0);
	v_h = height_norm;
	v_phase = INSTANCE_CUSTOM.x;
	v_dry = INSTANCE_CUSTOM.y;

	vec3 world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float t = TIME * wind_speed * anim;
	float phase = v_phase * 6.2831;

	// A slow travelling gust, plus a per-blade flutter.
	float gust = sin(world.x * 0.055 + world.z * 0.041 + t * 0.45) * 0.5 + 0.5;
	float flutter = sin(t * 1.9 + phase + world.x * 0.35 + world.z * 0.28);
	float bend = (gust * 0.8 + 0.2) * flutter * wind_strength;

	float k = height_norm * height_norm;
	VERTEX.x += bend * k;
	VERTEX.z += bend * k * 0.62;
	VERTEX.y -= abs(bend) * k * 0.12;
}

void fragment() {
	vec3 col = mix(base_color, tip_color, v_h);
	col = mix(col, dry_color, v_dry * dry_mix);
	ALBEDO = col;
	ROUGHNESS = 0.88;
	SPECULAR = 0.12;
	BACKLIGHT = tip_color * backlight_amount * v_h;
	EMISSION = col * 0.02;
}
