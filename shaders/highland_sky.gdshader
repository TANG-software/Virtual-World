shader_type sky;

// Sky: gradient, sunset, procedural clouds, stars, sun disc, and the
// ground-to-sky fog band that gives the world its haze.
//
// `sun_direction` is passed from GDScript as the unit vector pointing FROM the
// ground TOWARD the sun, so the disc and the light always agree no matter what
// convention the engine uses for LIGHT0_DIRECTION.

uniform vec3 zenith_day : source_color = vec3(0.12, 0.32, 0.66);
uniform vec3 horizon_day : source_color = vec3(0.63, 0.77, 0.89);
uniform vec3 zenith_night : source_color = vec3(0.010, 0.016, 0.042);
uniform vec3 horizon_night : source_color = vec3(0.045, 0.062, 0.105);
uniform vec3 sunset_color : source_color = vec3(1.0, 0.42, 0.16);
uniform vec3 ground_color : source_color = vec3(0.12, 0.13, 0.15);
uniform vec3 cloud_lit : source_color = vec3(0.97, 0.98, 1.0);
uniform vec3 cloud_shadow : source_color = vec3(0.50, 0.55, 0.65);
uniform vec3 sun_color : source_color = vec3(1.0, 0.94, 0.82);

uniform vec3 sun_direction = vec3(0.0, 1.0, 0.0);
uniform float day_amount = 1.0;
uniform float sunset_amount = 0.0;
uniform float cloud_cover = 0.42;
uniform float cloud_speed = 1.0;
uniform float fog_haze = 1.0;
uniform float star_amount = 1.0;
uniform float sun_disc_size = 0.0014;
uniform float animated = 1.0;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm2(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 5; i++) {
		v += value_noise(p) * a;
		p *= 2.03;
		a *= 0.5;
	}
	return v;
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	float up = dir.y;

	float day = clamp(day_amount, 0.0, 1.0);
	float dusk = clamp(sunset_amount, 0.0, 1.0);

	vec3 zenith = mix(zenith_night, zenith_day, day);
	vec3 horizon = mix(horizon_night, horizon_day, day);

	vec3 sun_dir = normalize(sun_direction);
	float sun_align = max(dot(dir, sun_dir), 0.0);

	// Warm the sky on the sun's side at dawn and dusk.
	horizon = mix(horizon, sunset_color, dusk * pow(sun_align, 3.0) * 0.85);
	zenith = mix(zenith, sunset_color * 0.5, dusk * 0.20);

	vec3 col = mix(horizon, zenith, pow(clamp(up, 0.0, 1.0), 0.55));

	// Below the horizon: haze into ground colour, so the map edge is never a void.
	if (up < 0.0) {
		col = mix(horizon, ground_color, clamp(-up * 4.0, 0.0, 1.0));
	}

	// ---- ground-to-sky fog band ----------------------------------------
	// Dense at the horizon, exponential falloff upward. This is the read that
	// makes valleys look misty and mountains look distant.
	float band = pow(clamp(1.0 - max(up, 0.0), 0.0, 1.0), 7.0);
	col = mix(col, horizon * 1.04, clamp(band * fog_haze, 0.0, 1.0) * 0.70);

	// ---- sun disc + glow -----------------------------------------------
	float sun_dot = dot(dir, sun_dir);
	float disc = smoothstep(1.0 - sun_disc_size, 1.0, sun_dot);
	float glow = pow(max(sun_dot, 0.0), 200.0) * 0.65 + pow(max(sun_dot, 0.0), 11.0) * 0.10;
	col += sun_color * (disc * 5.0 + glow) * clamp(day + dusk * 1.5, 0.0, 1.7);

	// ---- stars ----------------------------------------------------------
	if (day < 0.55 && up > -0.05) {
		vec2 sp = dir.xz / max(abs(dir.y) + 0.25, 0.25) * 26.0;
		float star = step(0.9962, hash21(floor(sp * 14.0)));
		col += vec3(star) * (1.0 - day) * star_amount * 1.7;
	}

	// ---- clouds ---------------------------------------------------------
	if (up > 0.015 && cloud_cover > 0.02) {
		vec2 cuv = dir.xz / (up + 0.14) * 0.9;
		cuv += vec2(TIME * 0.0035, TIME * 0.0012) * cloud_speed * animated;
		float n = fbm2(cuv * 1.1);
		float cov = smoothstep(0.62 - cloud_cover * 0.38, 0.92, n);
		float lit = clamp(0.32 + 0.78 * sun_align + 0.22 * n, 0.0, 1.0);
		vec3 cc = mix(cloud_shadow, cloud_lit, lit);
		cc = mix(cc * 0.26, cc, day);
		col = mix(col, cc, cov * 0.88);
	}

	COLOR = col;
}
