shader_type spatial;
// VIRTUAL WORLD - flora foliage (trees, shrubs, ferns, herbs, grass, reeds).
//
// The mesh builders bake the normalised height of every vertex into UV.y, so a
// single shader can bend a 12 m oak and a 20 cm herb correctly: the root stays
// planted and the tip travels, with the bend growing quadratically with height.
//
// Instance data:
//   COLOR              vertex colour * MultiMesh instance tint (Godot does this)
//   INSTANCE_CUSTOM.x  per-instance wind phase, so a field never moves in lockstep
//   INSTANCE_CUSTOM.y  unused by this shader (species variation)
//
// Double sided on purpose: leaves are cards and must be visible from behind, and
// it also removes any dependence on triangle winding between renderers.
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform float sway = 1.0;
uniform vec2 wind_dir = vec2(0.92, 0.39);
uniform float wind_strength = 0.45;
uniform float wind_speed = 1.10;
uniform float gust_scale = 0.030;
// How far this species travels at the tip. Trees barely move, grass whips.
uniform float bend_amount = 0.35;
// Light scattering through thin leaves - this is what stops foliage looking
// like painted plastic when the sun is behind it.
uniform float translucency = 0.45;
uniform float roughness = 0.86;
// Lily pads sit on water and must not sway.
uniform float water_flat = 0.0;
// Slight tint applied to the underside of every leaf.
uniform vec3 shade_tint : source_color = vec3(0.72, 0.80, 0.70);

varying float v_h;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;

	float h = clamp(UV.y, 0.0, 1.0);
	v_h = h;

	if (sway > 0.001 && water_flat < 0.5) {
		float phase = INSTANCE_CUSTOM.x * 6.2831;

		// Slow gust wave rolling across the landscape.
		float gust = sin(dot(wp.xz, normalize(wind_dir)) * gust_scale * 6.2831
				- TIME * wind_speed * 0.5);
		gust = gust * 0.5 + 0.5;

		// Per-plant flutter on top of the gust.
		float flutter = sin(TIME * wind_speed * 2.4 + phase) * 0.4;

		float bend = (gust * 0.70 + flutter * 0.30) * wind_strength * sway * bend_amount;
		float k = h * h;

		vec2 d = normalize(wind_dir);
		VERTEX.x += d.x * bend * k;
		VERTEX.z += d.y * bend * k;
		VERTEX.y -= bend * k * 0.30 * h;
	}

}

void fragment() {
	vec3 col = COLOR.rgb;

	// Ambient occlusion baked from height: the inside of a canopy is darker.
	float ao = mix(0.45, 1.0, v_h);

	ALBEDO = col;
	ROUGHNESS = roughness;
	SPECULAR = 0.12;
	METALLIC = 0.0;
	BACKLIGHT = col * translucency * shade_tint;
	AO = ao;
	AO_LIGHT_AFFECT = 0.40;

	// Flat cards shade badly when seen edge-on. Tilting the normal toward the
	// viewer as the surface turns away keeps foliage from going black.
	// (VIEW is only available in the fragment stage, so this lives here.)
	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	NORMAL = normalize(mix(NORMAL, vec3(0.0, 0.0, 1.0), (1.0 - facing) * 0.55));
}
