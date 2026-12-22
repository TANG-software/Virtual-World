# World C — "Terraces"

Third complete world implementation in this repository, alongside World A
(`scenes/main.tscn`) and World B (`scenes/pillar_world.tscn`). It lives entirely
in `scripts/terraces/` and `shaders/terraced_*.gdshader` and shares nothing with
the other two, so the three can be worked on in parallel.

```bash
godot --path . scenes/terraced_world.tscn
godot --headless --path . --script res://tools/terraced_diagnose.gd
```

## What it is

A streamed 3200 m × 3200 m landscape of **mountain ranges, terraced plateaus and
rolling plains**, cut by **rivers and lakes**, under **ground-to-sky fog** with a
slow day cycle. Everything — terrain, water, vegetation, rocks, sky, fog, the
player capsule — is generated in code. There are no imported meshes or textures
and no image assets.

## Layout

```
scenes/terraced_world.tscn          one Node3D + script; everything else is code
scripts/terraces/
  terraced_settings.gd              class TS  — static options, 4 presets, persistence
  terraced_world.gd                 entry point: builds world, player, UI; game flow
  terraced_field.gd                 analytic height + river/lake carve field
  terraced_terrain.gd               chunk streaming, LOD, colliders, vertex colours
  terraced_water.gd                 river ribbons, lake discs, pond discs
  terraced_scatter.gd               per-chunk grass, flowers, herbs, shrubs,
                                    conifers, broadleaf trees, boulders
  terraced_atmosphere.gd            sky, sun, moon, three-layer fog, clouds, day cycle
  terraced_player.gd                movement, swimming, spring-arm camera
  terraced_ambience.gd              procedural wind + water audio (no files)
  ui/terraced_touch.gd              on-screen stick, look drag, jump/sprint/menu
  ui/terraced_settings_menu.gd      the settings panel
  ui/terraced_menu.gd               title screen + generation progress
  ui/terraced_hud.gd                FPS, biome/position/clock readout, menu button
shaders/terraced_*.gdshader         terrain, water, grass, foliage, rock, clouds
tools/terraced_diagnose.gd          headless stats + top-down preview PNG
```

## Settings (World C only)

`TS` is a **static class, not an autoload**, so World C needs no entry in
`project.godot`. Options persist to `user://terraced_world.cfg` and listeners are
notified through `TS.add_listener(callable)` instead of a signal.

| Option | Effect |
| --- | --- |
| Quality | Low / Medium / High / Ultra — drives view distance, shadows, LOD bias, all vegetation densities, volumetric fog, SSAO/SSIL/SDFGI, MSAA, cloud deck |
| Fog density | 0 – 2.5× on top of the preset |
| Animations | one switch for wind, water, cloud drift and the day cycle |
| Touch controls | show/hide the whole on-screen control layer |
| Camera | third / first person |
| Ambient sound | wind and water ambience on/off |
| Look sensitivity, invert Y, day cycle speed, master volume, FPS overlay | |

Phones default to **Medium** on first run. On the Mobile renderer volumetric fog,
SSIL and SDFGI are skipped automatically.

## How the world is built

```
TerracedField ──► TerracedTerrain (streamed chunks + colliders)
      │             └──► TerracedScatter (grass, trees, boulders per chunk)
      ├──────────► TerracedWater (river ribbons, lake discs)
      └──────────► TerracedAtmosphere (sky, sun, fog, clouds, day cycle)
```

**`terraced_field.gd`** is the single source of truth for the land. `get_height(x, z)`
blends, in order: plains (low fbm + broad undulation + rolling hills + faint
dendritic drainage lines), mountain ranges (ridged multifractal inside a massif
mask, with a directional bias and a rim ring that closes the horizon with peaks),
terraced plateaus (almost the whole height step happens in the last third of a
step, giving flat tops and near-vertical cliffs), then water carving. Rivers are
traced downhill from high sources and rasterised into a 640 × 640 carve field
(5 m cells), so a vertex query is one bilinear fetch.

**`terraced_terrain.gd`** splits the world into 250 m chunks with 64 / 32 / 16 / 8
quads per edge and rebuilds a chunk only when its LOD changes or its vegetation
becomes due. Building runs inside a 7–9 ms per-frame budget, so streaming never
stalls a frame. Near chunks get an exact trimesh collider from the same height
samples. Vertex colours carry the material weights: `r` rock, `g` snow, `b` sand,
`a` grass.

**`terraced_atmosphere.gd`** stacks three fog layers into the ground-to-sky look:
`Environment` height fog (`fog_height`) hugging the ground; a world-sized
`FogVolume` with `height_falloff`, so fog physically rises and catches sun shafts;
and a fog tint driven by the sky horizon colour every frame, so fog and sky meet
with no seam. The day cycle drives sun angle, sky palette, fog tint, cloud tint
and moonlight, and freezes when animations are off.

## Vegetation

Everything is generated in code — no models, no textures, no billboard sheets.

| Species | Mesh | Notes |
| --- | --- | --- |
| Grass | 3 curved blades, 9 tris | wind-animated, per-instance phase and dry tint |
| Flowers | stem + 5 petals, 11 tris | petal colour picked per instance from a 5-colour palette |
| Herbs | 7-leaf rosette, 21 tris | broad shade leaves, deeper green, slower sway |
| Shrubs | 3 jittered foliage mounds, 144 tris | rough ground and forest edges |
| Conifers | tapered trunk + 6 jagged skirts, 312 tris | higher, colder ground |
| Broadleaf | trunk + 3 branches + 5 canopy clusters, 342 tris | lowlands |
| Boulders | jittered sphere, 126 tris | moss on upward faces |
| Reeds | 5 tall blades + a brown seed head, 14 tris | planted along riverbanks, lake and pond shores |
| Lily pads | notched flat disc, 78 tris | floating on open water only |
| Fallen logs | tapered trunk lying on the ground, 24 tris | a couple per chunk, half-sunk, moss takes them |
| Shrub flowers | the flower mesh, 3 per blooming shrub | about a third of the shrubs bloom |

Placement rules per chunk: slope and altitude limits per species, a shared
patch-noise mask so plants grow in stands rather than uniformly, and a carve-field
test that keeps everything out of rivers, lakes and ponds. Trees get a small
random lean so nothing stands perfectly upright.

Reeds and lily pads are placed differently: a random point almost never lands on
the narrow band where a reed actually grows, so `TerracedField.water_rims_near()`
reports the shorelines crossing the chunk (rivers as circles around their polyline
samples, lakes and ponds by centre and radius) and the scatter layer walks those
rims. Reeds root in the shallows or on the marshy bank just above the waterline;
lily pads only float where the water is at least 30 cm deep, so they never sit on
mud.

Density comes from the quality preset (`grass_per_chunk`, `flowers_per_chunk`,
`herbs_per_chunk`, `shrubs_per_chunk`, `trees_per_chunk`, `rocks_per_chunk`):

| | Low | Medium | High | Ultra |
| --- | --- | --- | --- | --- |
| Grass | 450 | 1000 | 1900 | 3000 |
| Flowers | 110 | 260 | 520 | 800 |
| Herbs | 12 | 26 | 42 | 58 |
| Shrubs | 10 | 18 | 30 | 42 |
| Trees | 20 | 40 | 64 | 84 |
| Rocks | 24 | 36 | 52 | 70 |
| Reeds | 60 | 110 | 180 | 240 |
| Lily pads | 8 | 14 | 24 | 34 |
| Logs | 0 | 1 | 2 | 3 |

A full chunk of vegetation is ~50 000 triangles at High. Vegetation is built in
its own queue, one chunk per budget window, so a chunk never pays for its terrain
mesh and its plants in the same frame (the terrain queue keeps its 7–9 ms budget).

## Ponds

`TerracedField` finds ponds rather than placing them: a candidate is accepted only
where the ground is already a hollow — the ring around it has to sit measurably
higher — and only if it is clear of rivers, lakes and other ponds. Each pond gets
an irregular shoreline from the same wobble function as the lakes, a carved bowl
(`pond_depth`, 2.6 m) and its own water disc. 18 by default across the 3.2 km
world.

## Ambience and water

`terraced_ambience.gd` synthesises the soundscape: one `AudioStreamGenerator`
filled every frame with two filtered noise sources. Wind is heavily low-passed
noise that grows with altitude (thin air on the peaks, still air in the valleys);
water is high-passed noise that fades in within ~220 m of a river or lake. No
audio files ship with the project.

`terraced_player.gd` swims: `TerracedField.water_surface_at(x, z)` returns the
waterline of the nearest river or lake (rivers and lakes sit at different heights
above their carved bed, so the surface is stored per carve cell). Below the
surface the player floats with buoyancy and moves at swim speed; shallow river
channels are simply wadeable.

## Controls

| Action | Keyboard / mouse | Gamepad | Touch |
| --- | --- | --- | --- |
| Move | `W A S D` / arrows | left stick | left stick (floating) |
| Look | mouse | right stick | drag on the right |
| Jump | `Space` | A | JUMP |
| Sprint | `Shift` | X | RUN |
| Camera | `V` | Y | Settings |
| Settings | `Esc` | Start | ☰ button |
| Fullscreen | `F11` | — | — |
| Hide touch controls | `T` | — | Settings |

Actions are registered at runtime by `TS.init()` under names prefixed `terraced_`
(`terraced_forward`, `terraced_jump`, …) so they cannot collide with the other
worlds' InputMap.

## Notes and limits

* Terrain LOD levels are not stitched; a very close look at a chunk border can
  show a hairline crack.
* Rivers are carved, not simulated: no flow accumulation and no erosion over time.
* The world is one 3.2 km square — no infinite wrap yet.
* The player is a capsule with no animation rig.

## Verifying a change

```bash
godot --headless --path . --quit-after 200                              # World A intact
godot --headless --path . scenes/pillar_world.tscn --quit-after 300     # World B intact
godot --headless --path . scenes/terraced_world.tscn --quit-after 400   # World C runs
godot --headless --path . --script res://tools/terraced_diagnose.gd     # C invariants + PNG
```

`terraced_diagnose.gd` prints height bands, river monotonicity, spawn slope and a
water cross-section, then writes `user://terraced_preview.png` (top-down shaded
relief). That PNG is the fastest way to judge a terrain change: look for plains
that are not a flat sheet, ranges with valleys between them, rivers that reach
the lowlands, lakes that are not perfect circles, and a horizon closed by peaks.
