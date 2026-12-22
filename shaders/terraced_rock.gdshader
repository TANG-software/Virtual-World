shader_type spatial;
render_mode cull_back, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;

// Boulders and tree bark. Procedural grain sampled in local space with a
// per-instance tint, so one material covers every rock in the world.

uniform vec3 color_a : source_color = vec3(0.239, 0.231, 0.216);
uniform vec3 color_b : source_color = vec3(0.404, 0.392, 0.365);
uniform vec3 moss_color : source_color = vec3(0.216, 0.278, 0.137);
uniform sampler2D grain : filter_linear_mipmap, repeat_enable;
uniform float grain_scale = 2.4;
uniform float moss_amount : hint_range(0.0, 1.0) = 0.45;
uniform float roughness_value = 0.86;
uniform float tint_variation = 0.35;

varying vec3 v_local;
varying vec3 v_world_nrm;
varying float v_phase;

void vertex() {
	v_local = VERTEX;
	v_world_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_phase = INSTANCE_CUSTOM.x;
}

void fragment() {
	float g1 = texture(grain, v_local.xz * grain_scale + v_local.y * 0.4).r;
	float g2 = texture(grain, v_local.yz * grain_scale * 2.3 + vec2(0.37, 0.11)).r;
	float grain_v = g1 * 0.65 + g2 * 0.35;

	vec3 col = mix(color_a, color_b, grain_v);
	col *= 1.0 - tint_variation * 0.5 + tint_variation * fract(v_phase * 17.3);

	// Moss grows on upward faces.
	float up = clamp(v_world_nrm.y, 0.0, 1.0);
	col = mix(col, moss_color, smoothstep(0.55, 0.95, up) * moss_amount * (0.5 + grain_v * 0.7));

	ALBEDO = col;
	ROUGHNESS = clamp(roughness_value - grain_v * 0.12, 0.05, 1.0);
	SPECULAR = 0.28;

	float e = 0.01;
	float hx = texture(grain, (v_local.xz + vec2(e, 0.0)) * grain_scale).r;
	float hz = texture(grain, (v_local.xz + vec2(0.0, e)) * grain_scale).r;
	vec3 bump = vec3(g1 - hx, 0.0, g1 - hz) * 3.0;
	NORMAL = normalize(NORMAL + bump * 0.35);
}
