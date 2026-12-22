#!/usr/bin/env python3
"""Build a single self-contained HTML view of this repository.

    python3 tools/build_repo_html.py [--out docs/repository.html]

Reads the tracked files with `git ls-files`, embeds every text file, and writes
one HTML page with:

  * repository KPIs and the commit history
  * the six worlds, compared
  * how the pieces fit together (CSS diagrams, no CDN needed)
  * a browsable file tree with a syntax-highlighted source viewer
  * what has been verified and what has not

No external assets except the Google Fonts link. The page works from file://
and regenerates in about a second.
"""

from __future__ import annotations

import argparse
import html
import json
import os
import subprocess
import sys
from collections import OrderedDict

# --------------------------------------------------------------------------
# repository reading
# --------------------------------------------------------------------------

SKIP_EXT = {".uid", ".import", ".png", ".jpg", ".jpeg", ".webp", ".ico", ".ttf"}
MAX_BYTES = 400_000

LANG_BY_EXT = {
    ".gd": "gd",
    ".gdshader": "gdshader",
    ".tscn": "tscn",
    ".godot": "ini",
    ".md": "md",
    ".cfg": "ini",
    ".json": "json",
    ".svg": "xml",
    ".py": "py",
    ".gitignore": "txt",
}


def git(*args: str) -> str:
    return subprocess.run(
        ["git", *args], capture_output=True, text=True, check=True
    ).stdout


def repo_root() -> str:
    return git("rev-parse", "--show-toplevel").strip()


def collect(root: str) -> dict:
    paths = [p for p in git("ls-files").splitlines() if p.strip()]
    files = []
    skipped = 0
    total_bytes = 0
    total_lines = 0

    for rel in sorted(paths):
        ext = os.path.splitext(rel)[1].lower()
        if ext in SKIP_EXT or os.path.basename(rel) in SKIP_EXT:
            skipped += 1
            continue
        full = os.path.join(root, rel)
        if not os.path.isfile(full):
            skipped += 1
            continue
        try:
            with open(full, "r", encoding="utf-8") as fh:
                text = fh.read()
        except (UnicodeDecodeError, OSError):
            skipped += 1
            continue
        text = text.replace("\r\n", "\n").replace("\r", "\n")
        truncated = False
        if len(text) > MAX_BYTES:
            text = text[:MAX_BYTES]
            truncated = True
        lines = text.count("\n") + 1
        size = len(text.encode("utf-8"))
        total_bytes += size
        total_lines += lines
        files.append(
            {
                "p": rel,
                "e": ext.lstrip(".") or os.path.basename(rel),
                "l": lines,
                "s": size,
                "t": text,
                "x": truncated,
            }
        )

    return {
        "files": files,
        "skipped": skipped,
        "bytes": total_bytes,
        "lines": total_lines,
    }


def world_stats(files: list[dict]) -> dict[str, dict]:
    groups = OrderedDict(
        [
            ("world", "scripts/world/"),
            ("pillars", "scripts/pillars/"),
            ("terraces", "scripts/terraces/"),
            ("vista", "scripts/vista/"),
            ("baseworld", "scripts/baseworld/"),
            ("highland", "scripts/highland/"),
            ("launcher", "scripts/launcher/"),
            ("shaders", "shaders/"),
            ("tools", "tools/"),
            ("shared", "scripts/autoload/"),
        ]
    )
    out: dict[str, dict] = {}
    for key, prefix in groups.items():
        picked = [f for f in files if f["p"].startswith(prefix)]
        out[key] = {
            "files": len(picked),
            "lines": sum(f["l"] for f in picked),
        }
    return out


def commits(limit: int = 12) -> list[dict]:
    raw = git(
        "log",
        f"-{limit}",
        "--date=short",
        "--pretty=format:%h\x1f%ad\x1f%s",
    )
    out = []
    for line in raw.splitlines():
        parts = line.split("\x1f")
        if len(parts) == 3:
            out.append({"h": parts[0], "d": parts[1], "s": parts[2]})
    return out


# --------------------------------------------------------------------------
# the six worlds, as documented in COORDINATION.md
# --------------------------------------------------------------------------

WORLDS = [
    {
        "letter": "A",
        "name": "Endless",
        "scene": "scenes/main.tscn",
        "root": "scripts/world/world.gd",
        "key": "world",
        "terrain": "Endless threaded chunks",
        "water": "Single endless plane",
        "sky": "EnvironmentController",
        "settings": "GameSettings autoload",
        "docs": None,
        "default": True,
        "note": "The project default (F5). Pure function of (x, z), so any system "
        "can ask for ground height without a physics query.",
    },
    {
        "letter": "B",
        "name": "Pillars",
        "scene": "scenes/pillar_world.tscn",
        "root": "scripts/pillars/game_shell.gd",
        "key": "pillars",
        "terrain": "Finite 1024 m, 4-level LOD",
        "water": "Carved river ribbons + lakes + ocean",
        "sky": "AtmosphereSystem",
        "settings": "Per-scene (game_shell)",
        "docs": None,
        "default": False,
        "note": "Hydrology as a first-class system rather than a plane.",
    },
    {
        "letter": "C",
        "name": "Terraces",
        "scene": "scenes/terraced_world.tscn",
        "root": "scripts/terraces/terraced_world.gd",
        "key": "terraces",
        "terrain": "250 m chunks, 4 LODs, analytic field",
        "water": "Ribbons + irregular lake discs",
        "sky": "Height fog + FogVolume",
        "settings": "Static class TS, no autoload",
        "docs": "docs/terraced_world.md",
        "default": False,
        "note": "Proves a world can ship with no autoload at all.",
    },
    {
        "letter": "D",
        "name": "Vista",
        "scene": "scenes/vista_world.tscn",
        "root": "scripts/vista/",
        "key": "vista",
        "terrain": "Chunked, mist pass",
        "water": "VistaHydrology",
        "sky": "VistaAtmosphere + mist shader",
        "settings": "VistaSettings autoload",
        "docs": "docs/vista_world.md",
        "default": False,
        "note": "A dedicated mist shader on top of the usual height fog.",
    },
    {
        "letter": "E",
        "name": "Base Terrain",
        "scene": "scenes/baseworld_world.tscn",
        "root": "scripts/baseworld/",
        "key": "baseworld",
        "terrain": "1536 m landmass, slope relaxation",
        "water": "6–7 rivers + sea",
        "sky": "BaseWorldSky",
        "settings": "Static class, no autoload",
        "docs": "docs/baseworld_world.md",
        "default": False,
        "note": "Four relaxation passes cap the gradient at ~47°, which turns raw "
        "noise into ridges with talus slopes.",
    },
    {
        "letter": "F",
        "name": "Highland",
        "scene": "scenes/highland_world.tscn",
        "root": "scripts/highland/highland_main.gd",
        "key": "highland",
        "terrain": "4 km island, 64 chunks, 4 LODs, skirt seams",
        "water": "Ocean + ribbons, depth baked per vertex",
        "sky": "Custom sky shader + 3-layer fog",
        "settings": "HighlandConfig autoload (inert until activate())",
        "docs": "docs/highland_world.md",
        "default": False,
        "note": "Two height fields: a terraced surface you see, and a drainage "
        "field used only to trace rivers — which is what cuts canyons through "
        "the plateaus.",
    },
]

PILLARS = [
    {
        "n": "01",
        "title": "World",
        "entry": "world/highland_terrain_world.gd",
        "owns": "heightfield · chunks · water · vegetation · props · materials",
        "sig": "progress_changed · spawn_ready · world_ready",
    },
    {
        "n": "02",
        "title": "Atmosphere",
        "entry": "atmosphere/highland_atmosphere.gd",
        "owns": "sky shader · sun & moon · height fog · volumetric fog",
        "sig": "reads HighlandClock.time_changed",
    },
    {
        "n": "03",
        "title": "Gameplay",
        "entry": "gameplay/highland_player.gd",
        "owns": "controller · camera rig · multi-touch controls",
        "sig": "moved · landed · jumped · mode_changed",
    },
    {
        "n": "04",
        "title": "UI",
        "entry": "ui/highland_settings_menu.gd",
        "owns": "settings · HUD · loading screen",
        "sig": "writes HighlandConfig, which everyone listens to",
    },
]

VERIFICATION = [
    ("Import every script and shader", "godot --headless --import", "pass",
     "0 script errors across all six worlds"),
    ("World-layer data test", "tools/highland_selftest.gd", "pass",
     "RESULT: PASS — heights, plateaus, rivers, chunk mesh, props"),
    ("Boot the real game", "--boot-check", "pass",
     "64 chunks (10 with collision) · 57 prop batches / 2989 instances"),
    ("Quality tiers at runtime", "--quality-cycle", "pass",
     "Low → Medium → High → Ultra, no errors, no leaks"),
    ("Other worlds still boot", "A · B · C · D · E", "pass",
     "all five report 0 script errors after F was added"),
    ("Shaders compile", "deliberate syntax error probe", "pass",
     "headless renderer does compile shaders; the probe was caught"),
    ("Rendered on a GPU", "screenshot / visual review", "fail",
     "no GPU and no display server in the build environment"),
]


# --------------------------------------------------------------------------
# html building blocks
# --------------------------------------------------------------------------

def esc(value: str) -> str:
    return html.escape(value, quote=True)


def path_html(value: str) -> str:
    """Escape a path and add break opportunities after each slash, so a long
    path wraps at '/' instead of splitting a filename in half."""
    return esc(value).replace("/", "/<wbr>")


def kpi(value: str, label: str, index: int, hero: bool = False) -> str:
    cls = "kpi kpi--hero" if hero else "kpi"
    return (
        f'<div class="{cls}" style="--i:{index}">'
        f'<div class="kpi__v">{esc(value)}</div>'
        f'<div class="kpi__l">{esc(label)}</div>'
        f"</div>"
    )


def world_card(world: dict, stats: dict, index: int) -> str:
    s = stats.get(world["key"], {"files": 0, "lines": 0})
    badge = '<span class="tag tag--gold">default</span>' if world["default"] else ""
    docs = (
        f'<a class="wcard__docs" href="#browser" data-open="{esc(world["docs"])}">'
        f'{esc(world["docs"])}</a>'
        if world["docs"]
        else '<span class="wcard__docs wcard__docs--none">no separate doc</span>'
    )
    return f"""
      <article class="wcard" style="--i:{index}">
        <header class="wcard__head">
          <span class="wcard__letter">{esc(world["letter"])}</span>
          <h3 class="wcard__name">{esc(world["name"])}</h3>
          {badge}
        </header>
        <p class="wcard__note">{esc(world["note"])}</p>
        <dl class="wcard__spec">
          <div><dt>scene</dt><dd><button class="linkish" data-open="{esc(world["scene"])}">{path_html(world["scene"])}</button></dd></div>
          <div><dt>root</dt><dd><code>{path_html(world["root"])}</code></dd></div>
          <div><dt>terrain</dt><dd>{esc(world["terrain"])}</dd></div>
          <div><dt>water</dt><dd>{esc(world["water"])}</dd></div>
          <div><dt>sky</dt><dd>{esc(world["sky"])}</dd></div>
          <div><dt>settings</dt><dd>{esc(world["settings"])}</dd></div>
        </dl>
        <footer class="wcard__foot">
          <span class="wcard__stat">{s["files"]} files</span>
          <span class="wcard__stat">{s["lines"]:,} lines</span>
          {docs}
        </footer>
      </article>"""


def pillar_card(p: dict, index: int) -> str:
    return f"""
      <article class="pcard" style="--i:{index}">
        <div class="pcard__n">{esc(p["n"])}</div>
        <h3 class="pcard__t">{esc(p["title"])}</h3>
        <code class="pcard__e">{esc(p["entry"])}</code>
        <p class="pcard__o">{esc(p["owns"])}</p>
        <p class="pcard__s">{esc(p["sig"])}</p>
      </article>"""


def verification_rows() -> str:
    rows = []
    for i, (what, how, state, detail) in enumerate(VERIFICATION):
        cls = "status--match" if state == "pass" else "status--gap"
        label = "pass" if state == "pass" else "not checked"
        rows.append(
            f"<tr style=\"--i:{i}\">"
            f"<td><strong>{esc(what)}</strong></td>"
            f"<td><code>{esc(how)}</code></td>"
            f'<td><span class="status {cls}">{label}</span></td>'
            f"<td>{esc(detail)}</td>"
            f"</tr>"
        )
    return "\n".join(rows)


def commit_rows(items: list[dict]) -> str:
    rows = []
    for i, c in enumerate(items):
        rows.append(
            f'<li class="commit" style="--i:{i}">'
            f'<span class="commit__h">{esc(c["h"])}</span>'
            f'<span class="commit__d">{esc(c["d"])}</span>'
            f'<span class="commit__s">{esc(c["s"])}</span>'
            f"</li>"
        )
    return "\n".join(rows)


# --------------------------------------------------------------------------
# page
# --------------------------------------------------------------------------

CSS = r"""
:root {
  --font-body: 'IBM Plex Sans', ui-sans-serif, system-ui, sans-serif;
  --font-mono: 'IBM Plex Mono', ui-monospace, 'SF Mono', Consolas, monospace;

  --bg: #0b1220;
  --bg-2: #0e1729;
  --surface: #101a2b;
  --surface-2: #16233a;
  --surface-3: #1c2c47;
  --border: rgba(122, 170, 220, 0.14);
  --border-strong: rgba(122, 170, 220, 0.30);
  --text: #dbe7f3;
  --text-bright: #f2f8ff;
  --text-dim: #7f95ad;
  --accent: #4ea8de;
  --accent-dim: rgba(78, 168, 222, 0.13);
  --gold: #d4a73a;
  --gold-dim: rgba(212, 167, 58, 0.13);
  --green: #5fbf8f;
  --green-dim: rgba(95, 191, 143, 0.13);
  --red: #e0705f;
  --red-dim: rgba(224, 112, 95, 0.13);
  --grid: rgba(122, 170, 220, 0.055);
  --shadow: 0 1px 2px rgba(0,0,0,.3), 0 8px 24px rgba(0,0,0,.22);

  --c-com: #5b7189;
  --c-str: #a8d8a0;
  --c-num: #e0b070;
  --c-kw: #7fb2e8;
  --c-fn: #d9c07a;
  --c-type: #8fd3c8;
}

@media (prefers-color-scheme: light) {
  :root {
    --bg: #f2efe6;
    --bg-2: #eae6db;
    --surface: #fbf9f3;
    --surface-2: #ffffff;
    --surface-3: #f4f1e7;
    --border: rgba(30, 58, 95, 0.16);
    --border-strong: rgba(30, 58, 95, 0.34);
    --text: #1c2f45;
    --text-bright: #0d1b2a;
    --text-dim: #5f7386;
    --accent: #1e5f8a;
    --accent-dim: rgba(30, 95, 138, 0.10);
    --gold: #96701a;
    --gold-dim: rgba(150, 112, 26, 0.12);
    --green: #2f7a52;
    --green-dim: rgba(47, 122, 82, 0.12);
    --red: #a8442f;
    --red-dim: rgba(168, 68, 47, 0.12);
    --grid: rgba(30, 58, 95, 0.07);
    --shadow: 0 1px 2px rgba(30,58,95,.08), 0 8px 24px rgba(30,58,95,.07);

    --c-com: #8794a0;
    --c-str: #3f7a3a;
    --c-num: #8a5a12;
    --c-kw: #1e5f8a;
    --c-fn: #7a5c12;
    --c-type: #1f6f63;
  }
}

* { box-sizing: border-box; }

html { scroll-behavior: smooth; }

body {
  margin: 0;
  font-family: var(--font-body);
  background: var(--bg);
  color: var(--text);
  font-size: 15px;
  line-height: 1.6;
  overflow-wrap: break-word;
  -webkit-font-smoothing: antialiased;
}

body::before {
  content: '';
  position: fixed;
  inset: 0;
  pointer-events: none;
  z-index: 0;
  background-image:
    linear-gradient(var(--grid) 1px, transparent 1px),
    linear-gradient(90deg, var(--grid) 1px, transparent 1px);
  background-size: 48px 48px;
  mask-image: radial-gradient(ellipse at 50% 0%, #000 0%, transparent 75%);
  -webkit-mask-image: radial-gradient(ellipse at 50% 0%, #000 0%, transparent 75%);
}

a { color: var(--accent); text-decoration-thickness: 1px; text-underline-offset: 2px; }
a:hover { color: var(--text-bright); }

code, pre, .mono { font-family: var(--font-mono); }

.wrap { width: min(1240px, calc(100% - 48px)); margin: 0 auto; position: relative; z-index: 1; }

/* ---------- hero ---------- */
.hero { padding: 64px 0 8px; }
.eyebrow {
  font-family: var(--font-mono);
  font-size: 11px;
  letter-spacing: 2.4px;
  text-transform: uppercase;
  color: var(--gold);
  display: flex; align-items: center; gap: 10px;
}
.eyebrow::before { content: ''; width: 26px; height: 1px; background: var(--gold); }
h1 {
  font-size: clamp(38px, 6.4vw, 74px);
  line-height: 0.98;
  letter-spacing: -2.4px;
  font-weight: 600;
  margin: 18px 0 0;
  color: var(--text-bright);
}
h1 .thin { font-weight: 300; color: var(--text-dim); display: block; font-size: .42em; letter-spacing: -0.6px; margin-top: 14px; }
.lede { max-width: 68ch; font-size: 17px; color: var(--text-dim); margin: 22px 0 0; }
.lede strong { color: var(--text); font-weight: 600; }

.rule { height: 1px; background: var(--border-strong); margin: 40px 0 0; }

/* ---------- kpis ---------- */
.kpis {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(132px, 1fr));
  gap: 1px;
  background: var(--border);
  border: 1px solid var(--border);
  border-radius: 12px;
  overflow: hidden;
  margin: 32px 0 0;
}
.kpi {
  background: var(--surface);
  padding: 18px 18px 16px;
  animation: fadeScale .4s ease-out both;
  animation-delay: calc(var(--i, 0) * .05s);
}
.kpi__v {
  font-size: 30px; font-weight: 600; letter-spacing: -1.2px;
  color: var(--text-bright); font-variant-numeric: tabular-nums; line-height: 1.1;
}
.kpi--hero .kpi__v { color: var(--gold); }
.kpi__l {
  font-family: var(--font-mono); font-size: 10px; letter-spacing: 1.4px;
  text-transform: uppercase; color: var(--text-dim); margin-top: 6px;
}

/* ---------- layout ---------- */
.layout {
  display: grid;
  grid-template-columns: 190px minmax(0, 1fr);
  gap: 44px;
  align-items: start;
  margin-top: 56px;
}
.toc { position: sticky; top: 24px; min-width: 0; }
.toc__t {
  font-family: var(--font-mono); font-size: 10px; letter-spacing: 1.6px;
  text-transform: uppercase; color: var(--text-dim); margin-bottom: 12px;
}
.toc a {
  display: block; padding: 7px 0 7px 14px; font-size: 13px;
  color: var(--text-dim); text-decoration: none; border-left: 1px solid var(--border);
  transition: color .15s ease, border-color .15s ease;
}
.toc a:hover, .toc a.is-active { color: var(--text-bright); border-left-color: var(--gold); }

main { min-width: 0; }
.layout > * { min-width: 0; }
section { padding: 0 0 64px; scroll-margin-top: 24px; }

.section-label {
  font-family: var(--font-mono); font-size: 10px; font-weight: 600;
  letter-spacing: 2px; text-transform: uppercase; color: var(--accent);
  display: flex; align-items: center; gap: 8px; margin-bottom: 10px;
}
.section-label::before { content: ''; width: 7px; height: 7px; border-radius: 50%; background: currentColor; }
h2 {
  font-size: clamp(24px, 3vw, 32px); letter-spacing: -0.9px; font-weight: 600;
  margin: 0 0 8px; color: var(--text-bright);
}
.section-note { color: var(--text-dim); max-width: 74ch; margin: 0 0 26px; font-size: 14.5px; }

/* ---------- world cards ---------- */
.wgrid { display: grid; grid-template-columns: repeat(auto-fit, minmax(310px, 1fr)); gap: 16px; }
.wcard {
  background: var(--surface); border: 1px solid var(--border); border-radius: 12px;
  padding: 18px 20px; min-width: 0; display: flex; flex-direction: column; gap: 12px;
  animation: fadeUp .45s ease-out both; animation-delay: calc(var(--i, 0) * .06s);
  transition: border-color .18s ease, transform .18s ease;
}
.wcard:hover { border-color: var(--border-strong); transform: translateY(-2px); }
.wcard--default { border-color: color-mix(in srgb, var(--border) 55%, var(--gold) 45%); }
.wcard__head { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
.wcard__letter {
  font-family: var(--font-mono); font-size: 12px; font-weight: 600;
  width: 26px; height: 26px; display: grid; place-items: center;
  border-radius: 6px; background: var(--gold-dim); color: var(--gold);
  border: 1px solid color-mix(in srgb, var(--gold) 40%, transparent);
  flex-shrink: 0;
}
.wcard__name { font-size: 17px; font-weight: 600; margin: 0; color: var(--text-bright); letter-spacing: -0.3px; }
.wcard__note { margin: 0; font-size: 13.5px; color: var(--text-dim); }
.wcard__spec { margin: 0; display: grid; gap: 5px; font-size: 12.5px; }
.wcard__spec > div { display: grid; grid-template-columns: 66px minmax(0, 1fr); gap: 10px; align-items: baseline; }
.wcard__spec dt { font-family: var(--font-mono); font-size: 10px; letter-spacing: 1px; text-transform: uppercase; color: var(--text-dim); }
.wcard__spec dd { margin: 0; min-width: 0; color: var(--text); }
.wcard__spec code { font-size: 11px; color: var(--accent); overflow-wrap: anywhere; }
.wcard__foot {
  display: flex; gap: 14px; align-items: center; flex-wrap: wrap;
  border-top: 1px solid var(--border); padding-top: 11px; margin-top: auto;
  font-family: var(--font-mono); font-size: 11px; color: var(--text-dim);
}
.wcard__docs { margin-left: auto; font-size: 11px; }
.wcard__docs--none { color: var(--text-dim); opacity: .6; }
.tag {
  font-family: var(--font-mono); font-size: 10px; padding: 2px 7px; border-radius: 4px;
  letter-spacing: .6px; text-transform: uppercase;
}
.tag--gold { background: var(--gold-dim); color: var(--gold); }

.linkish {
  background: none; border: none; padding: 0; font: inherit; color: var(--accent);
  cursor: pointer; text-align: left; text-decoration: underline;
  text-underline-offset: 2px; text-decoration-thickness: 1px;
  font-family: var(--font-mono); font-size: 11.5px;
}
.linkish:hover { color: var(--text-bright); }

/* ---------- architecture ---------- */
.spine { display: grid; gap: 0; margin: 0 0 28px; }
.spine__node {
  background: var(--surface); border: 1px solid var(--border); border-radius: 10px;
  padding: 14px 18px; display: flex; align-items: center; gap: 14px; flex-wrap: wrap;
}
.spine__node--top { border-color: color-mix(in srgb, var(--border) 55%, var(--gold) 45%); background: color-mix(in srgb, var(--surface) 92%, var(--gold) 8%); }
.spine__k { font-family: var(--font-mono); font-size: 10px; letter-spacing: 1.4px; text-transform: uppercase; color: var(--text-dim); }
.spine__v { font-weight: 600; color: var(--text-bright); }
.spine__d { color: var(--text-dim); font-size: 13px; margin-left: auto; }
.spine__arrow { display: flex; justify-content: center; padding: 6px 0; color: var(--border-strong); }
.spine__arrow svg { width: 18px; height: 18px; fill: none; stroke: currentColor; stroke-width: 1.6; stroke-linecap: round; stroke-linejoin: round; }
.spine__row { display: grid; grid-template-columns: repeat(auto-fit, minmax(150px, 1fr)); gap: 10px; }
.spine__leaf {
  background: var(--surface-2); border: 1px solid var(--border); border-radius: 8px;
  padding: 11px 13px; font-size: 12.5px; min-width: 0;
}
.spine__leaf b { display: block; color: var(--text-bright); font-weight: 600; font-size: 13px; }
.spine__leaf span { font-family: var(--font-mono); font-size: 10.5px; color: var(--text-dim); }

.pgrid { display: grid; grid-template-columns: repeat(auto-fit, minmax(232px, 1fr)); gap: 14px; }
.pcard {
  background: var(--surface); border: 1px solid var(--border); border-radius: 12px;
  padding: 18px; min-width: 0; position: relative;
  animation: fadeUp .45s ease-out both; animation-delay: calc(var(--i, 0) * .06s);
}
.pcard__n {
  font-family: var(--font-mono); font-size: 11px; color: var(--gold);
  letter-spacing: 1.5px; margin-bottom: 8px;
}
.pcard__t { margin: 0 0 8px; font-size: 16px; font-weight: 600; color: var(--text-bright); }
.pcard__e { display: block; font-size: 11px; color: var(--accent); margin-bottom: 10px; word-break: break-all; }
.pcard__o { margin: 0 0 10px; font-size: 12.5px; color: var(--text-dim); }
.pcard__s {
  margin: 0; font-family: var(--font-mono); font-size: 10.5px; color: var(--text-dim);
  border-top: 1px solid var(--border); padding-top: 9px;
}

.callout {
  border-left: 3px solid var(--gold);
  background: var(--gold-dim);
  padding: 14px 18px; border-radius: 0 8px 8px 0; margin: 22px 0 0; font-size: 13.5px;
}
.callout b { color: var(--gold); }

/* ---------- browser ---------- */
.browser {
  border: 1px solid var(--border); border-radius: 12px; overflow: hidden;
  background: var(--surface); display: grid;
  grid-template-columns: 320px minmax(0, 1fr); min-height: 620px;
}
.tree-pane { border-right: 1px solid var(--border); display: flex; flex-direction: column; min-width: 0; background: var(--bg-2); }
.tree-tools { padding: 12px; border-bottom: 1px solid var(--border); }
.tree-search {
  width: 100%; padding: 8px 11px; font-family: var(--font-mono); font-size: 12px;
  background: var(--surface-2); border: 1px solid var(--border); border-radius: 7px;
  color: var(--text); outline: none;
}
.tree-search:focus { border-color: var(--accent); }
.tree-search::placeholder { color: var(--text-dim); }
.tree { overflow: auto; padding: 8px 6px 14px; flex: 1; max-height: 760px; }
.tree details { margin: 0; }
.tree summary {
  list-style: none; cursor: pointer; padding: 4px 8px; border-radius: 5px;
  font-family: var(--font-mono); font-size: 12px; color: var(--text-dim);
  display: flex; align-items: center; gap: 6px;
}
.tree summary::-webkit-details-marker { display: none; }
.tree summary:hover { background: var(--surface-2); color: var(--text); }
.tree summary::before { content: '▸'; font-size: 9px; transition: transform .12s ease; }
.tree details[open] > summary::before { transform: rotate(90deg); }
.tree .file {
  display: block; width: 100%; min-width: 0; text-align: left; background: none; border: none;
  padding: 4px 8px 4px 22px; border-radius: 5px; cursor: pointer;
  font-family: var(--font-mono); font-size: 11.5px; color: var(--text-dim);
  white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
}
.tree .file:hover { background: var(--surface-2); color: var(--text); }
.tree .file.is-active { background: var(--accent-dim); color: var(--accent); }
.tree .file .ln { float: right; opacity: .55; font-size: 10px; padding-left: 8px; }
.tree .file .ln.hits { color: var(--gold); opacity: .95; font-weight: 600; }

.viewer { display: flex; flex-direction: column; min-width: 0; }
.viewer__head {
  display: flex; align-items: center; gap: 12px; flex-wrap: wrap;
  padding: 12px 16px; border-bottom: 1px solid var(--border);
  background: var(--surface-2); position: sticky; top: 0; z-index: 3;
}
.viewer__path { font-family: var(--font-mono); font-size: 12px; color: var(--text-bright); min-width: 0; word-break: break-all; }
.viewer__meta { font-family: var(--font-mono); font-size: 10.5px; color: var(--text-dim); }
.viewer__btn {
  margin-left: auto; background: var(--surface-3); border: 1px solid var(--border);
  color: var(--text-dim); font-family: var(--font-mono); font-size: 10.5px;
  padding: 5px 10px; border-radius: 6px; cursor: pointer; letter-spacing: .6px;
  text-transform: uppercase;
}
.viewer__btn:hover { color: var(--text-bright); border-color: var(--border-strong); }

.code-scroll { overflow: auto; max-height: 760px; flex: 1; background: var(--surface); }
.code-inner { display: flex; min-width: max-content; align-items: stretch; }
.gutter {
  position: sticky; left: 0; z-index: 2;
  font-family: var(--font-mono); font-size: 12px; line-height: 1.62;
  padding: 14px 10px 14px 14px; text-align: right; color: var(--text-dim);
  background: var(--bg-2); border-right: 1px solid var(--border);
  user-select: none; white-space: pre; opacity: .75;
}
.code {
  font-family: var(--font-mono); font-size: 12px; line-height: 1.62;
  padding: 14px 18px 14px 16px; margin: 0; white-space: pre; color: var(--text);
  tab-size: 4;
}
.c-com { color: var(--c-com); font-style: italic; }
.c-str { color: var(--c-str); }
.c-num { color: var(--c-num); }
.c-kw  { color: var(--c-kw); }
.c-fn  { color: var(--c-fn); }
.c-type{ color: var(--c-type); }

/* ---------- table ---------- */
.table-wrap { border: 1px solid var(--border); border-radius: 12px; overflow: hidden; background: var(--surface); }
.table-scroll { overflow-x: auto; }
table { width: 100%; border-collapse: collapse; font-size: 13px; }
thead th {
  position: sticky; top: 0; z-index: 2;
  background: var(--surface-2); text-align: left; padding: 12px 16px;
  font-family: var(--font-mono); font-size: 10px; letter-spacing: 1.2px;
  text-transform: uppercase; color: var(--text-dim);
  border-bottom: 1px solid var(--border-strong); white-space: nowrap;
}
tbody td { padding: 12px 16px; border-bottom: 1px solid var(--border); vertical-align: top; }
tbody tr:last-child td { border-bottom: none; }
tbody tr:nth-child(even) { background: var(--accent-dim); }
tbody tr { transition: background .15s ease; }
tbody tr:hover { background: var(--surface-3); }
td code { font-size: 11.5px; color: var(--accent); background: var(--accent-dim); padding: 1px 5px; border-radius: 3px; }

.status {
  display: inline-flex; align-items: center; gap: 6px; font-family: var(--font-mono);
  font-size: 10.5px; font-weight: 500; padding: 3px 9px; border-radius: 5px;
  white-space: nowrap; text-transform: uppercase; letter-spacing: .6px;
}
.status--match { background: var(--green-dim); color: var(--green); }
.status--gap { background: var(--red-dim); color: var(--red); }

/* ---------- commits ---------- */
.commits { list-style: none; padding: 0; margin: 0; border-left: 1px solid var(--border); }
.commit {
  display: grid; grid-template-columns: 68px 88px minmax(0, 1fr); gap: 14px;
  padding: 9px 0 9px 16px; position: relative; font-size: 12.5px;
  animation: fadeUp .4s ease-out both; animation-delay: calc(var(--i, 0) * .04s);
}
.commit::before {
  content: ''; position: absolute; left: -4px; top: 16px;
  width: 7px; height: 7px; border-radius: 50%;
  background: var(--bg); border: 1px solid var(--border-strong);
}
.commit:first-child::before { background: var(--gold); border-color: var(--gold); }
.commit__h { font-family: var(--font-mono); font-size: 11px; color: var(--gold); }
.commit__d { font-family: var(--font-mono); font-size: 11px; color: var(--text-dim); }
.commit__s { color: var(--text); min-width: 0; }

/* ---------- footer ---------- */
footer.page-foot {
  border-top: 1px solid var(--border); margin-top: 24px; padding: 28px 0 56px;
  font-family: var(--font-mono); font-size: 11px; color: var(--text-dim);
  display: flex; gap: 18px; flex-wrap: wrap; justify-content: space-between;
}

/* ---------- animation ---------- */
@keyframes fadeUp { from { opacity: 0; transform: translateY(10px); } to { opacity: 1; transform: none; } }
@keyframes fadeScale { from { opacity: 0; transform: scale(.97); } to { opacity: 1; transform: none; } }
@media (prefers-reduced-motion: reduce) {
  *, *::before, *::after { animation-duration: .01ms !important; animation-iteration-count: 1 !important; transition-duration: .01ms !important; scroll-behavior: auto !important; }
}

/* ---------- responsive ---------- */
@media (max-width: 1040px) {
  .layout { grid-template-columns: 1fr; gap: 24px; }
  .toc { position: static; display: flex; gap: 4px; overflow-x: auto; padding-bottom: 6px; }
  .toc__t { display: none; }
  .toc a { border-left: none; border-bottom: 2px solid var(--border); padding: 6px 12px; white-space: nowrap; }
  .toc a.is-active { border-left: none; border-bottom-color: var(--gold); }
}
@media (max-width: 860px) {
  .browser { grid-template-columns: 1fr; }
  .tree-pane { border-right: none; border-bottom: 1px solid var(--border); }
  .tree { max-height: 240px; }
  .code-scroll { max-height: 62vh; }
  .wgrid { grid-template-columns: 1fr; }
  .wrap { width: calc(100% - 32px); }
  .hero { padding-top: 40px; }
  .commit { grid-template-columns: 60px minmax(0, 1fr); }
  .commit__d { display: none; }
}
"""

JS = r'''
const DATA = JSON.parse(document.getElementById('repo-data').textContent);

const KEYWORDS = new Set([
  'if','else','elif','for','while','match','return','func','var','const','static',
  'class_name','extends','signal','enum','await','break','continue','pass','and','or',
  'not','in','is','as','self','true','false','null','void','super','preload','load',
  'tool','onready','export','assert','yield','do','switch','case','default','breakpoint',
  'uniform','varying','shader_type','render_mode','in','out','inout','discard','hint_default_white',
  'hint_normal','source_color','filter_linear_mipmap','repeat_enable','hint_depth_texture'
]);

const el = (id) => document.getElementById(id);
const esc = (s) => s.replace(/[&<>"]/g, (c) => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]));

/* ---------- syntax highlighting (single pass, no nested replacement) ---------- */
function highlight(code, lang) {
  if (lang !== 'gd' && lang !== 'gdshader') return esc(code);
  const re = /(\/\/[^\n]*|#[^\n]*)|("""[\s\S]*?"""|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')|(\b\d+\.?\d*(?:[eE][+-]?\d+)?\b)|([A-Za-z_]\w*)/g;
  let out = '', last = 0, m;
  while ((m = re.exec(code)) !== null) {
    out += esc(code.slice(last, m.index));
    const next = code[m.index + m[0].length];
    if (m[1]) {
      if (lang === 'gdshader' && m[1][0] === '#') out += esc(m[0]);
      else out += '<span class="c-com">' + esc(m[0]) + '</span>';
    } else if (m[2]) {
      out += '<span class="c-str">' + esc(m[0]) + '</span>';
    } else if (m[3]) {
      out += '<span class="c-num">' + esc(m[0]) + '</span>';
    } else {
      const w = m[0];
      if (KEYWORDS.has(w)) out += '<span class="c-kw">' + esc(w) + '</span>';
      else if (next === '(') out += '<span class="c-fn">' + esc(w) + '</span>';
      else if (/^[A-Z]/.test(w)) out += '<span class="c-type">' + esc(w) + '</span>';
      else out += esc(w);
    }
    last = m.index + m[0].length;
  }
  return out + esc(code.slice(last));
}

/* ---------- file tree ---------- */
const BY_PATH = new Map(DATA.files.map((f) => [f.p, f]));
const LOWER = new Map();

/* A query matches a path, or the file's contents. Content hits come back with a
   count so "priority" finds the generator even though no filename says so. */
function matchFile(f, q) {
  if (!q) return { ok: true, count: 0 };
  if (f.p.toLowerCase().includes(q)) return { ok: true, count: 0 };
  let text = LOWER.get(f.p);
  if (text === undefined) { text = f.t.toLowerCase(); LOWER.set(f.p, text); }
  let idx = text.indexOf(q);
  if (idx === -1) return { ok: false, count: 0 };
  let count = 0, from = 0;
  while (idx !== -1 && count < 999) { count++; from = idx + q.length; idx = text.indexOf(q, from); }
  return { ok: true, count };
}

function buildTree(files) {
  const root = { name: '', dirs: new Map(), files: [] };
  for (const f of files) {
    const parts = f.p.split('/');
    let node = root;
    for (let i = 0; i < parts.length - 1; i++) {
      if (!node.dirs.has(parts[i])) node.dirs.set(parts[i], { name: parts[i], dirs: new Map(), files: [] });
      node = node.dirs.get(parts[i]);
    }
    node.files.push(f);
  }
  return root;
}

function renderNode(node, depth, query) {
  const frag = document.createDocumentFragment();
  const dirNames = [...node.dirs.keys()].sort((a, b) => a.localeCompare(b));
  for (const name of dirNames) {
    const child = node.dirs.get(name);
    const inner = renderNode(child, depth + 1, query);
    if (query && !inner.hasMatch) continue;
    const det = document.createElement('details');
    if (query || depth < 1) det.open = true;
    const sum = document.createElement('summary');
    sum.textContent = name + '/';
    sum.style.paddingLeft = (8 + depth * 12) + 'px';
    det.appendChild(sum);
    det.appendChild(inner.frag);
    frag.appendChild(det);
  }
  const files = node.files.slice().sort((a, b) => a.p.localeCompare(b.p));
  let matched = false;
  for (const f of files) {
    const name = f.p.split('/').pop();
    const hit = matchFile(f, query);
    if (!hit.ok) continue;
    matched = true;
    const b = document.createElement('button');
    b.type = 'button';
    b.className = 'file';
    b.dataset.path = f.p;
    b.style.paddingLeft = (22 + depth * 12) + 'px';
    b.innerHTML = esc(name) + (hit.count
      ? '<span class="ln hits">' + hit.count + '\u00d7</span>'
      : '<span class="ln">' + f.l + '</span>');
    b.title = f.p;
    frag.appendChild(b);
  }
  frag.hasMatch = matched || dirNames.length > 0;
  return { frag, hasMatch: frag.hasMatch };
}

const treeHost = el('tree');
let activePath = null;

function drawTree(query) {
  const q = (query || '').trim().toLowerCase();
  treeHost.innerHTML = '';
  const built = renderNode(buildTree(DATA.files), 0, q);
  treeHost.appendChild(built.frag);
  if (activePath) markActive(activePath);
  if (q && !built.hasMatch) {
    const p = document.createElement('p');
    p.style.cssText = 'padding:14px;font-size:12px;color:var(--text-dim)';
    p.textContent = 'No file name or contents match "' + q + '"';
    treeHost.appendChild(p);
  }
}

function markActive(path) {
  treeHost.querySelectorAll('.file.is-active').forEach((n) => n.classList.remove('is-active'));
  const node = treeHost.querySelector('.file[data-path="' + CSS.escape(path) + '"]');
  if (node) {
    node.classList.add('is-active');
    let p = node.parentElement;
    while (p && p !== treeHost) { if (p.tagName === 'DETAILS') p.open = true; p = p.parentElement; }
  }
}

/* ---------- viewer ---------- */
function openFile(path) {
  const f = BY_PATH.get(path);
  if (!f) return;
  activePath = path;
  el('v-path').textContent = f.p;
  el('v-meta').textContent = f.l.toLocaleString() + ' lines · ' + fmtBytes(f.s) + (f.x ? ' · truncated' : '');
  const nums = [];
  for (let i = 1; i <= f.l; i++) nums.push(i);
  el('v-gutter').textContent = nums.join('\n');
  el('v-code').innerHTML = highlight(f.t, f.e === 'gdshader' ? 'gdshader' : (f.e === 'gd' ? 'gd' : 'plain'));
  el('v-scroll').scrollTop = 0;
  el('v-scroll').scrollLeft = 0;
  markActive(path);
}

function fmtBytes(n) {
  return n < 1024 ? n + ' B' : (n / 1024).toFixed(1) + ' KB';
}

treeHost.addEventListener('click', (e) => {
  const btn = e.target.closest('.file');
  if (btn) openFile(btn.dataset.path);
});

el('tree-search').addEventListener('input', (e) => drawTree(e.target.value));

/* deep links from the world cards */
document.addEventListener('click', (e) => {
  const trigger = e.target.closest('[data-open]');
  if (!trigger) return;
  const path = trigger.dataset.open;
  if (!BY_PATH.has(path)) return;
  e.preventDefault();
  openFile(path);
  el('browser').scrollIntoView({ behavior: 'smooth', block: 'start' });
});

/* copy button */
async function copyText(text) {
  try { await navigator.clipboard.writeText(text); return true; } catch (e) { /* fall through */ }
  try {
    const ta = document.createElement('textarea');
    ta.value = text;
    ta.setAttribute('readonly', '');
    ta.style.cssText = 'position:fixed;top:0;left:0;opacity:0;pointer-events:none';
    document.body.appendChild(ta);
    ta.select();
    const ok = document.execCommand('copy');
    ta.remove();
    return ok;
  } catch (e) { return false; }
}

el('v-copy').addEventListener('click', async () => {
  const f = BY_PATH.get(activePath);
  if (!f) return;
  const ok = await copyText(f.t);
  el('v-copy').textContent = ok ? 'copied' : 'press ctrl+c';
  setTimeout(() => { el('v-copy').textContent = 'copy'; }, 1400);
});

/* ---------- toc highlight ---------- */
const links = [...document.querySelectorAll('.toc a')];
const targets = links.map((a) => document.querySelector(a.getAttribute('href'))).filter(Boolean);
if ('IntersectionObserver' in window && targets.length) {
  const io = new IntersectionObserver((entries) => {
    for (const entry of entries) {
      if (!entry.isIntersecting) continue;
      links.forEach((a) => a.classList.toggle('is-active', a.getAttribute('href') === '#' + entry.target.id));
    }
  }, { rootMargin: '-10% 0px -70% 0px' });
  targets.forEach((t) => io.observe(t));
}

/* ---------- boot ---------- */
drawTree('');
const first = DATA.files.find((f) => f.p === DATA.meta.primary) || DATA.files[0];
if (first) openFile(first.p);
'''



# --------------------------------------------------------------------------
# optional: embed a Godot web build so the page can actually play the game
# --------------------------------------------------------------------------

GAME_CSS = r"""
.play-card {
  background: var(--surface); border: 1px solid var(--border); border-radius: 14px;
  padding: 22px; display: flex; flex-direction: column; gap: 14px; align-items: flex-start;
}
.play-btn {
  font-family: var(--font-mono); font-size: 14px; font-weight: 600; letter-spacing: 1px;
  text-transform: uppercase; padding: 14px 30px; border-radius: 10px; cursor: pointer;
  background: var(--gold); color: #10161f; border: 1px solid var(--gold);
}
.play-btn:disabled { opacity: .55; cursor: default; }
.play-btn:hover:not(:disabled) { filter: brightness(1.08); }
.play-meta { display: flex; gap: 10px; flex-wrap: wrap; align-items: center;
  font-family: var(--font-mono); font-size: 11px; color: var(--text-dim); }
.play-hint { margin: 0; font-size: 13px; color: var(--text-dim); max-width: 70ch; }

#game-shell { position: fixed; inset: 0; z-index: 9999; background: #05080d; }
#game-shell[hidden] { display: none; }
#canvas { width: 100%; height: 100%; display: block; touch-action: none; outline: none; }
#status { position: absolute; inset: 0; display: flex; flex-direction: column;
  justify-content: center; align-items: center; gap: 16px; background: #0b1220;
  color: #dbe7f3; font-family: var(--font-mono); font-size: 13px; visibility: hidden; }
#status-progress { width: min(320px, 70vw); height: 6px; }
#status-notice { max-width: 80vw; text-align: center; white-space: pre-wrap; color: #e0705f; }
#game-close { position: absolute; top: 12px; right: 12px; z-index: 10000;
  width: 40px; height: 40px; border-radius: 50%; border: 1px solid rgba(255,255,255,.25);
  background: rgba(10,16,26,.75); color: #fff; font-size: 18px; cursor: pointer; }
body.vw-playing { overflow: hidden; }
#rotate-hint { position: absolute; left: 50%; bottom: 18px; transform: translateX(-50%);
  z-index: 10001; display: none; padding: 8px 16px; border-radius: 999px;
  background: rgba(10,16,26,.85); border: 1px solid rgba(255,255,255,.2);
  color: #dbe7f3; font-family: var(--font-mono); font-size: 11px; white-space: nowrap; }
@media (orientation: portrait) { #rotate-hint { display: block; } }
"""

GAME_SECTION = r"""
      <section id="play">
        <div class="section-label">00 — play it</div>
        <h2>Play it on this device</h2>
        <p class="section-note">
          The whole game is inside this file: the engine, the six worlds, every
          script. Nothing is downloaded and nothing is uploaded — press start and
          it runs here, offline, straight from the file you opened.
        </p>
        <div class="play-card">
          <div class="play-meta">
            <span class="tag tag--gold">WebGL2</span>
            <span>__GAME_SIZE__ embedded</span>
            <span>single-threaded build</span>
          </div>
          <button id="play-start" class="play-btn" type="button">Start the game</button>
          <p class="play-hint">
            Takes 20–40 s to build the island the first time; the bar tells you which
            stage it is on. On a phone: left thumb walks, drag the right side to look,
            and the on-screen buttons jump, run, swap camera and open settings.
            <strong>World F — Highland</strong> is the one with the ponds, flowers,
            herbs and shrubs.
          </p>
        </div>
      </section>

      <div id="game-shell" hidden>
        <canvas id="canvas">Your browser does not support the canvas element.</canvas>
        <div id="status">
          <progress id="status-progress"></progress>
          <div id="status-notice"></div>
        </div>
        <button id="game-close" type="button" title="Close">&times;</button>
        <div id="rotate-hint">rotate to landscape for the full view</div>
      </div>
"""


def _b64_gzip(path: str) -> str:
    import base64
    import gzip
    with open(path, "rb") as fh:
        raw = fh.read()
    return base64.b64encode(gzip.compress(raw, 9)).decode("ascii")


def build_game_block(game_dir: str) -> tuple[str, str]:
    """Return (html_to_inject, human_size) for an embedded Godot web build."""
    import re

    index_html = open(os.path.join(game_dir, "index.html"), encoding="utf-8").read()
    index_js = open(os.path.join(game_dir, "index.js"), encoding="utf-8").read()

    cfg_match = re.search(r"const GODOT_CONFIG = (\{.*?\});", index_html, re.S)
    if not cfg_match:
        raise SystemExit("no GODOT_CONFIG found in %s/index.html" % game_dir)
    godot_config = cfg_match.group(1)

    # Godot's stock bootstrap gates on Engine.getMissingFeatures() and, when that
    # is non-empty, tries to register a service worker. On a file:// page that
    # throws a SecurityError and the game never starts — even though it runs
    # fine. So drive the engine directly and let startGame() report any real
    # failure.
    bootstrap = (
        "const GODOT_CONFIG = " + godot_config + ";\n"
        "GODOT_CONFIG['ensureCrossOriginIsolationHeaders'] = false;\n"
        "const statusEl = document.getElementById('status');\n"
        "const progEl = document.getElementById('status-progress');\n"
        "const noticeEl = document.getElementById('status-notice');\n"
        "statusEl.style.visibility = 'visible';\n"
        "const engine = new Engine(GODOT_CONFIG);\n"
        "engine.startGame({\n"
        "  onProgress: function (current, total) {\n"
        "    if (current > 0 && total > 0) { progEl.value = current; progEl.max = total; }\n"
        "    else { progEl.removeAttribute('value'); progEl.removeAttribute('max'); }\n"
        "  },\n"
        "}).then(function () { statusEl.style.visibility = 'hidden'; },\n"
        "        function (err) {\n"
        "  noticeEl.textContent = String(err && err.message ? err.message : err);\n"
        "});"
    )

    # A literal </script> inside inlined JS would close the tag early. Escaping
    # the slash is a no-op for JS string and regex semantics.
    index_js = index_js.replace("</script", "<\\/script")
    bootstrap = bootstrap.replace("</script", "<\\/script")

    wasm_b64 = _b64_gzip(os.path.join(game_dir, "index.wasm"))
    pck_b64 = _b64_gzip(os.path.join(game_dir, "index.pck"))
    wk_b64 = _b64_gzip(os.path.join(game_dir, "index.audio.worklet.js"))
    wkpos_b64 = _b64_gzip(os.path.join(game_dir, "index.audio.position.worklet.js"))

    payload_mb = (len(wasm_b64) + len(pck_b64)) / 1024 / 1024

    launcher = r"""
(function () {
  const SRC = { "index.wasm": "vw-wasm", "index.pck": "vw-pck" };
  const MIME = { "index.wasm": "application/wasm", "index.pck": "application/octet-stream" };
  const WORKLETS = { "index.audio.worklet.js": "vw-wk", "index.audio.position.worklet.js": "vw-wkpos" };
  const cache = {};

  function b64ToBytes(id) {
    const text = document.getElementById(id).textContent.trim();
    const bin = atob(text);
    const out = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out;
  }

  async function inflate(id) {
    if (cache[id]) return cache[id];
    if (typeof DecompressionStream === "undefined") {
      throw new Error("This browser cannot decompress the embedded game data. Needs Chrome 80+, Safari 16.4+ or Firefox 113+.");
    }
    const gz = b64ToBytes(id);
    const stream = new Blob([gz]).stream().pipeThrough(new DecompressionStream("gzip"));
    const out = new Uint8Array(await new Response(stream).arrayBuffer());
    cache[id] = out;
    return out;
  }

  // The engine asks for its .wasm and .pck by URL. There is no server here, so
  // answer those two requests from memory and pass everything else through.
  const origFetch = window.fetch ? window.fetch.bind(window) : null;
  window.fetch = function (input, init) {
    let url = "";
    try { url = typeof input === "string" ? input : (input && input.url) || String(input); } catch (e) { url = ""; }
    const name = url.split("#")[0].split("?")[0].split("/").pop();
    if (SRC[name]) {
      return inflate(SRC[name]).then(function (buf) {
        return new Response(buf, {
          status: 200,
          headers: { "Content-Type": MIME[name], "Content-Length": String(buf.length) },
        });
      });
    }
    if (origFetch) return origFetch(input, init);
    return Promise.reject(new Error("fetch unavailable"));
  };

  // Audio worklets are loaded by URL too, which a blob: address satisfies.
  if (window.AudioWorklet && AudioWorklet.prototype.addModule) {
    const origAdd = AudioWorklet.prototype.addModule;
    AudioWorklet.prototype.addModule = function (url, options) {
      const name = String(url).split("/").pop();
      if (WORKLETS[name]) {
        const self = this;   // `this` is not the worklet inside the promise
        return inflate(WORKLETS[name]).then(function (buf) {
          let binary = "";
          for (let i = 0; i < buf.length; i++) binary += String.fromCharCode(buf[i]);
          const dataUrl = "data:text/javascript;base64," + btoa(binary);
          return origAdd.call(self, dataUrl, options).catch(function () {
            // A file:// page has a null origin, so no module URL it can build is
            // same-origin. The game runs fine without the audio worklet.
            console.warn("audio worklet unavailable; continuing silently");
          });
        }).catch(function () {
          console.warn("audio worklet could not be decoded; continuing silently");
        });
      }
      return origAdd.call(this, url, options);
    };
  }

  const startBtn = document.getElementById("play-start");
  const shell = document.getElementById("game-shell");
  const closeBtn = document.getElementById("game-close");
  let booted = false;

  closeBtn.addEventListener("click", function () {
    shell.hidden = true;
    document.body.classList.remove("vw-playing");
  });

  startBtn.addEventListener("click", function () {
    shell.hidden = false;
    document.body.classList.add("vw-playing");
    if (booted) return;
    booted = true;
    startBtn.disabled = true;
    startBtn.textContent = "Starting…";
    try {
      vwBoot();
    } catch (err) {
      const notice = document.getElementById("status-notice");
      const status = document.getElementById("status");
      status.style.visibility = "visible";
      if (notice) notice.textContent = String(err && err.message ? err.message : err);
    }
  });
})();
"""

    html = f"""
<script type="text/plain" id="vw-wasm">{wasm_b64}</script>
<script type="text/plain" id="vw-pck">{pck_b64}</script>
<script type="text/plain" id="vw-wk">{wk_b64}</script>
<script type="text/plain" id="vw-wkpos">{wkpos_b64}</script>
<script>{index_js}</script>
<script>
function vwBoot() {{
{bootstrap}
}}
</script>
<script>{launcher}</script>
"""
    return html, f"{payload_mb:.1f} MB"

def build_html(root: str, game_dir: str | None = None) -> str:
    data = collect(root)
    files = data["files"]
    stats = world_stats(files)
    hist = commits(10)
    head = git("rev-parse", "--short", "HEAD").strip()
    branch = git("rev-parse", "--abbrev-ref", "HEAD").strip()

    kpis = "".join(
        [
            kpi(str(len(WORLDS)), "worlds", 0, hero=True),
            kpi(f"{len(files)}", "files", 1),
            kpi(f"{data['lines']:,}", "lines", 2, hero=True),
            kpi(str(stats["shaders"]["files"] // 1), "shaders", 3),
            kpi(str(len(hist)), "commits", 4),
            kpi(f"{data['bytes'] / 1024:.0f} KB", "source", 5),
        ]
    )

    worlds_html = "\n".join(
        world_card(w, stats, i).replace(
            'class="wcard"', 'class="wcard wcard--default"' if w["default"] else 'class="wcard"'
        )
        for i, w in enumerate(WORLDS)
    )

    pillars_html = "\n".join(pillar_card(p, i) for i, p in enumerate(PILLARS))

    primary = "scripts/highland/highland_world_root.gd"
    for candidate in (
        "scripts/highland/highland_main.gd",
        "scripts/world/world.gd",
        "scripts/pillars/game_shell.gd",
    ):
        if any(f["p"] == candidate for f in files):
            primary = candidate
            break

    game_html, game_size = ("", "")
    if game_dir:
        game_html, game_size = build_game_block(game_dir)

    payload = {
        "meta": {
            "head": head,
            "branch": branch,
            "primary": primary,
            "fileCount": len(files),
            "lineCount": data["lines"],
            "byteCount": data["bytes"],
        },
        "files": files,
    }
    json_text = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).replace("</", "<\\/")

    template = """<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>Virtual World — repository view</title>
<link rel="preconnect" href="https://fonts.googleapis.com">
<link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
<link href="https://fonts.googleapis.com/css2?family=IBM+Plex+Sans:wght@300;400;500;600&family=IBM+Plex+Mono:wght@400;500;600&display=swap" rel="stylesheet">
<style>__CSS__</style>
</head>
<body>

<div class="wrap">
  <header class="hero">
    <div class="eyebrow">repository view · branch __BRANCH__ · __HEAD__</div>
    <h1>Virtual World
      <span class="thin">One brief, six complete procedural worlds — kept side by side instead of overwritten.</span>
    </h1>
    <p class="lede">
      A Godot 4.8 open-world foundation: mountains, terraced plateaus, plains, rivers that
      carve their own canyons, a day/night sky and fog that climbs from the ground into it.
      Runs on desktop <strong>and</strong> on a phone. Every file in the repository is
      embedded in this page — pick one from the tree and read it.
    </p>
    <div class="kpis">__KPIS__</div>
  </header>

  <div class="rule"></div>

  <div class="layout">
    <nav class="toc" aria-label="Sections">
      <div class="toc__t">Contents</div>
      <a href="#worlds">Six worlds</a>
      <a href="#architecture">How it fits</a>
      <a href="#browser">Files</a>
      <a href="#history">History</a>
      <a href="#verification">Verification</a>
    </nav>

    <main>

      <section id="worlds">
        <div class="section-label">01 — the shape of the repo</div>
        <h2>Six worlds, none overwritten</h2>
        <p class="section-note">
          Agents worked in parallel and each independently built a complete world. Rather than
          let the last one win, every world is namespaced and kept. They share one engine
          config, one icon and one autoload list; everything else is isolated.
        </p>
        <div class="wgrid">__WORLDS__</div>
        <div class="callout">
          <b>Rule that makes it work:</b> no world edits another world's files. Each owns a
          script folder, a shader prefix, a class prefix and its own entry scene. A world
          selector lists all six so they read as one product.
        </div>
      </section>

      <section id="architecture">
        <div class="section-label">02 — topology</div>
        <h2>How it fits together</h2>
        <p class="section-note">
          One scene opens, one world runs. Autoloads are shared but must stay inert until
          their own world activates them — otherwise opening world A would silently inherit
          world F's render scale, MSAA and shadow atlas.
        </p>

        <div class="spine">
          <div class="spine__node spine__node--top">
            <span class="spine__k">entry</span>
            <span class="spine__v">scenes/world_select.tscn</span>
            <span class="spine__d">lists every world, switches scene</span>
          </div>
          <div class="spine__arrow"><svg viewBox="0 0 20 20"><path d="M10 4 L10 16 M6 12 L10 16 L14 12"/></svg></div>
          <div class="spine__row">
            <div class="spine__leaf"><b>A — Endless</b><span>main.tscn</span></div>
            <div class="spine__leaf"><b>B — Pillars</b><span>pillar_world.tscn</span></div>
            <div class="spine__leaf"><b>C — Terraces</b><span>terraced_world.tscn</span></div>
            <div class="spine__leaf"><b>D — Vista</b><span>vista_world.tscn</span></div>
            <div class="spine__leaf"><b>E — Base Terrain</b><span>baseworld_world.tscn</span></div>
            <div class="spine__leaf"><b>F — Highland</b><span>highland_world.tscn</span></div>
          </div>
          <div class="spine__arrow"><svg viewBox="0 0 20 20"><path d="M10 4 L10 16 M6 12 L10 16 L14 12"/></svg></div>
          <div class="spine__node">
            <span class="spine__k">shared</span>
            <span class="spine__v">project.godot · icon.svg · autoloads</span>
            <span class="spine__d">GameSettings · VistaSettings · HighlandConfig · HighlandClock</span>
          </div>
        </div>

        <h3 style="font-size:16px;margin:30px 0 12px;color:var(--text-bright)">World F, inside — four pillars</h3>
        <div class="pgrid">__PILLARS__</div>
        <div class="callout">
          <b>Contract:</b> pillars never reference each other. Everything crosses through a
          signal wired once in <code>highland_main.gd</code>, so the graph stays acyclic and two
          agents can work on two pillars without conflicts.
        </div>
      </section>

      <section id="browser">
        <div class="section-label">03 — every file</div>
        <h2>Browse the repository</h2>
        <p class="section-note">
          __FILECOUNT__ text files, __LINECOUNT__ lines, __BYTES__ of source — all embedded in this
          page, so it works offline and from a file:// URL. Search the tree, click a file.
          <span id="hidden-note"></span>
        </p>

        <div class="browser">
          <div class="tree-pane">
            <div class="tree-tools">
              <input id="tree-search" class="tree-search" type="search" placeholder="filter names or contents…" autocomplete="off" spellcheck="false">
            </div>
            <div class="tree" id="tree"></div>
          </div>
          <div class="viewer">
            <div class="viewer__head">
              <span class="viewer__path" id="v-path">—</span>
              <span class="viewer__meta" id="v-meta"></span>
              <button class="viewer__btn" id="v-copy" type="button">copy</button>
            </div>
            <div class="code-scroll" id="v-scroll">
              <div class="code-inner">
                <div class="gutter" id="v-gutter"></div>
                <pre class="code"><code id="v-code"></code></pre>
              </div>
            </div>
          </div>
        </div>
      </section>

      <section id="history">
        <div class="section-label">04 — how it got here</div>
        <h2>Commit history</h2>
        <p class="section-note">Most recent first. Each entry is one agent landing a whole world.</p>
        <ul class="commits">__COMMITS__</ul>
      </section>

      <section id="verification">
        <div class="section-label">05 — what is actually proven</div>
        <h2>Verification</h2>
        <p class="section-note">
          Checked headless on Godot 4.8.stable. The one thing that could not be checked is the
          one thing a game is judged on — how it looks — because the build environment has no
          GPU and no display server.
        </p>
        <div class="table-wrap">
          <div class="table-scroll">
            <table>
              <thead>
                <tr><th>Check</th><th>Command / method</th><th>Result</th><th>Detail</th></tr>
              </thead>
              <tbody>__VERIFICATION__</tbody>
            </table>
          </div>
        </div>
      </section>

    </main>
  </div>

  <footer class="page-foot">
    <span>Virtual World · Godot 4.8 · generated from __HEAD__</span>
    <span>__FILECOUNT__ files · __LINECOUNT__ lines · single self-contained page</span>
  </footer>
</div>

<script id="repo-data" type="application/json">@@REPO_DATA@@</script>
<script>__JS__</script>
</body>
</html>
"""

    out = (
        template.replace("__CSS__", CSS)
        .replace("__JS__", JS)
        .replace("__KPIS__", kpis)
        .replace("__WORLDS__", worlds_html)
        .replace("__PILLARS__", pillars_html)
        .replace("__COMMITS__", commit_rows(hist))
        .replace("__VERIFICATION__", verification_rows())
        .replace("__BRANCH__", esc(branch))
        .replace("__HEAD__", esc(head))
        .replace("__FILECOUNT__", str(len(files)))
        .replace("__LINECOUNT__", f"{data['lines']:,}")
        .replace("__BYTES__", f"{data['bytes'] / 1024:.0f} KB")
    )

    # last, and only last: see the note in the template
    out = out.replace("@@REPO_DATA@@", json_text)

    if game_html:
        out = out.replace('</style>', GAME_CSS + "\n</style>", 1)
        out = out.replace('<a href="#worlds">Six worlds</a>',
                          '<a href="#play">Play</a>\n      <a href="#worlds">Six worlds</a>', 1)
        out = out.replace('      <section id="worlds">',
                          GAME_SECTION.replace("__GAME_SIZE__", game_size) + '\n      <section id="worlds">', 1)
        head, sep, tail = out.rpartition('</body>')   # only the real closing tag
        out = head + game_html + "\n" + sep + tail

    hidden = data["skipped"]
    if hidden:
        out = out.replace(
            '<span id="hidden-note"></span>',
            f'<span id="hidden-note">{hidden} generated <code>.uid</code> sidecars and '
            f"binaries are hidden.</span>",
        )
    return out


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", default="docs/repository.html")
    parser.add_argument("--game-dir", default=None,
                        help="a Godot web export folder to embed, making the page playable")
    args = parser.parse_args()

    root = repo_root()
    page = build_html(root, args.game_dir)

    target = os.path.join(root, args.out)
    os.makedirs(os.path.dirname(target) or ".", exist_ok=True)
    with open(target, "w", encoding="utf-8") as fh:
        fh.write(page)

    print(f"wrote {target}  ({len(page.encode('utf-8')) / 1024:.0f} KB)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
