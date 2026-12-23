# World E — "Base Terrain"

A fifth, fully independent world. Entry scene `scenes/baseworld_world.tscn`, everything
under `scripts/baseworld/` and `shaders/baseworld_*`, every class prefixed
`BaseWorld*`. Nothing from Worlds A–D was modified, moved or deleted.

```bash
godot --path . scenes/baseworld_world.tscn
godot --headless --path . --script tools/baseworld_test.gd
```

## What it is

A 1536 m land mass with three clearly separated regions — **mountains**, **terraced
plateaus** and **plains** — drained by 6–7 rivers, surrounded by sea, under a sky with a
full day/night cycle and fog that hugs the ground and thins as you climb. Everything is
generated from a seed at runtime: no textures, no models, no imported assets.

## How the ground is built

`scripts/baseworld/baseworld_terrain_data.gd` produces a 769 × 769 height grid (2 m
spacing, sea level 0, peaks ~313 m). Layers, low frequency first:

| Layer | Source | What it makes |
|---|---|---|
| Continental swell | fbm 0.00075 | where land and sea are |
| Mountain belt mask | fbm 0.00075, `smoothstep(0.10, 0.42)` | narrow belts where ranges exist |
| Ridged crests | `1 - |fbm 0.00125|` raised to 1.35, plus a fine ridged layer | crests with valleys between them |
| Plateau mask + terrace | fbm 0.00095, quantised into 3 treads | flat mesa tops with steep risers |
| Plains | fbm 0.0038, amplitude 2.8 m | the lowland the rivers run through |
| Detail / micro | fbm 0.013 and 0.06 | the small shapes that read as ground |
| Coast falloff | radial, noise warped | the land mass sinks under the sea at the border |

Then a **slope relaxation pass** (4 iterations, max 2.15 m per 2 m cell ≈ 47°) caps the
gradient. Raw noise produces needles and vertical sheets; real ground holds a talus
angle. This is the single change that turns the height field from "spiky" into "ridges".

**Ponds** are found in hollows: a candidate has to sit on flat ground (slope < 0.10),
be surrounded by ground at least 1.6 m higher, and be clear of the rivers, the sea and
the other ponds. The bowl is scooped with a Gaussian, the floor is flattened, and the
water surface is taken from the bed that actually exists rather than from a prediction,
so the surface can never cut into the bank.

**Rivers** are traced on a two-pass box-blurred copy of the field so they follow valleys
instead of noise, with momentum so they meander, a visited set so they cannot double
back, a minimum separation of 34 m so two channels never flood a shared basin, and a
minimum length. Each channel is carved with a Gaussian valley (wider and deeper
downstream), the water surface is smoothed along the length, and the bed is forced below
it. Rivers end in the sea, or in a pond when they die inland.

**Collision** is one `HeightMapShape3D` scaled by the sample spacing — constant time
queries, ~2.4 MB, no trimesh cooking. `tools/baseworld_test.gd` raycasts against it and
asserts it matches the mesh (0.00 m over 6 probes across mountains, plains and coast).

## The forest

The owner's reference is a dense northern forest: spruce and fir with birch mixed in,
a closed canopy overhead, ferns and moss underneath, a river with pale cobble bars, and
haze between the trunks. Everything below exists to hit that.

**13 species, all generated from triangles** (`baseworld_flora_meshes.gd`), with baked
vertex colour ramps — no textures, no imported models:

| Species | Tris (near / far) | Where it grows |
|---|---|---|
| conifer | 103 / 28 | the forest core and the higher ground: branches start a third of the way up, so the trunk is bare at eye level |
| birch | 216 / 38 | forest and forest edge, pale banded trunks |
| broadleaf | 286 / 38 | low, warm ground and the river banks |
| fern | 262 / 48 | the understory, anywhere the canopy is closed |
| sapling | 90 | the gap between ferns and canopy |
| fallen log | 104 | mossy, lying across the floor |
| shrub | 216 / 40 | the meadow / forest band, half in bloom |
| grass clump | 65 | open ground, plus the ring that follows the player |
| flower | 74 | meadows only |
| herb | 102 | clearings and forest edges |
| reed | 97 | the wet margin |
| pebble | 24 | the cobble bars along the water |
| boulder | 42 | steep ground and altitude |

Two details that matter more than the polycount:

* **Two sided lighting.** The foliage shader flips the normal towards the viewer, so the
  underside of a canopy is lit by the sky instead of rendering as a black ceiling.
* **Bare trunks.** Conifer branches start at 34 % of the tree height. Before that fix the
  lowest whorl sat at eye level and the forest was an unreadable wall of dark green.

The ground agrees with the trees: the height field's canopy noise is stamped into the
terrain mesh (vertex colour G) and the terrain shader paints leaf litter, moss and a
darker floor exactly where the trunks are, plus pale gravel on the river bars.

## Draw distance and streaming

The owner's rule: **about 100 m, nothing past it.** It is enforced in five places at
once, so the edge is never visible:

| Where | What it does |
|---|---|
| `BaseWorldSettings.render_distance()` | 60 / 80 / 100 / 130 by preset, overridable 40–240 m |
| player camera | `far = draw distance + 30 m` |
| terrain chunks | `visibility_range_end = draw distance + 64 m` |
| every plant | `visibility_range_end = min(species range, draw distance)` |
| fog | `density = 0.85 / draw distance`, so the world is 60 % haze exactly where it stops |

Past the detailed chunks a single **18 k triangle far mesh** of the whole world takes
over, so a hilltop still shows a mountain silhouette instead of a void.

**Vegetation streams.** Only the 3×3 chunks around the player exist at any moment: walk
into a new chunk and one new chunk is scattered (about 30 ms, once every 14 s of
walking) while the chunk behind is freed. The other 135 chunks of the world are never
built. Each tree also has two levels of detail — detailed inside 45 m, a third of the
triangles beyond it.

Measured at the High preset, standing in forest: **9 chunks, 10 300 plants, 1.93 M
triangles**, all of it inside 100 m. On a phone the Medium preset roughly halves the
density and drops volumetric fog.

## Rendering

| Piece | File | Notes |
|---|---|---|
| Terrain | `shaders/baseworld_terrain.gdshader` | slope + altitude + river-wetness splat of grass / dry grass / rock / sand / snow, world-space bump that fades with distance, slope-aware roughness |
| Water | `shaders/baseworld_water.gdshader` | one shader for sea, river ribbons and ponds: swell, two scrolling noise normal layers, scene-depth colour ramp, shoreline foam, fresnel, optional refraction |
| Sky | `shaders/baseworld_sky.gdshader` | gradient, sun disc, drifting fbm clouds, stars |
| Foliage | `shaders/baseworld_foliage.gdshader` | instanced grass and canopies, wind in the vertex shader, per-instance phase and tint from `INSTANCE_COLOR` |

Meshes are 128 m chunks (144 of them), so frustum and distance culling do the work.
Vegetation is `MultiMesh`, one pair of meshes per chunk, with `visibility_range` so grass
only exists within 140 m.

**Fog** is two layers, both driven by the quality preset:

* depth fog with `fog_height` / `fog_height_density` (exponential — 0.02 means "about a
  fifth as thick 80 m up"). Works on every renderer, this is what phones get.
* volumetric fog plus a `FogVolume` whose `FogMaterial.height_falloff` makes the density
  fall off with height. Forward+ only. This is the layer that catches the sun.

## Boot order

`BaseWorldRoot._ready()` builds every child in code (the scene file is a single node):

1. `BaseWorldTerrainData.generate()` on a `WorkerThreadPool` task (~1–2 s)
2. `BaseWorldTerrain.build_async()` — 144 chunk meshes, two per frame
3. `BaseWorldWater.build()` — sea plane, river ribbons, ponds
4. `BaseWorldVegetation.build_async()` — grass, conifers, boulders, yielding every 6 chunks
5. player dropped at a flat, dry spawn point; loading screen goes away

`world_ready` fires at the end. Extend the world from there:

```gdscript
var game := get_node("/root/BaseWorld")     # or your own reference
await game.world_ready
game.terrain.height_at(x, z)                # bilinear metres
game.terrain.normal_at(x, z)                # Vector3
game.terrain.slope_at(x, z)                 # 0 flat .. 1 vertical
game.water.surface_height_at(x, z)          # sea / river surface, -INF on dry land
game.sky.set_time_of_day(19.5)
game.hud.toast("message")
game.data                                   # height grid, rivers, wetness, seed
```

## Settings (no autoload)

`scripts/baseworld/baseworld_settings.gd` is a **static class**, so it needs no
`project.godot` entry and cannot collide with `GameSettings` (World A) or
`VistaSettings` (World D). It owns `user://baseworld_settings.cfg`.

```gdscript
BaseWorldSettings.quality                          # Quality.LOW .. ULTRA
BaseWorldSettings.animations_enabled
BaseWorldSettings.preset_value("grass_density", 0.0)
BaseWorldSettings.add_listener(self)               # then implement:
func on_baseworld_settings(kind: String) -> void:  # "quality" | "animations" | "touch" | "options"
```

| | Low | Medium | High | Ultra |
|---|---|---|---|---|
| MSAA | off | 2× | 4× | 4× |
| render scale | 0.70 | 0.85 | 1.0 | 1.0 |
| shadows | 2048, 80 m | 2048, 140 m | 4096, 220 m | 8192, 320 m |
| SSAO / SSIL | – | – | SSAO | SSAO + SSIL |
| volumetric fog | – | – | yes | yes |
| terrain chunk resolution | 24 | 32 | 48 | 64 |
| grass density | 0 | 0.35 | 0.8 | 1.0 |

The settings panel (Esc / II button) exposes quality, **animations on/off**, **on-screen
controls on/off**, render scale, look sensitivity, FOV, day length, time of day, FPS
readout, new world (new seed) and reset. Every animation in this world checks
`BaseWorldSettings.animations_enabled`.

## Mobile

* `BaseWorldSettings.is_low_feature_renderer()` turns off volumetric fog, SSAO, SSIL and
  refraction on the Mobile / Compatibility renderer; the height fog carries the look.
* On-screen joystick (floating, appears where the thumb lands), look area on the right
  half, and JUMP / RUN / FLY / MENU buttons — drawn in code, sized from the screen,
  inside the display safe area.
* The touch layer handles raw `InputEventScreenTouch` / `InputEventScreenDrag` **and**
  mouse events, so it works on a phone and can be tested on desktop without changing
  `project.godot`'s input emulation settings.
* First launch on a phone starts at Medium.

## Tools

```bash
godot --headless --path . --script tools/baseworld_check_scripts.gd   # every script compiles
godot --headless --path . --script tools/baseworld_test.gd            # boots, checks collision/spawn/ponds/flora
godot --headless --path . --script tools/baseworld_preview.gd -- 777  # top-down hillshaded PNG of a seed
godot --headless --path . --script tools/baseworld_export.gd -- 777   # height field + rivers to disk
godot --headless --path . --script tools/baseworld_flora_report.gd    # triangles per plant species
godot --headless --path . --script tools/baseworld_test.gd            # also checks the draw distance, streaming and triangle budget
godot --headless --path . --script tools/baseworld_export_meshes.gd   # plant meshes to OBJ for inspection
```

`tools/baseworld_check_scripts.gd` walks the whole project, so it also proves that adding
World E did not break Worlds A–D.

## Honest caveats

* Everything here was validated **headless**: the world boots, the collider matches the
  mesh to 0.00 m, the player lands and stands, quality presets switch, and all 61
  scripts in the repository compile. The shaders have **not been seen on a GPU** in this
  environment — no Vulkan or GL driver is available — so their first real look is on your
  machine.
* The terrain reads as "one land mass with mountain belts" rather than a planet. Scaling
  the world up means changing `WORLD_SIZE` / `HM_RES` in `baseworld_terrain_data.gd` and
  the chunk count follows automatically.
* Vegetation scattering is the slowest part of the load (about 2 s of the 4.5 s at
  High). It is spread across frames and the progress bar follows it; density is the
  first thing to cut for a weak phone.
* The chunk grass uses a 130 m visibility range; the near field is covered by the
  player-following ring described above. Flowers, herbs and reeds are chunk instanced
  with tighter ranges (95-170 m).

## Where the next layer goes

Interaction (raycast from `player.camera`), traversal (climb, glide, boats on the sea,
roads along the rivers), wildlife, weather (rain, snow above the snow line, storms that
thicken the fog), sound (wind by altitude, water by the river), persistence (seed +
player transform), content (ruins on the plateaus, bridges over the rivers, a village in
the plains).
