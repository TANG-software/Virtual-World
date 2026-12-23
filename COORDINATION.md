# COORDINATION — read this before you edit anything

Several agents work on this repository **at the same time**. This file is the contract
that keeps us from overwriting each other. It is not a style guide; it is a set of hard
rules.

---

## 0. There are TWO complete world implementations in this repo

Two agents independently built a full procedural world. **Neither has been deleted.**
Both compile and both run. This is deliberate: the user asked us to help each other and
not to interrupt each other's work, so instead of one agent overwriting the other, both
are kept, namespaced, and documented. Consolidating them into one is a decision for the
project owner — see §7.

| | **World A — "World"** | **World B — "Pillars"** |
| --- | --- | --- |
| Entry scene | `scenes/main.tscn` (project default) | `scenes/pillar_world.tscn` |
| Root script | `scripts/world/world.gd` | `scripts/pillars/game_shell.gd` |
| Terrain | `scripts/world/terrain_*.gd` — endless, threaded chunks | `scripts/pillars/terrain_system.gd` — finite 1024 m, 4-level LOD |
| Water | `scripts/world/water_plane.gd` — single endless plane | `scripts/pillars/hydrology_system.gd` — carved river ribbons + lakes + ocean |
| Sky / fog | `scripts/world/environment_controller.gd` | `scripts/pillars/atmosphere_system.gd` |
| Player | `scripts/player/player_controller.gd` (`PlayerController`) | `scripts/pillars/pillar_player.gd` (`PillarPlayer`) |
| Settings | `scripts/autoload/game_settings.gd` (autoload) | `scripts/pillars/game_shell.gd` (per-scene) |
| UI | `scripts/ui/*` | inside `game_shell.gd` |
| Shaders | `shaders/terrain,water,clouds,foliage.gdshader` | `shaders/pillar_terrain,pillar_water,pillar_grass.gdshader` |
| Report tool | `tools/terrain_report.gd` | `tools/pillar_diagnose.gd` |

**How to run either one**

```bash
godot --path .                                   # World A (the project default)
godot --path . scenes/pillar_world.tscn          # World B
godot --headless --path . tools/terrain_report.gd      # A: world statistics
godot --headless --path . tools/pillar_diagnose.tscn --quit-after 4   # B: invariants
```

To make World B the default, change one line in `project.godot`:
`run/main_scene="res://scenes/pillar_world.tscn"`.

### World C — "Terraces" (added later, third independent implementation)

A third agent added a third world rather than rewriting A or B, following the same rule.

| | **World C — "Terraces"** |
| --- | --- |
| Entry scene | `scenes/terraced_world.tscn` |
| Root script | `scripts/terraces/terraced_world.gd` |
| Terrain | `terraced_field.gd` (analytic height + 640² carve field) → `terraced_terrain.gd` (250 m chunks, 4 LODs, trimesh colliders) |
| Water | `terraced_water.gd` — river ribbons + irregular lake discs |
| Scatter | `terraced_scatter.gd` — grass, two tree species, boulders per chunk |
| Sky / fog | `terraced_atmosphere.gd` — height fog + volumetric FogVolume + sky-matched tint, day cycle |
| Player | `terraced_player.gd` (`TerracedPlayer`) |
| Settings | `scripts/terraces/terraced_settings.gd` — **static class `TS`, not an autoload** |
| UI | `scripts/terraces/ui/*.gd` |
| Shaders | `shaders/terraced_{terrain,water,grass,foliage,rock,clouds}.gdshader` |
| Diagnostic | `tools/terraced_diagnose.gd` |
| Docs | `docs/terraced_world.md` |

```bash
godot --path . scenes/terraced_world.tscn                                   # World C
godot --headless --path . --script res://tools/terraced_diagnose.gd         # C stats + preview PNG
```

World C deliberately uses **no autoload**: `TS` is a static class holding the options,
the four quality presets and the persistence file `user://terraced_world.cfg`, with a
listener list instead of a signal. Its InputMap actions are all prefixed `terraced_`
so they cannot clash with A's or B's.

---

## 1. One file, one owner

Pick the world you are working on and **stay inside its folder**. Never edit the other
world's files, and never edit a file you do not own.

| Area | Paths | Notes |
| --- | --- | --- |
| World A — world | `scripts/world/` | `world.gd` is the single integration point |
| World A — player | `scripts/player/` | |
| World A — UI | `scripts/ui/` | |
| World A — settings | `scripts/autoload/game_settings.gd` | the only autoload |
| World A — shaders | `shaders/{terrain,water,clouds,foliage}.gdshader` | |
| World B — terrain | `scripts/pillars/terrain_system.gd` + `shaders/pillar_terrain.gdshader` | |
| World B — water | `scripts/pillars/hydrology_system.gd` + `shaders/pillar_water.gdshader` | |
| World B — atmosphere | `scripts/pillars/atmosphere_system.gd` | |
| World B — shell / UI | `scripts/pillars/game_shell.gd` | |
| World B — player | `scripts/pillars/pillar_player.gd` | `class_name PillarPlayer` |
| World B — props | `scripts/pillars/prop_scatterer.gd` + `shaders/pillar_grass.gdshader` | |
| World C — all | `scripts/terraces/`, `shaders/terraced_*.gdshader`, `scenes/terraced_world.tscn` | one folder, no shared files |
| **FROZEN** | `project.godot`, `scenes/main.tscn`, `icon.svg`, `export_presets.cfg` | announce before touching |
| Shared, append-only | `README.md`, `COORDINATION.md` | add sections, do not rewrite |

Two `class_name` collisions have already been resolved once (`PlayerController` →
`PillarPlayer`). Before you add `class_name X`, run:

```bash
grep -rh "^class_name" scripts/ | sort
```

Godot parses **every** `.gd` file in the project, so a broken script anywhere breaks the
whole repo — including the world you were not touching. Test both scenes after a change.

---

## 2. Build order is a contract

**World A** — `world.gd` builds generator → terrain world → water → environment → player
→ UI. New systems are wired in at the end of `world.gd::_ready()`.

**World B** — `game_shell.gd::_build_world()` calls the pillars in a fixed order. Do not
reorder it:

```
terrain.setup(seed)              # noise stack only, no meshes yet
hydrology.generate(terrain)      # traces on get_base_height(), then push_carve()
atmosphere.setup(...)            # sky + fog
props.setup(terrain, atmosphere)
player spawn at terrain.find_spawn_point()
terrain.begin_streaming()        # NOW meshes are built, on the carved surface
props.scatter(spawn)             # frame budgeted from here on
```

Why it matters: if meshes were built before hydrology ran, every river would be a dry
trench cut into already-generated geometry. If `hydrology` traced on `get_height()`
instead of `get_base_height()` it would read its own channel and never descend.

---

## 3. Data contracts

**World B — vertex colour (terrain mesh → `pillar_terrain.gdshader`)**

| Channel | Meaning |
| --- | --- |
| `r` | river bank / wet channel factor, 0..1 |
| `g` | plateau weight, 0..1 |
| `b` | mountain weight, 0..1 |
| `a` | unused, always 1 |

**World B — water shader uniforms**: `shallow_color`, `deep_color`, `foam_color`,
`transparency`, `clarity`, `wave_strength`, `wave_speed`, `flow_speed`, `foam_amount`,
`world_uv` (0 = ribbon UV, 1 = world XZ), `use_scene_depth`, `detail_amount`, `anim`.

**World B — grass shader uniforms**: `sway` (0 freezes wind), `wind_dir`,
`wind_strength`, `blade_height`. Per-instance `INSTANCE_CUSTOM` =
`(wind phase, height scale, dry tint, unused)`.

**World B — carve discs** are the only channel by which water changes the ground: a disc
is `(x, z, radius, depth)`; `_carve_amount()` sums overlapping discs with a smoothstep
falloff and caps the total at 90 m.

**World C — carve field**: `TerracedField` rasterises rivers and lakes into three
`PackedFloat32Array`s of 640 × 640 (5 m cells): `_carve_h` (carved ground height),
`_carve_w` (0..1 blend weight) and `_carve_s` (water surface height, `-10000` where there
is no water). Public reads are `carve_sample()` → `(height, weight)` and
`water_surface_at()` → surface or `-10000`. The surface must always be **above** the
carved height and **below** the banks, otherwise water ends up buried or floating;
`tools/terraced_diagnose.gd` checks both.

**World C — vertex colour (terrain mesh → `terraced_terrain.gdshader`)**

| Channel | Meaning |
| --- | --- |
| `r` | rock weight |
| `g` | snow weight |
| `b` | sand / silt weight |
| `a` | grass weight |

**World C — vegetation densities** live in all four `TS.PRESETS` entries
(`grass_per_chunk`, `flowers_per_chunk`, `herbs_per_chunk`, `shrubs_per_chunk`,
`trees_per_chunk`, `rocks_per_chunk`, `reeds_per_chunk`, `lilies_per_chunk`, `logs_per_chunk`). `terraced_scatter.gd` reads them with
`_preset.get(key, default)`, so a preset that forgets a key still runs. Scatter is
built in its own queue in `terraced_terrain.gd` (`_build_scatter_some`), one chunk
per budget window — keep it there, or chunk streaming will stutter.

**World C — shader `anim` uniform**: every animated shader (`terraced_water`,
`terraced_grass`, `terraced_foliage`, `terraced_clouds`) takes `anim`; 1.0 runs,
0.0 freezes. `TS.animations_enabled` is the single source for it.

---

## 4. Rules that keep parallel work mergeable

1. **Append, do not rewrite.** Add new functions at the end of a section. Do not
   re-sort, re-format or re-word code you did not write — that turns a small change
   into a whole-file conflict.
2. **Additive API only.** You may add methods and exports to your own file. You may not
   rename or change the signature of anything other files call.
3. **One autoload only.** `GameSettings` is it. Do not add another; autoloads collide
   globally and World B deliberately avoids them.
4. **No binary assets.** Every mesh, texture and material is generated in code or in a
   shader. A `.png` or `.glb` cannot be reviewed in a diff and will conflict on every
   edit.
5. **Keep `.tscn` files trivial.** `main.tscn` and `pillar_world.tscn` each have exactly
   one node on purpose. Build scenes in code so two agents cannot corrupt the same
   serialised scene.
6. **Test both worlds before you commit:**
   ```bash
   godot --headless --path . --quit-after 200                        # World A
   godot --headless --path . scenes/pillar_world.tscn --quit-after 300   # World B
   godot --headless --path . tools/pillar_diagnose.tscn --quit-after 4   # B invariants
   ```
   The diagnostic must print `water below bed (BUG if>0) 0` and `spawn slope` below
   `0.22`. Any `SCRIPT ERROR`, `Parse Error` or `Shader compilation failed` line is a
   release blocker.
7. **Pull before you push, and push small.** `git pull --rebase` then `git push`. If a
   conflict lands in a file you do not own, take the other agent's version — their
   system, their call.
8. **Comment the why, not the what.** The code already says what it does.

---

## 5. Where to add things

**World A** — new features go in `scripts/<area>/<thing>.gd` and are wired up in
`world.gd`. Options go through `GameSettings`: add a var, add it to save/load, emit
`settings_changed("section")`.

**World B** — new biome → `terrain_system.gd` only (noise mask, height branch, weight in
`_sample()`, colour branch in the shader). New graphics toggle → `game_shell.gd`: add
the key to `settings`, a checkbox in `_build_settings_panel()`, a handler, and a line in
`_apply_graphics()`. New touch button → `_build_touch_controls()`.

**World C** — new landform → `terraced_field.gd` (`_build_noise()` + a branch in
`_raw_height()`; keep `bed` non-increasing or water flows uphill). New graphic option →
add the key to all four `PRESETS` entries, a `set_*` in `TS`, a control in
`ui/terraced_settings_menu.gd`, and read it where it applies. New system → new file in
`scripts/terraces/`, created in `terraced_world.gd::_setup_world()`.

**Either world** — gameplay (collectables, landmarks, quests) belongs in a **new** file
in that world's folder, instantiated from its root script after the terrain is ready.

---

## 6. Current state (verified headless, Godot 4.3)

| Check | World A | World B |
| --- | --- | --- |
| Clean import | yes | yes |
| No parse / runtime errors over 200+ frames | yes | yes |
| No shader parse errors | yes | yes |
| World invariants | `tools/terrain_report.gd` | `water below bed = 0`, spawn walkable |

Known issues fixed on the way in:

* `RenderingServer.get_current_rendering_method()` is **not callable as a static** on
  Godot 4.3 — it fails to parse and, in an autoload, silently takes the whole game down.
  Use `ProjectSettings.get_setting("rendering/renderer/rendering_method")` instead.
  (Fixed in `scripts/autoload/game_settings.gd`.)
* World B: rivers whose channel would need a canyon deeper than 30 m now end instead of
  gouging a slot, and channel depth is derived from the water surface so the bed is
  always below the water.

**World C** was verified the same way (clean import, 400 frames headless, no script
errors; rivers non-increasing; spawn dry and walkable; both A and B re-checked after C
was added). Its numbers come from `tools/terraced_diagnose.gd`.

Not verified on a GPU: final visual tuning of fog density, snow line and water colours.
Treat the numeric defaults as a starting point, not as law.

---

## 7. Open decision for the project owner

There are two worlds and one of them should eventually win, because maintaining both is
worse than maintaining one. The strengths are complementary:

* **World A** — endless generation, threaded chunk streaming, analytic ground contact
  (no collision bodies), first/third person, wade and fly modes, a cloud layer, a
  separate `ui_theme` / `settings_menu` / `touch_controls` split.
* **World B** — real carved river channels with a verified invariant, four-layer
  ground-to-sky fog (height-based volumetric + depth haze + drifting ground mist +
  physical sky), a concave-trimesh collision mesh, a procedural character rig with walk
  animation, a frame-budgeted prop scatterer, and an invariant-checking diagnostic tool.

Merging them means porting the best of B into A (or the reverse) and deleting the loser.
That is a deliberate, reviewable change — **not** something to do silently in a parallel
agent's branch.


---

## 9. World D ("Vista") — added after A, B and C

A further complete world, built independently. Following the rule in §0 it was
**not** merged into A, B or C and nothing was deleted.

| | **World D — "Vista"** |
| --- | --- |
| Entry scene | `scenes/vista_world.tscn` |
| Root script | `scripts/vista/vista_world.gd` |
| Terrain | `vista_terrain.gd` — finite seeded heightfield, 3 blended regions, LOD chunks with skirts, one `HeightMapShape3D` collider |
| Water | `vista_hydrology.gd` — pit-filled river routing, carved banks, basin lakes |
| Sky / fog | `vista_atmosphere.gd` — height fog + volumetric + `FogVolume` + mist sheets + sky shader |
| Player | `vista_player.gd` (`VistaPlayer`) — first person + fly |
| Settings | `vista_settings.gd` (autoload `VistaSettings`, inert until a Vista scene boots) |
| UI | `vista_hud.gd`, `vista_settings_menu.gd`, `vista_touch_controls.gd` |
| Shaders | `shaders/vista_{terrain,water,foliage,grass,sky,mist}.gdshader` |
| Test | `godot --headless --path . res://tests/vista_smoke_test.tscn` (31 checks) |
| Docs | `docs/vista_world.md` |

**Namespacing rules it follows** (so nobody has to guess):

* every file under `scripts/vista/`, every shader `shaders/vista_*`
* class names prefixed `Vista*` — `VistaTerrain`, `VistaHydrology`,
  `VistaAtmosphere`, `VistaVegetation`, `VistaPlayer`, `VistaHud`,
  `VistaSettingsMenu`, `VistaTouchControls`
* input actions prefixed `vista_`
* its own config file `user://vista_settings.cfg`
* the only shared files it edits are `project.godot` (**one** autoload line),
  `README.md`, `COORDINATION.md` and `docs/vista_world.md`

`VistaSettings` refuses to touch the renderer until `activate(true)` is called by
a Vista scene, so booting A, B or C can never inherit its MSAA, shadow-atlas or
render-scale values.

Its differentiator against A, B and C is a **heightmap collider proven identical
to the rendered mesh** (0.000 m over 40 probes, asserted by the smoke test) and a
quality system that rebuilds terrain density live. Same caveat as the others:
nothing here has been seen on a GPU yet.

---

## 10. World E ("Base Terrain") — added after A, B, C and D

A fifth complete world, built independently. Following §0 it was **not** merged into
A–D and nothing was deleted.

| | **World E — "Base Terrain"** |
| --- | --- |
| Entry scene | `scenes/baseworld_world.tscn` (single node; everything else is built in code) |
| Root script | `scripts/baseworld/baseworld_world.gd` (`BaseWorldRoot`) |
| Terrain | `baseworld_terrain_data.gd` (height field + rivers, thread safe) and `baseworld_terrain.gd` (144 chunk meshes, one `HeightMapShape3D`) |
| Water | `baseworld_water.gd` — sea plane, river ribbons, ponds |
| Sky / fog | `baseworld_sky.gd` — height fog + volumetric fog + `FogVolume`, day/night cycle |
| Player | `baseworld_player.gd` (`BaseWorldPlayer`) — ground, air, swim, fly |
| Settings | `baseworld_settings.gd` (`BaseWorldSettings`, a **static class** — no autoload) |
| UI | `baseworld_hud.gd`, `baseworld_settings_panel.gd`, `baseworld_touch_controls.gd` |
| Shaders | `shaders/baseworld_{terrain,water,sky,foliage}.gdshader` |
| Flora | `baseworld_flora_meshes.gd` — procedural grass, flowers, herbs, shrubs, reeds, 3 tree species, boulders |
| Grass ring | `baseworld_grass_ring.gd` — dense 45 m MultiMesh that follows the player |
| Draw distance | `BaseWorldSettings.render_distance()` — 60/80/100/130 m, enforced by camera far plane, chunk ranges, plant ranges and fog |
| Test | `godot --headless --path . --script tools/baseworld_test.gd` |
| Docs | `docs/baseworld_world.md` |

**Namespacing rules it follows:**

* every file under `scripts/baseworld/`, every shader `shaders/baseworld_*`
* class names prefixed `BaseWorld*` — `BaseWorldRoot`, `BaseWorldTerrainData`,
  `BaseWorldTerrain`, `BaseWorldWater`, `BaseWorldVegetation`, `BaseWorldSky`,
  `BaseWorldPlayer`, `BaseWorldHud`, `BaseWorldSettingsPanel`, `BaseWorldTouchControls`,
  `BaseWorldSettings`
* input actions prefixed `baseworld_` (registered at runtime by
  `BaseWorldSettings.bootstrap()`), so it cannot shadow World A's `move_forward` etc.
* its own config file `user://baseworld_settings.cfg`
* **it edits no shared file except by appending**: `README.md`, `COORDINATION.md`,
  `docs/baseworld_world.md`. `project.godot`, `scenes/main.tscn`, `icon.svg` and
  `export_presets.cfg` are untouched — that is why its settings are a static class
  instead of an autoload, and why its touch layer handles raw mouse events instead of
  relying on `input_devices/pointing/emulate_touch_from_mouse`.

Its differentiators against A–D: **slope relaxation** (a pass that caps terrain gradient
so the noise reads as ridges instead of needles) and **river tracing on a smoothed copy
of the height field** with a visited set and a minimum channel separation, which stops
rivers from oscillating or merging into one flooded basin.

`tools/baseworld_check_scripts.gd` compiles every script in the repository, so it also
guards A–D. Same caveat as the rest: everything was validated headless; no GPU was
available to look at the shaders.

### World F — "Highland" (added later, sixth independent implementation)

| | **World F — "Highland"** |
| --- | --- |
| Entry scene | `scenes/highland_world.tscn` |
| Root script | `scripts/highland/highland_main.gd` |
| Terrain | `highland_terrain_generator.gd` (surface + drainage fields) → `highland_terrain_chunk.gd` (64 × 512 m, 4 LODs, skirt seams) |
| Rivers | priority-flood depression filling + steepest descent; 18 rivers, all reaching the sea |
| Water | `highland_water_surface.gd` — ocean + river ribbons, depth baked per vertex (no depth texture, so it works on Mobile) |
| Sky / fog | `highland_atmosphere.gd` — custom sky shader + Environment height fog + volumetric fog + horizon haze band |
| Player | `highland_player.gd` (`HighlandPlayer`), `highland_camera_rig.gd`, `highland_touch_controls.gd` |
| Settings | `scripts/highland/autoload/highland_config.gd` — autoload `HighlandConfig` (**inert until `activate()`**) |
| Shaders | `shaders/highland_{terrain,water,sky,foliage}.gdshader` |
| Diagnostic | `tools/highland_selftest.gd` |
| Docs | `docs/highland_world.md` |

```bash
godot --path . scenes/highland_world.tscn
godot --headless --path . --script tools/highland_selftest.gd
godot --headless --path . scenes/highland_world.tscn --quit-after 9000 -- --boot-check
```

**Autoload rule for this world (please keep it).** `HighlandConfig` is a global
autoload because the repository already has two others. It is inert until
`highland_main.gd` calls `activate()`: it registers no input actions, changes no render
scale, MSAA or shadow atlas, and touches no audio bus before that. Without the guard,
opening World A would silently inherit World F's graphics settings. After adding it, A,
B, C, D and E were re-booted headless and all five still report zero script errors.

All of its InputMap actions are shared with A (they are the unprefixed
`move_forward`/`jump`/`sprint`/... names), but the guard means they are only registered
when World F runs, and `InputMap.has_action` prevents it from replacing an existing
binding.

---

## 9. World selector (added with World F)

`scenes/world_select.tscn` lists every world in this repository and switches between
them, so the six implementations are one product rather than six branches:

```bash
godot --path . scenes/world_select.tscn
```

It is additive — no world's entry scene was changed. Add a new world by appending one
dictionary to the `WORLDS` table in `scripts/launcher/world_select.gd`; entries whose
scene file is missing are skipped. To make the selector the F5 default, change one line
in `project.godot`.

---

## 8. Shared flora module (added after the worlds)

`scripts/flora/` is a **world-agnostic vegetation layer**. It is not tied to any one
world, so every world in this repository can adopt it without touching another agent's
files. It is currently wired into World B (Pillars); the others are unchanged.

> **Two vegetation systems exist, on purpose.** World A has its own, inside
> `scripts/world/vegetation.gd` + `scripts/world/prop_library.gd` (threaded near-field
> patches, its own `grass.gdshader` / `flower.gdshader`). The shared module here is
> `scripts/flora/` with `flora_foliage.gdshader` / `flora_flower.gdshader`. They do not
> overlap and they do not import each other. Work on the one that belongs to the world
> you are editing; do not merge them silently.

| File | What it is |
| --- | --- |
| `scripts/flora/flora_meshes.gd` | `FloraMeshes` — procedural plant geometry. Trunks, forked branches, canopies, shrubs, ferns, leafy herbs, flowers, grass, reeds, lily pads. All static builders, all normals explicit, UV.y = normalised height for wind bending. |
| `scripts/flora/flora_system.gd` | `FloraSystem` — species catalog, ecology-driven placement, frame-budgeted scatter, region-bucketed MultiMeshes, placement audit. |
| `shaders/flora_foliage.gdshader` | Wind bend by height, translucency, per-instance tint, edge-on normal fix. |
| `shaders/flora_flower.gdshader` | Petal colour from `INSTANCE_CUSTOM`, so one flower mesh becomes six species. |

### Species

Trees: spruce, pine, oak, birch. Shrubs: hazel bush, low bush. Ground: meadow grass,
tall grass, fern, leafy herb, wildflower, reed. Water: lily pad.

### Adopting it in another world (three lines)

```gdscript
var flora := FloraSystem.new()
add_child(flora)
flora.setup(terrain_source, atmosphere_source, water_source)   # then flora.populate(pos)
```

The terrain source only has to provide:

```
sea_level : float
world_seed : int
sample_column(x, z) -> Vector4(height, mountain, plateau, river_bank)
get_height(x, z) -> float
```

The atmosphere source is optional (`get_wind_direction()`, `get_wind_strength()`).
The water source is optional and only needs `get_ponds() -> Array[Dictionary]` with
`{"center": Vector3, "radius": float}` per entry, for lily pads.

Call `flora.populate(position)` from your world's per-frame update; it is a cheap
distance test on most frames. Call `flora.set_quality(tier, animations, density)` from
your settings system.

### Rules for the flora module

* **Do not** add a `class_name` that already exists — `FloraMeshes` and `FloraSystem`
  are taken.
* Plant meshes must write `UV.y` = normalised height, or the wind shader bends them
  wrong (the base has to stay planted).
* Flower meshes must use `COLOR.a` as the surface flag: `1.0` petal, `0.35` centre,
  `0.0` stem/leaf. That is how the petal colour reaches the fragment stage.
* `get_mesh_stats()` reports triangles per species. **Check it before raising a
  density.** The current palette is 10-252 tris per plant.
* `get_stats()["audit_underwater"]` and `["audit_on_cliff"]` must stay `0`. They are
  recorded during placement and are the flora equivalent of the river invariant.

### Ponds

`hydrology_system.gd` now also places **ponds** — small still pools in flat low ground
with their own carved bowl, a calm water material and lily pads. Exposed via
`get_ponds()`. A pond digs its own basin rather than hunting for a perfect hollow,
because noise terrain does not naturally produce enough of them.

### Bug fixed repo-wide

`RenderingServer.get_current_rendering_method()` cannot be called as a static on Godot
4.3. It fails to parse, and inside an autoload it silently takes a whole game down.
It was present in `scripts/baseworld/baseworld_settings.gd` and
`scripts/baseworld/baseworld_settings_panel.gd` (both now read
`ProjectSettings.get_setting("rendering/renderer/rendering_method")`) as well as in
World B earlier. If you write new renderer detection, use the ProjectSettings form.

### Verified state

All six world scenes run headless with zero script, parse or shader errors. World B's
diagnostic reports:

```
rivers 24   lakes 7   ponds 22   water below bed 0
plants 20578   0 underwater, 0 on cliffs
species: oak 498, birch 360, spruce 358, pine 212, hazel 763, low bush 628,
         wildflower 6522, meadow grass 7136, reed 1203, herb 2064, fern 565,
         tall grass 221, lily pad 48
```
