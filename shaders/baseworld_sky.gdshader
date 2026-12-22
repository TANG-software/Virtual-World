// Sky for Virtual World: gradient, sun disc, drifting clouds, night stars.
// Owner: agent-world-base.
//
// The day/night cycle only has to move the DirectionalLight3D and nudge a few
// uniforms here — everything else follows the light automatically.
shader_type sky;

uniform vec3 zenith_color : source_color = vec3(0.157, 0.353, 0.612);
uniform vec3 horizon_color : source_color = vec3(0.706, 0.796, 0.878);
uniform vec3 ground_color : source_color = vec3(0.216, 0.239, 0.243);
uniform vec3 sun_color : source_color = vec3(1.0, 0.949, 0.847);
uniform vec3 cloud_light : source_color = vec3(0.980, 0.980, 0.988);
uniform vec3 cloud_dark : source_color = vec3(0.404, 0.451, 0.510);

uniform float cloud_coverage : hint_range(0.0, 1.0) = 0.42;
uniform float cloud_softness : hint_range(0.01, 0.6) = 0.22;
uniform float cloud_scale : hint_range(0.5, 12.0) = 2.6;
uniform float cloud_height : hint_range(0.02, 0.6) = 0.12;
uniform vec2 cloud_drift = vec2(0.004, 0.0016);
uniform float sun_disc_size : hint_range(0.99, 1.0) = 0.9993;
uniform float sun_glow : hint_range(0.0, 3.0) = 1.1;
uniform float star_amount : hint_range(0.0, 1.0) = 0.0;
uniform float horizon_haze : hint_range(0.0, 1.0) = 0.35;
uniform bool animated = true;
uniform float time_scale = 1.0;

float hash31(vec3 p) {
	p = fract(p * 0.3183099 + vec3(0.71, 0.113, 0.419));
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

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
	float a = 0.55;
	for (int i = 0; i < 5; i++) {
		v += a * vnoise(p);
		p = p * 2.07 + 7.3;
		a *= 0.5;
	}
	return v;
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	float up = clamp(dir.y, -1.0, 1.0);

	// ---- base gradient, with a haze band hugging the horizon
	float h01 = clamp(up, 0.0, 1.0);
	vec3 col = mix(horizon_color, zenith_color, pow(h01, 0.42));
	float haze = exp(-max(up, 0.0) * 9.0) * horizon_haze;
	col = mix(col, mix(horizon_color, cloud_light, 0.35), haze);
	// below the horizon fade to the ground colour so the sky meets the fog cleanly
	col = mix(col, ground_color, smoothstep(0.02, -0.22, up));

	// ---- sun
	vec3 sun_dir = normalize(LIGHT0_DIRECTION);
	float sd = dot(dir, sun_dir);
	float sun_mask = smoothstep(sun_disc_size, sun_disc_size + 0.0006, sd);
	float glow = pow(clamp(sd, 0.0, 1.0), 220.0) * sun_glow;
	glow += pow(clamp(sd, 0.0, 1.0), 9.0) * 0.22 * sun_glow;
	vec3 sun_energy = sun_color * LIGHT0_COLOR * clamp(LIGHT0_ENERGY, 0.0, 4.0);
	col += sun_energy * (sun_mask * 1.6 + glow);
	// warm the whole horizon towards the sun side
	col = mix(col, col * vec3(1.08, 0.96, 0.86), pow(clamp(sd, 0.0, 1.0), 3.0) * 0.5);

	// ---- clouds: project the view direction onto a flat layer above the camera
	if (up > 0.005) {
		float t = animated ? TIME * time_scale : 0.0;
		vec2 plane = dir.xz / (up + cloud_height) * cloud_scale;
		vec2 drift = cloud_drift * t;
		float n = fbm(plane * 1.0 + drift);
		n = mix(n, fbm(plane * 2.4 + drift * 1.7), 0.45);
		// coverage: how much of the sky the cloud field covers
		float threshold = mix(0.72, 0.18, cloud_coverage);
		float clouds = smoothstep(threshold, threshold + cloud_softness, n);
		// fade out at the horizon so the layer does not smear into a band
		clouds *= smoothstep(0.0, 0.16, up);
		vec3 cloud_col = mix(cloud_dark, cloud_light, clamp(n * 1.15, 0.0, 1.0));
		cloud_col = mix(cloud_col, sun_color, pow(clamp(sd, 0.0, 1.0), 6.0) * 0.55);
		cloud_col *= 0.55 + 0.65 * clamp(LIGHT0_ENERGY * 0.6, 0.0, 1.0);
		col = mix(col, cloud_col, clouds * 0.92);
	}

	// ---- stars
	if (star_amount > 0.001 && up > 0.0) {
		vec3 sp = dir * 220.0;
		vec3 cell = floor(sp);
		float star = hash31(cell);
		float bright = smoothstep(0.9975, 1.0, star);
		float twinkle = 0.7 + 0.3 * sin(TIME * 3.0 + star * 90.0);
		col += vec3(0.9, 0.94, 1.0) * bright * twinkle * star_amount * smoothstep(0.0, 0.25, up);
	}

	COLOR = col;
}
