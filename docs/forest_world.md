# World G — "Cedar"

A closed-canopy forest in a shallow river valley, built to the four reference
photographs the owner posted on 2026-12-23: tall spruce and fir with drooping
branch whorls, white birch trunks, sword ferns and salal underfoot, gravel bars
and clear shallow water, dappled sun through the canopy, and mist that swallows
the world at the render wall.

It is the seventh world in this repository and, like the others, **additive**:
everything lives under `scripts/forest/` and `shaders/forest_*`, so no other
world was touched.

```bash
godot --path . scenes/forest_world.tscn                             # play it
godot --headless --path . --script res://tools/forest_diagnose.gd    # stats + plan view
```

## The 100 m render wall

The owner asked for a hard ~100 m draw distance so the world runs on a phone
without giving up how it feels. That is implemented as a real budget, not a
suggestion:

* terrain chunks and every vegetation instance beyond the radius are **freed**,
  not hidden — the world simply stops existing past the wall;
* the camera's `far` plane is pinned to `render_distance + half a chunk`, so
  nothing outside it is even submitted;
* the fog is tuned so the wall reads as forest mist rather than as an edge
  (`FOG_DENSITY = 0.011` → ~67 % opacity at 100 m);
* understory stops at 55 m and far trees collapse to two merged silhouettes, so
  the cost curve is flat instead of climbing with distance.

`Render distance` is a setting: 60 / 80 / 100 / 120 / 150 m. Phones start at 80.

Two more mobile wins that do not touch the composition: the quality preset sets
an internal render scale (0.75 Low, 0.9 Medium, 1.0 High/Ultra), and the shadow
atlas is resized at runtime through `RenderingServer` so the preset's shadow
budget is real rather than a number in a dictionary.

## What is in it

| Layer | File | What it does |
| --- | --- | --- |
| Ground | `forest_field.gd` | forest floor (14–50 m), valley walls lifting to wooded hills, a meandering river carved with a channel, gravel banks and a valley floor. The bed follows the ground the river runs over — an invented ramp drifts above the terrain and floods it. |
| Terrain mesh | `forest_terrain.gd` | 50 m chunks, 3 LODs (32/16/8 quads), per-frame build budget, trimesh colliders within 75 m, hard distance culling |
| Water | `forest_water.gd` | one ribbon that follows the carved channel; the mesh is deliberately wider than the waterline so its edge finishes under the bank |
| Trees | `forest_trees.gd` | spruce, fir, birch, alder, dead snag — three LODs each, far LOD merged into two silhouettes |
| Understory | `forest_understory.gd` | sword ferns, grass tufts, salal bushes, saplings, fallen logs, stumps, mossy stones, and the pebbles that cover the gravel bars |
| Light | `forest_atmosphere.gd` | warm low sun, cool sky fill, depth fog + volumetric shafts + valley mist, slow day cycle |
| Player | `forest_player.gd` | first person by default, walk/run/jump, wading, and trees that are solid without a physics body each |
| Sound | `forest_ambience.gd` | wind, river and bird chirps synthesised at runtime — no audio files |
| UI | `forest_ui.gd`, `forest_touch.gd` | title screen, settings panel, HUD, on-screen stick / look / jump / run |

## Tree shapes

The silhouette is what makes the reference read as a forest, so the meshes are
built for it rather than from primitives:

* **Spruce** — tapered trunk and **nine drooping branch whorls**, each a strip
  that leaves the trunk, arcs down and ends in a needle fan. 44 k triangles for
  a full chunk of 175 trees.
* **Fir** — eight whorls, six branches each, shorter and denser, more conical.
* **Birch** — white trunk with dark lenticels (bark shader), three branches and
  five airy canopy clusters, lighter and more translucent than the conifers.
* **Alder** — smaller broadleaf for the banks.
* **Snag** — bare trunk with broken stubs.

Species mix follows the ground: spruce dominates, birch and alder gather near the
water, snags are rare. Every tree gets a small random lean, so nothing stands
perfectly upright.

## The river bank

Three things make a bank read as real, and all three are in:

1. **Gravel** — the terrain colour switches to gravel where the ground is within
   0–2.4 m above the water *and* inside the channel, so the bars follow the river
   instead of appearing as sand patches in the forest.
2. **Pebbles** — up to 160 small stones per chunk, only on the bars.
3. **Boulders** — stones biased toward the water, wet (darker, glossier) when
   below the surface, mossy on the crown when above it.

The bar runs from the waterline up to about 3 m above it — roughly 8–10 m of dry
gravel on each side, which is the shelf in the reference photographs. The water
mesh is wider than the waterline so its edge finishes under the bank, and the
bar is drawn on top of it.

## Performance

Measured headless on this machine, per 50 m chunk:

| | trees | tris | understory | tris | build |
| --- | --- | --- | --- | --- | --- |
| LOD 0 (near) | 175 | 44 k | 771 | 21 k | ~11 ms |
| LOD 1 (mid) | 175 | 11 k | 771 | 21 k | ~10 ms |
| LOD 2 (far) | 175 | 7 k | — | — | ~5 ms |

At 100 m that is 21 chunks, ~3 700 trees and ~15 500 understory plants, in
roughly 120 draw calls (far chunks use two merged silhouettes instead of five
species). Vegetation is built in its own queue, one chunk per 5 ms budget window,
so streaming never spends a frame on both a terrain mesh and its plants.

## Controls

| Action | Keyboard | Gamepad | Touch |
| --- | --- | --- | --- |
| Move | `W A S D` | left stick | left stick |
| Look | mouse | right stick | drag on the right |
| Jump | `Space` | A | JUMP |
| Run | `Shift` | X | RUN |
| Camera | `V` | Y | Settings |
| Settings | `Esc` | Start | ☰ |
| Fullscreen | `F11` | — | — |

## Settings

Quality (Low/Medium/High/Ultra), **render distance**, mist density, animations
on/off (wind, water, sun), on-screen controls on/off, camera mode, look
sensitivity, volume, FPS overlay. Everything applies live and persists to
`user://forest_world.cfg`.

## Notes and limits

* Trees are solid through a cheap trunk-radius test, not physics bodies; you can
  brush past a trunk but not walk through it.
* The river is carved, not simulated — no flow accumulation, no erosion.
* The forest is one 1.4 km valley; there is no infinite wrap.
* Sound is procedural: wind, river proximity and occasional bird chirps. There
  are no footsteps yet.
* Vegetation is owned by its chunk, so it streams out with it. `tests/forest_stream_test.gd`
  boots the real scene, walks the player 300 m and checks nothing accumulates.
* Shaders were validated by the Godot shader compiler headless (no errors), but
  the final look has not been seen on a GPU from here.

## Verifying

```bash
godot --headless --path . --import                                    # no parse errors
godot --headless --path . scenes/forest_world.tscn --quit-after 400   # boots clean
godot --headless --path . --script res://tools/forest_diagnose.gd     # stats + preview
```

The diagnostic writes `user://forest_preview.png`: a top-down plan view with the
ground shaded, the river and its gravel bars drawn, and the canopy density
sampled as dots. It is the fastest way to judge a terrain change without a GPU.
