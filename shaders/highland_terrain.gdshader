shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Terrain surface.
// The chunk builder has already decided *what* each vertex is (grass, rock,
// snow, sand) and written it into COLOR. This shader's job is to make that
// decision look like a real surface: break up the flat vertex colour with two
// scales of noise, add a detail normal map, darken wet ground at the waterline,
// and let snow only settle where it physically would.

uniform sampler2D macro_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform sampler2D detail_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform sampler2D detail_normal : hint_normal, filter_linear_mipmap, repeat_enable;

uniform float macro_scale = 0.00085;
uniform float detail_scale = 0.075;
uniform float normal_strength = 1.0;
uniform float snow_line = 345.0;
uniform float sea_level = 0.0;
uniform float wet_range = 1.4;
uniform vec3 wet_color : source_color = vec3(0.15, 0.14, 0.12);
uniform vec3 snow_color : source_color = vec3(0.93, 0.95, 0.99);

varying vec3 wpos;
varying vec3 wnrm;
varying vec3 vcol;
varying float vsteep;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	vcol = COLOR.rgb;
	vsteep = 1.0 - clamp(wnrm.y, 0.0, 1.0);
}

void fragment() {
	vec2 macro_uv = wpos.xz * macro_scale;
	vec2 det_uv = wpos.xz * detail_scale;

	float macro = texture(macro_tex, macro_uv).r;
	float det = texture(detail_tex, det_uv).r;

	vec3 base = vcol;

	// Two scales of colour break-up: dry patches, mossy patches, bare soil.
	base = mix(base, base * vec3(1.16, 1.10, 0.84), smoothstep(0.42, 0.88, macro) * 0.55);
	base = mix(base, base * vec3(0.84, 0.94, 0.80), smoothstep(0.58, 0.12, macro) * 0.40);
	base *= 0.87 + det * 0.32;

	// Steep ground shows rock instead of soil, regardless of altitude.
	float rockiness = smoothstep(0.34, 0.66, vsteep);
	base = mix(base, base * vec3(0.94, 0.92, 0.90) + vec3(0.03), rockiness * 0.55);

	// Snow: high, flat, and never on a cliff face.
	float snow = smoothstep(snow_line - 42.0, snow_line + 18.0, wpos.y);
	snow *= 1.0 - smoothstep(0.28, 0.60, vsteep);
	snow *= 0.75 + det * 0.35;
	base = mix(base, snow_color, clamp(snow, 0.0, 1.0));

	// Wet band where the ground meets the sea.
	float wet = 1.0 - smoothstep(sea_level + 0.05, sea_level + wet_range, wpos.y);
	base = mix(base, wet_color, wet * 0.60);

	ALBEDO = base;
	ROUGHNESS = mix(0.97, 0.74, rockiness) - snow * 0.12 - wet * 0.25;
	SPECULAR = 0.32 + wet * 0.20;
	METALLIC = 0.0;

	if (normal_strength > 0.01) {
		NORMAL_MAP = texture(detail_normal, det_uv * 0.55).rgb;
		NORMAL_MAP_DEPTH = normal_strength * 0.8;
	}
}
