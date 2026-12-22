shader_type spatial;
// Grass, herbs and reeds. Blades are real geometry (see PropLibrary), so this
// only has to add colour, wind and a little variation between tufts.
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform vec3 base_color : source_color = vec3(0.11, 0.22, 0.07);
uniform vec3 tip_color : source_color = vec3(0.40, 0.57, 0.20);
uniform vec3 dry_color : source_color = vec3(0.58, 0.53, 0.28);
uniform float sway_strength = 0.16;
uniform float sway_speed = 1.7;
uniform float sway_span = 0.6;
uniform float anim_speed = 1.0;
uniform float dry_amount = 0.30;

varying float v_h;
varying vec3 v_world;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;

	// Sway grows with height, so the base of the blade stays planted.
	float w = clamp(VERTEX.y / sway_span, 0.0, 1.0);
	w = w * w;

	float phase = v_world.x * 0.22 + v_world.z * 0.22;
	float t = TIME * sway_speed * anim_speed;

	// A gust is a slow wave travelling across the meadow.
	float gust = sin(t * 0.28 + v_world.x * 0.035 + v_world.z * 0.02) * 0.5 + 0.5;
	float s = sin(t + phase) * 0.65 + sin(t * 2.3 + phase * 1.7) * 0.35;

	VERTEX.x += s * sway_strength * w * (0.45 + gust * 1.1);
	VERTEX.z += cos(t * 0.85 + phase) * sway_strength * 0.55 * w;
	v_h = w;
}

void fragment() {
	// Per-tuft variation, so a meadow is not one flat green.
	float variation = hash21(floor(v_world.xz * 0.55));
	float dryness = smoothstep(0.40, 0.95, hash21(floor(v_world.xz * 0.08)) + variation * 0.25);

	vec3 col = mix(base_color, tip_color, v_h);
	col = mix(col, dry_color, dryness * dry_amount);

	ALBEDO = col;
	ROUGHNESS = 0.92;
	SPECULAR = 0.08;
	BACKLIGHT = col * 0.35;
}
