shader_type spatial;
// Tree canopy / undergrowth: wind sway weighted by height, plus a little
// world-space colour variation so a forest is not one flat green.
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform vec3 base_color : source_color = vec3(0.22, 0.36, 0.17);
uniform vec3 tip_color : source_color = vec3(0.36, 0.48, 0.20);
uniform float sway_strength = 0.22;
uniform float sway_speed = 1.15;
uniform float anim_speed = 1.0;
uniform float sway_span = 16.0;

varying float v_height;
varying vec3 v_world;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float w = clamp(VERTEX.y / sway_span, 0.0, 1.0);
	w = w * w;
	float phase = v_world.x * 0.045 + v_world.z * 0.045;
	float t = TIME * sway_speed * anim_speed;
	float s = sin(t + phase) * 0.65 + sin(t * 1.73 + phase * 1.4) * 0.35;
	VERTEX.x += s * sway_strength * w;
	VERTEX.z += cos(t * 0.9 + phase) * sway_strength * 0.6 * w;
	v_height = w;
}

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

void fragment() {
	float variation = hash21(floor(v_world.xz * 0.35));
	vec3 col = mix(base_color, tip_color, clamp(v_height * 0.9 + variation * 0.25, 0.0, 1.0));
	// Darker towards the inside of the crown — cheap fake occlusion.
	col *= mix(0.62, 1.05, v_height);
	ALBEDO = col;
	ROUGHNESS = 0.85;
	SPECULAR = 0.2;
	BACKLIGHT = col * 0.25;
}
