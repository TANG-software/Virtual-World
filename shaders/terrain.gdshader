shader_type spatial;
// Terrain surface for World A.
//
// Colour comes from altitude, slope, procedural detail and a second UV channel
// carrying (river_weight, forest_density) — that is what turns river banks into
// pebble gravel and closes the ground into dark forest floor under the canopy.
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform vec3 grass_low : source_color = vec3(0.175, 0.290, 0.115);
uniform vec3 grass_high : source_color = vec3(0.290, 0.400, 0.150);
uniform vec3 dry_grass : source_color = vec3(0.470, 0.430, 0.235);
uniform vec3 forest_floor : source_color = vec3(0.135, 0.115, 0.075);
uniform vec3 forest_moss : source_color = vec3(0.115, 0.170, 0.070);
uniform vec3 gravel : source_color = vec3(0.540, 0.520, 0.470);
uniform vec3 gravel_dark : source_color = vec3(0.285, 0.275, 0.245);
uniform vec3 plateau_top : source_color = vec3(0.520, 0.400, 0.270);
uniform vec3 rock : source_color = vec3(0.330, 0.325, 0.305);
uniform vec3 rock_dark : source_color = vec3(0.145, 0.140, 0.135);
uniform vec3 sand : source_color = vec3(0.620, 0.585, 0.470);
uniform vec3 snow : source_color = vec3(0.930, 0.950, 0.990);
uniform float sea_level = 6.0;
uniform float snow_line = 168.0;
uniform float snow_blend = 55.0;
uniform float detail_strength = 1.0;
uniform float bump_strength = 1.0;
uniform float anim_speed = 1.0;

varying vec3 world_pos;
varying vec3 world_normal;
varying vec2 cover;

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
	for (int i = 0; i < 4; i++) {
		v += a * vnoise(p);
		p *= 2.03;
		a *= 0.5;
	}
	return v;
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	cover = UV2;
}

void fragment() {
	vec3 n = normalize(world_normal);
	float slope = 1.0 - clamp(n.y, 0.0, 1.0);
	float h = world_pos.y;
	float forest = clamp(cover.y, 0.0, 1.0);
	float river = clamp(cover.x, 0.0, 1.0);

	float macro = fbm(world_pos.xz * 0.010);
	float mid = fbm(world_pos.xz * 0.075);
	float micro = fbm(world_pos.xz * 0.42);
	float grain = vnoise(world_pos.xz * 2.9);

	// ── Open meadow ────────────────────────────────────────────────────────
	vec3 col = mix(grass_low, grass_high, smoothstep(0.18, 0.85, macro));
	col = mix(col, dry_grass, smoothstep(0.52, 0.95, macro * 0.6 + mid * 0.4) * 0.55);

	// ── Forest floor: leaf litter, moss and shadow under the canopy ────────
	vec3 floor_col = mix(forest_floor, forest_moss, smoothstep(0.30, 0.78, mid * 0.7 + grain * 0.3));
	floor_col *= 0.85 + micro * 0.3;
	col = mix(col, floor_col, clamp(forest, 0.0, 1.0) * 0.9);

	// ── Gravel bars along the river ────────────────────────────────────────
	float pebble = vnoise(world_pos.xz * 5.5) * 0.55 + vnoise(world_pos.xz * 13.0) * 0.45;
	vec3 gravel_col = mix(gravel_dark, gravel, pebble);
	float gravel_mask = river * smoothstep(sea_level + 4.5, sea_level + 0.6, h);
	gravel_mask = clamp(gravel_mask * 1.5, 0.0, 1.0);
	col = mix(col, gravel_col, gravel_mask);

	// ── Plateau / mesa tops are dry and dusty ─────────────────────────────
	col = mix(col, plateau_top, smoothstep(52.0, 110.0, h) * (1.0 - slope) * 0.45 * (1.0 - forest));

	// ── Wet sand right at the waterline ───────────────────────────────────
	col = mix(col, sand, smoothstep(sea_level + 1.8, sea_level - 0.6, h) * (1.0 - gravel_mask * 0.7));

	// ── Rock on steep faces ───────────────────────────────────────────────
	float rock_mask = smoothstep(0.32, 0.62, slope + (mid - 0.5) * 0.22);
	vec3 rock_col = mix(rock_dark, rock, smoothstep(0.15, 0.9, micro * 0.7 + grain * 0.3));
	col = mix(col, rock_col, rock_mask);

	// ── Snow above the snow line, only where it can settle ────────────────
	float snow_mask = smoothstep(snow_line, snow_line + snow_blend, h)
		* smoothstep(0.66, 0.28, slope)
		* smoothstep(0.22, 0.55, micro * 0.8 + 0.28);
	col = mix(col, snow, clamp(snow_mask, 0.0, 1.0));

	// Fine grain keeps big surfaces from looking flat.
	col *= 0.92 + grain * 0.16 * detail_strength;

	// Cheap bump mapping: tilt the surface normal by the gradient of the
	// detail noise, so close-up ground has relief without any normal map.
	if (bump_strength > 0.001) {
		float e = 0.5;
		float bx = fbm((world_pos.xz + vec2(e, 0.0)) * 0.42);
		float bz = fbm((world_pos.xz + vec2(0.0, e)) * 0.42);
		n = normalize(n + vec3(micro - bx, 0.0, micro - bz) * 3.2 * bump_strength);
	}
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);

	ALBEDO = col;
	ROUGHNESS = mix(0.96, 0.74, rock_mask);
	SPECULAR = 0.18;
	// Deep shade under a closed canopy reads as ambient occlusion.
	AO = mix(0.72, 1.0, clamp(n.y, 0.0, 1.0)) * mix(1.0, 0.72, forest);
	AO_LIGHT_AFFECT = 0.18;
}
