# Rink Rush v1.0-rc runbook

Everything needed to build, verify, and ship the current release candidate.

## One-command release

```bash
./tools/release.sh            # gates on tests, exports Web + Linux Server, smokes both
```

`release.sh` skips anything already built (pass `FORCE=1` to rebuild). It:

1. Verifies Godot 4.8 on PATH and runs `godot --headless --import`.
2. Gates on `scripts/test/sim_test.gd` (all sim rules) and
   `scripts/test/input_test.gd` (edge-triggered input).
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
  `ws://<host>:<port>` (menu → server URL field, persisted to
  `user://settings.cfg`).
- Room codes are 4 letters, printed to the server log at creation.
- Restarting wipes all rooms; clients see "Connection lost" and return to the
  menu. There is no persistence and no rejoin.
- Protocol: snapshots v1 at 20 Hz flat arrays ×6 players + per-team charge +
  carrier; client sends 20 intents/s, sanitized server-side. Client predicts
  its own skater and reconciles (snap > 40 px, else 20%/frame ease).
- The server never runs AI and never scores — all state is client-derived
  intents integrated once on the server.

## Tests

```bash
godot --headless -s scripts/test/sim_test.gd       # sim rules; must exit 0
godot --headless -s scripts/test/input_test.gd     # input edge cases
godot --headless -s scripts/test/predict_test.gd   # client prediction drift bounds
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
CrazyGames SDK global present, Enter starts a match, FACEOFF_WAIT → PLAY,
HUD renders. Watch the console for JS errors — the only acceptable noise is
Chromium's "GPU stall due to ReadPixels" warnings from screenshotting.

## Rookie balance (tuning dial)

`SimAI.ROOKIE_SKILL` (scripts/sim/ai.gd) scales the local opponent: slower
reaction, longer possession before shooting, aim spray, shorter check range,
per-tick hesitation (coasts), no predictive goalie slide. Tuned with the
newbie probe:

```bash
ROOKIE=0.75 godot --headless -s scripts/test/playtest_probe.gd   # 8 matches
# current: 0.75 → GF 3.9 / GA 4.2, shots 28-33 (winnable, not a walkover)
#           1.0 (off) → GF 3.1 / GA 6.9; 0.6 was an 8-0 walkover
```

The menu CheckButton (default ON) persists to `user://settings.cfg`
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
