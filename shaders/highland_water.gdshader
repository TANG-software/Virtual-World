shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

// Water: ocean and rivers share this one shader.
//
// There is no depth texture here on purpose. Each water vertex carries the
// depth of the ground beneath it in COLOR.r (baked by HighlandWaterSurface at build
// time), so the shallow-to-deep ramp and the shoreline foam work on the Mobile
// renderer exactly as they do on Forward+. That is what lets one material ship
// to desktop and phone unchanged.

uniform vec3 shallow_color : source_color = vec3(0.14, 0.44, 0.46);
uniform vec3 deep_color : source_color = vec3(0.010, 0.055, 0.095);
uniform vec3 foam_color : source_color = vec3(0.87, 0.93, 0.95);
uniform vec3 sky_tint : source_color = vec3(0.52, 0.66, 0.78);

uniform sampler2D chop_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform sampler2D foam_tex : hint_default_white, filter_linear_mipmap, repeat_enable;

uniform float wave_height = 0.55;
uniform float wave_scale = 0.055;
uniform float wave_detail = 0.75;
uniform float wave_fade_distance = 5200.0;
uniform float foam_amount = 1.0;
uniform float clarity = 1.0;
uniform float animated = 1.0;

varying vec3 wpos;
varying float vdepth;

vec3 wave_offset(vec2 p, float t, out vec2 grad) {
	vec3 o = vec3(0.0);
	grad = vec2(0.0);
	float amp = wave_height;
	float freq = wave_scale;
	float spd = 0.85;
	for (int i = 0; i < 4; i++) {
		float a = float(i) * 2.3999;
		vec2 dir = vec2(cos(a), sin(a));
		float ph = dot(p, dir) * freq + t * spd;
		float s = sin(ph);
		float c = cos(ph);
		o.y += s * amp;
		o.xz += dir * c * amp * 0.30;
		grad += dir * (c * amp * freq);
		amp *= 0.55;
		freq *= 1.85;
		spd *= 1.25;
	}
	return o;
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vdepth = COLOR.r;

	float t = TIME * animated;
	vec2 grad;
	vec3 off = wave_offset(wpos.xz, t, grad);

	// Calm the swell far away: it would shimmer into noise anyway.
	float fade = clamp(1.0 - length(VERTEX.xz) / wave_fade_distance, 0.18, 1.0);
	VERTEX += off * fade * (0.45 + 0.55 * wave_detail);
	NORMAL = normalize(vec3(-grad.x * fade, 1.0, -grad.y * fade));
}

void fragment() {
	float d = clamp(vdepth, 0.0, 1.0);

	// Shallow water is clear and green; deep water swallows the light.
	vec3 body = mix(shallow_color, deep_color, pow(d, 0.75));

	// Sky reflection at grazing angles.
	float fresnel = pow(1.0 - clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0), 3.5);
	vec3 col = mix(body, sky_tint, fresnel * 0.60);

	// Small chop, scrolling.
	float chop = texture(chop_tex, wpos.xz * 0.035 + vec2(TIME * 0.012 * animated, TIME * 0.008 * animated)).r;
	col *= 0.92 + chop * 0.16;

	ALBEDO = col;
	ROUGHNESS = mix(0.05, 0.24, d);
	SPECULAR = 0.62;
	METALLIC = 0.0;
	ALPHA = mix(0.52 + 0.28 * (1.0 - clarity), 0.97, d);

	// Foam: a soft band wherever the water is shallow, broken up by noise so it
	// reads as surf rather than a painted ring.
	float band = 1.0 - smoothstep(0.0, 0.085, d);
	float n = texture(foam_tex, wpos.xz * 0.09 + vec2(TIME * 0.02 * animated, 0.0)).r;
	float foam = clamp(band * foam_amount * (0.45 + n * 1.1), 0.0, 1.0);
	foam *= 0.75 + 0.25 * sin(TIME * 1.6 * animated + wpos.x * 0.35);

	ALBEDO = mix(ALBEDO, foam_color, foam);
	ROUGHNESS = mix(ROUGHNESS, 0.62, foam);
	ALPHA = mix(ALPHA, 0.98, foam);
}
