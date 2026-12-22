shader_type spatial;
// VIRTUAL WORLD - water (rivers, lakes, ocean).
//
// Two UV modes, selected by the `world_uv` uniform:
//   world_uv = 0 -> UV comes from the ribbon (x across the stream, y downstream)
//   world_uv = 1 -> UV is derived from world XZ (ocean / lakes)
//
// Everything is procedural, so there are no texture assets to ship. The surface
// normal is generated from the gradient of a scrolling noise field, which gives
// real ripples that catch the sun instead of a flat mirror.
//
// Winding is disabled on purpose: water ribbons are viewed from both sides when
// the camera dips near the surface, and a thin plane costs nothing to draw twice.
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D depth_tex : hint_depth_texture;

uniform vec3 shallow_color : source_color = vec3(0.235, 0.451, 0.451);
uniform vec3 deep_color : source_color = vec3(0.035, 0.106, 0.169);
uniform vec3 foam_color : source_color = vec3(0.929, 0.953, 0.961);
uniform vec3 scatter_color : source_color = vec3(0.106, 0.322, 0.290);

uniform float transparency = 0.84;
uniform float clarity = 1.0;
uniform float depth_range = 16.0;

uniform float wave_scale = 0.55;
uniform float wave_strength = 1.0;
uniform float wave_speed = 0.55;
uniform float flow_speed = 1.6;

uniform float foam_amount = 1.0;
uniform float foam_distance = 2.2;

uniform float fresnel_power = 4.0;
uniform float roughness_min = 0.06;
uniform float roughness_max = 0.30;

uniform float world_uv = 0.0;
uniform float use_scene_depth = 1.0;
uniform float detail_amount = 1.0;
uniform float anim = 1.0;

// ------------------------------------------------------------------ noise
float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm3(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		v += a * vnoise(p);
		p *= 2.07;
		a *= 0.5;
	}
	return v;
}

// ------------------------------------------------------------------ vertex
void vertex() {
	// All water nodes sit at the origin with unrotated geometry, so model space
	// is world space here. Small vertical swell keeps the surface alive.
	if (wave_strength > 0.001 && anim > 0.001) {
		vec3 wp = VERTEX;
		float t = TIME * wave_speed * anim;
		float w = sin(wp.x * 0.42 + t) * 0.5 + sin(wp.z * 0.37 - t * 0.8) * 0.5;
		w += sin((wp.x + wp.z) * 1.13 + t * 1.6) * 0.22;
		VERTEX.y += w * 0.06 * wave_strength;
	}
}

// ------------------------------------------------------------------ fragment
void fragment() {
	vec3 wp = VERTEX;                       // view space in fragment
	vec3 wpos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;

	vec2 uvw = mix(UV * vec2(7.0, 1.0), wpos.xz * 0.085, world_uv);

	float t = TIME * anim;
	vec2 flow = vec2(0.0, -t * flow_speed);

	// Two counter-scrolling ripple layers -> gradient -> normal.
	vec2 p1 = uvw * wave_scale + flow;
	vec2 p2 = uvw * wave_scale * 2.37 - flow * 0.63 + vec2(17.3, 9.1);

	float e = 0.075;
	float n0 = fbm3(p1) + fbm3(p2) * 0.55;
	float nx = fbm3(p1 + vec2(e, 0.0)) + fbm3(p2 + vec2(e, 0.0)) * 0.55;
	float nz = fbm3(p1 + vec2(0.0, e)) + fbm3(p2 + vec2(0.0, e)) * 0.55;

	float amp = 9.0 * mix(0.35, 1.0, detail_amount) * mix(0.3, 1.0, wave_strength);
	vec3 n_world = normalize(vec3(-(nx - n0) * amp, 1.0, -(nz - n0) * amp));

	// ---- depth of the water column (for absorption + shoreline foam) ------
	float water_depth = depth_range;
	if (use_scene_depth > 0.5) {
		float raw = texture(depth_tex, SCREEN_UV).r;
		vec3 ndc = vec3(SCREEN_UV, raw) * 2.0 - 1.0;
		vec4 vpos = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
		vpos.xyz /= vpos.w;
		float scene_depth = -vpos.z;
		float surface_depth = -VERTEX.z;
		water_depth = clamp(scene_depth - surface_depth, 0.0, depth_range * 4.0);
	}

	float depth_f = clamp(water_depth / max(depth_range / max(clarity, 0.05), 0.001), 0.0, 1.0);
	depth_f = pow(depth_f, 0.62);

	// ---- colour -----------------------------------------------------------
	vec3 col = mix(shallow_color, deep_color, depth_f);
	// Light scattered by suspended sediment / algae.
	col = mix(col, scatter_color, (1.0 - depth_f) * 0.22);

	// ---- fresnel ----------------------------------------------------------
	vec3 view_dir = normalize(-wp);
	float ndv = clamp(dot(n_world, (INV_VIEW_MATRIX * vec4(view_dir, 0.0)).xyz), 0.0, 1.0);
	float fres = pow(1.0 - ndv, fresnel_power);

	// ---- alpha ------------------------------------------------------------
	float alpha = mix(0.40, transparency, depth_f);
	if (use_scene_depth < 0.5) {
		alpha = transparency;
	}
	alpha = clamp(mix(alpha, 1.0, fres * 0.85), 0.02, 1.0);

	// ---- shoreline / rapid foam ------------------------------------------
	float shore = 1.0 - smoothstep(0.0, foam_distance, water_depth);
	float fn = fbm3(uvw * 3.4 + vec2(0.0, -t * 0.85));
	float fn2 = fbm3(uvw * 8.1 - vec2(t * 0.4, t * 0.55));
	float foam = smoothstep(0.34, 0.80, shore * 1.15 + fn * 0.55 + fn2 * 0.25);
	foam *= foam_amount;
	// Streaks that travel downstream, like a current breaking over stones.
	float streak = smoothstep(0.62, 0.92, fn2) * (1.0 - depth_f) * 0.5 * foam_amount;
	foam = clamp(foam + streak, 0.0, 1.0);

	col = mix(col, foam_color, foam);
	alpha = max(alpha, foam * 0.92);

	// ---- outputs ----------------------------------------------------------
	ALBEDO = col;
	ALPHA = alpha;
	NORMAL = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz);
	ROUGHNESS = mix(roughness_min, roughness_max, 1.0 - fres);
	METALLIC = 0.0;
	SPECULAR = 0.62;
	// Water is not affected by screen-space AO; it is a flat liquid surface.
	AO = 1.0;
	AO_LIGHT_AFFECT = 0.0;
	// Slight self-illumination in the shallows keeps rivers readable at night.
	EMISSION = scatter_color * (1.0 - depth_f) * 0.06;
}
