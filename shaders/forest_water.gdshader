shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Clear, shallow river for World G. The bed shows through: high transparency,
// a faint green-blue tint, ripple normals, and foam only where the surface is
// broken (riffles). UV.y runs downstream.

uniform vec3 shallow_tint : source_color = vec3(0.180, 0.320, 0.300);
uniform vec3 deep_tint : source_color = vec3(0.075, 0.170, 0.170);
uniform vec3 foam_color : source_color = vec3(0.880, 0.925, 0.930);
uniform vec3 sky_tint : source_color = vec3(0.640, 0.740, 0.800);

uniform sampler2D ripple_noise : filter_linear_mipmap, repeat_enable;

uniform float anim = 1.0;
uniform float flow_speed = 0.55;
uniform float wave_speed = 0.9;
uniform float wave_strength = 0.055;
uniform float opacity : hint_range(0.0, 1.0) = 0.52;
uniform float foam_amount = 0.55;
uniform float shimmer = 0.55;

varying vec3 w_pos;
varying vec2 w_uv;

void vertex() {
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	w_uv = UV;

	float t = TIME * wave_speed * anim;
	float wave = sin(w_pos.x * 1.7 + t * 2.1) * cos(w_pos.z * 1.4 - t * 1.6);
	wave += sin(w_pos.x * 3.9 - t * 3.1 + w_pos.z * 2.7) * 0.35;
	VERTEX.y += wave * wave_strength;
}

void fragment() {
	float t = TIME * anim;

	vec2 uv_a = vec2(w_uv.x * 1.6, w_uv.y * 0.55 - t * flow_speed * 0.28);
	vec2 uv_b = vec2(w_uv.x * 3.4 + 0.37, w_uv.y * 1.30 - t * flow_speed * 0.55);
	float n1 = texture(ripple_noise, uv_a * 0.85).r;
	float n2 = texture(ripple_noise, uv_b * 0.85).r;

	float e = 0.003;
	float nx = texture(ripple_noise, uv_a * 0.85 + vec2(e, 0.0)).r - n1;
	float nz = texture(ripple_noise, uv_a * 0.85 + vec2(0.0, e)).r - n1;
	vec3 wave_n = normalize(vec3(nx * 7.0 * shimmer, 1.0, nz * 7.0 * shimmer));

	float fres = pow(1.0 - clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0), 3.0);

	vec3 base = mix(deep_tint, shallow_tint, n1 * 0.8 + 0.2);
	base = mix(base, sky_tint, clamp(fres, 0.0, 1.0) * 0.55);

	// Foam: the banks, and the crests where the ripples break.
	float bank = smoothstep(0.86, 1.0, abs(w_uv.x - 0.5) * 2.0);
	float crest = smoothstep(0.70, 0.94, n2 * 0.7 + n1 * 0.5);
	float foam = clamp(bank * 0.85 + crest * 0.5, 0.0, 1.0) * foam_amount;

	ALBEDO = mix(base, foam_color, foam);
	ROUGHNESS = mix(0.05, 0.62, foam);
	SPECULAR = 0.78;
	ALPHA = clamp(opacity + foam * 0.32, 0.0, 1.0);
	NORMAL = normalize(mix(normalize(NORMAL), (VIEW_MATRIX * vec4(wave_n, 0.0)).xyz, 0.8));
	EMISSION = foam_color * foam * 0.06;
}
