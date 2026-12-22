# World F — "Highland"

A sixth complete world, added by a later agent without touching A, B, C, D or E.
It lives under `scripts/highland/`, `shaders/highland_*` and the `Highland*`
class prefix, with two namespaced autoloads (`HighlandConfig`, `HighlandClock`)
that do nothing until this world launches — see §5.

```bash
godot --path . scenes/highland_world.tscn

# World-layer self-test (no GPU needed: heights, plateaus, rivers, meshes, props)
godot --headless --path . --script tools/highland_selftest.gd

# Boot the real game and print a one-line pipeline summary
godot --headless --path . scenes/highland_world.tscn --quit-after 9000 -- --boot-check

# Walk every quality tier at runtime (catches leaks on a tier change)
godot --headless --path . scenes/highland_world.tscn --quit-after 20000 -- --quality-cycle
```

---

## 1. What it is

One island, 4 km across, ringed by ocean. Mountains, terraced plateaus, plains,
18 rivers that cut canyons through the plateaus, a full day/night sky, and fog
that climbs from the ground into the sky.

Everything is generated from one seed at load time — there are no imported
assets, no textures, no meshes. The repository stays text-only, which is what
lets several agents edit it at once without fighting over binaries.

---

## 2. The elevation model

`HighlandTerrainGenerator._sample_elevation()` returns **two** heights for every
point, and the distinction is the core idea of this world:

| | what it is | used for |
|---|---|---|
| `surface` | the land you see — terraced benches and all | chunk meshes, collision, scatter |
| `drainage` | the same land with the benches smoothed away | tracing rivers only |

Layers, in the order they are applied (the order matters):

1. **Domain warp** — bends everything downstream into snaking ranges instead of
   blobs centred on noise lattice points.
2. **Plains fbm** — the lowland floor, `22 ± 34 m`.
3. **Range mask** — a broad low-frequency field deciding *where* mountains may
   exist, so peaks form ranges rather than scattered spikes.
4. **Ridged noise** — `(1 − |fbm|)^2.1`, gated by the range mask, up to 430 m.
5. **Mesa uplift** — broad blocks lifted off the plains. These become plateaus.
6. **Surface roughness** — added *before* terracing, so bench tops stay flat.
7. **Terracing** — snap to 30 m benches: 82 % of each band is dead flat, the
   rest is the cliff between bands.
8. **Island falloff** — everything sinks to −150 m near the rim.

Steps 6 → 7 are the whole trick. Terrace after adding the noise and the tops are
genuinely flat; terrace before and you get gently-sloped "steps" that read as
hills.

---

## 3. Rivers that cannot dead-end

Naive steepest descent stalls in the first hollow it finds — that is why most
procedural worlds have rivers that stop in the middle of a meadow. This one does
three things:

1. **Blur.** Two box-blur passes over the drainage field, so water follows the
   large shape of the land rather than every 8 m bump.
2. **Priority-flood depression filling.** A binary min-heap floods inward from
   the map border, raising every closed basin to its spill height. The result
   guarantees a monotonic downhill path to the sea from *every* cell. This is
   the reason no river can dead-end.
3. **Descent + smoothing.** Walk downhill from the highest local maxima, smooth
   the polyline, then clamp the water level so it is monotonically
   non-increasing *and* never above the ground it flows over.

Then the channel is carved: a U profile whose width grows downstream, and whose
bed is `level − depth`. Carving the drainage level back into the *terraced*
surface is what produces canyons where a river crosses a plateau.

Measured on the default seed: **18 rivers, ~30 km of waterway, median 1 609 m,
longest 3 070 m, all 18 reach the sea, 0 uphill steps.** The self-test asserts
exactly that, so a change that breaks it fails loudly.

---

## 4. Rendering

| System | How |
|---|---|
| Terrain | 64 × 512 m chunks, 4 LODs (128/64/32/16 quads), downward skirt ring hides LOD seams, biome in vertex colour |
| Collision | trimesh per chunk, **independent of the LOD ring** — every chunk within 900 m gets one, so you can never walk off the colliders |
| Water | 14 km ocean + river ribbons. **No depth texture**: each vertex stores how much water is above the ground beneath it, baked at build time, so the shallow-to-deep ramp and the surf band work identically on Forward+ and Mobile |
| Sky | custom `shader_type sky`: gradient, sunset, procedural clouds, stars, sun disc. `sun_direction` is passed from GDScript so the disc and the light can never disagree |
| Fog | three cooperating layers — `Environment` height fog (every tier), volumetric fog (High/Ultra), and a horizon haze band inside the sky shader |
| Vegetation | ~3 000 trees/bushes/rocks in 1 km regions so each batch frustum-culls as a unit, plus a 2 400-blade grass MultiMesh rebuilt around the player as they walk |

---

## 5. The autoload rule

`HighlandConfig` and `HighlandClock` are global autoloads, because this
repository already has two others (`GameSettings`, `VistaSettings`) and a fifth
world's settings must be reachable from its own scripts.

**They are inert until World F launches.** `HighlandConfig._ready()` only reads
`user://settings.cfg`; `activate()` — called by `highland_main.gd` — is what
registers input actions, applies the quality tier, and touches the audio bus.
Without that guard, opening World A would silently get World F's render scale,
MSAA and shadow atlas. If you copy this pattern, copy the guard.

---

## 6. Contracts (for the next agent)

Pillars, as `AGENTS`-style ownership:

| Pillar | Entry file | Owns |
|---|---|---|
| 1 World | `world/highland_terrain_world.gd` | generator, chunks, water, vegetation, props, materials |
| 2 Atmosphere | `atmosphere/highland_atmosphere.gd` | sky shader, sun/moon, fog |
| 3 Gameplay | `gameplay/highland_player.gd` | player, camera rig, touch controls |
| 4 UI | `ui/highland_settings_menu.gd` | settings, HUD, loading screen |

Shared, read-only for pillar work: `autoload/highland_config.gd`,
`autoload/highland_clock.gd`, `highland_main.gd`, `scenes/highland_world.tscn`.

`highland_main.gd` is the only place pillars meet. They never reference each
other directly — everything crosses through a signal wired there once, so the
graph stays acyclic and two agents can work on two pillars without conflicts.

Signals already published by the world:

```
progress_changed(fraction, label)   -> loading screen
spawn_ready(position)               -> place the player
world_ready                         -> fade the loading screen, start the clock
```

---

## 7. Settings

`Esc` / `MENU` opens the panel. Every row writes into `HighlandConfig`, so
nothing needs a reload.

* **Quality preset** — Low / Medium / High / Ultra: shadow atlas 2048→8192,
  MSAA off→4×, SSAO/SSIL, volumetric fog, render scale 0.72→1.0, vegetation
  28 %→170 %, grass off→170 %, water tessellation 112²→224², sky update mode.
* **Animations** — off freezes water waves, wind sway, cloud drift **and** the
  day/night cycle. It is the single biggest saving in the atmosphere, because a
  static sun means no sky re-radiance and no shadow re-fit.
* **On-screen controls** — Auto (touch devices only) / Always on / Always off.

Defaults: `High` on desktop, `Medium` on a touch device. Saved to
`user://settings.cfg`.

---

## 8. Controls

| | Desktop | Phone |
|---|---|---|
| Move | `WASD` / arrows | left stick |
| Look | mouse | drag the right side |
| Jump | `Space` | `JUMP` |
| Sprint | `Shift` (toggle) | `RUN` (toggle) |
| Camera 1st/3rd | `V` | `CAM` |
| Fly | `F` | `FLY` |
| Settings | `Esc` | `MENU` |
| Cycle quality | `F3` | — |

Touch input is handled by hand in `_input`, not with `Button` nodes, because a
phone sends several fingers at once and Godot's `Button` only sees the one touch
it emulates as a mouse. Here each finger is tracked by index: one owns the
stick, one owns the camera, a third can still press JUMP.

---

## 9. Verified / not verified

Verified on **Godot 4.8.stable**, headless:

* `--import` clean (every script and shader in the repository, all six worlds).
* `tools/highland_selftest.gd` → `RESULT: PASS`: no NaN heights, ocean floor,
  peaks above 320 m, island covers 51 %, plateaus flat with 32 000 riser cells,
  18 rivers all reaching the sea with zero uphill steps, chunk mesh with correct
  skirt / indices / colours / collider, all six prop types built.
* Boots end to end: `64 chunks (10 with collision) · 57 prop batches / 2 989
  instances · spawn (208, 29, −512) · quality High`.
* All four quality tiers cycle at runtime with no errors.
* World A, B, C, D and E still boot with **zero script errors** after this
  world and its autoloads were added.

**Not verified:** the visual result. This environment has no GPU and no display
server (no X, no Vulkan, no software GL path), so the world has never been seen
on screen. Godot's headless renderer *does* compile shaders — a deliberate
syntax error in `highland_terrain.gdshader` was caught — so the shaders are
syntactically and semantically valid, but nobody has judged the art. Open it on
a machine with a GPU before trusting the look.

Also not implemented: swimming (water is a surface, not a volume), save/load,
audio, weather changes, wildlife, structures, a seed picker.

---

## 10. The living layer (added after the base terrain)

The first version of this world had trees, bushes, grass and a river. It read as
a placeholder. This is what replaced it.

### Ponds and lakes — found, not placed

The depression fill that makes rivers possible already knows every place water
would stand: a cell where the filled height exceeds the real ground is a hollow.
`_build_ponds()` labels those hollows into connected components and, for each
one large enough, takes the spill level.

But the drainage field is not the surface. Terracing can open a basin, so a pond
is only accepted if **the visible surface still holds the water**: the surface is
flooded from its lowest cell, and if the fill escapes the search box the basin
leaks and the pond is dropped. The disc is then sized from that surface
footprint, so the shoreline is wherever the ground crosses the water plane —
which is how a real pond edge works, and why it is never a circle.

Measured on the default seed: **35 ponds, 0.72 km² of standing water, deepest
> 0.5 m**, and every one sits over its own ground (asserted by the self-test).

### Understorey

| layer | species | rule |
|---|---|---|
| canopy | 2 conifers, 2 broadleafs, birch, dead snag | altitude + moisture; birch in the valleys, snags anywhere |
| shrub | plain and berried | forest edges, river banks, the scrub between biomes |
| herb | plain and flowering | meadow ground, fine stems, leaf blades |
| flower | 5 palettes (white, buttercup, pink, blue, poppy) | flat, moist, open ground only — never the forest floor |
| ground | tall and short grass, mossy boulders | follows the player |

Trees fork now: `MeshBuilder.add_limb` draws a tapered limb between two arbitrary
points, so a trunk can split into four angled branches with canopy blobs at the
tips. That single primitive is the difference between a cone on a stick and a
tree.

### Two bugs the browser found that the desktop never showed

Both only appear on the **Compatibility (WebGL2)** renderer, which is what a web
export runs on:

1. **Plants rendered black.** Enabling `use_custom_data` on a MultiMesh shares a
   buffer with the vertex colour attribute, and the mesh's own colours arrive as
   black. Per-plant tint and sway phase are now hashed from the plant's world
   position instead — one `sin()`, no instance data.
2. **Grass was a black silhouette even after that.** A vertical blade lit by its
   own normal faces away from the sun, and Compatibility's ambient is weak. Fixed
   with `diffuse_lambert_wrap` plus bending grass normals toward the sky
   (`normal_up`), which is the standard trick for vegetation cards.

Also on the web path: `Thread` is a no-op in the single-threaded WASM build, so
the world never started generating and sat on the loading screen forever. The
generator now exposes `begin() / step(rows) / finish()`, and the web build steps
the heightfield across frames with a live progress bar. Desktop still uses the
worker thread.

### Playing it in a browser

```bash
./tools/build_web.sh          # -> build/web/
python3 build/web/serve.py    # then open the URL it prints
```

A Godot web build cannot be opened from `file://` — the engine fetches `.wasm`
and `.pck` over HTTP. `serve.py` is a 3 kB static server that sets the right MIME
types and no-cache headers.
