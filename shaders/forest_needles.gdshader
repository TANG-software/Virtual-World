shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;

// Conifer needles for World G: dark, slightly waxy, with per-tree colour
// variation and a gentle sway that grows with height inside the instance.
// INSTANCE_CUSTOM.x = phase, .y = colour variation, .z = sway amount.

uniform vec3 needle_dark : source_color = vec3(0.043, 0.114, 0.055);
uniform vec3 needle_mid : source_color = vec3(0.086, 0.180, 0.086);
uniform vec3 needle_light : source_color = vec3(0.157, 0.263, 0.129);

uniform float sway = 0.055;
uniform float sway_speed = 0.85;
uniform float anim = 1.0;
uniform float backlight_amount = 0.30;
uniform float roughness_value = 0.82;

varying float v_h;
varying float v_phase;
varying vec3 v_local;

void vertex() {
	v_local = VERTEX;
	v_h = clamp(VERTEX.y / 9.0, 0.0, 1.0);
	v_phase = INSTANCE_CUSTOM.x;

	vec3 world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float t = TIME * sway_speed * anim;
	float phase = v_phase * 6.2831;
	float gust = sin(world.x * 0.05 + world.z * 0.04 + t * 0.35) * 0.5 + 0.5;

	float bend = sin(t + phase + world.x * 0.10) * sway * (0.5 + gust * 0.8);
	float k = v_h * v_h;
	VERTEX.x += bend * k;
	VERTEX.z += bend * k * 0.75;
}

void fragment() {
	float v = fract(v_phase * 7.31);
	vec3 col = mix(needle_dark, needle_mid, smoothstep(0.0, 0.6, v));
	col = mix(col, needle_light, smoothstep(0.55, 1.0, v) * 0.7);
	// Tips catch more light than the interior of the canopy.
	col *= 0.85 + 0.30 * v_h;

	ALBEDO = col;
	ROUGHNESS = roughness_value;
	SPECULAR = 0.22;
	BACKLIGHT = needle_light * backlight_amount;
	EMISSION = col * 0.02;
}
