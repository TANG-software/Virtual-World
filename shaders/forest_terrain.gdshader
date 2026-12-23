shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Forest floor for World G. Vertex colour carries the mix:
//   r = gravel bank   g = moss   b = bare rock   a = leaf litter / grass
// Everything else is procedural noise in world space, so the floor never tiles.

uniform vec3 litter_dark : source_color = vec3(0.118, 0.098, 0.062);
uniform vec3 litter_light : source_color = vec3(0.255, 0.196, 0.113);
uniform vec3 moss_color : source_color = vec3(0.145, 0.263, 0.086);
uniform vec3 moss_deep : source_color = vec3(0.086, 0.180, 0.062);
uniform vec3 gravel_color : source_color = vec3(0.478, 0.451, 0.404);
uniform vec3 gravel_wet : source_color = vec3(0.310, 0.298, 0.278);
uniform vec3 rock_color : source_color = vec3(0.310, 0.302, 0.286);

uniform sampler2D macro_noise : filter_linear_mipmap, repeat_enable;
uniform sampler2D detail_noise : filter_linear_mipmap, repeat_enable;

uniform float macro_scale = 0.010;
uniform float detail_scale = 0.320;
uniform float bump_strength = 0.55;
uniform float water_line = 14.0;

varying vec3 w_pos;
varying vec3 w_nrm;
varying vec4 w_col;

void vertex() {
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	w_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	w_col = COLOR;
}

void fragment() {
	vec3 n = normalize(w_nrm);
	float slope = 1.0 - clamp(n.y, 0.0, 1.0);

	float macro = texture(macro_noise, w_pos.xz * macro_scale).r;
	float macro2 = texture(macro_noise, w_pos.xz * macro_scale * 4.1 + vec2(0.37, 0.71)).r;
	float fine = texture(detail_noise, w_pos.xz * detail_scale).r;
	float fine2 = texture(detail_noise, w_pos.xz * detail_scale * 3.7 + vec2(0.13, 0.53)).r;

	float w_gravel = clamp(w_col.r, 0.0, 1.0);
	float w_moss = clamp(w_col.g, 0.0, 1.0);
	float w_rock = clamp(w_col.b, 0.0, 1.0);
	float w_litter = clamp(w_col.a, 0.0, 1.0);

	// Live re-evaluation so the blend survives LOD changes.
	w_rock = clamp(w_rock + smoothstep(0.34, 0.62, slope) * 0.7, 0.0, 1.0);
	w_moss = clamp(w_moss * (0.55 + macro2 * 0.9) + smoothstep(0.55, 0.85, macro) * 0.35 * (1.0 - slope), 0.0, 1.0);
	w_gravel = clamp(w_gravel * (0.7 + fine2 * 0.6), 0.0, 1.0);

	float total = w_gravel + w_moss + w_rock + w_litter + 0.0001;
	w_gravel /= total;
	w_moss /= total;
	w_rock /= total;
	w_litter /= total;

	// --- colours -----------------------------------------------------------
	vec3 litter = mix(litter_dark, litter_light, smoothstep(0.15, 0.85, macro));
	litter *= 0.80 + 0.40 * fine;

	vec3 moss = mix(moss_deep, moss_color, smoothstep(0.2, 0.8, macro2));
	moss *= 0.85 + 0.30 * fine2;

	vec3 gravel = mix(gravel_wet, gravel_color, smoothstep(0.1, 0.9, fine2));
	gravel *= 0.82 + 0.36 * fine;

	vec3 rock = rock_color * (0.78 + 0.42 * fine2);
	// Moss creeps onto the upward faces of stones and roots.
	rock = mix(rock, moss_deep, smoothstep(0.62, 0.95, n.y) * 0.45 * macro2);

	vec3 albedo = litter * w_litter + moss * w_moss + gravel * w_gravel + rock * w_rock;

	ALBEDO = albedo;
	ROUGHNESS = clamp(0.95 - w_gravel * 0.12 - w_rock * 0.06, 0.35, 1.0);
	SPECULAR = 0.22;
	METALLIC = 0.0;

	// Fine relief: leaf litter and gravel both read better with a broken normal.
	vec2 d_uv = w_pos.xz * detail_scale * 2.0;
	float h0 = texture(detail_noise, d_uv).r;
	float hx = texture(detail_noise, d_uv + vec2(0.006, 0.0)).r;
	float hz = texture(detail_noise, d_uv + vec2(0.0, 0.006)).r;
	vec3 bump = vec3(h0 - hx, 0.0, h0 - hz) * bump_strength;
	NORMAL = normalize(n + (VIEW_MATRIX * vec4(bump, 0.0)).xyz * 0.45);
}
