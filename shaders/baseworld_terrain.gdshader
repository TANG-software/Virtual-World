// Terrain surface for World E — forest floor, moss, gravel bars, snow.
// Owner: agent-world-base.
//
// Fully procedural: no textures, so the repo stays light and the ground never shows
// tiling. The vertex colour carries two things the shader cannot know on its own:
//
//   COLOR.r  river wetness  (stamped along every channel by the height field)
//   COLOR.g  forest cover   (the same noise the vegetation scatters trunks from)
//
// so the dark, mossy floor always appears exactly under the canopy, and the pale gravel
// bar always appears exactly along the water.
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx, cull_disabled, depth_draw_opaque;

// ---- palette
uniform vec3 grass_dark : source_color = vec3(0.114, 0.196, 0.086);
uniform vec3 grass_light : source_color = vec3(0.290, 0.392, 0.157);
uniform vec3 dry_grass : source_color = vec3(0.451, 0.412, 0.216);
uniform vec3 rock_dark : source_color = vec3(0.196, 0.184, 0.169);
uniform vec3 rock_light : source_color = vec3(0.435, 0.412, 0.376);
uniform vec3 sand_color : source_color = vec3(0.647, 0.588, 0.443);
uniform vec3 snow_color : source_color = vec3(0.925, 0.949, 0.976);
uniform vec3 mud_color : source_color = vec3(0.157, 0.129, 0.098);
uniform vec3 litter_dark : source_color = vec3(0.106, 0.098, 0.063);
uniform vec3 litter_light : source_color = vec3(0.235, 0.196, 0.114);
uniform vec3 moss_color : source_color = vec3(0.216, 0.322, 0.098);
uniform vec3 gravel_dark : source_color = vec3(0.318, 0.310, 0.294);
uniform vec3 gravel_light : source_color = vec3(0.549, 0.529, 0.482);

// ---- shaping
uniform float snow_line : hint_range(0.0, 460.0) = 235.0;
uniform float snow_blend : hint_range(2.0, 160.0) = 55.0;
uniform float rock_slope_start : hint_range(0.0, 1.0) = 0.30;
uniform float rock_slope_end : hint_range(0.0, 1.0) = 0.62;
uniform float beach_height : hint_range(0.0, 20.0) = 2.2;
uniform float wet_height : hint_range(0.0, 12.0) = 1.4;
uniform float bump_strength : hint_range(0.0, 3.0) = 0.75;
uniform float detail_distance : hint_range(50.0, 1200.0) = 320.0;
uniform float macro_scale : hint_range(0.0005, 0.05) = 0.0075;
uniform float forest_floor : hint_range(0.0, 1.0) = 0.85;
uniform float moss_amount : hint_range(0.0, 1.0) = 0.55;
uniform float gravel_amount : hint_range(0.0, 1.0) = 0.9;
uniform bool use_detail = true;
uniform float roughness_bias : hint_range(-0.5, 0.5) = 0.0;

varying vec3 v_world;
varying vec3 v_wnormal;
varying vec4 v_data;      // r = river wetness, g = forest cover, b = spare, a = spare

// ---------------------------------------------------------------- noise helpers
float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		v += a * vnoise(p);
		p *= 2.03;
		a *= 0.5;
	}
	return v;
}

// cheap two octave noise for bump gradients
float bump_noise(vec2 p) {
	return vnoise(p) * 0.62 + vnoise(p * 2.17 + 13.7) * 0.38;
}

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wnormal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_data = COLOR;
}

void fragment() {
	vec3 wp = v_world;
	float h = wp.y;
	vec3 wn = normalize(v_wnormal);

	float slope = 1.0 - clamp(wn.y, 0.0, 1.0);
	float cam_dist = length(wp - CAMERA_POSITION_WORLD);

	// detail fades out with distance: keeps the far hills clean and shimmer free
	float dfade = 1.0 - smoothstep(detail_distance * 0.55, detail_distance * 1.5, cam_dist);

	// ---- noise fields
	float n_macro = fbm(wp.xz * macro_scale);
	float n_mid = fbm(wp.xz * 0.055);
	float n_fine = use_detail ? vnoise(wp.xz * 0.65) * dfade : 0.5;
	float n_grain = use_detail ? vnoise(wp.xz * 3.1) : 0.5;

	float wet = clamp(v_data.r, 0.0, 1.0);
	float canopy = clamp(v_data.g, 0.0, 1.0);
	float forest = smoothstep(0.34, 0.78, canopy);

	// ---- grass
	vec3 grass = mix(grass_dark, grass_light, clamp(n_mid * 0.9 + n_fine * 0.25, 0.0, 1.0));
	grass = mix(grass, dry_grass, smoothstep(0.45, 0.85, n_macro) * 0.55 * (1.0 - forest));
	grass *= 0.88 + 0.24 * n_grain;

	// ---- rock
	vec3 rock = mix(rock_dark, rock_light, clamp(n_mid * 0.7 + n_grain * 0.5, 0.0, 1.0));
	rock = mix(rock, rock * vec3(1.12, 1.02, 0.9), smoothstep(0.35, 0.8, n_macro));

	// ---- forest floor: leaf litter and moss instead of sunlit grass
	vec3 litter = mix(litter_dark, litter_light, clamp(n_mid * 1.1 + n_grain * 0.3, 0.0, 1.0));
	vec3 moss = moss_color * (0.72 + 0.5 * n_fine);

	// ---- snow, sand, mud, gravel
	vec3 snow = snow_color * (0.93 + 0.07 * n_grain);
	vec3 sand = sand_color * (0.9 + 0.16 * n_mid);
	vec3 mud = mud_color * (0.85 + 0.25 * n_mid);
	vec3 gravel = mix(gravel_dark, gravel_light, clamp(n_grain * 0.75 + n_mid * 0.5, 0.0, 1.0));

	// ---- masks
	float rock_mask = smoothstep(rock_slope_start, rock_slope_end, slope + (n_mid - 0.5) * 0.16);
	rock_mask = max(rock_mask, smoothstep(snow_line * 0.72, snow_line * 1.02, h) * (0.55 + 0.45 * n_macro));

	float snow_mask = smoothstep(snow_line - snow_blend * 0.35, snow_line + snow_blend * 0.65, h + (n_macro - 0.5) * 46.0);
	snow_mask *= 1.0 - smoothstep(0.52, 0.86, slope);
	snow_mask = clamp(snow_mask, 0.0, 1.0);

	float beach = 1.0 - smoothstep(beach_height, beach_height + 4.5, h);
	float shore_wet = 1.0 - smoothstep(wet_height, wet_height + 2.5, h);
	// the cobble bar the river leaves behind
	float gravel_mask = smoothstep(0.20, 0.52, wet) * gravel_amount;
	gravel_mask *= 1.0 - rock_mask * 0.7;

	// ---- compose
	vec3 col = grass;
	col = mix(col, litter, forest * forest_floor * (1.0 - rock_mask));
	col = mix(col, mud, clamp(wet * 0.55 + shore_wet * 0.25, 0.0, 1.0) * (1.0 - rock_mask * 0.6));
	col = mix(col, gravel, gravel_mask);
	col = mix(col, rock, rock_mask);
	col = mix(col, sand, beach * (1.0 - rock_mask * 0.75) * (1.0 - gravel_mask));
	// moss creeps over damp ground and shaded rock
	float moss_mask = clamp(forest * 0.85 + wet * 0.35, 0.0, 1.0);
	moss_mask *= smoothstep(0.25, 0.62, n_mid) * moss_amount;
	moss_mask *= 1.0 - snow_mask;
	col = mix(col, moss, moss_mask * 0.7);
	col = mix(col, snow, snow_mask);

	// wet ground is darker and slightly cooler
	float wetness = clamp(wet * 0.9 + shore_wet * 0.7 + gravel_mask * 0.25, 0.0, 1.0);
	col *= mix(1.0, 0.58, wetness);
	col = mix(col, col * vec3(0.92, 0.99, 1.05), wetness * 0.5);

	ALBEDO = col;

	// ---- roughness / specular
	float rough = 0.94 - 0.06 * n_grain;
	rough = mix(rough, 0.55, rock_mask);
	rough = mix(rough, 0.72, snow_mask);
	rough = mix(rough, 0.28, wetness);
	ROUGHNESS = clamp(rough + roughness_bias, 0.05, 1.0);
	SPECULAR = mix(0.32, 0.55, wetness);

	// ---- micro relief: perturb the world normal, then hand it back in view space
	if (use_detail && dfade > 0.01) {
		float e = 0.45;
		float b0 = bump_noise(wp.xz * 1.9);
		float bx = bump_noise((wp.xz + vec2(e, 0.0)) * 1.9);
		float bz = bump_noise((wp.xz + vec2(0.0, e)) * 1.9);
		vec3 grad = vec3(b0 - bx, 0.0, b0 - bz) / e * bump_strength * dfade * 0.55;
		vec3 n_world = normalize(wn + grad * (1.0 - rock_mask * 0.4));
		NORMAL = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz);
	}

	// slight ambient occlusion in the crevices of the noise
	AO = mix(1.0, 0.72 + 0.28 * n_fine, 0.55);
	AO_LIGHT_AFFECT = 0.0;
}
