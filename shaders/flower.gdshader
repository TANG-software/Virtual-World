shader_type spatial;
// Wildflowers. The stem is green and the bloom picks one of four petal
// colours from a world-space hash, so a meadow blooms in mixed colours
// without any per-instance data.
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform vec3 stem_color : source_color = vec3(0.18, 0.34, 0.12);
uniform vec3 petal_a : source_color = vec3(0.98, 0.96, 0.88);
uniform vec3 petal_b : source_color = vec3(0.98, 0.83, 0.26);
uniform vec3 petal_c : source_color = vec3(0.88, 0.44, 0.64);
uniform vec3 petal_d : source_color = vec3(0.56, 0.63, 0.95);
uniform float bloom_start = 0.18;
uniform float sway_strength = 0.10;
uniform float sway_speed = 1.9;
uniform float anim_speed = 1.0;

varying float v_y;
varying vec3 v_world;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_y = VERTEX.y;

	float w = clamp(VERTEX.y / 0.35, 0.0, 1.0);
	w = w * w;
	float phase = v_world.x * 0.3 + v_world.z * 0.3;
	float t = TIME * sway_speed * anim_speed;
	VERTEX.x += sin(t + phase) * sway_strength * w;
	VERTEX.z += cos(t * 0.9 + phase) * sway_strength * 0.6 * w;
}

void fragment() {
	float pick = hash21(floor(v_world.xz * 0.25));
	vec3 petal = petal_a;
	if (pick > 0.72) {
		petal = petal_d;
	} else if (pick > 0.48) {
		petal = petal_c;
	} else if (pick > 0.22) {
		petal = petal_b;
	}

	vec3 col = mix(stem_color, petal, step(bloom_start, v_y));
	ALBEDO = col;
	ROUGHNESS = 0.72;
	SPECULAR = 0.18;
	BACKLIGHT = col * 0.25;
}
