shader_type spatial;
// Cloud sheet: two layers of drifting fbm, lit by a sky tint that the
// EnvironmentController updates with the time of day.
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never, shadows_disabled, fog_disabled;

uniform vec3 cloud_color : source_color = vec3(1.0, 1.0, 1.0);
uniform vec3 shadow_color : source_color = vec3(0.62, 0.68, 0.76);
uniform vec3 sky_tint : source_color = vec3(0.76, 0.83, 0.90);
uniform float coverage = 0.48;
uniform float softness = 0.22;
uniform float opacity = 0.85;
uniform float scale = 0.00022;
uniform float anim_speed = 1.0;

varying vec3 world_pos;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 5; i++) {
		v += a * vnoise(p);
		p *= 2.07;
		a *= 0.5;
	}
	return v;
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float t = TIME * anim_speed;
	vec2 uv = world_pos.xz * scale;
	vec2 drift = vec2(t * 0.004, t * 0.0022);
	float n = fbm(uv + drift);
	float n2 = fbm(uv * 2.3 - drift * 1.7);
	float density = n * 0.7 + n2 * 0.3;
	float mask = smoothstep(coverage, coverage + softness, density);

	// Fade out towards the horizon so the sheet never shows a hard edge.
	vec3 col = mix(shadow_color, cloud_color, smoothstep(coverage, coverage + 0.35, density));
	col = mix(col, sky_tint, 0.35);

	ALBEDO = col;
	ALPHA = mask * opacity;
}
