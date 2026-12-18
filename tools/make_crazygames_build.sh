#!/usr/bin/env bash
# Builds build/crazygames/ for upload to CrazyGames without needing Godot's
# web export templates: re-exports the pack with the "CrazyGames" preset and
# reuses the engine files from build/web/, adding the preset's head include
# (SDK script + user-select CSS) to index.html.
# With export templates installed, this is the same as:
#   godot --headless --path . --export-release "CrazyGames"
# Usage: tools/make_crazygames_build.sh [path/to/godot]
set -euo pipefail
cd "$(dirname "$0")/.."
GODOT="${1:-godot}"
OUT=build/crazygames
mkdir -p "$OUT"
touch "$OUT/.gdignore"   # keep the editor from importing the copied PNGs
"$GODOT" --headless --path . --export-pack "CrazyGames" "$OUT/index.pck"
for f in index.js index.wasm index.audio.worklet.js index.audio.position.worklet.js \
         index.png index.icon.png index.apple-touch-icon.png; do
  cp build/web/$f "$OUT/$f"
done
python3 - "$OUT/index.html" <<'PY'
import re, sys
cfg = open("export_presets.cfg").read()
sec = cfg.split('name="CrazyGames"', 1)[1]
m = re.search(r'html/head_include="((?:[^"\\]|\\.)*)"', sec, re.S)
head = m.group(1).replace('\\"', '"').replace('\\\\', '\\')
html = open("build/web/index.html").read()
assert "</head>" in html
html = html.replace("</head>", head + "\n\t</head>", 1)
open(sys.argv[1], "w").write(html)
PY
echo "CrazyGames build ready in $OUT ($(ls "$OUT" | wc -l) files)"
