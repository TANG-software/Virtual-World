shader_type spatial;
// VIRTUAL WORLD - wildflowers.
//
// A flower mesh mixes three kinds of surface in one draw call, so a whole meadow
// of mixed species costs a single MultiMesh:
//
//   COLOR.a = 1.00  petal   -> takes the per-instance colour (INSTANCE_CUSTOM.rgb)
//   COLOR.a = 0.35  centre  -> warm disc at the middle of the bloom
//   COLOR.a = 0.00  stem / leaf -> the vertex colour baked by the mesh builder
//
// The per-instance colour is how one flower mesh becomes daisies, poppies,
// buttercups, cornflowers and lupines without a second mesh or a texture.
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform float sway = 1.0;
uniform vec2 wind_dir = vec2(0.92, 0.39);
uniform float wind_strength = 0.45;
uniform float wind_speed = 1.10;
uniform float gust_scale = 0.060;
// Flower heads nod further than their stems, so this is larger than foliage.
uniform float bend_amount = 0.55;
uniform float translucency = 0.55;

uniform vec3 centre_color : source_color = vec3(0.98, 0.80, 0.22);
uniform vec3 shade_tint : source_color = vec3(0.80, 0.86, 0.76);

varying float v_h;
varying float v_flag;
varying vec3 v_petal;
varying vec3 v_base;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;

	float h = clamp(UV.y, 0.0, 1.0);
	v_h = h;
	v_flag = COLOR.a;
	v_base = COLOR.rgb;
	// INSTANCE_CUSTOM is a vertex-stage input only, so hand it to the fragment.
	v_petal = INSTANCE_CUSTOM.rgb;

	if (sway > 0.001) {
		float phase = INSTANCE_CUSTOM.w * 6.2831;
		float gust = sin(dot(wp.xz, normalize(wind_dir)) * gust_scale * 6.2831
				- TIME * wind_speed * 0.6);
		gust = gust * 0.5 + 0.5;
		float flutter = sin(TIME * wind_speed * 3.1 + phase) * 0.45;
		float bend = (gust * 0.60 + flutter * 0.40) * wind_strength * sway * bend_amount;
		float k = h * h;
		vec2 d = normalize(wind_dir);
		VERTEX.x += d.x * bend * k;
		VERTEX.z += d.y * bend * k;
		VERTEX.y -= bend * k * 0.25 * h;
	}
}

void fragment() {
	vec3 col = v_base;
	if (v_flag > 0.70) {
		// Petal: full per-instance colour, slightly brightened toward the tip.
		col = v_petal * mix(0.88, 1.10, v_h);
	} else if (v_flag > 0.15) {
		// Centre disc.
		col = centre_color;
	}

	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);

	ALBEDO = col;
	ROUGHNESS = 0.72;
	SPECULAR = 0.22;
	METALLIC = 0.0;
	BACKLIGHT = col * translucency * shade_tint;
	AO = mix(0.55, 1.0, v_h);
	AO_LIGHT_AFFECT = 0.35;
	NORMAL = normalize(mix(NORMAL, vec3(0.0, 0.0, 1.0), (1.0 - facing) * 0.60));
}
