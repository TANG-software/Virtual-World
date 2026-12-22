# World D — "Vista"

The fourth complete world in this repository. It is **additive**: World A
(`scenes/main.tscn`), World B (`scenes/pillar_world.tscn`) and World C
(`scenes/terraced_world.tscn`) are untouched and still run. Everything here lives under a `Vista` / `vista` namespace so it
cannot collide with either of them.

```bash
godot --path . scenes/vista_world.tscn                          # play it
godot --headless --path . res://tests/vista_smoke_test.tscn   # verify it
```

A procedurally generated landscape — mountain ranges, stepped plateaus, rolling
plains, rivers that find their own way downhill, lakes at the foot of the
ranges, and fog that starts on the valley floor and thins out into the sky. Every
world is built from a seed at load time, so no two runs match, and the whole
thing is playable on a phone with on-screen controls.

There are **no binary assets**. Every texture is a `NoiseTexture2D` or an `Image`
built in code; every mesh is an `ArrayMesh`. A fresh clone runs with no import
step.

---

## Controls

| Action | Desktop | On-screen |
| --- | --- | --- |
| Move | `W A S D` / arrows | left thumb joystick |
| Look | mouse (captured) | drag anywhere on the right |
| Sprint | `Shift` | **Run** toggle |
| Jump | `Space` | **Jump** |
| Fly / land | `F` | **Fly** |
| Pause & settings | `Esc` | **II** button |
| Stats overlay | `F3` | — |
| Cycle quality | `F1` | — |
| Respawn | `R` | — |

Input actions are prefixed `vista_` (`vista_jump`, `vista_move_forward`, …) so they can
never clash with World A's map.

## Settings

**Esc → settings**, persisted to `user://vista_settings.cfg` (a separate file
from World A's `user://settings.cfg`).

- **Quality preset** — Low / Medium / High / Ultra. The master switch: terrain
  density, chunk count, LOD count, shadow resolution, SSAO, SSIL, SSR, SDFGI,
  volumetric fog, glow, vegetation density, water quality and draw distance in one
  go. Changing it rebuilds the world at the new density.
- **Resolution scale** — 0.5–1.0 of the 3D render resolution. The single most
  effective lever on a phone.
- **Fog density** — 0–2×. At 0 the air is clear and the mountains sharpen.
- **Field of view**, **look sensitivity**, **invert Y**.
- **Animations** — Off / Reduced / Full: wind on grass and trees, water flow,
  cloud drift, the day/night cycle and head bob. Physics is unaffected.
- **Day cycle** — minutes per full day, or 0 to freeze the sun.
- **Plant density** — Sparse / Normal / Lush / Wild. A multiplier on every
  vegetation budget, so it works with the quality tier instead of replacing it.
  Changing it rebuilds the world, because plant density is baked into the
  per-chunk MultiMeshes.
- **On-screen controls** — remembered per device, auto-enabled on touchscreens.
- **New world / Rebuild**.

## Quality tiers

| | Low | Medium | High | Ultra |
| --- | --- | --- | --- | --- |
| World size | 960 m | 1280 m | 1600 m | 1920 m |
| Sample spacing | 3.33 m | 2.86 m | 2.50 m | 2.00 m |
| Heightmap | 289² | 449² | 641² | 961² |
| Chunks × LODs | 6×6×2 | 8×8×3 | 10×10×3 | 12×12×4 |
| Render scale | 0.70 | 0.85 | 1.00 | 1.00 |
| SSAO / SSIL / SSR | – | SSAO | all | all |
| Volumetric fog | – | – | yes | yes |
| SDFGI | – | – | – | yes |
| Flora instances | ~870 | ~2 700 | ~6 000 | ~10 500 |
| Ground cover | ~1 900 | ~5 800 | ~11 300 | ~15 000 |
| Ponds | 3 | 6 | 9 | 12 |
| Generation time | 0.8 s | 1.4 s | 2.3 s | 4.2 s |

Measured headless on the build machine; a phone will be roughly 3–5× slower to
generate and should default to Low or Medium.

---

# Architecture

## The four core systems

| # | System | Files | Owns |
| --- | --- | --- | --- |
| 1 | **Land** | `scripts/vista/vista_terrain.gd`, `shaders/vista_terrain.gdshader` | heightfield, region blending, chunk meshes, LOD, skirts, collider |
| 2 | **Water** | `scripts/vista/vista_hydrology.gd`, `shaders/vista_water.gdshader` | river routing, valley carving, lakes, water surfaces |
| 3 | **Air** | `scripts/vista/vista_atmosphere.gd`, `shaders/vista_sky.gdshader`, `shaders/vista_mist.gdshader` | sky, sun/moon, day cycle, depth/height/volumetric fog, mist |
| 4 | **Flora** | `scripts/vista/vista_flora.gd`, `vista_vegetation.gd`, `shaders/vista_foliage.gdshader`, `shaders/vista_card.gdshader` | every plant mesh and texture, species placement rules, per-chunk forests, the ground-cover disc |
| 5 | **Body & UI** | `vista_player.gd`, `vista_hud.gd`, `vista_settings_menu.gd`, `vista_touch_controls.gd` | the player, HUD, settings panel, touch controls |

`vista_world.gd` is the conductor. `vista_settings.gd` (autoload
`VistaSettings`) is the single source of truth for every budget.

## Build order (`world_c_root.build_world`)

```
HUD (loading screen)
  ↓
VistaAtmosphere._ready()        environment, sun, sky, fog, mist
  ↓
VistaTerrain.prepare(seed)      sizes + noise from the quality tier
VistaTerrain.build_heightmap()  ~0.4–2.5 s, reports progress
  ↓
VistaHydrology.carve()          traces rivers, carves hm, floods lakes
  ↓
VistaTerrain.build_meshes()     LOD chunks (reads the carved hm)
VistaTerrain.build_collision()  one HeightMapShape3D for the whole world
  ↓
_find_spawn()                flat, low, near water
VistaPlayer.setup(self, terrain)
  ↓
VistaVegetation.build()         MultiMesh per chunk + player-following grass
  ↓
VistaTouchControls + VistaSettingsMenu + VistaHud.attach()
```

Every stage is a coroutine that awaits between slices, which is what keeps the
window responsive while a 1600 m world is generated.

## Data contracts

Keep these seams stable; if you change one, change every caller in the same
commit.

### VistaTerrain
```gdscript
hm: PackedFloat32Array     # heightfield, index = z * hm_n + x, spacing `cell`
hm_n, cell, half           # samples per side, metres per sample, world_size/2
min_h, max_h, snow_line, tree_line

height_at(x, z) -> float        # bilinear, smooth; gameplay and placement
height_at_tri(x, z) -> float    # exact triangle plane; matches mesh AND collider
normal_at(x, z) -> Vector3
slope_at(x, z) -> float         # 0 flat, 1 wall
in_bounds(x, z, margin) -> bool
sample_forest_mask(x, z) -> float
carve_waterway(x, z, radius, bed_y, bank_slope)   # only ever lowers
flatten(x, z, radius, strength)
_recompute_bounds()             # call after anything that changes hm
```

`height_at_tri` is not a nicety. The chunk mesh and `HeightMapShape3D` both
triangulate each cell on the **p10–p01 diagonal**; the smoke test asserts the
collider matches the rendered mesh to under 5 cm, and it currently reports
0.000 m. If you change the mesh winding, change that function too.

### VistaHydrology
```gdscript
rivers: Array[Dictionary]   # points, widths, depth, bed_y, water_y
lakes: Array[Dictionary]    # level, cells, center, radius
water_y_near(x, z) -> float # -INF when there is no water
```

Routing happens on a half-resolution copy of the heightfield. Naive greedy
descent dies in the first hollow it meets — `_fill_pits` plus the expanding-ring
escape in `_trace` is what makes rivers hundreds of metres long. Do not remove
either without checking the smoke test's "longest river" line.

### VistaAtmosphere
```gdscript
env: Environment
set_base_height(h)      # where the fog sits
attach_camera(cam)      # fov + far plane follow VistaSettings
set_time(hours)
time_changed(hours)     # signal
```

### VistaSettings
Every visual budget comes from `VistaSettings.tier()`:
`grid, quads, lods, render_scale, msaa, aa, shadow_size, shadow_quality,
shadow_distance, ssao, ssil, ssr, sdfgi, glow, vol_fog, mist, veg, grass,
water, far, lod_range`.

Never hard-code a density, distance or sample count anywhere else. If a new
system needs a budget, add the key to all four tiers.

The autoload stays **inert** (`activate(false)`) until a World D — Vista scene boots, so
it can never overwrite World A's or World B's renderer state.

## Rules for anyone extending World D — Vista

1. **Stay in the namespace.** `scripts/vista/vista_`, `shaders/vista_*`,
   `Vista*` class names, `vista_` input actions, `user://vista_settings.cfg`.
   The only shared files World D — Vista touches are `project.godot` (one autoload line),
   `README.md`, `COORDINATION.md` and this document.
2. **No binary assets, no scene sprawl.** `vista_world.tscn` and
   `vista_player.tscn` are three nodes each; everything else is built in code
   so two people editing the same scene cannot clobber each other.
3. **Run the smoke test before you push.**
4. **Shaders are data-driven.** No magic number in GLSL that a quality tier
   should control.
5. **Mobile is the floor.** Anything that allocates per frame or loops over the
   whole world in `_process` is a bug.

## Where to extend

- **New biome** — `VistaTerrain.sample_landform()` + the masks in the terrain shader.
- **New water body type** — `VistaHydrology._make_river()` produces the dictionaries;
  `_append_river_strip()` turns them into geometry.
- **Weather** — `VistaAtmosphere` already owns the colour ramp; drive fog density,
  cloud cover and sun energy from a state machine.
- **Gameplay** — `VistaPlayer` is a plain `CharacterBody3D`; add interaction
  raycasts against `terrain.collision_body`.

## Testing

```bash
godot --headless --path . res://tests/vista_smoke_test.tscn
godot --headless --path . res://tests/vista_smoke_test.tscn -- --quality=3 --flora=3
```

53 checks: terrain relief and biome split, rivers/lakes/ponds, the moisture and
water-level fields, per-species flora counts, ground-cover placement, lily pads
on water, reeds at the shoreline, plants below the snow line and on the terrain
surface, collider-versus-mesh agreement, player grounding, the pause menu, the
touch toggle, and a live rebuild when the quality tier changes.

## Known limits

- `HeightMapShape3D` collision is one flat grid for the whole world. It does not
  follow LOD, which is correct but means the collider is always full resolution.
- Grass is a single disc that follows the player and re-scatters every 14 m.
  Trees are per-chunk MultiMeshes with distance culling.
- Rivers do not merge into a delta; each trace is independent.
- No audio yet — there are no binary assets to put in it.
- **Not verified on a GPU.** The shaders are written for Godot 4's shader
  language and every GDScript path is exercised headless, but the headless
  renderer is a dummy: shader compilation and the final look (fog density, snow
  line, water colour, LOD popping) have not been seen rendered. Treat the numeric
  defaults as a starting point.
