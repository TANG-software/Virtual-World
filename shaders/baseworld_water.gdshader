// Water for Virtual World: sea, lakes and the river ribbons share this shader.
// Owner: agent-world-base.
//
// * gentle sum-of-sines swell in the vertex stage (disabled when animations are off)
// * two scrolling noise layers give the surface its moving normals
// * scene depth drives the shallow/deep colour ramp and the shoreline foam
// * optional refraction offsets the screen texture, skipped on low quality presets
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear_mipmap;
uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;

uniform vec4 shallow_color : source_color = vec4(0.216, 0.541, 0.514, 1.0);
uniform vec4 deep_color : source_color = vec4(0.024, 0.106, 0.157, 1.0);
uniform vec4 foam_color : source_color = vec4(0.886, 0.925, 0.933, 1.0);

uniform float depth_fade : hint_range(0.5, 40.0) = 7.0;
uniform float clarity : hint_range(0.0, 1.0) = 0.86;
uniform float wave_height : hint_range(0.0, 1.5) = 0.14;
uniform float wave_speed : hint_range(0.0, 4.0) = 1.0;
uniform float wave_scale : hint_range(0.1, 4.0) = 1.0;
uniform vec2 flow_direction = vec2(1.0, 0.0);
uniform float flow_speed : hint_range(0.0, 4.0) = 0.35;
uniform float foam_amount : hint_range(0.0, 2.0) = 0.8;
uniform float refraction_strength : hint_range(0.0, 0.1) = 0.022;
uniform float normal_strength : hint_range(0.0, 3.0) = 1.0;
uniform float detail : hint_range(0.0, 1.0) = 1.0;
uniform bool animated = true;
uniform bool use_refraction = true;

varying vec3 v_world;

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

float fbm3(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		v += a * vnoise(p);
		p *= 2.11;
		a *= 0.5;
	}
	return v;
}

// A single directional wave, returns the height and fills the gradient.
float wave(vec2 p, vec2 dir, float freq, float amp, float speed, inout vec2 grad) {
	float phase = dot(p, dir) * freq + TIME * speed;
	grad += dir * freq * amp * cos(phase);
	return sin(phase) * amp;
}

void vertex() {
	vec3 world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world = world;
	if (animated) {
		vec2 p = world.xz * wave_scale;
		vec2 g = vec2(0.0);
		float h = 0.0;
		h += wave(p, normalize(vec2(1.0, 0.35)), 0.35, wave_height, 0.9 * wave_speed, g);
		h += wave(p, normalize(vec2(-0.6, 1.0)), 0.62, wave_height * 0.55, 1.4 * wave_speed, g);
		h += wave(p, normalize(vec2(0.3, -1.0)), 1.15, wave_height * 0.22, 2.1 * wave_speed, g);
		VERTEX.y += h;
	}
}

void fragment() {
	vec2 p = v_world.xz;
	float t = animated ? TIME : 0.0;

	// ---- surface normals: two noise layers scrolling along the flow
	vec2 flow = normalize(flow_direction + vec2(0.0001, 0.0001));
	vec2 uv1 = p * 0.09 * wave_scale + flow * t * flow_speed;
	vec2 uv2 = p * 0.23 * wave_scale - flow * t * flow_speed * 1.7;
	float e = 0.08;
	float n0 = fbm3(uv1) + fbm3(uv2) * 0.6;
	float nx = fbm3(uv1 + vec2(e, 0.0)) + fbm3(uv2 + vec2(e, 0.0)) * 0.6;
	float nz = fbm3(uv1 + vec2(0.0, e)) + fbm3(uv2 + vec2(0.0, e)) * 0.6;
	vec3 bump = vec3((n0 - nx), 0.0, (n0 - nz)) / e * 0.09 * normal_strength * detail;
	vec3 wn = normalize(vec3(0.0, 1.0, 0.0) + bump);
	vec3 n_view = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);

	// ---- depth of the water column in front of this fragment
	float raw_depth = texture(depth_texture, SCREEN_UV).r;
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, raw_depth);
	vec4 view_pos = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
	view_pos.xyz /= view_pos.w;
	float scene_depth = -view_pos.z;
	float surface_depth = -VERTEX.z;
	float thickness = max(scene_depth - surface_depth, 0.0);
	float depth_t = clamp(thickness / depth_fade, 0.0, 1.0);

	// ---- refraction
	vec3 refracted = shallow_color.rgb;
	if (use_refraction) {
		vec2 offset = wn.xz * refraction_strength * clamp(thickness, 0.0, 6.0);
		vec2 ruv = clamp(SCREEN_UV + offset, vec2(0.001), vec2(0.999));
		refracted = texture(screen_texture, ruv).rgb;
	}

	// ---- base colour: refracted scene -> shallow -> deep
	vec3 base = mix(refracted, shallow_color.rgb, clarity * 0.65);
	base = mix(base, deep_color.rgb, pow(depth_t, 0.8));

	// ---- shoreline and rock foam
	float shore = 1.0 - smoothstep(0.0, 1.5 + foam_amount * 2.0, thickness);
	float ripple = fbm3(p * 1.6 + flow * t * 0.5);
	float foam = smoothstep(0.35, 0.9, shore * (0.55 + ripple * 0.9));
	foam = clamp(foam * foam_amount, 0.0, 1.0);
	base = mix(base, foam_color.rgb, foam);

	ALBEDO = base;

	// ---- fresnel drives both the mirror-like horizon and the alpha
	float fresnel = pow(1.0 - clamp(dot(n_view, VIEW), 0.0, 1.0), 4.0);
	float alpha = mix(0.62, 0.97, depth_t);
	alpha = clamp(alpha + fresnel * 0.55 + foam * 0.7, 0.0, 1.0);
	ALPHA = alpha;

	ROUGHNESS = mix(0.035, 0.22, clamp(depth_t * 0.5 + ripple * 0.35, 0.0, 1.0));
	SPECULAR = 0.62;
	METALLIC = 0.0;
	NORMAL = n_view;

	// a touch of extra brightness where the sun glances off the crests
	float glint = pow(max(dot(normalize(wn), normalize(vec3(0.45, 0.55, 0.35))), 0.0), 48.0);
	EMISSION = foam_color.rgb * glint * 0.12 * detail;
}
