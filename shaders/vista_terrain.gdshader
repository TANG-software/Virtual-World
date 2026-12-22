shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// ---------------------------------------------------------------------------
// VistaTerrain surface.
// Colour is decided per pixel from altitude + slope + two noise scales, so the
// same material covers grass, dirt, rock, river bank and snow without any
// per-vertex biome attribute. UV2 carries baked curvature AO (x) and a slope
// variation term (y) from VistaTerrain._build_chunk().
// ---------------------------------------------------------------------------

uniform sampler2D detail_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D detail_normal : hint_normal, filter_linear_mipmap, repeat_enable;

uniform float snow_line = 320.0;
uniform float tree_line = 220.0;
uniform float low_level = 4.0;
uniform float world_half = 800.0;
uniform float detail_scale = 0.038;
uniform float macro_scale = 0.0030;
uniform float normal_strength = 1.0;

uniform vec3 grass_low : source_color = vec3(0.235, 0.320, 0.165);
uniform vec3 grass_high : source_color = vec3(0.415, 0.455, 0.240);
uniform vec3 dirt_color : source_color = vec3(0.300, 0.245, 0.185);
uniform vec3 rock_dark : source_color = vec3(0.230, 0.222, 0.215);
uniform vec3 rock_light : source_color = vec3(0.500, 0.482, 0.455);
uniform vec3 sand_color : source_color = vec3(0.560, 0.510, 0.380);
uniform vec3 snow_color : source_color = vec3(0.940, 0.960, 1.000);

varying vec3 w_pos;
varying vec3 w_nrm;

void vertex() {
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	w_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	float slope = 1.0 - clamp(w_nrm.y, 0.0, 1.0);

	vec2 duv = w_pos.xz * detail_scale;
	vec2 muv = w_pos.xz * macro_scale;

	float dn = texture(detail_tex, duv).r;
	float dn2 = texture(detail_tex, duv * 3.7 + vec2(0.37, 0.11)).r;
	float macro = texture(detail_tex, muv).r;
	float macro2 = texture(detail_tex, muv * 2.3 + vec2(0.5, 0.2)).r;

	// --- soil -------------------------------------------------------------
	vec3 grass = mix(grass_low, grass_high, clamp(macro * 0.72 + macro2 * 0.28, 0.0, 1.0));
	grass = mix(grass, dirt_color, smoothstep(0.52, 0.95, dn2) * 0.38);

	// --- rock -------------------------------------------------------------
	vec3 rock = mix(rock_dark, rock_light, clamp(dn * 0.65 + macro * 0.35, 0.0, 1.0));
	float rock_mask = smoothstep(0.26, 0.58, slope + (macro - 0.5) * 0.22);

	// --- snow -------------------------------------------------------------
	float snow_alt = (w_pos.y - snow_line) / 70.0;
	float snow_mask = smoothstep(0.0, 1.0, snow_alt);
	snow_mask *= 1.0 - smoothstep(0.42, 0.80, slope);
	snow_mask *= smoothstep(0.26, 0.62, macro + 0.26);

	// --- damp ground near the water line ----------------------------------
	float low = 1.0 - smoothstep(low_level, low_level + 5.0, w_pos.y);

	vec3 albedo = mix(grass, rock, rock_mask);
	albedo = mix(albedo, sand_color, low * 0.50 * (1.0 - rock_mask));
	albedo = mix(albedo, snow_color, snow_mask);
	albedo *= 0.86 + 0.28 * dn;

	// --- curvature AO -----------------------------------------------------
	float ao = clamp(mix(1.0, UV2.x, 0.92), 0.0, 1.0);
	AO = ao;
	AO_LIGHT_AFFECT = 0.14;

	ALBEDO = albedo;
	ROUGHNESS = clamp(mix(0.95, 0.62, snow_mask) - rock_mask * 0.04, 0.04, 1.0);
	SPECULAR = 0.26;
	METALLIC = 0.0;

	// --- micro relief -----------------------------------------------------
	NORMAL_MAP = texture(detail_normal, duv * 1.7).rgb;
	NORMAL_MAP_DEPTH = normal_strength * mix(1.0, 0.30, snow_mask) * mix(1.0, 0.55, rock_mask);
}
