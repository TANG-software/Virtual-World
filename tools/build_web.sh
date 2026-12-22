#!/usr/bin/env bash
# Build the playable browser version of this repository.
#
#   ./tools/build_web.sh            -> build/web/
#
# Requirements:
#   * Godot 4.8 (set GODOT=/path/to/godot, or have `godot` on PATH)
#   * Godot 4.8 export templates installed, i.e.
#       ~/.local/share/godot/export_templates/4.8.stable/web_nothreads_release.zip
#     (download Godot_v4.8-stable_export_templates.tpz from the Godot releases
#      page and unpack its `templates/` folder to that path)
#
# What it does, and why:
#   * WebGL2 only supports the Compatibility renderer, so the export is made
#     from a scratch copy of the project with rendering_method=gl_compatibility.
#     The desktop project keeps Forward+.
#   * The main scene is switched to scenes/world_select.tscn so all six worlds
#     are reachable from one page.
#   * thread_support is off: the threaded template needs SharedArrayBuffer and
#     COOP/COEP headers, which most static hosts (and GitHub Pages) will not
#     send. Single-threaded runs anywhere, at the cost of slower world-gen —
#     which is why the terrain generator can be stepped across frames.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT="${GODOT:-godot}"
OUT="$ROOT/build/web"
WORK="$ROOT/build/.webproj"

rm -rf "$WORK" "$OUT"
mkdir -p "$OUT"
rsync -a --exclude '.git' --exclude 'build' --exclude '.godot' "$ROOT/" "$WORK/"

python3 - "$WORK" <<'PY'
import sys, pathlib
w = pathlib.Path(sys.argv[1])
p = w / "project.godot"
s = p.read_text()
s = s.replace('renderer/rendering_method="forward_plus"', 'renderer/rendering_method="gl_compatibility"')
s = s.replace('renderer/rendering_method.mobile="mobile"', 'renderer/rendering_method.mobile="gl_compatibility"')
s = s.replace('run/main_scene="res://scenes/main.tscn"', 'run/main_scene="res://scenes/world_select.tscn"')
s = s.replace('config/features=PackedStringArray("4.8", "Forward Plus")', 'config/features=PackedStringArray("4.8", "GL Compatibility")')
p.write_text(s)
(w / "export_presets.cfg").write_text("""[preset.0]

name="Web"
platform="Web"
runnable=true
export_filter="all_resources"
exclude_filter="tools/*, docs/*"
export_path="build/web/index.html"
script_export_mode=2

[preset.0.options]

variant/extensions_support=false
variant/thread_support=false
vram_texture_compression/for_desktop=true
html/export_icon=true
html/canvas_resize_policy=2
html/focus_canvas_on_start=true
progressive_web_app/enabled=false
progressive_web_app/background_color=Color(0.043, 0.071, 0.125, 1)
""")
PY

"$GODOT" --headless --path "$WORK" --import >/dev/null 2>&1 || true
"$GODOT" --headless --path "$WORK" --export-release "Web" "$OUT/index.html"

cp "$ROOT/tools/serve.py" "$OUT/serve.py" 2>/dev/null || cp "$ROOT/serve.py" "$OUT/serve.py" 2>/dev/null || true
echo
echo "Built $OUT"
echo "Play it with:  python3 $OUT/serve.py"
