class_name TerrainParams
extends RefCounted
## Plain data object describing how the world should look.
## Created by TerrainWorld from GameSettings and handed (read-only) to the
## generator instances that run on worker threads.

## Size of one terrain chunk in metres.
const CHUNK_SIZE := 128.0
## Height at which the ocean / rivers sit.
const SEA_LEVEL := 6.0

var world_seed: int = 20241222
## Vertices per chunk edge (33 low .. 81 ultra). Higher = smoother terrain.
var resolution: int = 65
## Vertical scale of mountain ranges.
var mountain_height: float = 250.0
## Terrace step (metres) used for plateau / mesa tops.
var plateau_step: float = 15.0
## Base half-width of the river channels in noise space.
var river_width: float = 0.055
## Multiplier on scattered props (trees, rocks).
var tree_density: float = 1.0


func spacing() -> float:
	return CHUNK_SIZE / float(maxi(resolution - 1, 1))


func duplicate_params() -> TerrainParams:
	var p := TerrainParams.new()
	p.world_seed = world_seed
	p.resolution = resolution
	p.mountain_height = mountain_height
	p.plateau_step = plateau_step
	p.river_width = river_width
	p.tree_density = tree_density
	return p
