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

| Action | Keyboard | Gamepad | Mouse / touch |
| --- | --- | --- | --- |
| Move | WASD / arrows | Left stick | Touch: drag on left half |
| Shoot (hold = charge) | Space | A / Cross | Hold left click |
| Aim | movement dir (default) | Right stick | Move mouse |
| Pass (switches you to the receiver) | E | B / Circle | — |
| Body check | F or Shift | X / Square | Touch button |
| Switch skater (defense) | Q | Y / Triangle | Touch button |
| Rematch after a game | E | B | — |
| Back to menu | Esc | — | — |

Each team has two skaters + a goalie. You control one skater; your teammate is AI.
Passing hands control to the receiver; on defense, switch to whichever skater you want.

## Match rules (arcade)

- 3 periods × 60 s, clock stops during stoppages.
- Goals reset to a center faceoff with a short "READY..." count.
- **Interference:** a check burst that hits an opponent who is *away from the puck*
  is a penalty — whistle, banner, offender in the box for 12 s, their team plays a
  skater down (power play). Checking a puck carrier is legal and pokes the puck loose.
  Borderline collisions away from the puck are just body hits, never penalties.
- Tied after three periods → sudden-death overtime (golden goal, 2 min cap → tie).

## Online 1v1 (authoritative server)

Online play is **real**: a dedicated server simulates the whole match and owns
possession, goals, penalties, and the clock. Clients send intents only.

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

`export_presets.cfg` has two presets (Web, Linux Server). Install Godot 4.8 export
templates once, then:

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

- Upload the contents of `build/web/` as an HTML5 game.
- The build does not embed the CrazyGames SDK. Their onboarding generally expects
  it (loading events, ad breaks, happytime on goals). Add the SDK script tag via
  the export preset's `html/head_include` and call it from `scripts/game/main_menu.gd`
  (e.g. after `loading` events) — that is the only integration left to do.
- Tested loading in Chromium and Firefox headless: boots, no console errors.

## Project layout

- `scripts/sim/sim.gd` — the whole authoritative simulation (tick-based, deterministic, no nodes)
- `scripts/sim/ai.gd` — teammate/opponent/goalie AI that fills input intents
- `scripts/game/` — view, HUD, input (kb/gamepad/mouse/touch), procedural SFX
- `scripts/net/net.gd` — one RPC surface used by clients and the dedicated server
- `scenes/server.tscn` — dedicated server scene (rooms, matchmaking, snapshots)

## Tests

```bash
godot --headless --path . -s scripts/test/sim_test.gd      # 20 rule/physics/AI tests
godot --headless --path . -s scripts/test/input_test.gd    # keyboard → action → sim
godot --headless --path . -s scripts/test/net_probe.gd     # against a running server
```

The net probe needs the server on port 8799 and two instances (`-- --role=creator`,
`-- --role=joiner`); both should print `MATCH START` and collect snapshots.

## Known gaps

- Online play sends inputs and renders server snapshots (~100 ms interpolation
  buffer) with no client-side prediction; playable, but locals feel tighter than
  the internet.
- Bot balance is rough: AI-only matches end roughly 6–3 per game.
- No CrazyGames SDK wired in (see above).
