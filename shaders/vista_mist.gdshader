shader_type spatial;
render_mode blend_mix, unshaded, cull_disabled, depth_draw_never, shadows_disabled;

// Drifting mist sheets. Three large planes at different heights follow the
// camera; soft noise alpha and a distance fade hide the plane edges so the
// result reads as air rather than geometry.

uniform sampler2D mist_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform vec3 mist_color : source_color = vec3(0.820, 0.880, 0.950);
uniform float layer_alpha = 0.42;
uniform float uv_scale = 0.010;
uniform float layer_seed = 0.0;
uniform vec3 cam_pos = vec3(0.0);
uniform float mist_alpha = 1.0;
uniform float drift = 0.0;

varying vec3 w_pos;

void vertex() {
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 uv = w_pos.xz * uv_scale + vec2(layer_seed, drift);
	float a = texture(mist_tex, uv).r;
	float b = texture(mist_tex, uv * 2.7 + vec2(3.1, 1.7)).r;
	float m = smoothstep(0.32, 0.86, a * 0.72 + b * 0.42);

	float d = distance(w_pos, cam_pos);
	float far_fade = 1.0 - smoothstep(180.0, 950.0, d);
	float near_fade = smoothstep(8.0, 70.0, d);

	// A mist sheet is a fog *layer*. Seen from inside or from underneath it is a
	// white curtain over the whole view, which is what happens if you simply
	// alpha it everywhere. So it only reaches full strength once the camera is
	// well above it; at eye level it drops to a faint haze.
	float above = smoothstep(6.0, 34.0, cam_pos.y - w_pos.y);
	float vfade = 0.22 + 0.78 * above;

	ALBEDO = mist_color;
	ALPHA = clamp(m * layer_alpha * vfade * far_fade * near_fade * mist_alpha, 0.0, 1.0);
}
