shader_type spatial;
// VIRTUAL WORLD - wind-blown vegetation (grass tufts, ferns, reeds).
// Used by MultiMeshInstance3D. Per-instance variation comes from INSTANCE_CUSTOM:
//   INSTANCE_CUSTOM.x = random phase
//   INSTANCE_CUSTOM.y = random height scale
//   INSTANCE_CUSTOM.z = random colour tint
//
// `sway` is the animations master switch: 0 freezes the wind completely for
// low-end devices without changing the look of the geometry.
render_mode cull_disabled, diffuse_burley, specular_disabled;

uniform vec3 base_color : source_color = vec3(0.129, 0.239, 0.106);
uniform vec3 tip_color : source_color = vec3(0.478, 0.529, 0.243);
uniform vec3 dry_color : source_color = vec3(0.612, 0.549, 0.290);

uniform float sway = 1.0;
uniform float wind_strength = 0.42;
uniform float wind_speed = 1.15;
uniform vec2 wind_dir = vec2(0.92, 0.39);
uniform float gust_scale = 0.045;
uniform float blade_height = 1.0;
uniform float translucency = 0.35;

varying float v_height_ratio;
varying float v_dry;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;

	float h = clamp(VERTEX.y / max(blade_height, 0.001), 0.0, 1.0);
	v_height_ratio = h;
	v_dry = INSTANCE_CUSTOM.z;

	if (sway > 0.001) {
		float phase = INSTANCE_CUSTOM.x * 6.2831;
		// Big slow gust wave rolling across the field.
		float gust = sin(dot(wp.xz, normalize(wind_dir)) * gust_scale * 6.2831
				- TIME * wind_speed * 0.55);
		gust = gust * 0.5 + 0.5;
		// Per-blade flutter on top of the gust.
		float flutter = sin(TIME * wind_speed * 2.1 + phase) * 0.35;
		float bend = (gust * 0.75 + flutter * 0.25) * wind_strength * sway;

		// Bend is quadratic in height: the root stays planted, the tip travels.
		float k = h * h;
		vec2 dir = normalize(wind_dir);
		VERTEX.x += dir.x * bend * k;
		VERTEX.z += dir.y * bend * k;
		VERTEX.y -= bend * k * 0.28 * h;
	}

	VERTEX.y *= INSTANCE_CUSTOM.y;
}

void fragment() {
	float h = clamp(v_height_ratio, 0.0, 1.0);
	vec3 col = mix(base_color, tip_color, h);
	col = mix(col, dry_color, v_dry * 0.55);

	ALBEDO = col;
	ROUGHNESS = 0.92;
	SPECULAR = 0.0;
	// Two-sided lighting so blades read correctly from behind.
	BACKLIGHT = col * translucency;
	AO = mix(0.55, 1.0, h);
	AO_LIGHT_AFFECT = 0.45;
	// Grass cards read badly at grazing angles, so tilt the shading normal
	// toward the viewer as the surface turns edge-on.
	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	NORMAL = normalize(mix(NORMAL, vec3(0.0, 0.0, 1.0), (1.0 - facing) * 0.65));
}
