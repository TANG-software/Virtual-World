shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley;

// ---------------------------------------------------------------------------
// Flat ground cover: grass tufts, herbs, flowers, reeds and lily pads.
//
// One shader, five looks. The card geometry is a couple of crossed quads; the
// silhouette comes entirely from the alpha-scissored texture, and the wind
// parameters are per-material so a reed sways like a reed and a lily pad does
// not move at all.
// ---------------------------------------------------------------------------

uniform sampler2D card_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float wind = 1.0;
uniform float wind_speed = 1.0;
uniform float wind_height = 1.0;
uniform float wind_amount = 0.16;
uniform vec3 backlight_color : source_color = vec3(0.35, 0.45, 0.18);
uniform float backlight_strength = 0.35;
uniform float rough = 0.90;
uniform float spec = 0.12;

void vertex() {
	if (wind > 0.001) {
		vec3 origin = MODEL_MATRIX[3].xyz;
		float phase = origin.x * 0.42 + origin.z * 0.31;
		float h = clamp(VERTEX.y / max(wind_height, 0.05), 0.0, 1.0);
		float sway = sin(TIME * 2.0 * wind_speed + phase) * wind_amount
				+ sin(TIME * 3.6 * wind_speed + phase * 2.1) * wind_amount * 0.40;
		VERTEX.x += sway * h * h * wind;
		VERTEX.z += sway * 0.70 * h * h * wind;
	}
}

void fragment() {
	vec4 tex = texture(card_tex, UV);
	ALBEDO = COLOR.rgb * tex.rgb;
	ALPHA = tex.a;
	ALPHA_SCISSOR_THRESHOLD = 0.40;
	ROUGHNESS = rough;
	SPECULAR = spec;
	METALLIC = 0.0;
	BACKLIGHT = backlight_color * backlight_strength;
}
