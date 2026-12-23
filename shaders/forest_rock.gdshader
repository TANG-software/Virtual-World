shader_type spatial;
render_mode cull_back, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;

// Mossy river stone for World G — boulders in the channel, pebbles on the bars.
// Moss only takes hold on the upward faces and just above the waterline.

uniform vec3 stone_dark : source_color = vec3(0.212, 0.208, 0.200);
uniform vec3 stone_light : source_color = vec3(0.435, 0.424, 0.400);
uniform vec3 wet_stone : source_color = vec3(0.180, 0.176, 0.170);
uniform vec3 moss_color : source_color = vec3(0.180, 0.302, 0.110);

uniform sampler2D grain : filter_linear_mipmap, repeat_enable;
uniform float grain_scale = 3.2;
uniform float moss_amount : hint_range(0.0, 1.0) = 0.65;
uniform float tint_variation = 0.30;

varying vec3 v_local;
varying vec3 v_world_nrm;
varying float v_phase;
varying float v_wet;

void vertex() {
	v_local = VERTEX;
	v_world_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_phase = INSTANCE_CUSTOM.x;
	v_wet = INSTANCE_CUSTOM.z;
}

void fragment() {
	float g1 = texture(grain, v_local.xz * grain_scale + v_local.y * 0.3).r;
	float g2 = texture(grain, v_local.yz * grain_scale * 2.1 + vec2(0.37, 0.11)).r;
	float gv = g1 * 0.65 + g2 * 0.35;

	vec3 col = mix(stone_dark, stone_light, gv);
	col *= 1.0 - tint_variation * 0.5 + tint_variation * fract(v_phase * 17.3);

	// Stones sitting in the water read darker and wetter.
	float up = clamp(v_world_nrm.y, 0.0, 1.0);
	col = mix(col, wet_stone, clamp(v_wet, 0.0, 1.0) * 0.8);

	// Moss on the crown of dry stones.
	float moss = smoothstep(0.55, 0.95, up) * moss_amount * (0.45 + gv * 0.8);
	moss *= 1.0 - clamp(v_wet, 0.0, 1.0);
	col = mix(col, moss_color * (0.8 + gv * 0.4), clamp(moss, 0.0, 1.0));

	ALBEDO = col;
	ROUGHNESS = clamp(0.88 - gv * 0.12 - clamp(v_wet, 0.0, 1.0) * 0.35, 0.08, 1.0);
	SPECULAR = 0.28;

	float e = 0.01;
	float hx = texture(grain, (v_local.xz + vec2(e, 0.0)) * grain_scale).r;
	float hz = texture(grain, (v_local.xz + vec2(0.0, e)) * grain_scale).r;
	vec3 bump = vec3(g1 - hx, 0.0, g1 - hz) * 2.6;
	NORMAL = normalize(NORMAL + bump * 0.35);
}
