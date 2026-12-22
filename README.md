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

**Props** are instanced per chunk: low-poly trees (trunk + three cone tiers,
wind sway in `shaders/foliage.gdshader`) and rocks, scattered by forest/rock
masks and rejected on cliffs, peaks, beaches and rivers.

---

## Performance model

* **Chunk streaming** — a ring of chunks around the player, built on
  `WorkerThreadPool`. Workers only produce `Packed*Array` data; the main thread
  builds meshes. No scene-tree access crosses a thread.
* **Analytic collision** — the player is grounded against the same height
  function the mesh uses, so there are zero terrain collision bodies, no seams,
  and exact ground contact at any distance. (Swap in `HeightMapShape3D` per
  chunk if you later need physics props to collide.)
* **Quality presets** — Low / Medium / High / Ultra scale render resolution,
  MSAA, shadows, volumetric fog, SSAO, glow, clouds, terrain resolution
  (33 → 81 verts per side), chunk radius, tree density and water detail.

## Settings (all live, all saved)

*Graphics* — quality preset, render scale, view distance, fog density,
volumetric fog, shadows, ambient occlusion, glow, cloud layer, anti-aliasing.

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
    terrain_world.gd           threaded chunk streaming, prop meshes
    terrain_chunk.gd           one chunk: mesh + MultiMesh props
    environment_controller.gd  sky, sun, fog, clouds, day cycle
    water_plane.gd             endless water surface
  player/player_controller.gd  movement, camera rig, touch + keyboard input
  ui/
    ui_root.gd                 HUD, menu button, wiring
    settings_menu.gd           the settings panel
    touch_controls.gd          thumb stick, look area, action buttons
    ui_theme.gd                shared style
shaders/                       terrain, water, foliage, clouds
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
* Grass / flower MultiMeshes with distance fade.
* LOD (half-resolution far chunks) and an impostor ring at the view edge.
* Water depth-based transparency, shoreline foam and reflections.
* Weather: rain particles, wind gusts driving the fog, snow at altitude.
* Wildlife, points of interest, a minimap.
