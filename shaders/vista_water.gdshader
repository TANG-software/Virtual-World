shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_burley, specular_schlick_ggx;

// ---------------------------------------------------------------------------
// Rivers and lakes.
// Depth is read back from the scene depth buffer so the surface fades out
// exactly where it meets the shore, and shallow water turns turquoise while
// deep water goes navy. Flow scrolls along UV.y, which VistaHydrology writes as
// distance along the river.
// ---------------------------------------------------------------------------

uniform sampler2D ripple_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;

uniform vec3 shallow_color : source_color = vec3(0.330, 0.620, 0.610);
uniform vec3 deep_color : source_color = vec3(0.045, 0.180, 0.260);
uniform vec3 foam_color : source_color = vec3(0.920, 0.965, 1.000);

uniform float flow_speed = 0.55;
uniform float wave_strength = 0.35;
uniform float transparency = 1.0;
uniform float ripple_scale = 0.55;
uniform float refraction = 0.012;

void fragment() {
	vec2 uv = UV;
	float t = TIME * flow_speed;
	vec2 flow = vec2(0.0, -t * 0.35);

	float r1 = texture(ripple_tex, uv * ripple_scale * 2.0 + flow).r;
	float r2 = texture(ripple_tex, uv * ripple_scale * 5.0 - flow * 1.7 + vec2(0.31, 0.71)).r;
	float n = r1 * 0.6 + r2 * 0.4;

	// --- scene depth ------------------------------------------------------
	float raw_depth = texture(depth_tex, SCREEN_UV).r;
	vec4 view = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, raw_depth, 1.0);
	view.xyz /= view.w;
	float scene_z = -view.z;
	float surface_z = -VERTEX.z;
	float water_depth = max(scene_z - surface_z, 0.0);
	float depth_fade = clamp(water_depth / 2.4, 0.0, 1.0);

	// --- colour -----------------------------------------------------------
	vec3 col = mix(shallow_color, deep_color, depth_fade);
	float foam = (1.0 - smoothstep(0.0, 0.65, water_depth)) * smoothstep(0.30, 0.72, n + 0.16);
	col = mix(col, foam_color, foam * 0.9);
	col *= 0.92 + 0.16 * n;

	// --- refraction of the bed -------------------------------------------
	vec2 offset = (vec2(r1, r2) - 0.5) * refraction * (1.0 - depth_fade);
	vec3 refr = texture(screen_tex, SCREEN_UV + offset).rgb;
	col = mix(refr * 0.55 + col * 0.55, col, clamp(depth_fade * 1.4, 0.0, 1.0));

	// --- surface normal ---------------------------------------------------
	vec3 wn = normalize(vec3((r1 - r2) * wave_strength, 1.0, (r2 - r1) * wave_strength));
	NORMAL = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);

	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 4.0);

	ALBEDO = col;
	ALPHA = clamp(mix(0.38, 0.95, depth_fade) * transparency, 0.0, 1.0);
	ROUGHNESS = mix(0.06, 0.40, foam);
	SPECULAR = mix(0.45, 0.95, fres);
	METALLIC = 0.0;
}
