shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;

// Understory for World G: ferns, salal, grass tufts and saplings all use this.
// It is deliberately translucent-looking (strong BACKLIGHT) because that is what
// makes forest understory read as alive rather than as painted geometry.

uniform vec3 base_color : source_color = vec3(0.086, 0.180, 0.062);
uniform vec3 tip_color : source_color = vec3(0.322, 0.478, 0.169);
uniform vec3 dry_color : source_color = vec3(0.435, 0.396, 0.196);

uniform float blade_height = 1.0;
uniform float wind_strength = 0.10;
uniform float wind_speed = 1.3;
uniform float anim = 1.0;
uniform float backlight_amount = 0.55;
uniform float dry_mix : hint_range(0.0, 1.0) = 0.06;

varying float v_h;
varying float v_phase;
varying float v_dry;

void vertex() {
	float hn = clamp(VERTEX.y / max(blade_height, 0.001), 0.0, 1.0);
	v_h = hn;
	v_phase = INSTANCE_CUSTOM.x;
	v_dry = INSTANCE_CUSTOM.y;

	vec3 world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float t = TIME * wind_speed * anim;
	float gust = sin(world.x * 0.06 + world.z * 0.05 + t * 0.4) * 0.5 + 0.5;
	float flutter = sin(t * 1.7 + v_phase * 6.2831 + world.x * 0.3);

	float bend = (gust * 0.75 + 0.25) * flutter * wind_strength;
	float k = hn * hn;
	VERTEX.x += bend * k;
	VERTEX.z += bend * k * 0.7;
}

void fragment() {
	vec3 col = mix(base_color, tip_color, v_h);
	col = mix(col, dry_color, v_dry * dry_mix);
	ALBEDO = col;
	ROUGHNESS = 0.86;
	SPECULAR = 0.16;
	BACKLIGHT = tip_color * backlight_amount * v_h;
	EMISSION = col * 0.02;
}
