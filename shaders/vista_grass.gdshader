shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley;

// Grass tufts: two crossed quads with a procedurally generated blade texture.
// Alpha scissor keeps them out of the transparent queue.

uniform sampler2D blade_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform float wind = 1.0;
uniform float wind_speed = 1.0;
uniform vec3 backlight_color : source_color = vec3(0.35, 0.45, 0.18);

varying vec3 w_pos;

void vertex() {
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	if (wind > 0.001) {
		vec3 origin = MODEL_MATRIX[3].xyz;
		float phase = origin.x * 0.35 + origin.z * 0.28;
		float h = clamp(VERTEX.y / 0.85, 0.0, 1.0);
		float sway = sin(TIME * 2.1 * wind_speed + phase) * 0.16 + sin(TIME * 3.7 * wind_speed + phase * 2.1) * 0.06;
		VERTEX.x += sway * h * h * wind;
		VERTEX.z += sway * 0.7 * h * h * wind;
	}
}

void fragment() {
	vec4 tex = texture(blade_tex, UV);
	ALBEDO = COLOR.rgb * tex.rgb;
	ALPHA = tex.a;
	ALPHA_SCISSOR_THRESHOLD = 0.35;
	ROUGHNESS = 0.92;
	SPECULAR = 0.12;
	BACKLIGHT = backlight_color;
}
