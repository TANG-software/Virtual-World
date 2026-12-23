shader_type spatial;
// VIRTUAL WORLD - terrain surface.
// Everything is procedural: no textures are needed, so the whole project is
// self-contained and tiny to download on mobile.
//
// Vertex colour contract (written by terrain_system.gd):
//   COLOR.r = river bank / wet channel factor   (0..1)
//   COLOR.g = plateau weight                    (0..1)
//   COLOR.b = mountain weight                   (0..1)
//
// `cull_disabled` is deliberate: a heightfield is only ever viewed from above,
// so back faces are never rasterised in practice, and this removes any
// ambiguity about triangle winding on either renderer.
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform vec3 col_plains : source_color = vec3(0.243, 0.353, 0.161);
uniform vec3 col_plains_dry : source_color = vec3(0.435, 0.412, 0.216);
uniform vec3 col_plateau_top : source_color = vec3(0.404, 0.361, 0.212);
uniform vec3 col_plateau_rock : source_color = vec3(0.549, 0.404, 0.286);
uniform vec3 col_rock : source_color = vec3(0.337, 0.325, 0.310);
uniform vec3 col_rock_dark : source_color = vec3(0.180, 0.176, 0.180);
uniform vec3 col_snow : source_color = vec3(0.937, 0.949, 0.980);
uniform vec3 col_sand : source_color = vec3(0.741, 0.678, 0.514);
// Pale river shingle: the gravel bars in the reference photographs.
uniform vec3 col_shingle : source_color = vec3(0.792, 0.769, 0.706);
// Leaf litter and bare earth under a closed canopy.
uniform vec3 col_duff : source_color = vec3(0.196, 0.153, 0.106);
uniform vec3 col_moss : source_color = vec3(0.196, 0.302, 0.145);
uniform vec3 col_mud : source_color = vec3(0.278, 0.243, 0.180);

uniform float snow_start = 168.0;
uniform float snow_blend = 52.0;
uniform float tree_line = 132.0;
uniform float water_level = 0.0;
uniform float wet_band = 2.2;
uniform float sand_band = 2.6;
uniform float duff_amount = 0.55;
uniform float moss_amount = 0.35;

uniform float detail_scale = 0.055;
uniform float macro_scale = 0.006;
uniform float bump_strength = 0.55;
uniform float strata_scale = 0.16;
uniform float strata_strength = 0.55;

uniform float slope_rock_start = 0.34;
uniform float slope_rock_end = 0.62;

varying vec3 v_world;
varying vec3 v_world_normal;

// ---------------------------------------------------------------- noise utils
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

float fbm3(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		v += a * vnoise(p);
		p *= 2.03;
		a *= 0.5;
	}
	return v;
}

float fbm5(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 5; i++) {
		v += a * vnoise(p);
		p *= 2.01;
		a *= 0.5;
	}
	return v;
}

// ---------------------------------------------------------------------- vertex
void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world = wp;
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

// -------------------------------------------------------------------- fragment
void fragment() {
	// v_world / v_world_normal come from the vertex stage, which is cheaper than
	// rebuilding the world position from INV_VIEW_MATRIX here.
	vec3 wpos = v_world;
	vec3 wN = v_world_normal;

	float height = wpos.y;
	float slope = clamp(1.0 - wN.y, 0.0, 1.0);

	float bank = COLOR.r;
	float plateau_w = COLOR.g;
	float mountain_w = COLOR.b;

	// ---- macro colour variation so large areas are never flat -------------
	float macro = fbm5(wpos.xz * macro_scale);
	float meso = fbm3(wpos.xz * detail_scale * 3.0);
	float micro = fbm3(wpos.xz * detail_scale * 14.0);

	// ---- base ground colour ----------------------------------------------
	vec3 plains = mix(col_plains, col_plains_dry, smoothstep(0.35, 0.75, macro));
	plains = mix(plains, plains * 1.18, meso * 0.55);

	// Plateau tops are dry grass with bare rock showing through.
	vec3 plateau = mix(col_plateau_top, col_plateau_rock, smoothstep(0.40, 0.80, meso));

	// ---- rock, driven by slope -------------------------------------------
	float rock_mask = smoothstep(slope_rock_start, slope_rock_end, slope);
	rock_mask = max(rock_mask, smoothstep(0.55, 0.95, mountain_w) * smoothstep(0.18, 0.42, slope));
	vec3 rock = mix(col_rock, col_rock_dark, micro);
	// Horizontal strata on cliffs - the signature look of layered sedimentary rock.
	float strata = fract(height * strata_scale + meso * 1.7);
	strata = smoothstep(0.42, 0.58, strata);
	rock = mix(rock, rock * (1.0 - strata_strength * 0.55), strata);

	vec3 albedo = mix(plains, plateau, plateau_w * 0.85);
	albedo = mix(albedo, rock, rock_mask);

	// ---- tree line: above it, mountains turn to scree ---------------------
	float above_line = smoothstep(tree_line, tree_line + 60.0, height);
	albedo = mix(albedo, mix(rock, col_rock * 1.15, micro), above_line * 0.72);

	// ---- snow: high AND not too steep ------------------------------------
	float snow_h = smoothstep(snow_start, snow_start + snow_blend, height + macro * 26.0 - 13.0);
	float snow_s = 1.0 - smoothstep(0.42, 0.78, slope);
	float snow = clamp(snow_h * snow_s, 0.0, 1.0);
	// Wind-scoured streaks.
	snow *= 0.82 + 0.18 * fbm3(wpos.xz * 0.35);
	albedo = mix(albedo, col_snow, snow);

	// ---- forest floor: duff and moss under the canopy --------------------
	// A broad noise stands in for canopy cover. Flat ground under it turns to
	// leaf litter instead of meadow grass, which is what the photographs show.
	float canopy = smoothstep(0.40, 0.72, fbm5(wpos.xz * 0.0085));
	float flatness = 1.0 - smoothstep(0.10, 0.34, slope);
	float duff = canopy * flatness;
	albedo = mix(albedo, col_duff, duff * duff_amount);
	// Moss prefers the shaded, damp, flat spots and the cracks in rock.
	float moss = smoothstep(0.55, 0.85, meso) * (duff * 0.8 + rock_mask * 0.25);
	albedo = mix(albedo, col_moss, clamp(moss, 0.0, 1.0) * moss_amount);

	// ---- shoreline: pale shingle bars where the ground meets water ------
	float shore = 1.0 - smoothstep(water_level, water_level + sand_band, height);
	albedo = mix(albedo, col_sand, shore * 0.9);
	// Flat, low, near-water ground is gravel rather than sand.
	float bar = (1.0 - smoothstep(water_level + 0.4, water_level + sand_band * 0.8, height))
			* flatness;
	albedo = mix(albedo, col_shingle, bar * 0.85);

	float wet = smoothstep(0.02, 0.55, bank);
	albedo = mix(albedo, col_mud, wet * 0.85);
	// Wet ground is darker and glossier.
	float wet_darken = 1.0 - wet * 0.35;
	albedo *= wet_darken;

	// ---- pebbles / gravel speckle ---------------------------------------
	float gravel = smoothstep(0.72, 0.92, vnoise(wpos.xz * 1.6));
	albedo = mix(albedo, albedo * 1.25 + 0.02, gravel * 0.35);

	// ---- micro normal perturbation (fake bump, no tangents needed) -------
	float e = 0.7;
	float h0 = fbm3(wpos.xz * detail_scale * 8.0);
	float hx = fbm3((wpos.xz + vec2(e, 0.0)) * detail_scale * 8.0);
	float hz = fbm3((wpos.xz + vec2(0.0, e)) * detail_scale * 8.0);
	vec3 bump_w = vec3(-(hx - h0) / e, 0.0, -(hz - h0) / e) * bump_strength;
	// Flatten the bump where snow lies (snow fills the cracks).
	bump_w *= (1.0 - snow * 0.8);
	vec3 bump_v = (VIEW_MATRIX * vec4(bump_w, 0.0)).xyz;

	// ---- outputs ---------------------------------------------------------
	ALBEDO = albedo;
	NORMAL = normalize(NORMAL + bump_v);
	ROUGHNESS = mix(0.94, 0.72, snow);
	ROUGHNESS = mix(ROUGHNESS, 0.55, wet);
	SPECULAR = mix(0.18, 0.42, wet);
	// Cheap ambient occlusion: concave-ish spots (noisy low areas) darken.
	AO = clamp(0.72 + 0.28 * (meso * 0.6 + micro * 0.4) + 0.12 * wN.y, 0.0, 1.0);
	AO_LIGHT_AFFECT = 0.35;

	// Sand under shallow water reads warmer through the water surface.
	if (height < water_level) {
		ALBEDO *= vec3(0.86, 0.90, 0.94);
		ROUGHNESS = 0.85;
	}
}
