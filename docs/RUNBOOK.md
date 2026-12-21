# Rink Rush v1.0-rc runbook

Everything needed to build, verify, and ship the current release candidate.

## One-command release

```bash
./tools/release.sh            # gates on tests, exports Web + Linux Server, smokes both
```

`release.sh` skips anything already built (pass `FORCE=1` to rebuild). It:

1. Verifies Godot 4.8 on PATH and runs `godot --headless --import`.
2. Gates on `sim_test`, `input_test`, `predict_test`, `faceoff_test` and
   `test_ui_layout` in `scripts/test/`. A test fails on a non-zero exit or any
   `SCRIPT ERROR` in its log.
3. Exports `build/web/index.html` ("CrazyGames" preset: single-threaded, so
   plain static hosting works — no COOP/COEP headers needed) and
   `build/server/rink_rush_server.x86_64` ("Linux Server" preset).
4. Smokes the web pack (index.pck present) and the server binary
   (`-- --server` prints "listening" within 10 s).
5. Writes `build/web/MANIFEST.txt` and `build/server/MANIFEST.txt`.

## Server operations

```bash
./build/server/rink_rush_server.x86_64 --headless -- --server --port 8787
```

- Dedicated room server for online 1v1; clients connect over
  `ws://<host>:<port>` (Settings › Advanced → server address, persisted to
  `user://settings.cfg`).
- Room codes are 4 letters, printed to the server log at creation.
- Restarting wipes all rooms; clients see "Connection lost" and return to the
  menu. There is no persistence and no rejoin.
- Protocol: snapshots v2 (`Sim.SNAPSHOT_VERSION`; deploy server and client together) at 20 Hz flat arrays ×6 players + per-team charge +
  carrier; client sends 20 intents/s, sanitized server-side. Client predicts
  its own skater and reconciles (snap > 40 px, else 20%/frame ease).
- The server never runs AI and never scores — all state is client-derived
  intents integrated once on the server.

## Tests

```bash
godot --headless -s scripts/test/sim_test.gd       # sim rules; must exit 0
godot --headless -s scripts/test/input_test.gd     # input edge cases
godot --headless -s scripts/test/predict_test.gd   # client prediction drift bounds
godot --headless -s scripts/test/faceoff_test.gd   # faceoff draw timing
godot --headless -s scripts/test/test_ui_layout.gd # menu/HUD layout and match view
# server round-trip (needs the exported server binary):
rm -f .room_code
(timeout 16 ./build/server/rink_rush_server.x86_64 --headless -- --server --port 8799 &)
sleep 2
godot --headless -s scripts/test/net_probe.gd -- --role=creator &
godot --headless -s scripts/test/net_probe.gd -- --role=joiner
rm -f .room_code
```

`predict_test.gd` bounds: ghost responds on the first predicted tick, stays
within render-delay + easing over 3 s, and reverses with input within 0.5 s.
`sim_test.gd`'s AI-switch check is seeded (`sim.rng.seed = 20261220`) —
unseeded it failed ~1 run in 15; keep the seed when editing the AI.

## Browser smoke test (CrazyGames build)

Serve `build/web/` statically, then run the skill runner with
`docs/web_smoke_plan.json`:

```bash
(cd /tmp && npm i playwright && npx playwright install chromium)
node .agents/skills/web-game-playtest/scripts/playtest.mjs \
  http://127.0.0.1:8899/index.html --plan docs/web_smoke_plan.json --out /tmp/rr-webshot
```

The build exposes `window.render_game_to_text()` (phase, period, score,
rookie flag; refreshed every 0.4 s). Exit 0 + screenshots mean: menu loads,
CrazyGames SDK global present, Enter twice (Play, then vs bots) starts a match, FACEOFF_WAIT → PLAY,
HUD renders. Watch the console for JS errors — the only acceptable noise is
Chromium's "GPU stall due to ReadPixels" warnings from screenshotting.

## Rookie balance (tuning dial)

`SimAI.ROOKIE_SKILL` (scripts/sim/ai.gd) is currently **1.0, i.e. rookie mode
has no effect** and the difficulty toggle on the Play screen is hidden
(`visible = false` in scenes/ui/play_screen.tscn; the `[game] rookie` plumbing
still works). After the goalie/shot rework, full-strength bots are already much
easier than the old rookie bots. Seeded newbie probe, 64 matches:

```bash
ROOKIE=0.85 godot --headless --path . -s scripts/test/playtest_probe.gd -- 64 newbie
# full strength (1.0): W57-L7, GF 6.5 / GA 3.1; idle human GA 3.2/match
# master's rookie 0.75: W22-L42 (the bar this PR already clears at 1.0)
# 0.85 as shipped before: W51-L13, idle GA 6.3 (harder than full strength).
# Reaction/check/aim-only variant (no patience, goalie always reads): <=0.55 is a
# walkover (64-0); 0.6-0.65 W61-L3 / W59-L5; 0.7-0.85 W53-L11 / W58-L6 with idle
# GA 4.5-4.8 (worse than full strength): too steep and non-monotonic to ship.
```

The skill dial (reaction time, check range, shot patience, aim spray, goalie
shot-read) is kept for experiments. Re-measure newbie, careful AND idle styles
before turning it back on. The setting persists to `user://settings.cfg`
`[game] rookie`. Online matches ignore it (both bots full strength).

## Shipping checklist

1. `./tools/release.sh` green, `git status` clean.
2. Browser smoke (above) green.
3. Tag: `git tag v1.0-rc && git push origin v1.0-rc` — the GitHub workflow
   attaches both builds to the release.
4. CrazyGames upload: zip `build/web/` contents (index.html at zip root),
   set dimensions to the game's viewport, test in their sandbox before
   submitting for review.
5. Update the version shown in the menu (`Version` label in main.tscn) and
   `project.godot` config/version together.

## Known limitations (accepted for v1.0)

- No persistence, no stats, no replays.
- Server restart drops rooms (no rejoin; clients return to menu).
- Room matchmaking is code-sharing only; CrazyGames room invites not wired.
- Client prediction covers movement + shot windup only; pass/check/goalie
  feedback waits for the server snapshot (~90 ms).
