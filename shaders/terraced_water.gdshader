shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Rivers and lakes. UV.y runs along the river (used for the flow direction),
// UV.x across it. Everything animates off TIME * anim so the global
// "animations" toggle can freeze the water completely.

uniform vec3 shallow_color : source_color = vec3(0.235, 0.435, 0.451);
uniform vec3 deep_color : source_color = vec3(0.043, 0.129, 0.180);
uniform vec3 foam_color : source_color = vec3(0.855, 0.906, 0.925);
uniform vec3 sky_tint : source_color = vec3(0.560, 0.700, 0.880);

uniform sampler2D wave_noise : filter_linear_mipmap, repeat_enable;

uniform float anim = 1.0;
uniform float wave_scale = 0.09;
uniform float wave_strength = 0.16;
uniform float wave_speed = 0.55;
uniform float flow_speed = 0.30;
uniform float foam_amount = 0.55;
uniform float depth_tint = 0.55;
uniform float opacity : hint_range(0.0, 1.0) = 0.86;
uniform float shimmer = 0.45;

varying vec3 w_pos;
varying vec2 w_uv;
varying float w_depth;

void vertex() {
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	w_uv = UV;
	w_depth = VERTEX.y;

	float t = TIME * wave_speed * anim;
	float wave = sin(w_pos.x * 0.42 + t * 1.7) * cos(w_pos.z * 0.37 - t * 1.3);
	wave += sin(w_pos.x * 1.10 - t * 2.6 + w_pos.z * 0.9) * 0.35;
	VERTEX.y += wave * wave_strength;
}

void fragment() {
	float t = TIME * anim;

	// Two scrolling noise layers: one along the flow, one across it.
	vec2 uv_a = vec2(w_uv.x * 1.4, w_uv.y * 0.55 - t * flow_speed * 0.30);
	vec2 uv_b = vec2(w_uv.x * 3.1 + 0.37, w_uv.y * 1.25 - t * flow_speed * 0.52);
	float n1 = texture(wave_noise, uv_a * wave_scale * 8.0).r;
	float n2 = texture(wave_noise, uv_b * wave_scale * 8.0).r;
	float n3 = texture(wave_noise, uv_a * wave_scale * 26.0 + vec2(t * 0.02, 0.0)).r;

	// Wave normal from the noise gradient.
	float e = 0.004;
	float nx = texture(wave_noise, uv_a * wave_scale * 8.0 + vec2(e, 0.0)).r - n1;
	float nz = texture(wave_noise, uv_a * wave_scale * 8.0 + vec2(0.0, e)).r - n1;
	vec3 wave_n = normalize(vec3(nx * 6.0 * shimmer, 1.0, nz * 6.0 * shimmer));

	float fres = pow(1.0 - clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0), 3.2);
	fres = clamp(fres, 0.0, 1.0);

	vec3 base = mix(shallow_color, deep_color, clamp(depth_tint * (0.45 + n2 * 0.9), 0.0, 1.0));
	base = mix(base, sky_tint, fres * 0.65);

	// Foam: riverbanks, plus the crests of the ripples.
	float bank = smoothstep(0.90, 1.0, abs(w_uv.x - 0.5) * 2.0);
	float crest = smoothstep(0.72, 0.95, n3 * 0.6 + n1 * 0.6);
	float foam = clamp(bank * 0.9 + crest * 0.55, 0.0, 1.0) * foam_amount;

	ALBEDO = mix(base, foam_color, foam);
	ROUGHNESS = mix(0.06, 0.55, foam);
	SPECULAR = 0.72;
	METALLIC = 0.0;
	ALPHA = clamp(opacity + foam * 0.35, 0.0, 1.0);

	NORMAL = normalize(mix(normalize(NORMAL), (VIEW_MATRIX * vec4(wave_n, 0.0)).xyz, 0.75));
	EMISSION = foam_color * foam * 0.10;
}
