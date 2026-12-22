shader_type spatial;
// diffuse_lambert_wrap, not burley: a plant is thin, and half of every leaf
// faces away from the sun. Wrapped diffuse is what stops foliage reading as a
// black silhouette — especially on the Compatibility (WebGL2) renderer, where
// ambient light is much weaker than on Forward+.
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_lambert_wrap, specular_schlick_ggx;

// Foliage: trees, shrubs, herbs, flowers and grass all share this.
//
// COLOR.a is the "sway weight" the MeshBuilder writes per vertex — 0 at the
// base of a plant, 1 at the tip — so trunks stay planted and crowns move.
//
// Per-plant variation (tint and sway phase) is derived from the plant's world
// position rather than from MultiMesh instance data. Instance custom data
// shares a buffer with the vertex colour attribute, and enabling it wipes the
// mesh's own colours to black on the Compatibility renderer. Hashing the world
// position costs one sin() and gives every plant its own tint for free.
//
// COLOR is also handed to the fragment stage through an explicit varying:
// reading COLOR directly in `fragment()` is not reliable on every renderer.

uniform float wind_strength = 0.55;
uniform float wind_speed = 1.5;
uniform vec3 wind_dir = vec3(0.82, 0.0, 0.57);
uniform float sway_scale = 1.0;
uniform float animated = 1.0;
uniform float shadow_strength = 1.0;
uniform float translucency = 0.35;

// 0 = keep the real normal (trees). ~0.85 = bend it toward the sky (grass):
// a flat blade lit by its true normal is a dark edge, lit like the ground it
// stands on it reads as a green field.
uniform float normal_up = 0.0;

// Ambient floor so no plant can ever go fully black.
uniform float ambient_floor = 0.07;

varying vec3 wpos;
varying float vsway;
varying vec3 vcol;
varying vec3 vtint;

void vertex() {
	vsway = COLOR.a;
	vcol = COLOR.rgb;

	vec3 origin = MODEL_MATRIX[3].xyz;
	float h1 = fract(sin(dot(origin.xz, vec2(127.1, 311.7))) * 43758.5453);
	float h2 = fract(sin(dot(origin.zx, vec2(269.5, 183.3))) * 43758.5453);
	float phase = h1 * 6.2831 + origin.x * 0.05 + origin.z * 0.05;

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

	if (normal_up > 0.001) {
		NORMAL = normalize(mix(NORMAL, vec3(0.0, 1.0, 0.0), normal_up));
	}

	vec3 tint = mix(vec3(0.86, 0.97, 0.80), vec3(1.10, 1.04, 0.84), h2);
	tint *= 0.88 + h1 * 0.24;
	vtint = tint;

	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	// Fake ambient occlusion toward the base of the plant.
	float ao = mix(0.55, 1.0, vsway);

	ALBEDO = vcol * vtint * ao;
	ROUGHNESS = 0.88;
	SPECULAR = 0.22;
	METALLIC = 0.0;

	// A little light bleeding through leaves when the sun is behind them.
	// BACKLIGHT is a Forward+ feature; EMISSION gives the same read everywhere
	// and doubles as the ambient floor.
	EMISSION = ALBEDO * (ambient_floor + translucency * 0.10);
}
