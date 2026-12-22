shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

// Foliage: trees, bushes and grass share this.
//
// COLOR.a is the "sway weight" the HighlandMeshBuilder writes per vertex — 0 at the
// base of a plant, 1 at the tip — so trunks stay planted and crowns move.
// INSTANCE_CUSTOM (set per MultiMesh instance) adds per-plant variation:
//   x = tint variation   y = brightness   z = sway phase
// When HighlandConfig.animations is off, `animated` is 0 and every plant freezes.

uniform float wind_strength = 0.55;
uniform float wind_speed = 1.5;
uniform vec3 wind_dir = vec3(0.82, 0.0, 0.57);
uniform float sway_scale = 1.0;
uniform float animated = 1.0;
uniform float shadow_strength = 1.0;
uniform float translucency = 0.35;

varying vec3 wpos;
varying vec4 vcustom;
varying float vsway;

void vertex() {
	vcustom = INSTANCE_CUSTOM;
	vsway = COLOR.a;

	vec3 origin = MODEL_MATRIX[3].xyz;
	float phase = origin.x * 0.07 + origin.z * 0.07 + INSTANCE_CUSTOM.z * 6.2831;
	float t = TIME * wind_speed * animated;

	// Two frequencies: a slow bend plus a faster flutter, so it never looks
	// like a single sine wave.
	float bend = sin(t + phase) * 0.65 + sin(t * 1.83 + phase * 1.7) * 0.35;
	// A gust front travelling across the world.
	float gust = sin((origin.x + origin.z) * 0.0055 + t * 0.32) * 0.5 + 0.5;

	vec3 offset = wind_dir * bend * vsway * wind_strength * sway_scale * (0.35 + gust);

	// Offset is authored in world space; VERTEX is local. Undo the instance
	// rotation and scale so a tree on a hillside sways with the same wind.
	VERTEX += inverse(mat3(MODEL_MATRIX)) * offset;

	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	// Per-instance colour variation keeps a forest from looking cloned.
	vec3 tint = mix(vec3(0.86, 0.97, 0.80), vec3(1.10, 1.04, 0.84), vcustom.x);
	tint *= 0.88 + vcustom.y * 0.24;

	// Fake ambient occlusion toward the base of the plant.
	float ao = mix(0.55, 1.0, vsway);

	ALBEDO = COLOR.rgb * tint * ao;
	ROUGHNESS = 0.88;
	SPECULAR = 0.22;
	METALLIC = 0.0;

	// A little light bleeding through leaves when the sun is behind them.
	BACKLIGHT = ALBEDO * translucency * shadow_strength;
}
