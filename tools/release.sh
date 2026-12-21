#!/usr/bin/env bash
# Repeatable release build: import, test, export, smoke-test.
# Requires Godot 4.8 CLI + matching export templates (web + linux at minimum).
# Usage: tools/release.sh [path/to/godot]
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .cache
GODOT="${1:-godot}"
VERSION="$("$GODOT" --version 2>/dev/null | head -1)"
echo "== Godot: $VERSION"
case "$VERSION" in 4.8*) ;; *) echo "FAIL: need Godot 4.8, got $VERSION" >&2; exit 2;; esac

echo "== Import"
"$GODOT" --headless --path . --import > .cache/import.log 2>&1 || { cat .cache/import.log; exit 1; }

echo "== Tests"
fail=0
for t in sim_test input_test predict_test faceoff_test test_ui_layout; do
  # Script errors don't change Godot's exit code, so scan the log as well.
  if "$GODOT" --headless --path . -s "scripts/test/$t.gd" > ".cache/$t.log" 2>&1 \
      && ! grep -q "SCRIPT ERROR" ".cache/$t.log"; then
    echo "  PASS $t"
  else
    echo "  FAIL $t"; cat ".cache/$t.log"; fail=1
  fi
done
[ "$fail" -eq 0 ] || exit 1

echo "== Export"
mkdir -p build/web build/server
"$GODOT" --headless --path . --export-release "Web" build/web/index.html > .cache/export_web.log 2>&1 || { tail -20 .cache/export_web.log; exit 1; }
echo "  web ok"

if [ -f ~/.local/share/godot/export_templates/4.8.stable/linux_release.x86_64 ]; then
  "$GODOT" --headless --path . --export-release "Linux Server" build/server/rink_rush_server.x86_64 > .cache/export_server.log 2>&1 || { tail -20 .cache/export_server.log; exit 1; }
  echo "  server ok"
else
  echo "  SKIP server export: Linux templates missing (install 4.8-stable templates)"
fi

if [ -f ~/.local/share/godot/export_templates/4.8.stable/web_nothreads_release.zip ]; then
  "$GODOT" --headless --path . --export-release "CrazyGames" build/crazygames/index.html > .cache/export_cg.log 2>&1 || { tail -20 .cache/export_cg.log; exit 1; }
  echo "  crazygames ok"
else
  echo "  SKIP crazygames: web templates missing"
fi

echo "== Smoke tests"
smoke() { # pack dir
  "$GODOT" --headless --main-pack "$1/index.pck" --quit-after 300 res://scenes/match.tscn > .cache/smoke_$(basename "$1").log 2>&1
  if grep -qE "SCRIPT ERROR|Failed loading resource" ".cache/smoke_$(basename "$1").log"; then
    echo "  FAIL smoke $(basename "$1")"; grep -E "SCRIPT ERROR|Failed loading" ".cache/smoke_$(basename "$1").log"; exit 1
  fi
  echo "  PASS smoke $(basename "$1")"
}
smoke build/web
if [ -f build/crazygames/index.pck ]; then smoke build/crazygames; fi
if [ -x build/server/rink_rush_server.x86_64 ]; then
  # --server promotes the autoload into dedicated-server mode (scene overrides
  # are rejected by template builds, so launch args are the only switch).
  # Startup is occasionally silent on a loaded machine — retry up to 3 times.
  ok=""
  for try in 1 2 3; do
    timeout 10 stdbuf -o0 -e0 ./build/server/rink_rush_server.x86_64 --headless -- --server --port 8799 > .cache/smoke_server.log 2>&1 || true
    if grep -q "listening" .cache/smoke_server.log; then ok=1; break; fi
    sleep 2
  done
  if [ -n "$ok" ]; then echo "  PASS smoke server"; else
    echo "  FAIL smoke server"; cat .cache/smoke_server.log; exit 1; fi
fi

echo "== Manifest"
{
  echo "godot $VERSION  $(git rev-parse --short HEAD 2>/dev/null || echo norev)  $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  for f in build/web/index.html build/web/index.pck build/web/index.wasm \
           build/crazygames/index.html build/crazygames/index.pck \
           build/server/rink_rush_server.x86_64; do
    [ -f "$f" ] && printf "%8d  %s  %s\n" "$(stat -c %s "$f")" "$(sha256sum "$f" | cut -c1-16)" "$f"
  done
} | tee build/MANIFEST.txt
echo "Release build complete."
