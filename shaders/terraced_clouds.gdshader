shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded, shadows_disabled;

// A single huge plane high above the world that carries the cloud deck.
// Alpha comes from two scrolling noise layers; edges fade out so the plane's
// border never shows. `anim` = 0 freezes the drift.

uniform vec3 cloud_color : source_color = vec3(1.0, 1.0, 1.0);
uniform vec3 shadow_color : source_color = vec3(0.60, 0.65, 0.74);
uniform sampler2D cloud_noise : filter_linear_mipmap, repeat_enable;
uniform float coverage : hint_range(0.0, 1.0) = 0.46;
uniform float softness : hint_range(0.01, 0.8) = 0.30;
uniform float opacity : hint_range(0.0, 1.0) = 0.72;
uniform float tiling = 3.0;
uniform float drift = 0.006;
uniform float anim = 1.0;

void fragment() {
	float t = TIME * drift * anim;
	vec2 uv = UV * tiling;
	float n1 = texture(cloud_noise, uv + vec2(t, t * 0.35)).r;
	float n2 = texture(cloud_noise, uv * 2.3 - vec2(t * 1.7, t * 0.4) + vec2(0.31, 0.77)).r;
	float n3 = texture(cloud_noise, uv * 5.1 + vec2(t * 2.4, -t * 1.1)).r;
	float density = n1 * 0.55 + n2 * 0.30 + n3 * 0.15;

	float a = smoothstep(coverage, coverage + softness, density);

	// Soft round fade at the plane's border.
	vec2 d = abs(UV - 0.5) * 2.0;
	float edge = 1.0 - smoothstep(0.72, 1.0, max(d.x, d.y));

	ALBEDO = mix(shadow_color, cloud_color, smoothstep(0.0, 0.55, a));
	ALPHA = clamp(a * opacity * edge, 0.0, 1.0);
}
