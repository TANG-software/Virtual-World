shader_type spatial;
// Water: animated swell, analytic wave normals, fresnel-driven colour and a
// soft foam band near the surface. No screen-space reads, so it works on the
// mobile renderer too.
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform vec3 shallow_color : source_color = vec3(0.15, 0.40, 0.45);
uniform vec3 deep_color : source_color = vec3(0.02, 0.07, 0.13);
uniform vec3 foam_color : source_color = vec3(0.86, 0.93, 0.96);
uniform float wave_height = 0.32;
uniform float wave_speed = 1.0;
uniform float wave_scale = 0.14;
uniform float smoothness = 0.95;
uniform float alpha_base = 0.88;
uniform float anim_speed = 1.0;
uniform float detail = 1.0;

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

float wave(vec2 p, float t) {
	float h = 0.0;
	h += sin(p.x * 1.7 + t * 1.30) * 0.35;
	h += sin(p.y * 2.1 - t * 1.05) * 0.28;
	h += sin((p.x + p.y) * 1.15 + t * 0.80) * 0.20;
	h += vnoise(p * 0.85 + vec2(t * 0.25, t * 0.18)) * 0.45;
	return h;
}

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_pos = wp;
	float t = TIME * wave_speed * anim_speed;
	VERTEX.y += wave(wp.xz * wave_scale, t) * wave_height;
}

void fragment() {
	float t = TIME * wave_speed * anim_speed;
	vec2 p = world_pos.xz * wave_scale;

	// Analytic-ish normal from finite differences of the wave field.
	float e = 0.4;
	float h0 = wave(p, t);
	float hx = wave(p + vec2(e, 0.0), t);
	float hz = wave(p + vec2(0.0, e), t);
	float strength = mix(0.4, 1.6, detail);
	vec3 n = normalize(vec3((h0 - hx) * 2.2 * strength, e * 2.6, (h0 - hz) * 2.2 * strength));

	vec3 view_dir = normalize(CAMERA_POSITION_WORLD - world_pos);
	float fres = pow(1.0 - clamp(dot(n, view_dir), 0.0, 1.0), 3.0);

	vec3 col = mix(deep_color, shallow_color, clamp(fres * 1.3 + 0.18, 0.0, 1.0));

	// A hint of foam where the surface faces away from the viewer.
	float foam = smoothstep(0.55, 0.95, vnoise(world_pos.xz * 0.35 + vec2(t * 0.1, 0.0)));
	col = mix(col, foam_color, foam * 0.10 * detail);

	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	ALBEDO = col;
	ROUGHNESS = clamp(1.0 - smoothness, 0.02, 1.0);
	METALLIC = 0.0;
	SPECULAR = 0.55;
	ALPHA = clamp(alpha_base + fres * 0.12, 0.0, 1.0);
}
