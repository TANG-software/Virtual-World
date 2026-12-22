shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley;

// Trees and rocks share this material. Instance colour (set per tree in
// VistaVegetation) tints each copy, so a single MultiMesh looks like a forest.
// Wind sway is driven by the `wind` uniform, which VistaSettings drops to 0 when
// animations are off.

uniform sampler2D foliage_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform float wind = 1.0;
uniform float wind_speed = 1.0;
uniform float wind_height = 7.5;
uniform float foliage_scale = 0.075;
uniform float roughness_base = 0.85;

varying vec3 w_pos;

void vertex() {
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	if (wind > 0.001) {
		vec3 origin = MODEL_MATRIX[3].xyz;
		float phase = origin.x * 0.11 + origin.z * 0.07;
		float h = clamp(VERTEX.y / wind_height, 0.0, 1.0);
		float bend = h * h;
		float sway = sin(TIME * 1.5 * wind_speed + phase) * 0.10
				+ sin(TIME * 2.9 * wind_speed + phase * 1.7) * 0.045;
		VERTEX.x += sway * bend * wind;
		VERTEX.z += sway * 0.55 * bend * wind;
	}
}

void fragment() {
	float n = texture(foliage_tex, w_pos.xz * foliage_scale + w_pos.y * 0.02).r;
	vec3 base = COLOR.rgb;
	ALBEDO = base * (0.80 + 0.42 * n);
	ROUGHNESS = roughness_base;
	SPECULAR = 0.18;
	METALLIC = 0.0;
}
