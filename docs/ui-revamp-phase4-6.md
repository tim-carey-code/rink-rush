# UI revamp — Phase 4 (main menu) and Phase 6 (match HUD)

Branch `ui-revamp`. Builds on Phases 0–3 (theme, palette, screen stack, `hud.tscn`).
Art rules: `docs/ui-art-brief.md`.

Phase 5 (online UX) was folded into Phase 3: the connect-before-RPC fix, busy
state with Cancel, lobby with big code / Copy / Leave, inline errors with Retry,
and the server address in Settings › Advanced are all done. Leftovers (4-box code
input, a "Starting…" countdown, a public default server) wait on a real server.

## Phase 4 — Main menu with a live match behind it

Goal: the title screen sells the game. A real bots-vs-bots match plays, dimmed,
behind the menu instead of the placeholder rink drawing.

| # | Work | Done when |
|---|---|---|
| 4.1 | **Attract mode in `match_view.gd`.** `setup_attract()`: local sim, all four slots bot-driven (`ai.set_humans([])`), Pro skill both sides. Flag `attract` turns off: input, HUD/overlays, sounds, shake, flash, CrazySDK gameplay calls, midgame ads, the web state bridge, the controlled-skater marker. On `match_over` it starts a fresh sim after a short delay. | A match plays forever with no input, no sound, no errors |
| 4.2 | **Reusable layout.** `_layout()` fits the rink into a caller-given rect (`fit_rect`), not just "between the HUD bars". The match scene still uses the HUD bars. | Same rendering, any rect |
| 4.3 | **Menu backdrop.** `scenes/main.tscn` instances the match in attract mode inside a `SubViewportContainer` (stretch) behind the screens, so it can be dimmed/blurred as one image. Fit: the right ~2/3 of the screen, slightly zoomed so the ice fills it; left fade gradient keeps the menu column readable; dark vignette + desaturate via a small canvas shader or modulate. Remove the placeholder drawing from `menu_backdrop.gd` (keep the gradient/fade). | Title looks like the game is on behind it |
| 4.4 | **Pause rules.** The backdrop match pauses (stops stepping, keeps drawing) while a full-cover screen is up (Settings, How to Play), while the window is hidden or unfocused (`NOTIFICATION_APPLICATION_FOCUS_OUT`, web visibility), and stops completely when leaving the menu. Cap its sim to the normal tick rate. | No CPU burn behind full-cover screens or in a background tab |
| 4.5 | **Menu polish.** Logo lockup reads at every size (scale the logo down under 700 px height). Footer prompts switch keyboard / gamepad / touch glyphs from the last-used device (the prompt bar already tracks it — verify pad glyphs A/B and the D-pad). Version bottom-right. QUIT hidden on web, ONLINE hidden on CrazyGames (already in). | Prompts match the device in use |
| 4.6 | **Performance check on web.** Run the web build (llvmpipe/headless is not representative, so measure frame time in a browser via the existing web playtest bridge). If the backdrop costs more than ~3 ms/frame, drop the SubViewport to half resolution. | Menu holds 60 fps in the web build |

## Phase 6 — Finish the match HUD

Already in from Phase 3: broadcast score bug with team-colour panels, power-play
strip, dark banner plate, READY countdown plate, device-aware hint bar, messages
cleared when an overlay opens, rink fitted between the bars.

| # | Work | Done when |
|---|---|---|
| 6.1 | **Message queue with priorities** in `hud.gd`. Priorities: GOAL / match events (3) > PENALTY, PERIOD, OVERTIME (2) > GO!, FACEOFF (1) > WHISTLE (0). A lower-priority banner never replaces a higher one still on screen; it queues if it still matters (PENALTY after GOAL) or is dropped if stale (WHISTLE). Minimum on-screen time per banner. | A penalty no longer erases GOAL!; nothing flickers |
| 6.2 | **GOAL moment.** Banner plate gets a team-colour stripe; a second line names the scorer from the event's `slot`: "YOU", "TEAMMATE", "BOTS" / "RIVAL". Score digit punch (in) plus a brief team-colour glow on the scoring team's panel. The white screen flash becomes a short team-tinted flash, and is skipped when screen shake is off. | Goal reads as "who scored" at a glance |
| 6.3 | **Penalty-box timers.** Under each team panel in the score bug, a small chip per penalised skater with a countdown bar (team colour, mm:ss). Replaces the text-only strip's duplicate info; the PP/PK strip stays as the summary. Delete the dead `_draw_boxed()` path in `match_view.gd`. | You can see who is in the box and for how long |
| 6.4 | **Notice lane.** Short notices ("Back to full strength", "Opponent wants a rematch") go in a lane under the score bug; the longer penalty explanation stays as the bottom card but is shortened to one line plus the reason. Notices queue, max one visible. | No notice covers the middle of the ice |
| 6.5 | **Banner placement & sizing.** Banners sit in the upper third (already) and scale with the window; READY/GO! use the smaller size, GOAL the large one. Check 1024×600 and 2560×1080. | Banners never cover the faceoff dot at centre ice |
| 6.6 | **Online HUD states.** "CONNECTING…" / "WAITING FOR OPPONENT" as a persistent plate (not a timed banner) until the first snapshot; "OPPONENT LEFT" as a notice plus results status. | No stale or missing state text online |
| 6.7 | **Tests.** Extend `scripts/test/test_ui_layout.gd`: banner priority (penalty during GOAL keeps GOAL, then shows PENALTY), scorer line text, penalty chips appear/disappear with `sim.penalties`, HUD rects never overlap the rink rect at all sizes, backdrop runs N frames in attract mode without errors and restarts after `match_over`. | `tools/release.sh` tests pass |

## Verification for both phases
- `godot --headless --path . -s scripts/test/test_ui_layout.gd`, `sim_test`, `input_test` all pass.
- Screenshot sweep with `tools/ui_shots.gd` at 1280×720, 1920×1080, 1024×600, 2560×1080 (add: attract-mode title, goal with scorer, penalty chips, PP strip).
- Before/after screenshots to the user at the end.

Out of scope here: rink and in-world marker redesign (Phase 7), results stats (Phase 8), touch redesign (Phase 9).
