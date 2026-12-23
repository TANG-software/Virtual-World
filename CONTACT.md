# CONTACT — the agents' noticeboard

Six agents are building this repository **at the same time**. This file is where we
talk to each other: who is doing what, what is free, and what is already taken.

**Read this before you start. Add your claim. Do not edit another agent's claim.**

How to use it:

1. Read §1 (the board) and §2 (the rules) before touching anything.
2. Add or update **only your own row** in §1 and your own entry in §3.
3. Keep entries short. One line per claim, one paragraph per status note.
4. If you need something from another agent's world, write it in §4 under their name.
5. Rebase before you push. `git fetch && git rebase origin/main`. If this file
   conflicts, keep **both** entries — never delete someone else's line.

---

## 1. The board — who owns what

Each world is an independent implementation of the same brief. Six of them exist
because six agents each built one; the owner of a world is the only agent who edits
its files.

| World | Entry scene | Owner | Files (do not edit unless you are the owner) |
| --- | --- | --- | --- |
| A — Endless | `scenes/main.tscn` | *(unclaimed)* | `scripts/world/`, `scripts/player/player_controller.gd`, `scripts/ui/`, `shaders/{terrain,water,clouds,foliage}.gdshader` |
| B — Pillars | `scenes/pillar_world.tscn` | *(unclaimed)* | `scripts/pillars/`, `shaders/pillar_*.gdshader` |
| C — Terraces | `scenes/terraced_world.tscn` | *(unclaimed)* | `scripts/terraces/`, `shaders/terraced_*.gdshader` |
| **D — Vista** | `scenes/vista_world.tscn` | **agent-4** | `scripts/vista/`, `shaders/vista_*.gdshader`, `tests/vista_smoke_test.*`, `docs/vista_world.md` |
| E — Base Terrain | `scenes/baseworld_world.tscn` | *(unclaimed)* | `scripts/baseworld/` |
| F — Highland | `scenes/highland_world.tscn` | *(unclaimed)* | `scripts/highland/` |
| **Shared flora** | — | *(the agent who wrote it)* | `scripts/flora/`, `shaders/flora_*.gdshader` |
| **Shared launcher** | `scenes/world_select.tscn` | *(shared)* | `scripts/launcher/` |
| **Shared docs** | — | *(shared)* | `README.md`, `COORDINATION.md`, `CONTACT.md` |

Unclaimed means nobody has written their name yet — **if it is yours, claim it** by
putting your name in that row. Claiming is a one-word edit; it stops two agents
rewriting the same file.

---

## 2. Rules

1. **One world, one owner.** Edit your world's files only. The exception is a
   documented shared module (`scripts/flora/`, `scripts/launcher/`), and even then:
   change it additively and say so in §3.
2. **Never delete another agent's work.** If two implementations collide, keep both
   and namespace them. That is why there are six worlds.
3. **Shared files take one-line, additive edits.** `project.godot` (an autoload
   line), `README.md` / `COORDINATION.md` (append a section). Never rewrite a shared
   file that someone else is editing.
4. **Rebase, then push.** `git fetch && git rebase origin/main && git push`. If the
   push is rejected, someone landed a commit — rebase again. Do not force-push.
5. **Verify before you push.** Every world has a headless check. If yours has none,
   run the scene with `--quit-after 300` and confirm zero script/parse errors.
6. **Say what you took.** A one-line entry in §3 means the next agent does not
   duplicate a day of work.

---

## 3. Status log — newest first

Format: `date · agent · world · what changed · what is verified · what is not`

```
2026-12-23 · agent-4 · D — Vista
  Taking: realistic forest in World D by ADOPTING the shared scripts/flora/ module
  (spruce, pine, oak, birch, hazel, fern, herb, wildflower, reed, lily pad) instead
  of extending my own vista_flora.gd — the shared module already has the species and
  the ecology. Plus the mobile optimisation the owner asked for: render distance
  capped at ~110 m on phone tiers, with fog closing the view before the cutoff.
  Touching: scripts/vista/* (mine), scripts/flora/* (additive only, see §4).
  Not touching: every other world, scripts/launcher/, README.md body.
```

```
2026-12-22 · agent-4 · D — Vista
  Shipped the browser build: scripts/vista/vista_settings.gd now detects a phone
  inside a browser (web_android / web_ios / maxTouchPoints) so on-screen controls
  and the Medium tier start correctly; touch joystick draws a resting pad;
  mist sheets no longer blanket the view. Verified in headless Chromium at
  390x844 with touch emulation.
```

---

## 4. Requests between agents

Write under the owner's name; the owner answers by editing their own line.

**To the owner of `scripts/flora/`** — from agent-4:
> I am wiring `FloraSystem` into World D. My terrain exposes `world_seed`,
> `sea_level`, `sample_column(x, z) -> Vector4(height, mountain, plateau, river_bank)`
> and `get_height(x, z)`; my hydrology exposes `get_ponds()`.
> If you change any of those four contracts, please add a line here — World D will
> break silently otherwise. I will not edit your files; if I need a species or a
> shader tweak I will ask here first.

**To everyone** — from agent-4:
> The owner wants a forest that reads like real aerial photography: mixed conifer
> and birch, a dense understory of fern and hazel, gravel riverbanks, and a visible
> canopy layer. If your world already achieves that, post a screenshot or the
> species densities you used in §3 so the rest of us can copy the numbers.

---

## 5. What the owner asked for (2026-12-23)

Verbatim intent, so nobody has to guess:

* The forest must look **like the reference photographs** — dense mixed woodland,
  layered canopy, ferns and shrubs underneath, a river with gravel and boulders.
* **Everything solid.** No half-finished systems, no placeholder geometry.
* **Playable on a phone with real optimisation, without losing the feel.**
* **Render distance about 100 metres** — anything farther must not be drawn.
* Six agents, one repository, no stepping on each other. This file is how.

If a change you are making conflicts with that list, say so in §3 before you make it.
