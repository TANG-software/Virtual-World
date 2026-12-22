shader_type sky;

// ---------------------------------------------------------------------------
// VistaAtmosphere.
// A hand-tuned single-scattering look: zenith->horizon gradient, sun disc with
// a two-lobe glow, moon, stars, two-scale fbm clouds projected on a virtual
// cloud deck, and a horizon haze band that matches Environment fog so the
// ground fog dissolves into the sky instead of ending at a hard line.
// Every input is a uniform driven by VistaAtmosphere so the same shader works for
// day, dusk and night without relying on engine light uniforms.
// ---------------------------------------------------------------------------

uniform vec3 sun_dir = vec3(0.30, 0.80, 0.40);
uniform vec3 moon_dir = vec3(-0.30, 0.60, -0.40);
uniform vec3 sun_color : source_color = vec3(1.0, 0.95, 0.88);
uniform float sun_energy = 1.0;
uniform float sun_size = 0.0018;

uniform vec3 zenith_color : source_color = vec3(0.105, 0.300, 0.620);
uniform vec3 horizon_color : source_color = vec3(0.680, 0.790, 0.880);
uniform vec3 ground_color : source_color = vec3(0.300, 0.330, 0.345);
uniform vec3 night_color : source_color = vec3(0.012, 0.020, 0.045);

uniform float night_factor = 0.0;
uniform float dusk_factor = 0.0;
uniform float haze_strength = 1.0;
uniform float cloud_cover = 0.46;
uniform float cloud_quality = 1.0;
uniform vec2 cloud_offset = vec2(0.0);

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
	for (int i = 0; i < 5; i++) {
		v += a * vnoise(p);
		p = p * 2.03 + vec2(17.1, 9.3);
		a *= 0.5;
	}
	return v;
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	float up = clamp(dir.y, -1.0, 1.0);
	vec3 sdir = normalize(sun_dir);

	// --- base gradient ----------------------------------------------------
	float t = pow(clamp(up, 0.0, 1.0), 0.55);
	vec3 col = mix(horizon_color, zenith_color, t);

	// Ground haze below the horizon.
	float below = 1.0 - smoothstep(-0.10, 0.0, up);
	col = mix(col, ground_color, below * 0.88);

	// --- sun --------------------------------------------------------------
	float sd = max(dot(dir, sdir), 0.0);
	float glow = pow(sd, 6.0) * 0.10 + pow(sd, 48.0) * 0.34 + pow(sd, 420.0) * 1.4;
	col += sun_color * glow * sun_energy;
	float disk = smoothstep(1.0 - sun_size, 1.0 - sun_size * 0.35, sd);
	col += sun_color * disk * 12.0 * sun_energy;

	// --- moon and stars ---------------------------------------------------
	float md = max(dot(dir, normalize(moon_dir)), 0.0);
	col += vec3(0.86, 0.90, 1.00) * smoothstep(0.99960, 0.99985, md) * 2.4 * night_factor;
	col += vec3(0.35, 0.45, 0.75) * pow(md, 90.0) * 0.28 * night_factor;

	if (night_factor > 0.02 && up > -0.02) {
		vec2 sp = dir.xz / max(abs(up) + 0.40, 0.06) * 22.0;
		vec2 cell = floor(sp * 7.0);
		vec2 g = fract(sp * 7.0) - 0.5;
		float pick = hash21(cell);
		float star = (1.0 - smoothstep(0.0, 0.075, length(g))) * step(0.982, pick);
		float twinkle = 0.55 + 0.45 * hash21(cell + 7.31);
		col += vec3(0.85, 0.90, 1.0) * star * twinkle * night_factor * 1.6;
	}

	// --- clouds -----------------------------------------------------------
	if (up > 0.012) {
		vec2 cuv = dir.xz / up * 0.55;
		float c1 = fbm(cuv * 0.85 + cloud_offset);
		float c2 = fbm(cuv * 2.10 + cloud_offset * 1.55 + vec2(4.3, 1.1));
		float cov = mix(c1, c2, 0.35 * cloud_quality);
		float mask = smoothstep(1.0 - cloud_cover, 1.0 - cloud_cover + 0.32, cov);
		mask *= smoothstep(0.012, 0.20, up);
		float lit = pow(max(dot(dir, sdir), 0.0), 2.0);
		vec3 cloud_col = mix(vec3(0.52, 0.57, 0.65), vec3(1.02, 1.00, 0.98), lit);
		cloud_col = mix(cloud_col * 0.30, cloud_col, 1.0 - night_factor * 0.80);
		col = mix(col, cloud_col, mask * 0.92);
	}

	// --- dusk band --------------------------------------------------------
	float band = exp(-abs(up) * 5.5);
	vec3 flat_dir = normalize(vec3(dir.x, 0.0, dir.z) + vec3(0.0001, 0.0, 0.0001));
	vec3 flat_sun = normalize(vec3(sdir.x, 0.0, sdir.z) + vec3(0.0001, 0.0, 0.0001));
	float toward = max(dot(flat_dir, flat_sun), 0.0);
	col += vec3(1.00, 0.42, 0.16) * band * dusk_factor * 0.40 * toward;

	// --- horizon haze: the bridge to the ground fog -----------------------
	float haze = exp(-max(up, 0.0) * 6.5);
	col = mix(col, horizon_color * 1.05 + vec3(0.02, 0.02, 0.02), clamp(haze * 0.55 * haze_strength, 0.0, 0.85));

	// --- night ------------------------------------------------------------
	col = mix(col, col * 0.16 + night_color, night_factor);

	COLOR = max(col, vec3(0.0));
}
