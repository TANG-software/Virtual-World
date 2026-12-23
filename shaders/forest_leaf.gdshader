shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;

// Broadleaf canopy for World G (birch, alder): lighter and airier than the
// conifers, with strong backlighting so it glows when the sun is behind it.

uniform vec3 leaf_a : source_color = vec3(0.196, 0.361, 0.114);
uniform vec3 leaf_b : source_color = vec3(0.365, 0.510, 0.176);
uniform vec3 leaf_c : source_color = vec3(0.514, 0.588, 0.216);

uniform float sway = 0.075;
uniform float sway_speed = 1.15;
uniform float anim = 1.0;
uniform float backlight_amount = 0.55;

varying float v_h;
varying float v_phase;

void vertex() {
	v_h = clamp(VERTEX.y / 7.0, 0.0, 1.0);
	v_phase = INSTANCE_CUSTOM.x;

	vec3 world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float t = TIME * sway_speed * anim;
	float gust = sin(world.x * 0.045 + world.z * 0.038 + t * 0.4) * 0.5 + 0.5;
	float bend = sin(t + v_phase * 6.2831 + world.x * 0.12) * sway * (0.55 + gust * 0.8);
	VERTEX.x += bend * v_h;
	VERTEX.z += bend * v_h * 0.7;
}

void fragment() {
	float v = fract(v_phase * 5.17);
	vec3 col = mix(leaf_a, leaf_b, smoothstep(0.0, 0.55, v));
	col = mix(col, leaf_c, smoothstep(0.5, 1.0, v) * 0.75);
	col *= 0.88 + 0.26 * fract(v_phase * 11.3);

	ALBEDO = col;
	ROUGHNESS = 0.76;
	SPECULAR = 0.28;
	BACKLIGHT = leaf_c * backlight_amount;
	EMISSION = col * 0.025;
}
