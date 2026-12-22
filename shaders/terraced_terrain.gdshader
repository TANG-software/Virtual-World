shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Ground shader for the whole terrain.
// Vertex colour (baked by terrain.gd) = (rock, snow, sand, grass) weights.
// Everything else is procedural noise sampled in world space, so the surface
// never tiles and no textures need to be authored or shipped.

uniform vec3 grass_low : source_color = vec3(0.145, 0.215, 0.086);
uniform vec3 grass_high : source_color = vec3(0.298, 0.372, 0.157);
uniform vec3 grass_dry : source_color = vec3(0.412, 0.396, 0.196);
uniform vec3 rock_low : source_color = vec3(0.212, 0.204, 0.192);
uniform vec3 rock_high : source_color = vec3(0.478, 0.462, 0.435);
uniform vec3 sand_color : source_color = vec3(0.616, 0.556, 0.404);
uniform vec3 snow_color : source_color = vec3(0.925, 0.945, 0.980);

uniform sampler2D macro_noise : filter_linear_mipmap, repeat_enable;
uniform sampler2D detail_noise : filter_linear_mipmap, repeat_enable;

uniform float height_max = 640.0;
uniform float macro_scale = 0.0016;
uniform float detail_scale = 0.115;
uniform float bump_strength = 0.65;
uniform float snow_amount : hint_range(0.0, 1.0) = 1.0;
uniform float rock_amount : hint_range(0.0, 1.0) = 1.0;
uniform float grass_roughness = 0.94;
uniform float rock_roughness = 0.82;
uniform float snow_roughness = 0.35;
uniform float snow_sparkle = 0.35;

varying vec3 w_pos;
varying vec3 w_nrm;
varying vec4 w_col;

void vertex() {
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	w_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	w_col = COLOR;
}

float macro_at(vec2 uv_a, vec2 uv_b, vec3 nrm) {
	// Blend a top-down projection with a side projection so cliffs do not smear.
	float top = texture(macro_noise, uv_a * macro_scale).r;
	float side = texture(macro_noise, uv_b * macro_scale * 1.7).r;
	return mix(side, top, clamp(nrm.y, 0.0, 1.0));
}

void fragment() {
	vec3 n = normalize(w_nrm);
	float slope = 1.0 - clamp(n.y, 0.0, 1.0);
	float hn = clamp(w_pos.y / height_max, 0.0, 1.0);

	// --- procedural variation ---------------------------------------------
	vec2 uv_top = w_pos.xz;
	vec2 uv_side = vec2(w_pos.x + w_pos.z, w_pos.y);
	float macro = macro_at(uv_top, uv_side, n);
	float macro2 = texture(macro_noise, (uv_top + vec2(311.0, 173.0)) * macro_scale * 3.7).r;
	float fine = texture(detail_noise, uv_top * detail_scale).r;
	float fine2 = texture(detail_noise, uv_top * detail_scale * 3.3 + vec2(0.31, 0.67)).r;

	// --- weights from the baked vertex colour ------------------------------
	float w_rock = clamp(w_col.r, 0.0, 1.0);
	float w_snow = clamp(w_col.g, 0.0, 1.0);
	float w_sand = clamp(w_col.b, 0.0, 1.0);
	float w_grass = clamp(w_col.a, 0.0, 1.0);

	// Live re-evaluation so the blend survives LOD changes and never bands.
	float live_rock = smoothstep(0.18, 0.44, slope) * rock_amount;
	w_rock = clamp(max(w_rock, live_rock * 0.85) + (macro2 - 0.5) * 0.30 * rock_amount, 0.0, 1.0);
	w_snow *= snow_amount;
	w_snow = clamp(w_snow + smoothstep(0.55, 0.80, hn) * (1.0 - smoothstep(0.30, 0.62, slope)) * 0.55 * snow_amount, 0.0, 1.0);
	w_sand = clamp(w_sand + (1.0 - smoothstep(0.0, 1.0, slope)) * (1.0 - smoothstep(9.0, 15.0, w_pos.y)) * 0.45, 0.0, 1.0);

	float total = w_rock + w_snow + w_sand + w_grass + 0.0001;
	w_rock /= total;
	w_snow /= total;
	w_sand /= total;
	w_grass /= total;

	// --- colours ------------------------------------------------------------
	vec3 grass_col = mix(grass_low, grass_high, smoothstep(0.15, 0.85, macro));
	grass_col = mix(grass_col, grass_dry, smoothstep(0.45, 0.95, macro2) * 0.55);
	grass_col *= 0.82 + 0.30 * fine;

	vec3 rock_col = mix(rock_low, rock_high, smoothstep(0.10, 0.90, macro2));
	rock_col *= 0.78 + 0.40 * fine2;

	vec3 sand_col = sand_color * (0.86 + 0.24 * fine);

	vec3 snow_col = snow_color * (0.96 + 0.06 * fine);
	snow_col = mix(snow_col, snow_col * 0.90, smoothstep(0.35, 0.85, slope));

	vec3 albedo = grass_col * w_grass + rock_col * w_rock + sand_col * w_sand + snow_col * w_snow;

	// Wet, darker ground right at the waterline.
	float wet = 1.0 - smoothstep(10.0, 14.5, w_pos.y);
	albedo *= 1.0 - wet * 0.28;

	ALBEDO = albedo;

	// --- surface response ---------------------------------------------------
	ROUGHNESS = clamp(grass_roughness * w_grass + rock_roughness * w_rock + 0.9 * w_sand + snow_roughness * w_snow, 0.06, 1.0);
	SPECULAR = 0.35 + w_snow * 0.35 + wet * 0.25;
	METALLIC = 0.0;

	// Micro relief: perturb the normal from the detail noise gradient.
	vec2 d_uv = uv_top * detail_scale * 2.0;
	float h0 = texture(detail_noise, d_uv).r;
	float hx = texture(detail_noise, d_uv + vec2(0.006, 0.0)).r;
	float hz = texture(detail_noise, d_uv + vec2(0.0, 0.006)).r;
	vec3 bump = vec3((h0 - hx), 0.0, (h0 - hz)) * bump_strength;
	bump *= (1.0 - w_snow * 0.75);
	NORMAL = normalize(n + (VIEW_MATRIX * vec4(bump, 0.0)).xyz * 0.5);

	// Snow catches the light a little more than the rest.
	EMISSION = snow_col * w_snow * snow_sparkle * 0.06;
}
