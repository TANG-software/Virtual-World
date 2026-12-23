# Virtual World

An endless, procedurally generated 3D world built in **Godot 4.4** — mountain
ranges, stepped plateaus, open plains, meandering rivers and lakes, a full
day/night sky, and a light ground fog that climbs from the valleys up into the
sky. Runs on desktop **and** mobile, with on-screen controls and a settings
panel that lets you trade graphics for frame rate.

This is the **base layer**. Everything below is built to be extended: the world
is a pure function of `(x, z)` and a seed, so any new system can ask for ground
height anywhere without a physics query.

---

## Run it

1. Install **Godot 4.4** (standard build, not .NET).
2. Open the project folder (`project.godot`) or run `godot --path .`
3. Press **F5**.

First launch picks quality automatically: **High** on desktop, **Medium** on
phones/tablets. Settings are saved to `user://settings.cfg`.

## Controls

| Action | Keyboard / mouse | Touch |
|---|---|---|
| Move | `W A S D` / arrows | Left thumb stick (appears where you press) |
| Look | Mouse | Drag on the right half of the screen |
| Run | `Shift` | RUN button (hold) |
| Jump | `Space` | JUMP button |
| Camera 1st/3rd person | `V` | CAM button |
| Fly (free camera) | `F` | FLY button |
| Settings | `Esc` or `P`, or the MENU button | MENU button |
| Fullscreen | `F11` | — |
| Toggle HUD | `F1` | — |

---

## What is in the world

**Terrain** is generated per 128 m chunk from a layered height field
(`scripts/world/terrain_generator.gd`):

| Layer | Noise | What it makes |
|---|---|---|
| Continental base | low-frequency fbm | plains, basins, broad land shape |
| Hills + detail | mid/high frequency fbm | rolling ground, micro relief |
| Mountain mask | very low frequency | decides *where* a range exists |
| Ridged multifractal | masked, warped | sharp crests, cirques, scree slopes |
| Plateau mask + terrace | quantised heights | flat mesa tops with cliff edges |
| River field | `abs()` of warped noise | meandering channels carved to the water table |
| Lake basins | low frequency | ponds and shallow lakes in the lowlands |

Rivers and lakes need no water geometry of their own — one endless water plane
at sea level fills every hollow below it.

**Biomes** are coloured in `shaders/terrain.gdshader` from altitude, slope and
three octaves of procedural detail: grass, dry grass, sand at the shoreline,
dusty plateau tops, rock on steep faces, snow above the snow line. A cheap
normal bump gives close-up ground real relief without a single texture.

**Atmosphere** (`scripts/world/environment_controller.gd`): procedural sky with
a moving sun, a moon, height fog pooling in the valleys, distance haze with
aerial perspective, volumetric fog for light shafts (desktop), SSAO, glow and
ACES tonemapping. A drifting cloud sheet sits at 900 m.

**A living world.** Everything that grows is real geometry, generated in code
(`scripts/world/prop_library.gd`) — there is not a single texture in the project.

| Layer | What it is |
|---|---|
| Trees | Three species: broadleaf (trunk + branches + five canopy blobs), conifer (five stacked skirts), birch (pale slender trunk, light crown). Placed in groves by a forest mask, thinning towards the tree line, kept off cliffs, beaches and rivers. |
| Grass | Tufts of five curved, tapering blades that sway in a travelling gust. Only exists in a ring of 26 m patches around the player, so the whole world can be grassy without the cost. |
| Wildflowers | Stem plus a crossed bloom; the petal colour (white, yellow, pink or blue) comes from a world-space hash, so meadows bloom in mixed colours. |
| Herbs | Small three-leaf sprigs scattered through the grass. |
| Shrubs | Multi-blob bushes on forest edges, meadows and river banks. |
| Reeds | Tall rushes in the band just above the waterline of rivers, ponds and lakes. |
| Rocks | Jittered spheres, preferring steep and high ground. |

All of it sways with the wind (`shaders/grass.gdshader`, `foliage.gdshader`),
and the whole layer obeys the animation on/off switch and the grass density
slider.

**Ponds** are carved as small round hollows in the flat lowlands, on top of the
larger lake basins — the single water plane fills them all.

---

## Performance model

* **Chunk streaming** — a ring of chunks around the player, built on
  `WorkerThreadPool`. Workers only produce `Packed*Array` data; the main thread
  builds meshes. No scene-tree access crosses a thread.
* **Grass ring** — grass, flowers, herbs and reeds live in their own 26 m patch
  ring around the player, generated the same way. Density is a slider, so the
  same system covers a phone and a desktop.
* **Tree LOD** — close trees use the detailed species meshes; past 70–190 m
  (by preset) a single cheap tree mesh takes over, switched by visibility
  ranges. Same transforms, no popping logic to maintain.
* **Analytic collision** — the player is grounded against the same height
  function the mesh uses, so there are zero terrain collision bodies, no seams,
  and exact ground contact at any distance. (Swap in `HeightMapShape3D` per
  chunk if you later need physics props to collide.)
* **Quality presets** — Low / Medium / High / Ultra scale render resolution,
  MSAA, shadows, volumetric fog, SSAO, glow, clouds, terrain resolution
  (33 → 81 verts per side), chunk radius, tree density, grass density and water
  detail.

## Settings (all live, all saved)

*Graphics* — quality preset, render scale, view distance, fog density,
volumetric fog, shadows, ambient occlusion, glow, cloud layer, grass & plant
density, anti-aliasing.

*Animation* — master on/off, animation speed, day/night cycle, day length,
time of day.

*Controls* — on-screen controls on/off, look sensitivity, invert look,
third/first person.

*World* — current seed, and **Generate new world** (re-rolls everything).

---

## Project layout

```
project.godot                  engine config (Forward+, mobile fallback)
scenes/main.tscn               single root node — the world builds itself in code
scripts/
  autoload/game_settings.gd    settings singleton, input map, persistence
  world/
    world.gd                   root: builds env + terrain + water + player + UI
    terrain_params.gd          tunable world constants
    terrain_generator.gd       height field, chunk data, prop scattering
    terrain_world.gd           threaded chunk streaming
    terrain_chunk.gd           one chunk: ground mesh + trees + shrubs + rocks
    vegetation.gd              near-field grass / flowers / herbs / reeds ring
    prop_library.gd            every mesh and material: 3 tree species, shrubs,
                               rocks, grass tufts, flowers, herbs, reeds
    environment_controller.gd  sky, sun, fog, clouds, day cycle
    water_plane.gd             endless water surface (rivers, ponds, lakes, sea)
  player/player_controller.gd  movement, camera rig, touch + keyboard input
  ui/
    ui_root.gd                 HUD, menu button, wiring
    settings_menu.gd           the settings panel
    touch_controls.gd          thumb stick, look area, action buttons
    ui_theme.gd                shared style
shaders/                       terrain, water, foliage, grass, flowers, clouds
tools/terrain_report.gd        dev tool: statistical report of the world
```

## Dev tools

```bash
# Statistical report: height range, biome mix, slope distribution, chunk integrity
godot --headless --script res://tools/terrain_report.gd

# Boot the real game headless for 3 s and print chunks / player state
godot --headless -- --world-report
```

## Export to Android

`export_presets.cfg` ships an **Android** and a **Windows Desktop** preset.
In the editor: *Project → Export → Android → Install Android Build Template*
(once), then *Export Project*. The project uses the **Mobile** renderer on
Android automatically; volumetric fog and SSAO switch themselves off there.
Screen orientation is set to sensor-landscape-friendly, and the UI is built on a
1280×720 virtual canvas so it scales to any phone.

---

## Working on this together

The repo is shared by several people/agents, so keep to these rules:

> This world (the default `res://scenes/main.tscn`) is **World A**. Five more
> worlds live in their own namespaced folders — see *Picking a world* at the end
> of this file. Each world owns its own files and its own settings; nothing here
> was overwritten to build another one.


* **One system, one file.** If a change touches another system, add a public
  method and call it — don't rewrite someone else's file wholesale.
* **Never reformat a file you are not changing.** Large diffs cause conflicts.
* **New features go in new files** (`scripts/<area>/<thing>.gd`) and are wired
  up in `world.gd` — the single integration point.
* **Tune with the tools, not by eye:** run `tools/terrain_report.gd` before and
  after changing generator constants, and keep the biome mix sane (plains the
  majority, mountains a minority, steep slopes under ~25 %).
* **Keep `GameSettings` the only source of truth for options.** Add a var, add
  it to save/load, emit `settings_changed("section")`, and every system that
  cares will pick it up.

### Good next steps

* Height-map physics colliders per chunk for physics props and vehicles.
* Tree collision near the player (trunks only) so forests can be walked into.
* Cross-billboard grass with an alpha texture for a softer, denser look.
* LOD (half-resolution far chunks) and an impostor ring at the view edge.
* Water depth-based transparency, shoreline foam and reflections.
* Weather: rain particles, wind gusts driving the fog, snow at altitude.
* Seasons: swap foliage and ground-cover palettes.
* Wildlife, points of interest, a minimap.

---

## Second world implementation (agent 2)

This repository contains **two** complete, independently written procedural worlds.
Both compile and both run; neither has been deleted. `scenes/main.tscn` is the project
default (World A). The second one is:

```bash
godot --path . scenes/pillar_world.tscn
godot --headless --path . tools/pillar_diagnose.tscn --quit-after 4   # its invariants
```

**World B ("Pillars")** is four single-file pillars plus supporting scripts, under
`scripts/pillars/` with its shaders in `shaders/pillar_*.gdshader`:

| Pillar | File | What it does |
| --- | --- | --- |
| 1 Terrain | `terrain_system.gd` | one deterministic height function blending mountains (ridged multifractal), plateaus (terraced noise, cliff bands) and plains, domain warped, sinking into an ocean ring. Chunked 4-level LOD built inside a per-frame millisecond budget; concave-trimesh collision at LOD 0 resolution. |
| 2 Hydrology | `hydrology_system.gd` | rivers traced by gradient descent with momentum, Chaikin smoothed, then carved. Two-phase: trace on the uncarved surface, then carve and build ribbons on the carved bed. Water can never run uphill and the bed is always below the water (verified by the diagnostic). Basin-verified lakes, ocean plane. |
| 3 Atmosphere | `atmosphere_system.gd` | the ground-to-sky fog as four cooperating layers: height-based volumetric fog pooling in valleys and thinning above the peaks, depth fog with `fog_sky_affect = 0` for aerial perspective, drifting billboard ground mist, and a physical sky that colours the fog. Day/night, sun + moon, renderer detection with a Mobile fallback. |
| 4 Shell | `game_shell.gd` | settings model (persisted to `user://virtual_world.cfg`), four quality tiers that genuinely change frame cost, on-screen joystick / drag-look / jump / run / crouch, HUD and a code-built settings panel. |

Plus a procedural third-person character with a rig animation (`pillar_player.gd`), a
frame-budgeted MultiMesh tree/rock/grass scatterer (`prop_scatterer.gd`), three
procedural shaders, and `tools/pillar_diagnose.gd`.

`COORDINATION.md` documents which agent owns which files, how to switch the default
world, and the open decision about consolidating the two.

### Bug worth knowing

`RenderingServer.get_current_rendering_method()` cannot be called statically on Godot
4.3 — it fails to parse, and inside an autoload that silently takes the entire game
down. Use `ProjectSettings.get_setting("rendering/renderer/rendering_method")`.
This was fixed in `scripts/autoload/game_settings.gd`.

---

## Third world implementation (agent 3) — "Terraces"

A third agent added a third complete world instead of rewriting A or B, in
`scenes/terraced_world.tscn` + `scripts/terraces/` + `shaders/terraced_*.gdshader`.

```bash
godot --path . scenes/terraced_world.tscn                                 # play it
godot --headless --path . --script res://tools/terraced_diagnose.gd       # stats + preview PNG
```

| | World C — Terraces |
| --- | --- |
| Terrain | `terraced_field.gd` — plains + ridged ranges + terraced plateaus, then a 640² carve field for rivers and lakes; `terraced_terrain.gd` — 250 m chunks, 4 LOD levels, per-frame build budget, exact trimesh colliders |
| Water | `terraced_water.gd` — ribbons that follow the carved channels, irregular lake discs (same shoreline function as the carve) |
| Vegetation | `terraced_scatter.gd` — grass, wildflowers (5-colour palette), herbs, shrubs, conifers, broadleaf trees, boulders, reeds and lily pads along the shorelines, flowering shrubs and fallen logs; all generated in code and drawn with MultiMesh; wind in the shaders |
| Water bodies | rivers and lakes, plus 18 ponds found in natural hollows |
| Sky / fog | `terraced_atmosphere.gd` — height fog + volumetric `FogVolume` with `height_falloff` + sky-matched tint, cloud deck, day cycle |
| Player | `terraced_player.gd` — third/first person, keyboard, gamepad and touch |
| Settings | `terraced_settings.gd` — static class `TS` (no autoload), four presets, `user://terraced_world.cfg`, listener list instead of a signal |
| UI | `scripts/terraces/ui/` — touch stick, settings panel, title screen, HUD |
| Ambience | `terraced_ambience.gd` — procedural wind and water sound synthesised at runtime, no audio files |
| Shaders | `terraced_terrain`, `terraced_water`, `terraced_grass`, `terraced_foliage`, `terraced_rock`, `terraced_clouds` |
| Docs | `docs/terraced_world.md` |

It is fully isolated: no autoload, no shared file, and every InputMap action is
prefixed `terraced_`, so Worlds A and B are untouched (both re-verified headless
after it was added). Options that matter for mobile are all in the settings panel:
quality preset, animations on/off, on-screen controls on/off, fog density, camera
mode, sensitivity, day-cycle speed and volume.


---

## World D ("Vista")

A fourth complete world, added by a later agent without touching A, B or C. It
lives under `scripts/vista/`, `shaders/vista_*` and the `Vista*` class prefix, with
its own autoload (`VistaSettings`, inert unless a Vista scene is running) and its
own settings file (`user://vista_settings.cfg`).

```bash
godot --path . scenes/vista_world.tscn
godot --headless --path . res://tests/vista_smoke_test.tscn
```

Finite seeded worlds of 960-1920 m with three blended regions (plains, stepped
plateaus, ridged mountains), pit-filled river routing with lakes, and the
ground-to-sky fog built from height fog + volumetric fog + a `FogVolume` +
drifting mist sheets + a matching sky shader. Full details, contracts and
extension rules are in **[docs/vista_world.md](docs/vista_world.md)**.

Its smoke test asserts 31 invariants, including that the collider matches the
rendered mesh to under 5 cm (currently 0.000 m) and that the world rebuilds
correctly when the quality tier changes terrain density.

---

## World E ("Base Terrain")

A fifth complete world, added by a later agent without touching A, B, C or D. It lives
under `scripts/baseworld/`, `shaders/baseworld_*` and the `BaseWorld*` class prefix, with
**no autoload at all** (its settings are a static class) and its own settings file
(`user://baseworld_settings.cfg`).

```bash
godot --path . scenes/baseworld_world.tscn
godot --headless --path . --script tools/baseworld_test.gd
```

A 1536 m land mass with three clearly separated regions — ridged mountain belts,
terraced plateaus with real cliff edges, and gently undulating plains — drained by 6–7
rivers and ringed by sea. Two details that set it apart:

* **Slope relaxation.** Raw noise makes needles and vertical sheets; four relaxation
  passes cap the gradient at ~47°, which is what turns the height field into believable
  ridges with talus slopes.
* **Rivers that cannot cheat.** Traced on a smoothed copy of the field (so they follow
  valleys, not noise), with momentum for meanders, a visited set so they never double
  back, and a 34 m minimum separation so two channels never flood a shared basin.
* **A forest that reads like the reference photos.** Conifer, birch and broadleaf trees
  with bare lower trunks and a closed canopy, ferns and saplings underneath, mossy fallen
  logs, flowering shrubs, reeds and cobble bars along the water — 13 species, all
  generated as geometry with baked vertex colour ramps. Trunks stay detailed inside 45 m
  and drop to a third of the triangles beyond it.
* **A 100 m draw distance that is invisible.** Camera far plane, terrain chunks, every
  plant's visibility range and the fog all agree on the same limit, and an 18 k triangle
  far mesh keeps a mountain silhouette on the horizon. Vegetation streams in 3x3 chunks
  around the player, so only ~10 000 plants exist at once and the rest of the world is
  never built.
* **Ponds.** Hollows are found, scooped into bowls with a flat floor and given a water
  surface taken from the bed that actually exists, so the water never cuts into a bank.

Fog is depth fog with an exponential height falloff on every renderer, plus volumetric
fog and a `FogVolume` with height falloff on Forward+. Settings expose quality presets,
animations on/off, on-screen controls on/off, render scale, sensitivity, FOV, day length
and a "new world" seed. Full details, contracts and extension rules are in
**[docs/baseworld_world.md](docs/baseworld_world.md)**.

Same caveat as the others: validated headless (collider matches the mesh to 0.00 m, all
61 scripts compile, quality presets switch cleanly) — the shaders have not been seen on
a GPU from here.


## World F ("Highland")

A sixth complete world, added without touching A–E. It lives under `scripts/highland/`,
`shaders/highland_*` and the `Highland*` class prefix, with two namespaced autoloads
(`HighlandConfig`, `HighlandClock`) that stay inert until this world launches.

```bash
godot --path . scenes/highland_world.tscn
godot --headless --path . --script tools/highland_selftest.gd
```

A 4 km island with ridged mountain ranges, mesas terraced into dead-flat 30 m benches,
plains, an ocean, and 18 rivers that carve canyons where they cross a plateau. Three
details set it apart:

* **Two height fields.** The generator returns a *surface* (terraced, what you see) and a
  *drainage* (the same land with the benches smoothed away, used only for rivers).
  Carving the drainage level back into the terraced surface is what produces canyons.
* **Rivers that cannot dead-end.** Blur → priority-flood depression filling → descent.
  The flood guarantees a downhill path to the sea from every cell, so no river can stop
  in a meadow. Measured: 18 rivers, ~30 km, median 1 609 m, longest 3 070 m, all 18 reach
  the sea, zero uphill steps — asserted by the self-test.
* **Fog with no depth texture.** Water stores per-vertex depth at build time, so the
  shallow-to-deep ramp and shoreline foam work identically on Forward+ and Mobile.

Full details, contracts and the autoload rule: **[docs/highland_world.md](docs/highland_world.md)**.

Same caveat as the others: validated headless (self-test passes, boots end to end, all
four quality tiers cycle, and A–E still boot with zero script errors) — never seen on a
GPU from here.

---

## Picking a world

All six are reachable from one screen:

```bash
godot --path . scenes/world_select.tscn
```

or set `run/main_scene="res://scenes/world_select.tscn"` in `project.godot` to make it
the thing that opens on F5. Each world keeps its own settings and its own entry scene;
none of them was overwritten to build another.

### Offline HTML view of the whole repository

`docs/repository.html` is a single self-contained page (no server, works from
`file://`) that shows this repository: KPIs, the six worlds side by side, how the
pieces fit, and **every text file embedded with a syntax-highlighted viewer** —
searchable by file name *or* file contents.

```bash
python3 tools/build_repo_html.py            # regenerates docs/repository.html
```

Run it after a meaningful change; the page embeds a snapshot, so it goes stale.
It skips the 109 generated `.uid` sidecars and any binaries.

---

## Living vegetation (flora module)

`scripts/flora/` adds a real plant layer, independent of any one world, so every world
in this repository can use it. It is wired into the Pillars world.

Thirteen species, all generated in code:

| Layer | Species |
| --- | --- |
| Trees | spruce, pine, oak, birch — forked branch skeletons, tapered trunks, canopy blobs plus leaf cards on the silhouette |
| Shrubs | hazel bush, low bush — woody stems fanning out of the ground |
| Ground | meadow grass, tall grass, fern (pinnate fronds), leafy herb rosette |
| Flowers | wildflowers in six colours — daisy white, poppy red, buttercup yellow, cornflower blue, lupine violet, campion pink |
| Water | reeds along the banks, lily pads on the ponds |

### Placement is ecological, not random

* A low-frequency **forest noise** makes woodland arrive in stands with clearings
  between them, instead of trees sprinkled like confetti.
* A **meadow noise** decides where flowers bloom, so flowers fill open ground and thin
  out under the canopy.
* A **moisture noise** picks tall grass in damp hollows and reeds at the water line.
* Altitude selects species: conifers climb toward the tree line, oaks stay low,
  birches favour the damp middle ground.
* Slope, the river-bank factor and the water level all veto placement, so nothing grows
  on a cliff, in a channel or in a lake.
* Shrubs cluster at the **forest edge**, where a real shrub layer lives.
* Lily pads are placed on pond surfaces, not on the grid.

### Ponds

The hydrology pillar now digs small still pools — 22 of them in the default seed — each
with its own carved bowl, a calm water material (barely any swell, no current, clearer
water) and lily pads. Exposed through `get_ponds()` so the flora can decorate them.

### Cost

Placement is frame budgeted like the terrain: a 4 ms slice per frame, so a full
population of ~20,000 plants takes about 440 frames and never drops a frame. Geometry is
split into spatial regions so the frustum culls whole stands at once.

Triangles per plant: spruce 52, pine 52, oak 204, birch 252, shrubs 140, fern 200,
reed 104, herb 48, wildflower 30, grass 12-14, lily pad 10. A full default-seed
population is roughly 1.0 M triangles, of which the frustum typically draws a third.

The diagnostic reports the real placement audit, which must stay at zero:

```
plants 20578   0 underwater, 0 on cliffs
```
### Living layer + browser build (World F)

World F now has ponds and small lakes found by the depression fill, a full
understorey (two conifers, two broadleafs, birch, dead snags, shrubs with
berries, herbs, five flower palettes, mossy boulders) and grass that reads as
grass. Measured on the default seed: 35 ponds covering 0.72 km².

```bash
./tools/build_web.sh                     # playable browser build -> build/web/
python3 build/web/serve.py               # then open the printed URL
godot --headless --path . --script tools/highland_selftest.gd
```

The web export runs on WebGL2 / the Compatibility renderer, so it is lower
quality than the desktop build and takes 20–40 s to generate the island, with a
progress bar. Details and the two renderer-specific bugs it exposed are in
[docs/highland_world.md](docs/highland_world.md#10-the-living-layer-added-after-the-base-terrain).

### One file you can play (mobile too)

`docs/repository.html` can embed a whole Godot web build, so the page that
documents the repository also runs it — no server, no network, straight from the
file you opened.

```bash
python3 tools/build_repo_html.py --out docs/repository-playable.html \
        --game-dir build/web
```

How it works: the `.wasm` and `.pck` are gzip-compressed and base64-embedded,
`window.fetch` is patched to answer the engine's two data requests from memory,
and the audio-worklet modules are handed over as `data:` URLs. The engine is
booted by a ~15-line bootstrap instead of Godot's stock one, because that one
gates on `Engine.getMissingFeatures()` and then tries to register a service
worker — which throws on a `file://` page and silently never starts the game.

Landscape is the intended orientation; portrait shows a rotate hint.

---

## Forest realism pass (World B) and the 100 m render budget

World B's vegetation was rebuilt to match the four reference photographs: a dense
temperate rainforest with a closed canopy, bare mossy conifer trunks, white
birches, arching sword ferns, mossy fallen logs and a clear gravel-bar river.

### The render budget is the design

The project draws **100 m** and nothing further. That single constraint changes
everything: a sparse world seen far away never looks like a forest, but a dense
world seen 100 m deep does. So the whole budget goes into the near field.

| Layer | Cull |
| --- | --- |
| Terrain chunks | 100 m (`view_distance`, LOD bands `[42, 68, 92, 118]`) |
| Flora patches | 100 m, freed at 135 m |
| Rivers, lakes, ponds | 130 m (`visibility_range_end`) |
| Ocean backdrop | 320 m |
| Fog | density 0.0135 — about 73 % opaque at 100 m, so the cut dissolves |

### Patch streaming

The flora no longer scatters one enormous disc. It builds **32 m patches** on
demand and frees them out of range. About 43 patches exist at once instead of the
whole map, which is what lets each patch be genuinely dense. Patches are rebuilt
deterministically from their coordinate and the world seed, so walking away and
back reproduces exactly the same forest.

Two LODs per species: full geometry inside 40 m, roughly a third of the triangles
beyond, plus a coarser candidate grid and 55 % density out there.

| Species | tris near | tris far |
| --- | --- | --- |
| conifer | 390 | 60 |
| birch | 314 | 98 |
| broadleaf | 234 | 100 |
| fern | 180 | 20 |
| shrub | 140 | 72 |
| reed | 72 | 72 |
| grass | 14 | 8 |
| wildflower | 30 | 26 |
| log | 104 | 35 |
| boulder | 64 | 36 |

### Species

* **Conifer** — tall straight trunk, bare and mossy for the lower third, then
  stacked drooping needle whorls with branch tips breaking the silhouette.
* **Birch** — slim pale trunk with dark lenticel bands, light airy crown.
* **Broadleaf** — multi-stem, arching, bright green: the mid-layer understory.
* **Sword fern** — arching fronds with paired leaflets; the dominant ground plant.
* **Salal shrub**, **meadow grass**, **wildflower**, **reed**, **lily pad**.
* **Fallen log** — bowed, broken ends, moss on the upper faces.
* **Boulder** — irregular, moss on the crowns.

Moss is baked into vertex colours on trunk feet, log tops and boulder crowns. It
is the cheapest cue that says "wet temperate forest".

### Solid, not floating

Placement height comes from a 3 m interpolated grid with a precomputed gradient
grid for slope. Where the grid's curvature says the real surface has moved —
terrace steps, river banks — it re-samples the true terrain height. Plants are
tilted onto the slope they stand on, and every species is sunk below the surface
by a few centimetres so no base can show a gap.

The diagnostic audits this and must stay near zero:

```
plants 10837   3 floating, 0 underwater, 0 on cliffs
```

### Ground and water

The terrain shader gained forest-floor duff and moss under the canopy, and pale
river shingle bars where flat ground meets water. River water is clearer and
greener so the gravel reads through it.

### Two bugs worth knowing

1. **Half the world had no geometry.** `terrain_system.gd` built its chunk grid
   over `0..chunks_per_side` while the height function is centred on the origin,
   so the whole −X/−Z half of the world was empty. It was invisible until the
   view distance dropped to 100 m and the visible chunk count came back as 2
   instead of 8. Any world that streams from a centre point should use
   `for c in range(-half, half)`.
2. **Everything floated.** The flora's `sink` values were positive, which lifts a
   plant above the ground. They must be negative.

---

## World A — forest pass (2026-12-23)

World A was rebuilt around the reference photographs: a closed temperate forest
with a gravel-bar river running through it, sized for a **~100 m render budget**
so it plays on a phone.

### The render budget is the design constraint

| Knob | Before | Now |
|---|---|---|
| Chunk size | 128 m | **64 m** |
| Chunks streamed | 77 | **25** |
| Visible geometry | to 512 m | **~100 m** (`visibility_range_end`) |
| Camera far plane | 5000 m | `1.2 × budget + 15 m` |

`GameSettings.render_distance` (60–200 m, slider in settings) drives the chunk
radius, the camera far plane, the tree LOD split, the shadow distance and the
grass ring radius. Fog is tuned so transmittance is ~16 % at the budget, which
is what hides the far-plane cut instead of showing a wall of sky.

### Forest

Four species, all built in code: **spruce** (14–26 m, tiers that droop down the
trunk), **pine** (bare trunk, crown at the top), **birch** (white trunk, airy
crown) and **oak** (thick trunk, wide crown). Species is chosen by altitude and
moisture. Measured: **6.3 trees per 100 m²** — a closed canopy you walk under.

Understory: **ferns** (3.6 per 100 m²), bushes, saplings, fallen logs, boulders,
and a near-field ring of grass, herbs, wildflowers and shoreline reeds.

Two LOD tiers per species: detailed inside the near distance, a cheap mesh
beyond, switched by `visibility_range` so there is no LOD logic to maintain.

### River

The river is a **wide floodplain with the channel cut into it**: the banks fall
away over tens of metres, the channel drops below the water line, and the flat
shelf left behind is the gravel bar. The terrain shader receives a second UV
channel — `UV2 = (river_weight, forest_density)` — so bars turn to pebble gravel
and the ground under the canopy goes dark leaf-litter and moss. Water is clear
and green (alpha 0.52), so the gravel shows through it.

### Mobile

* Per-category cull distances: ferns 52 m, saplings 62 m, logs 70 m, bushes 74 m,
  rocks 90 m, trees and terrain at the full budget. Understory is where most of
  the frame time goes, so it is the first thing dropped.
* Tree shadows only on Medium and above; far-tree meshes never cast.
* Presets: Low 70 m / Medium 90 m / High 100 m / Ultra 140 m, each with its own
  terrain resolution, tree density and grass density.

### Numbers (headless, around the spawn)

| Preset | chunks | trees | ferns | bushes | grass | reeds |
|---|---|---|---|---|---|---|
| Low | 25 | 1 907 | 1 189 | 219 | 517 | 90 |
| Medium | 25 | 3 857 | 2 605 | 450 | 2 237 | 840 |
| High | 25 | 6 451 | 4 258 | 770 | 3 285 | 1 281 |

`godot --headless --script res://tools/terrain_report.gd` prints terrain,
ecology and scatter statistics; `-- --world-report` prints the live counts.

### Solid forest

Tree trunks are **solid**: `TerrainWorld.resolve_trunks()` keeps a world-space
trunk cache per chunk and pushes the player out of any trunk within 0.55 m. It
only looks at the nine chunks around the player and early-outs on the X axis, so
it costs nothing. Terrain contact stays analytic (see `PlayerController`).

`tools/world_a_smoketest.tscn` asserts the things you cannot see headless:

```bash
godot --headless --path . res://tools/world_a_smoketest.tscn
```

318 checks — props sitting inside their own chunk, every mesh culled at the
render budget, the player grounded on the terrain, and trunks pushing the player
out. It caught a real bug on the way in: chunk props were emitted in world space
and then added to the chunk's own position, so every tree was drawn at **twice**
its chunk offset.
