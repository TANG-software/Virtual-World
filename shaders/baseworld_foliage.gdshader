// Foliage for World E: grass, herbs, flowers, shrubs, reeds, tree canopies and trunks.
// Owner: agent-world-base.
//
// Every plant mesh bakes its own colour ramp into vertex colours (dark at the base,
// sunlit at the tip), so this one shader draws the entire flora. Per-instance custom
// data adds variation on top:
//
//   INSTANCE_CUSTOM.x = wind phase (0..1)
//   INSTANCE_CUSTOM.y = size multiplier (used by the scatterer, not read here)
//   INSTANCE_CUSTOM.z = colour tint (0..1)
//   INSTANCE_CUSTOM.w = species hint (0..1), 1.0 makes the plant stiffer
//
// Wind bends the plant by height, so trunks stay planted while canopies sway, and the
// whole thing collapses to a static pose when animations are switched off.
shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform vec3 base_color : source_color = vec3(0.129, 0.243, 0.102);
uniform vec3 tip_color : source_color = vec3(0.396, 0.529, 0.216);
uniform vec3 backlight_color : source_color = vec3(0.549, 0.678, 0.318);

uniform bool use_vertex_color = true;
uniform float wind_strength : hint_range(0.0, 2.0) = 0.28;
uniform float wind_speed : hint_range(0.0, 4.0) = 1.1;
uniform float wind_frequency : hint_range(0.01, 1.0) = 0.16;
uniform float blade_height : hint_range(0.1, 20.0) = 0.9;
uniform float sway_falloff : hint_range(0.5, 4.0) = 1.6;
uniform float sway_scale : hint_range(0.0, 1.5) = 0.55;
uniform float flutter : hint_range(0.0, 1.0) = 0.3;
uniform float roughness_value : hint_range(0.0, 1.0) = 0.85;
uniform float translucency : hint_range(0.0, 2.0) = 0.55;
uniform float tint_amount : hint_range(0.0, 1.0) = 0.30;
uniform bool animated = true;

varying float v_height;
varying vec3 v_colour;

void vertex() {
	v_height = clamp(VERTEX.y / blade_height, 0.0, 1.0);

	float phase = INSTANCE_CUSTOM.x * 6.28318;
	float tint = 0.85 + INSTANCE_CUSTOM.z * tint_amount * 1.6;
	vec3 base = use_vertex_color ? COLOR.rgb : mix(base_color, tip_color, v_height);
	v_colour = base * tint;

	if (animated) {
		vec3 origin = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
		float t = TIME * wind_speed;
		// a slow travelling gust, then a faster flutter on the leaves
		float gust = sin(t * 0.55 + origin.x * wind_frequency + origin.z * wind_frequency * 0.7);
		float gust2 = sin(t * 0.31 + origin.z * wind_frequency * 1.7 - origin.x * 0.05);
		float flut = sin(t * 2.4 + phase + origin.z * 0.35 + VERTEX.y * 1.7);
		float bend = (gust * 0.62 + gust2 * 0.18 + flut * flutter) * wind_strength;
		// stiffness: trunks barely move, leaf mass moves a lot
		float stiffness = mix(1.0, 0.45, INSTANCE_CUSTOM.w);
		float hf = pow(v_height, sway_falloff) * stiffness;
		VERTEX.x += bend * hf * blade_height * sway_scale;
		VERTEX.z += bend * hf * blade_height * sway_scale * 0.42;
		// keep the plant from stretching when it bends
		VERTEX.y -= abs(bend) * hf * blade_height * 0.09;
	}
}

void fragment() {
	// The mesh is double sided (cull_disabled). Face the normal towards the viewer so
	// the underside of a canopy is lit by the sky instead of rendering as a black mass.
	// (Uses only documented built-ins: NORMAL and VIEW are both view space.)
	if (dot(NORMAL, VIEW) < 0.0) {
		NORMAL = -NORMAL;
	}
	vec3 col = v_colour;
	// a touch of extra light on the sunward tips keeps a field from reading as flat
	col *= 0.94 + 0.12 * v_height;
	ALBEDO = col;
	ROUGHNESS = roughness_value;
	SPECULAR = 0.18;
	BACKLIGHT = backlight_color * translucency * (0.35 + 0.65 * v_height);
}
