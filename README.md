# Rink Rush

Fast, arcade-style **2v2 ice hockey** for the browser (and desktop). Built with
**Godot 4.8** + GDScript. Skate, pass, shoot, check. Faceoffs, three short periods,
sudden-death overtime, and a simple power play for interference.

![gameplay](.shots/m700.png)

## Play

**Desktop:** open the project in Godot 4.8 and press F5, or run:

```bash
godot --path .
```

**Browser:** a ready-to-serve build is in `build/web/`:

```bash
python3 -m http.server 8899 --bind 127.0.0.1 --directory build/web
# open http://127.0.0.1:8899
```

Serve it over HTTP(S) — the engine can't load from `file://`.

## Controls

Two context buttons do almost everything. The bottom of the screen always says what
they do right now.

| Action | Keyboard | Gamepad | Mouse / touch |
| --- | --- | --- | --- |
| Skate | WASD / arrows | Left stick | Touch: drag on left half |
| **Shoot** (with the puck: hold to charge, release to fire) | Space or J | A / Cross, RT | Left click / SHOOT |
| **Body check** (without the puck) | Space or J (also F, L, Shift) | A (also X / Square) | Left click / CHECK |
| **Pass** (with the puck; hands you the receiver) | E or K | B / Circle | Right click / PASS |
| **Switch skater** (without the puck) | E or K (also Q, Tab) | B (also Y, LB) | Right click / SWITCH |
| **Call for a pass** (your teammate has the puck) | Space or E | A or B | — |
| Aim | the way you skate, or the mouse if you just moved it | Right stick | Mouse |
| Rematch after a game | E | B | — |
| Back to menu | M or Esc | — | MENU button |

- You always control whoever on your team has the puck. When the other team steals it,
  control jumps to your skater who is closer to the puck.
- Bots play at one strength. Rookie mode is switched off (and hidden) until it is
  tuned again; see `docs/RUNBOOK.md`.
- Every button fires once per press. Holding Space while a pass arrives near the net
  sets up a one-timer: release to shoot.
- Shots aimed roughly at the net are pulled toward the side the goalie is leaving open.
  Quick shots from in close beat the goalie more often than long, soft ones.

## Match rules (arcade)

- 3 periods × 60 s, clock stops during stoppages.
- Goals reset to a center faceoff. After "SET" the puck drops: press shoot or pass
  first to win the draw. Pressing before the drop loses your window.
- **Body checks:** hitting the puck carrier is always legal and knocks the puck loose.
  Skating hard into the carrier's stick side can also poke it away.
- **Interference** is the only penalty: body-checking an opponent who is *nowhere near
  the puck* (more than ~1/3 of a zone away, hasn't had it in the last second, and isn't
  receiving a pass). The screen says who was called and why. The offender sits 10 s and
  their team plays a skater down. A power-play goal ends the penalty.
- Running into a goalie, or into your own teammate, is never a penalty.
- Tied after three periods → sudden-death overtime (golden goal, 2 min cap → tie).

## Online 1v1 (authoritative server)

Online play is **real**: a dedicated server simulates the whole match and owns
possession, goals, penalties, and the clock. Clients send intents only.
Your controlled skater moves with client-side prediction, so skating feels instant;
each snapshot gently corrects the ghost back onto the server's state.

**Run a server locally:**

```bash
# from source
godot --headless --path . res://scenes/server.tscn -- --port 8787
# or the exported binary (already in build/server/)
./build/server/rink_rush_server.x86_64 -- --port 8787
```

Then in two game clients: *Create Online Room* (gives you a 4-letter code) and
*Join Room* with that code. Two players in the public queue are matched together too.
Rematch after a game is one press.

**Deploying for real online play (what you need):**

1. A small VPS or container. Run the server binary on a public port, e.g. 8787.
2. Browsers need **wss://** on an https site, so put a TLS reverse proxy in front
   (Caddy example: `games.example.com { reverse_proxy /ws* localhost:8787 }` —
   the Godot WebSocket server does not do TLS itself).
3. In the game menu, set the server address to `wss://games.example.com` (it is
   saved to a local setting).

No accounts, database, or credentials are needed — room codes are the only state.

## Building

`export_presets.cfg` has presets for Web, Linux Server and CrazyGames (the same build
with the CrazyGames SDK script injected into `index.html`). Install Godot 4.8 export
templates once, then either run the one-shot pipeline:

```bash
tools/release.sh           # import, run the test suite, export web + server, smoke-test
tools/make_crazygames_build.sh   # build build/crazygames/ for the CrazyGames upload
```

or export by hand:

```bash
mkdir -p build/web build/server
godot --headless --path . --export-release "Web" build/web/index.html
godot --headless --path . --export-release "Linux Server" build/server/rink_rush_server.x86_64
```

The web build is ~10 MB gzipped (wasm ~9.5 MB, game data ~65 KB) with **no threads /
SharedArrayBuffer**, so it runs without cross-origin isolation headers and with
canvas auto-resize. All art is drawn procedurally and all sound is generated at
startup — no asset downloads.

## CrazyGames notes

- Build with `tools/make_crazygames_build.sh` and upload the contents of
  `build/crazygames/` as an HTML5 game. That build is `build/web/` plus the
  CrazyGames SDK script tag in `index.html`.
- The SDK is wired from `scripts/game/main_menu.gd` (loading events, gameplay
  start/stop, happytime on goals).
- Verified loading in Chromium and Firefox headless: boots, no console errors.

## Project layout

- `scripts/sim/sim.gd` — the whole authoritative simulation (tick-based, deterministic, no nodes)
- `scripts/sim/ai.gd` — teammate/opponent/goalie AI that fills input intents
- `scripts/game/` — view, HUD, input (kb/gamepad/mouse/touch), procedural SFX
- `scripts/net/net.gd` — one RPC surface used by clients and the dedicated server
- `scenes/server.tscn` — dedicated server scene (rooms, matchmaking, snapshots)

## Tests

```bash
godot --headless --path . -s scripts/test/sim_test.gd      # rule/physics/AI tests
godot --headless --path . -s scripts/test/playtest_probe.gd -- 10 newbie   # scripted-player match stats (newbie|careful|idle|ai)
godot --headless --path . -s scripts/test/shot_lab.gd      # goal % by shot spot and power vs the AI goalie
godot --headless --path . -s scripts/test/input_test.gd    # keyboard → action → sim
godot --headless --path . -s scripts/test/predict_test.gd  # client prediction drift bounds
godot --headless --path . -s scripts/test/net_probe.gd     # against a running server
```

The net probe needs the server on port 8799 and two instances (`-- --role=creator`,
`-- --role=joiner`); both should print `MATCH START` and collect snapshots.

## Known gaps

- Balance (from `playtest_probe`, 3-minute games): bot vs bot ~6-5, a careful scripted
  player ~4-3 win, a button-masher ~3-7 loss. Save rate ~80%.
- Online play predicts only movement: shots, checks and possession still wait on
  the server snapshot, so actions can land ~100 ms late on a high-latency link.
