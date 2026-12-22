shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;

// Wildflowers for World C. One mesh, two looks: the stem vertices carry alpha 0
// and are drawn in `stem_color`, the petal vertices carry alpha 1 and are tinted
// from a five-colour palette by INSTANCE_CUSTOM.y, so a single MultiMesh gives a
// meadow of mixed species.

uniform vec3 color_a : source_color = vec3(0.985, 0.970, 0.915);
uniform vec3 color_b : source_color = vec3(0.980, 0.840, 0.200);
uniform vec3 color_c : source_color = vec3(0.620, 0.440, 0.920);
uniform vec3 color_d : source_color = vec3(0.920, 0.260, 0.260);
uniform vec3 color_e : source_color = vec3(0.960, 0.550, 0.750);
uniform vec3 stem_color : source_color = vec3(0.220, 0.420, 0.160);

uniform float wind_strength = 0.10;
uniform float wind_speed = 1.5;
uniform float anim = 1.0;
uniform float backlight_amount = 0.50;
uniform float emission_amount = 0.05;

varying float v_petal;
varying float v_h;
varying float v_sel;

void vertex() {
	v_petal = COLOR.a;
	v_h = clamp(VERTEX.y / 0.42, 0.0, 1.0);
	v_sel = INSTANCE_CUSTOM.y;

	vec3 world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float t = TIME * wind_speed * anim;
	float gust = sin(world.x * 0.06 + world.z * 0.05 + t * 0.5) * 0.5 + 0.5;
	float bend = sin(t + INSTANCE_CUSTOM.x * 6.2831 + world.x * 0.30) * wind_strength * v_h * (0.6 + gust * 0.7);
	VERTEX.x += bend;
	VERTEX.z += bend * 0.62;
}

void fragment() {
	vec3 petal = color_a;
	if (v_sel < 0.20) {
		petal = color_a;
	} else if (v_sel < 0.42) {
		petal = color_b;
	} else if (v_sel < 0.64) {
		petal = color_c;
	} else if (v_sel < 0.84) {
		petal = color_d;
	} else {
		petal = color_e;
	}

	vec3 col = mix(stem_color, petal, v_petal);
	ALBEDO = col;
	ROUGHNESS = 0.72;
	SPECULAR = 0.25;
	BACKLIGHT = col * backlight_amount;
	EMISSION = col * emission_amount * v_petal;
}
