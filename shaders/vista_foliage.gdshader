shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// ---------------------------------------------------------------------------
// Trees, shrubs, logs and rocks.
//
// Vertex colour carries the plant's own colour AND a material mask in alpha:
//   COLOR.a = 1.0 -> wood or stone  (rough, stiff, no backlight)
//   COLOR.a = 0.0 -> leaf tissue    (softer, sways, gets a translucency term)
// VistaFlora writes that mask; this shader is the only reader.
//
// Instance colour (set per tree by VistaVegetation) tints each copy, so one
// MultiMesh reads as a varied stand of trees rather than clones.
// ---------------------------------------------------------------------------

uniform sampler2D foliage_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform float wind = 1.0;
uniform float wind_speed = 1.0;
uniform float wind_height = 9.0;
uniform float foliage_scale = 0.085;
uniform vec3 leaf_backlight : source_color = vec3(0.30, 0.40, 0.16);
uniform float backlight_strength = 0.45;

varying vec3 w_pos;

void vertex() {
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	if (wind > 0.001) {
		vec3 origin = MODEL_MATRIX[3].xyz;
		float phase = origin.x * 0.11 + origin.z * 0.07;
		float h = clamp(VERTEX.y / wind_height, 0.0, 1.0);
		float bend = h * h;
		float sway = sin(TIME * 1.4 * wind_speed + phase) * 0.085
				+ sin(TIME * 2.7 * wind_speed + phase * 1.7) * 0.035;
		// Trunks are stiff; only the leaves travel.
		float leaf = 1.0 - clamp(COLOR.a, 0.0, 1.0);
		float amt = sway * bend * wind * (0.30 + 0.70 * leaf);
		VERTEX.x += amt;
		VERTEX.z += amt * 0.55;
	}
}

void fragment() {
	float leaf = 1.0 - clamp(COLOR.a, 0.0, 1.0);

	// Vertical-biased sampling: trunks get grain, canopies get mottling.
	vec2 uv = vec2(w_pos.x + w_pos.z, w_pos.y) * foliage_scale;
	float n1 = texture(foliage_tex, uv).r;
	float n2 = texture(foliage_tex, uv * 3.3 + vec2(0.37, 0.71)).r;
	float detail = mix(n1, n2, 0.45);

	vec3 base = COLOR.rgb * (0.74 + 0.46 * detail);
	base *= 1.0 + leaf * (detail - 0.5) * 0.32;

	ALBEDO = base;
	ROUGHNESS = mix(0.95, 0.62, leaf);
	SPECULAR = mix(0.16, 0.34, leaf);
	METALLIC = 0.0;
	BACKLIGHT = leaf_backlight * leaf * backlight_strength;
}
