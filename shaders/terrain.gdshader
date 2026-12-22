shader_type spatial;
// Terrain surface: biome colouring from altitude, slope and procedural detail.
// No textures — everything is derived from world position so the look is
// identical at every distance and costs nothing in bandwidth.
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform vec3 grass_low : source_color = vec3(0.20, 0.33, 0.14);
uniform vec3 grass_high : source_color = vec3(0.33, 0.43, 0.18);
uniform vec3 dry_grass : source_color = vec3(0.53, 0.48, 0.27);
uniform vec3 plateau_top : source_color = vec3(0.55, 0.42, 0.29);
uniform vec3 rock : source_color = vec3(0.34, 0.33, 0.32);
uniform vec3 rock_dark : source_color = vec3(0.16, 0.15, 0.15);
uniform vec3 sand : source_color = vec3(0.74, 0.68, 0.50);
uniform vec3 snow : source_color = vec3(0.93, 0.95, 0.99);
uniform float sea_level = 6.0;
uniform float snow_line = 168.0;
uniform float snow_blend = 55.0;
uniform float detail_strength = 1.0;
uniform float bump_strength = 1.0;
uniform float anim_speed = 1.0;

varying vec3 world_pos;
varying vec3 world_normal;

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
}

void fragment() {
	vec3 n = normalize(world_normal);
	float slope = 1.0 - clamp(n.y, 0.0, 1.0);
	float h = world_pos.y;

	float macro = fbm(world_pos.xz * 0.010);
	float mid = fbm(world_pos.xz * 0.075);
	float micro = fbm(world_pos.xz * 0.42);
	float grain = vnoise(world_pos.xz * 2.9);

	// Grassland base with large patches of drier ground.
	vec3 col = mix(grass_low, grass_high, smoothstep(0.18, 0.85, macro));
	col = mix(col, dry_grass, smoothstep(0.52, 0.95, macro * 0.6 + mid * 0.4) * 0.6);

	// Plateau / mesa tops are dusty and dry.
	col = mix(col, plateau_top, smoothstep(58.0, 120.0, h) * (1.0 - slope) * 0.55);

	// Beaches: the band just above the water line.
	col = mix(col, sand, smoothstep(sea_level + 6.0, sea_level - 1.5, h));

	// Rock takes over on steep faces.
	float rock_mask = smoothstep(0.30, 0.60, slope + (mid - 0.5) * 0.22);
	vec3 rock_col = mix(rock_dark, rock, smoothstep(0.15, 0.9, micro * 0.7 + grain * 0.3));
	col = mix(col, rock_col, rock_mask);

	// Snow above the snow line, only where it can settle.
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
	AO = mix(0.78, 1.0, clamp(n.y, 0.0, 1.0));
	AO_LIGHT_AFFECT = 0.12;
}
