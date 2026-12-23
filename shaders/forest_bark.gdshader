shader_type spatial;
render_mode cull_back, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;

// Tree bark for World G: vertical furrows, moss creeping up from the base and
// onto the shaded side, and a per-instance tint so no two trunks match.
// INSTANCE_CUSTOM.x = per-tree phase, .y = species tint, .z = moss amount.

uniform vec3 bark_dark : source_color = vec3(0.118, 0.098, 0.078);
uniform vec3 bark_light : source_color = vec3(0.298, 0.259, 0.216);
uniform vec3 birch_light : source_color = vec3(0.855, 0.851, 0.827);
uniform vec3 birch_dark : source_color = vec3(0.243, 0.231, 0.216);
uniform vec3 moss_color : source_color = vec3(0.196, 0.325, 0.118);

uniform sampler2D bark_noise : filter_linear_mipmap, repeat_enable;
uniform float furrow_scale = 6.0;
uniform float moss_height = 1.6;

varying vec3 v_local;
varying float v_phase;
varying float v_kind;
varying float v_moss;

void vertex() {
	v_local = VERTEX;
	v_phase = INSTANCE_CUSTOM.x;
	v_kind = INSTANCE_CUSTOM.y;
	v_moss = INSTANCE_CUSTOM.z;
}

void fragment() {
	// Vertical furrows: stretch the noise along Y so it streaks up the trunk.
	vec2 uv = vec2(v_local.x * furrow_scale + v_local.z * furrow_scale,
		v_local.y * furrow_scale * 0.22);
	float furrow = texture(bark_noise, uv).r;
	float patch = texture(bark_noise, uv * 2.7 + vec2(0.31, 0.77)).r;

	vec3 dark = mix(bark_dark, birch_dark, step(0.5, v_kind));
	vec3 light = mix(bark_light, birch_light, step(0.5, v_kind));

	vec3 col = mix(dark, light, smoothstep(0.15, 0.85, furrow));
	col *= 0.86 + 0.28 * fract(v_phase * 13.7);

	// Birch: dark lenticels and a few dark scars.
	if (v_kind > 0.5) {
		float lenticel = smoothstep(0.72, 0.92, patch) * smoothstep(0.35, 0.65, furrow);
		col = mix(col, birch_dark, lenticel * 0.85);
	}

	// Moss: strongest at the base and where the surface faces away from the sun.
	float up = clamp(NORMAL.y, 0.0, 1.0);
	float low = 1.0 - smoothstep(0.0, moss_height, v_local.y);
	float moss = clamp(low * 0.9 + patch * 0.35, 0.0, 1.0);
	moss *= clamp(v_moss, 0.0, 1.0);
	col = mix(col, moss_color * (0.75 + patch * 0.5), smoothstep(0.35, 0.85, moss));

	ALBEDO = col;
	ROUGHNESS = 0.94;
	SPECULAR = 0.18;

	float e = 0.01;
	float hx = texture(bark_noise, uv + vec2(e, 0.0)).r;
	float hz = texture(bark_noise, uv + vec2(0.0, e)).r;
	vec3 bump = vec3(furrow - hx, 0.0, furrow - hz) * 2.4;
	NORMAL = normalize(NORMAL + bump * 0.4);
}
