shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;

// Foliage (tree canopies and bushes). Sway grows with height inside the
// instance so trunks stay planted. INSTANCE_CUSTOM.x = per-tree phase.

uniform vec3 leaf_a : source_color = vec3(0.106, 0.192, 0.098);
uniform vec3 leaf_b : source_color = vec3(0.239, 0.365, 0.145);
uniform vec3 leaf_autumn : source_color = vec3(0.478, 0.353, 0.129);
uniform float sway = 0.16;
uniform float sway_speed = 1.15;
uniform float anim = 1.0;
uniform float leaf_roughness = 0.78;
uniform float backlight_amount = 0.35;
uniform float autumn_mix : hint_range(0.0, 1.0) = 0.12;

varying float v_h;
varying float v_phase;
varying vec3 v_local;

void vertex() {
	vec3 local = VERTEX;
	v_local = local;
	v_h = clamp(local.y * 0.35, 0.0, 1.0);
	v_phase = INSTANCE_CUSTOM.x;

	vec3 world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float t = TIME * sway_speed * anim;
	float phase = v_phase * 6.2831;
	float gust = sin(world.x * 0.04 + world.z * 0.031 + t * 0.4) * 0.5 + 0.5;

	float bend = sin(t + phase + world.x * 0.12) * sway * (0.55 + gust * 0.75);
	VERTEX.x += bend * v_h;
	VERTEX.z += bend * v_h * 0.7;
}

void fragment() {
	float mixv = fract(v_phase * 7.31);
	vec3 col = mix(leaf_a, leaf_b, mixv);
	col = mix(col, leaf_autumn, smoothstep(0.55, 1.0, fract(v_phase * 3.17)) * autumn_mix);
	col *= 0.85 + 0.3 * fract(v_phase * 13.7);

	ALBEDO = col;
	ROUGHNESS = leaf_roughness;
	SPECULAR = 0.25;
	BACKLIGHT = col * backlight_amount;
	EMISSION = col * 0.03;
}
