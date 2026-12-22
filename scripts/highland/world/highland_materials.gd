class_name HighlandWorldMaterials
extends RefCounted
## Builds every shared material in the world from code — no imported assets.
##
## OWNER: pillar 1 (World / Terrain), shared with pillar 2 for the noise textures.
##
## Textures are NoiseTexture2D, which the engine generates at load time. That
## keeps the repository text-only (good for four agents merging) and lets the
## quality tier pick a different resolution instead of shipping a 4K JPEG.


static func make_noise_texture(
	freq: float,
	octaves: int,
	noise_seed: int,
	size: int,
	as_normal: bool = false
) -> NoiseTexture2D:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.seed = noise_seed
	noise.frequency = freq
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = octaves
	noise.fractal_gain = 0.5
	noise.fractal_lacunarity = 2.0

	var tex := NoiseTexture2D.new()
	tex.width = size
	tex.height = size
	tex.seamless = true
	tex.seamless_blend_skirt = 0.15
	tex.generate_mipmaps = true
	tex.as_normal_map = as_normal
	tex.bump_strength = 4.0
	tex.noise = noise
	return tex


## The terrain surface: macro colour variation + a detail normal + snow/rock
## blending driven entirely by the vertex colours the chunk builder writes.
static func terrain(size: int) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/highland_terrain.gdshader")
	mat.set_shader_parameter("macro_tex", make_noise_texture(0.006, 3, 9001, size))
	mat.set_shader_parameter("detail_tex", make_noise_texture(0.055, 4, 9002, size))
	mat.set_shader_parameter("detail_normal", make_noise_texture(0.09, 3, 9003, size, true))
	return mat


static func water(size: int) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/highland_water.gdshader")
	mat.set_shader_parameter("chop_tex", make_noise_texture(0.03, 3, 9101, size))
	mat.set_shader_parameter("foam_tex", make_noise_texture(0.12, 2, 9102, size))
	return mat


static func foliage() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/highland_foliage.gdshader")
	return mat
