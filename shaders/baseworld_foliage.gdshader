// Foliage for Virtual World: grass blades, tree canopies and bushes.
// Owner: agent-world-base.
//
// Instances are scattered by world/vegetation.gd into MultiMeshes. Per instance
// custom data drives the wind phase, the size variation and the colour tint, so a
// single draw call holds thousands of slightly different plants.
shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform vec3 base_color : source_color = vec3(0.129, 0.243, 0.102);
uniform vec3 tip_color : source_color = vec3(0.396, 0.529, 0.216);
uniform vec3 backlight_color : source_color = vec3(0.549, 0.678, 0.318);

uniform float wind_strength : hint_range(0.0, 2.0) = 0.28;
uniform float wind_speed : hint_range(0.0, 4.0) = 1.1;
uniform float wind_frequency : hint_range(0.01, 1.0) = 0.16;
uniform float blade_height : hint_range(0.1, 20.0) = 0.9;
uniform float roughness_value : hint_range(0.0, 1.0) = 0.85;
uniform float translucency : hint_range(0.0, 2.0) = 0.55;
uniform bool animated = true;

varying float v_height;
varying vec3 v_tint;

void vertex() {
	v_height = clamp(VERTEX.y / blade_height, 0.0, 1.0);
	// INSTANCE_CUSTOM: x = phase, y = size, z = tint, w = spare
	float phase = INSTANCE_CUSTOM.x * 6.28318;
	v_tint = vec3(0.78 + INSTANCE_CUSTOM.z * 0.44);

	if (animated) {
		vec3 origin = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
		float t = TIME * wind_speed;
		// a travelling gust plus a faster flutter
		float gust = sin(t * 0.55 + origin.x * wind_frequency + origin.z * wind_frequency * 0.7);
		float flutter = sin(t * 2.3 + phase + origin.z * 0.35);
		float bend = (gust * 0.7 + flutter * 0.3) * wind_strength;
		float hf = v_height * v_height;
		VERTEX.x += bend * hf * blade_height * 0.55;
		VERTEX.z += bend * hf * blade_height * 0.28;
		// keep the plant from stretching when it bends
		VERTEX.y -= abs(bend) * hf * blade_height * 0.10;
	}
}

void fragment() {
	vec3 col = mix(base_color, tip_color, v_height) * v_tint;
	// a little variation so a field does not read as one flat colour
	col *= 0.92 + 0.16 * v_height;
	ALBEDO = col;
	ROUGHNESS = roughness_value;
	SPECULAR = 0.18;
	BACKLIGHT = backlight_color * translucency * (0.4 + 0.6 * v_height);
}
