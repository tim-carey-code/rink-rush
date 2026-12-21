extends Node2D
## Renders the authoritative sim, runs it locally (bot match) or follows
## server snapshots (online). Owns HUD, touch controls and event sounds.

enum Mode { LOCAL, ONLINE }


const TEAM_COLORS := Palette.TEAM
const ICE := Palette.ICE
const BOARDS := Palette.BOARDS
const RED_LINE := Palette.RED_LINE
const BLUE_LINE := Palette.BLUE_LINE
## World-space box the camera keeps on screen: the ice plus a sliver of boards.
const FIT_HALF := Vector2(Sim.HALF_X + 14.0, Sim.HALF_Y + 14.0)
const PauseScreen := preload("res://scenes/ui/pause_screen.tscn")
const ResultsScreen := preload("res://scenes/ui/results_screen.tscn")
const SNAP_DELAY := 0.09    # interpolation buffer (seconds)
const DRAW_GOLD := Color("ffd85c")

# Player sprite sheets (tools/make_player_sprites.py). Each frame is 192 px =
# 96 world units, faces +x, and is centred on the player.
const SHEETS := [preload("res://assets/sprites/team0.png"), preload("res://assets/sprites/team1.png")]
const FRAME_PX := 192.0
const SPRITE_SCALE := 0.65         # sheet pixels -> world units (sprite a bit bigger than the hitbox, like the old circles)
enum F { GLIDE, STRIDE_A, STRIDE_B, STRIDE_C, STRIDE_D, WINDUP, FOLLOW, CHECK, DOWN }
enum G { STANCE, BUTTERFLY, GLOVE }
const STRIDE := [F.STRIDE_A, F.STRIDE_B, F.STRIDE_C, F.STRIDE_D]
const STRIDE_LEN := 26.0           # world units skated per stride frame
# per-slot animation state: {angle, prev, speed, stride, shot, check, down, save}
var _anim := {}

var mode: int = Mode.LOCAL
var sim: Sim
var ai: SimAI
var my_team := 0
var player_input := PlayerInput.new()

# fixed-step local ticking
var _acc := 0.0

# online interpolation state
var net: Node = null              # MatchNet (scripts/net/net_client.gd)
var _snaps: Array = []            # [{t, players:[x0,y0,...], puck:[x,y]}]
var _local_time := 0.0
var _snap_time_offset := INF      # server clock minus local clock, set on first snapshot

# Client-side movement prediction (online): a ghost copy of the controlled
# skater integrates the same movement math (Sim.step_move) against local input
# between snapshots, so movement responds instantly instead of after ~90 ms.
# Snapshots correct the ghost: big error snaps, small error eases out.
var _ghost: Sim.Player = null
var _ghost_shot_armed := false    # local windup tracking (press -> shooting)

# fx
var _flash := 0.0                 # short team-tinted flash on goal
var _flash_col := Color.WHITE
var _shake := 0.0
var _over := false
var _human_slot := 0
var _ad_pending := false          # CrazyGames: show a midgame ad at the next safe point
var _ad_after_goal := false

# Faceoff draw feedback, shown in the hint bar.
var _draw_msg := ""
var _draw_msg_t := 0.0
var _draws_won := 0               # stop explaining the draw once the player has the hang of it
var _version_mismatch := false

@onready var hud: MatchHud = $HUD/Hud
@onready var overlays: ScreenStack = $HUD/Overlays

var _base_pos := Vector2.ZERO      # rink centre on screen (before shake)
var _view_scale := 0.67
var _results: UiScreen = null

# Attract mode: a silent bots-vs-bots match drawn behind the main menu.
# Set `attract` (and optionally `fit_rect` / `fit_zoom`) before adding to the tree.
var attract := false
var attract_paused := false        # stop stepping (keep the last frame)
var fit_rect := Rect2()            # where to fit the rink; empty = between the HUD bars
var fit_zoom := 1.0                # >1 zooms past "whole rink visible"
var _attract_restart_t := 0.0

func setup_attract() -> void:
	mode = Mode.LOCAL
	sim = Sim.new()
	ai = SimAI.new(sim)
	ai.set_humans([])
	_anim.clear()
	_attract_restart_t = 0.0

func setup_local(rookie := false) -> void:
	mode = Mode.LOCAL
	sim = Sim.new()
	if rookie:
		sim.bot_skill[1] = SimAI.ROOKIE_SKILL
	ai = SimAI.new(sim)
	ai.set_human(sim.active[0])
	sim.auto_draw[my_team] = false

func setup_online(net_client: Node, team: int) -> void:
	mode = Mode.ONLINE
	net = net_client
	my_team = team
	sim = Sim.new()
	net.snapshot_received.connect(_on_snapshot)
	net.event_received.connect(_on_net_event)
	net.opponent_state.connect(_on_opponent_state)

func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	get_viewport().size_changed.connect(_layout)
	_layout()
	if attract:
		setup_attract()
		$HUD.visible = false
		hud.visible = false
		set_process_input(false)
		set_process_unhandled_input(false)
		return
	# Keep processing while the tree is paused so the pause overlay and its
	# buttons stay alive; _physics_process guards the sim itself.
	process_mode = Node.PROCESS_MODE_ALWAYS
	var online: bool = get_tree().get_meta("match_mode", "local") == "online" \
		and get_tree().root.has_node("Net") \
		and get_tree().root.get_node("Net").my_slot >= 0
	if online:
		var net := get_tree().root.get_node("Net")
		setup_online(net, net.my_team)
	else:
		setup_local(get_tree().get_meta("rookie", Settings.rookie))
	overlays.process_mode = Node.PROCESS_MODE_ALWAYS
	hud.set_teams(_team_names())
	hud.touch_action.connect(_on_touch_action)
	hud.pause_pressed.connect(_open_pause)
	hud.set_touch_enabled(CrazySDK.wants_touch_controls())
	if online:
		hud.show_status("CONNECTING…", "")
	CrazySDK.set_gameplay(true)

## Fit the rink between the HUD bars (or into `fit_rect`) and centre it,
## for any window shape.
func _layout() -> void:
	var vs := get_viewport_rect().size
	var r := fit_rect
	if r.size.x <= 0.0 or r.size.y <= 0.0:
		r = Rect2(12.0, MatchHud.TOP_RESERVED, vs.x - 24.0,
			vs.y - MatchHud.TOP_RESERVED - MatchHud.BOTTOM_RESERVED)
	_view_scale = minf(r.size.x / (FIT_HALF.x * 2.0), r.size.y / (FIT_HALF.y * 2.0)) * fit_zoom
	scale = Vector2(_view_scale, _view_scale)
	_base_pos = r.get_center()
	position = _base_pos

func _team_names() -> Array:
	if mode == Mode.LOCAL:
		return ["YOU", "BOTS"]
	return ["YOU", "RIVAL"] if my_team == 0 else ["RIVAL", "YOU"]

func _process(delta: float) -> void:
	_local_time += delta
	player_input.now = _local_time
	_flash = maxf(0.0, _flash - delta * 3.5)
	_shake = maxf(0.0, _shake - delta * 3.0)
	_draw_msg_t = maxf(0.0, _draw_msg_t - delta)
	for a in _anim.values():
		for k in ["shot", "check", "down", "save"]:
			a[k] = maxf(0.0, a[k] - delta)
	queue_redraw()
	if attract:
		return
	_update_hud()
	if OS.has_feature("web"):
		_web_state_bridge(delta)

## Headless-QA bridge: expose match state as window.render_game_to_text() so
## browser test runners (web-game-playtest) can assert on it.
var _web_bridge_t := 0.0

const PHASE_NAMES := ["FACEOFF_WAIT", "PLAY", "GOAL_CELEB", "PENALTY_STOP", "PERIOD_BREAK", "GAME_OVER"]

func _web_state_bridge(dt: float) -> void:
	_web_bridge_t -= dt
	if _web_bridge_t > 0.0:
		return
	_web_bridge_t = 0.4
	var pn: String = PHASE_NAMES[sim.phase] if sim != null and sim.phase < PHASE_NAMES.size() else "BOOT"
	var js := "window.__rr_state = '%s';" % JSON.stringify({
		"phase": pn, "period": sim.period if sim != null else 0,
		"score0": sim.score[0] if sim != null else -1,
		"score1": sim.score[1] if sim != null else -1,
		"clock": sim.clock if sim != null else 0.0,
		"paused": get_tree().paused,
		"rookie": get_tree().get_meta("rookie", false),
	})
	JavaScriptBridge.eval(js, true)
	JavaScriptBridge.eval("window.render_game_to_text = function(){ return window.__rr_state || ''; };", true)

func _physics_process(_dt: float) -> void:
	if sim == null or get_tree().paused:
		return   # paused: overlays stay alive, the match freezes
	if attract:
		_attract_step()
		return
	if mode == Mode.LOCAL:
		_acc += get_physics_process_delta_time()
		var steps := 0
		while _acc >= Sim.TICK and steps < 4:
			_acc -= Sim.TICK
			var hslot: int = sim.active[my_team]
			ai.set_humans([hslot])
			var inputs := ai.gather_inputs(Sim.TICK)
			_human_slot = hslot
			inputs[hslot] = player_input.gather(sim.players[hslot].pos)
			sim.step(Sim.TICK, inputs)
			_consume_events()
			steps += 1
		# CrazyGames midgame ad at a natural break (after a goal / between periods).
		# The SDK pauses the tree while it runs and enforces its own 3-minute cooldown.
		if _ad_pending:
			_ad_pending = false
			CrazySDK.request_midgame()
		# quick rematch after a finished local match
		if sim.match_over and _results != null and Input.is_action_just_pressed("pass"):
			_rematch()
	elif mode == Mode.ONLINE and net != null:
		var me: int = sim.active[my_team]
		_human_slot = me
		var it: Dictionary = player_input.gather(sim.players[me].pos if me >= 0 else Vector2.ZERO)
		# Online play goes on behind the menu, so navigating it must not skate,
		# shoot or check. Send explicit neutrals: the server keeps the last intent.
		if overlays.has_screen():
			for k in it:
				it[k] = false if it[k] is bool else 0.0
		net.latest_intent = it
		# Only faceoffs get the SHOOT tap hold; everywhere else taps go out as-is.
		net.faceoff_active = sim.phase == Sim.Phase.FACEOFF_WAIT or sim.draw_t > 0.0
		_predict(me, it, get_physics_process_delta_time())
		# quick rematch
		if sim.match_over and _results != null and Input.is_action_just_pressed("pass"):
			_rematch()

## Attract mode: four bots, no sound or HUD; a new match starts shortly
## after one ends.
func _attract_step() -> void:
	if attract_paused:
		_acc = 0.0
		return
	var dt := get_physics_process_delta_time()
	if sim.match_over:
		_attract_restart_t += dt
		if _attract_restart_t > 2.5:
			setup_attract()
		return
	_acc += dt
	var steps := 0
	while _acc >= Sim.TICK and steps < 2:
		_acc -= Sim.TICK
		sim.step(Sim.TICK, ai.gather_inputs(Sim.TICK))
		for e in sim.events:
			_anim_event(e)
		steps += 1
	if steps == 2:
		_acc = 0.0   # never try to catch up: this is decoration

func _predict(me: int, it: Dictionary, dt: float) -> void:
	if me < 0 or me >= sim.players.size():
		_ghost = null
		return
	var auth: Sim.Player = sim.players[me]
	if _ghost == null or _ghost.slot != me:
		_ghost = Sim.Player.new()
		_ghost.slot = me
		_ghost.team = auth.team
		_ghost.is_goalie = auth.is_goalie
		_ghost.pos = auth.pos
		_ghost.vel = auth.vel
		_ghost.facing = auth.facing
	# Modifiers the server owns drift in with snapshots; we track our own
	# shot windup locally because it is immediate feedback.
	_ghost.stun = auth.stun
	_ghost.in_box = auth.in_box
	if sim.phase != Sim.Phase.PLAY or sim.draw_t > 0.0:
		# Stoppages freeze the server sim, and the server holds both centers
		# during the faceoff draw; pin the ghost so the skater does not skate
		# and rubber-band back.
		_ghost.pos = auth.pos
		_ghost.vel = auth.vel
		_ghost.pushing = false
		_ghost_shot_armed = it.get("sh", false)
		return
	var sh: bool = it.get("sh", false)
	var has_puck: bool = sim.puck.carrier == me
	if sh and not _ghost_shot_armed and has_puck and not auth.is_goalie:
		_ghost.shooting = true
		_ghost.charge = 0.0
	if _ghost.shooting:
		_ghost.charge = minf(1.0, _ghost.charge + dt / Sim.CHARGE_TIME)
		if not sh:
			_ghost.shooting = false   # the real shot happens server-side
	_ghost_shot_armed = sh
	var ck: bool = it.get("ck", false)
	if ck and not auth.prev_ck and auth.check_cd <= 0.0 and not has_puck:
		var cmove := Vector2(it.get("mx", 0.0), it.get("my", 0.0))
		if cmove.length() > 0.05:
			_ghost.check_t = Sim.CHECK_TIME
			_ghost.check_dir = cmove.normalized()
	auth.prev_ck = ck
	var move := Vector2(it.get("mx", 0.0), it.get("my", 0.0))
	if move.length() > 1.0:
		move = move.normalized()
	if _ghost.stun > 0.0:
		move = Vector2.ZERO   # checked or beaten on the draw: the server holds us too
	var aim := Vector2(it.get("ax", 0.0), it.get("ay", 0.0))
	sim.step_move(_ghost, move, dt, aim)

## Rematch after a finished match. Local matches get a midgame ad first.
func _rematch() -> void:
	if mode == Mode.ONLINE:
		if net != null:
			net.send_rematch()
		if _results != null:
			_results.set_status("Waiting for your opponent to accept…")
		return
	if CrazySDK.ad_in_progress:
		return
	CrazySDK.request_midgame(_restart_local)

func _restart_local() -> void:
	get_tree().paused = false
	overlays.clear()
	_results = null
	setup_local(get_tree().get_meta("rookie", Settings.rookie))
	_anim.clear()
	_over = false
	_flash = 0.0
	_shake = 0.0
	_draw_msg_t = 0.0
	hud.clear_messages()
	CrazySDK.set_gameplay(true)

# ---------------- events ----------------

func _consume_events() -> void:
	for e in sim.events:
		_handle_event(e)

func _on_net_event(e: Dictionary) -> void:
	_handle_event(e)

func _on_opponent_state(state: String) -> void:
	match state:
		"match_start":
			_on_match_start()
		"opponent_left":
			if _results != null:
				_results.set_status("Your opponent left the room.")
			else:
				_set_sub("Opponent left the room.", 4.0)
				hud.show_status("WAITING FOR OPPONENT", "A new player can join with your room code.")
		"rematch_request":
			if _results != null:
				_results.set_status("Your opponent wants a rematch!")
			else:
				_set_sub("Your opponent wants a rematch.", 3.0)

## A new match on the same connection (rematch, or a new opponent): drop
## everything left over from the previous one.
func _on_match_start() -> void:
	_snaps.clear()
	_snap_time_offset = INF
	_ghost = null
	_anim.clear()
	_over = false
	_draw_msg_t = 0.0
	_version_mismatch = false
	if _results != null or overlays.has_screen():
		overlays.clear()
		_results = null
		get_tree().paused = false
	CrazySDK.set_gameplay(true)
	hud.clear_status()
	hud.clear_messages()
	_set_banner("FACEOFF", Palette.TEXT, 1.4, MatchHud.PRI_PLAY)
	Sfx.play("drop")

func _anim_of(slot: int) -> Dictionary:
	if not _anim.has(slot):
		_anim[slot] = {"angle": 0.0 if sim.players[slot].team == 0 else PI, "prev": sim.players[slot].pos,
			"speed": 0.0, "prev_speed": 0.0, "lean": 0.0, "stride": 0.0, "shot": 0.0, "check": 0.0,
			"down": 0.0, "save": 0.0, "puffs": []}
	return _anim[slot]

## Drives the sprite poses from sim events (works the same online and offline).
func _anim_event(e: Dictionary) -> void:
	var slot: int = e.get("slot", -1)
	if slot < 0 or slot >= sim.players.size():
		return
	match e.kind:
		"shot":
			_anim_of(slot).shot = 0.28
		"pass", "clear":
			_anim_of(slot).shot = 0.18
		"check":
			_anim_of(slot).check = 0.3
		"hit":
			_anim_of(slot).check = 0.3
			var v: int = e.get("victim", -1)
			if v >= 0:
				_anim_of(v).down = Sim.CARRIER_HIT_STUN if e.carrier else Sim.CHECK_STUN
		"save":
			_anim_of(slot).save = 0.5

func _handle_event(e: Dictionary) -> void:
	_anim_event(e)
	match e.kind:
		"goal":
			Sfx.play("horn", -2.0)
			var scorer_team: int = e.get("team", 0)
			_flash_col = Palette.TEAM_LIGHT[scorer_team]
			_flash = 1.0 if Settings.screen_shake else 0.0
			_shake = 1.0
			if not overlays.has_screen():
				hud.show_goal(scorer_team, _scorer_line(e))
			if mode == Mode.LOCAL and not sim.match_over:
				_ad_after_goal = true
		"faceoff":
			if _ad_after_goal:
				_ad_after_goal = false
				_ad_pending = true
		"whistle":
			Sfx.play("whistle")
			_set_banner("WHISTLE", Palette.TEXT, 1.2, MatchHud.PRI_WHISTLE)
		"penalty":
			Sfx.play("penalty")
			var mine: bool = e.team == my_team
			var you: bool = mine and e.slot == _human_slot
			var who := "YOU" if you else ("YOUR TEAMMATE" if mine else "OPPONENT")
			var reason: String = str(e.get("reason", "interference")).to_upper()
			_set_banner("PENALTY", Palette.DANGER if mine else Palette.GOOD, 2.2, MatchHud.PRI_PENALTY)
			if overlays.has_screen():
				pass
			elif mine:
				hud.show_card("%s · %s · %d s in the box. Only check the puck carrier." % [who, reason.capitalize(), int(Sim.PENALTY_TIME)], 4.5)
			else:
				hud.show_card("OPPONENT · %s · Power play: you have an extra skater." % reason.capitalize(), 4.0)
		"shot":
			Sfx.play("shot", -4.0, 0.9 + e.power * 0.3)
		"pass":
			Sfx.play("pass", -6.0)
		"poke":
			Sfx.play("hit", -6.0, 1.4)
		"hit":
			Sfx.play("hit", -1.0 if e.carrier else -3.0, 0.8)
			_shake = maxf(_shake, 0.35 if e.carrier else 0.2)
		"save":
			Sfx.play("hit", -7.0, 1.6)
		"penalty_over":
			if e.team == my_team:
				_set_sub("Back to full strength.", 2.0)
		"drop":
			Sfx.play("drop", -4.0)
			_set_banner("GO!", Palette.TEXT, 0.65, MatchHud.PRI_PLAY)
		"draw_early":
			if e.team == my_team:
				_set_draw_msg("Too early! Wait for the puck to hit the ice.", 1.6)
		"draw_won":
			Sfx.play("pass", -5.0, 1.15)
			_anim_of(e.slot).shot = 0.18
			if e.team == my_team:
				_draws_won += 1
				_set_draw_msg("You won the draw!", 1.1)
			else:
				_set_draw_msg("Lost the draw", 1.0)
		"period":
			Sfx.play("buzzer", -2.0)
			_set_banner("PERIOD %d" % e.period, Palette.TEXT, 1.6, MatchHud.PRI_PENALTY)
			if mode == Mode.LOCAL:
				_ad_pending = true
				_ad_after_goal = false
		"ot_start":
			Sfx.play("buzzer", -2.0)
			_set_banner("OVERTIME", Palette.ACCENT, 2.2, MatchHud.PRI_PENALTY)
			_set_sub("Sudden death: next goal wins.", 3.0)
		"match_over":
			_over = true
			Sfx.play("buzzer", -2.0)
			_show_results(e.winner)
			CrazySDK.set_gameplay(false)
			if e.winner >= 0 and e.winner == my_team:
				CrazySDK.happytime()
		"switch":
			Sfx.play("pass", -10.0, 1.3)
		"goalie_hold":
			Sfx.play("hit", -8.0, 0.7)
		"clear":
			Sfx.play("pass", -4.0, 0.8)

func _set_sub(txt: String, t: float) -> void:
	if overlays.has_screen():
		return
	hud.show_notice(txt, t)

func _set_banner(txt: String, col: Color, t: float, pri: int = MatchHud.PRI_PLAY) -> void:
	if overlays.has_screen():
		return
	hud.show_banner(txt, col, t, pri)

## "YOU" / "TEAMMATE" / "BOTS" / "RIVAL" for the goal banner's second line.
func _scorer_line(e: Dictionary) -> String:
	var team: int = e.get("team", 0)
	var slot: int = e.get("slot", -1)
	if team != my_team:
		return "BOTS SCORE" if mode == Mode.LOCAL else "RIVAL SCORES"
	if mode == Mode.LOCAL and slot == _human_slot:
		return "YOU SCORE"
	if mode == Mode.ONLINE and slot >= 0 and slot == sim.active[my_team]:
		return "YOU SCORE"
	return "TEAMMATE SCORES"

# ---------------- online snapshots ----------------

func _on_snapshot(snap: Dictionary) -> void:
	# Ignore snapshots from an incompatible server contract, and say so.
	if snap.get("v", 0) != Sim.SNAPSHOT_VERSION:
		if not _version_mismatch:
			_version_mismatch = true
			hud.show_status("VERSION MISMATCH", "The game and server are on different versions. Try reloading.")
		return
	if _snap_time_offset == INF:
		# The server stamps snapshots with ITS uptime; align it with ours once.
		_snap_time_offset = snap.t - _local_time
		hud.clear_status()
	_snaps.append(snap)
	while _snaps.size() > 20:
		_snaps.pop_front()
	# mirror rule state into the local sim copy for HUD display
	sim.score = [snap.score[0], snap.score[1]]
	sim.clock = snap.clock
	sim.puck.carrier = snap.get("carrier", sim.puck.carrier)
	sim.period = snap.period
	sim.phase = snap.phase
	sim.phase_t = snap.phase_t
	sim.draw_t = snap.get("draw_t", 0.0)
	if net != null:
		sim.draw_window = net.draw_window    # from the one-time start event
	sim.overtime = snap.overtime
	sim.match_over = snap.match_over
	sim.winner = snap.winner
	sim.active = [snap.active[0], snap.active[1]]
	for i in snap.boxed.size():
		sim.players[i].in_box = snap.boxed[i]
	var stun = snap.get("stun", [])
	for i in mini(stun.size(), sim.players.size()):
		sim.players[i].stun = stun[i]
	sim.penalties.clear()
	for p in snap.penalties:
		var pen := Sim.Penalty.new()
		pen.team = p.team
		pen.slot = p.slot
		pen.time_left = p.time_left
		sim.penalties.append(pen)

## Interpolated entity positions for rendering.
func _render_state() -> Dictionary:
	var out := {"players": [], "puck": Vector2.ZERO, "charge": 0.0}
	if mode == Mode.LOCAL or sim == null:
		for p in sim.players:
			out.players.append([p.pos, p])
		out.puck = Vector2(sim.puck.pos)
		var hs: int = sim.active[my_team]
		out.charge = sim.players[hs].charge
		return out
	if _snaps.is_empty():
		for p in sim.players:
			out.players.append([p.pos, p])
		out.puck = Vector2(sim.puck.pos)
		return out
	# Render 90 ms behind the SERVER clock so a full buffer always exists.
	var rt: float = _local_time + _snap_time_offset - SNAP_DELAY
	var a: Dictionary = _snaps[0]
	var b: Dictionary = _snaps[0]
	for s in _snaps:
		if s.t <= rt:
			a = s
		if s.t >= rt:
			b = s
			break
	if b.t < rt:
		b = a
	var f := 0.0 if b.t <= a.t else clampf((rt - a.t) / maxf(0.001, b.t - a.t), 0.0, 1.0)
	var hs: int = sim.active[my_team]
	for i in sim.players.size():
		# players arrive flat: [x0,y0,x1,y1,...]
		var idx := i * 2
		if idx + 1 >= a.players.size():
			break
		var pa := Vector2(a.players[idx], a.players[idx + 1])
		var pb := Vector2(b.players[idx], b.players[idx + 1]) if idx + 1 < b.players.size() else pa
		var pos := pa.lerp(pb, f)
		if mode == Mode.ONLINE and _ghost != null and i == hs:
			var err: Vector2 = pos - _ghost.pos
			if err.length() > 40.0:
				_ghost.pos = pos       # teleport-level divergence: snap
			else:
				_ghost.pos += err * 0.2  # small drift: ease out over frames
			pos = _ghost.pos
			sim.players[i].pushing = _ghost.pushing
		var p: Sim.Player = sim.players[i]
		p.pos = pos
		p.in_box = a.boxed[i] if i < a.boxed.size() else p.in_box
		out.players.append([pos, p])
	out.puck = Vector2(a.puck[0], a.puck[1]).lerp(Vector2(b.puck[0], b.puck[1]), f)
	# charges are per team: the charge of MY team's active skater
	var ch: Array = b.get("charges", [0.0, 0.0])
	var ti: int = clampi(my_team, 0, ch.size() - 1)
	out.charge = ch[ti]
	return out

# ---------------- drawing ----------------

func _draw() -> void:
	if sim == null:
		return
	var st := _render_state()
	var shake := Vector2.ZERO
	if _shake > 0.0 and Settings.screen_shake:
		shake = Vector2(randf_range(-1, 1), randf_range(-1, 1)) * 8.0 * _shake
	_draw_rink()
	var hs: int = -1 if attract else sim.active[my_team]
	for item in st.players:
		var pos: Vector2 = item[0]
		var p: Sim.Player = item[1]
		if p.in_box:
			continue   # shown in the HUD instead (the box is off-screen)
		_draw_player(pos, p, p.slot == hs, st.charge if p.slot == hs else 0.0)
	if not _draw_faceoff(st.puck):
		_draw_puck(st.puck, st.players)
	if _flash > 0.0:
		var vr := _world_view_rect()
		draw_rect(vr, Color(_flash_col, 0.22 * _flash))
	# shake moves the whole view node
	position = _base_pos + shake

func _world_view_rect() -> Rect2:
	var inv := get_global_transform().affine_inverse()
	var vs := get_viewport_rect().size
	var a: Vector2 = inv * Vector2.ZERO
	var b: Vector2 = inv * vs
	return Rect2(a, b - a)

func _draw_rink() -> void:
	var hw := Sim.HALF_X + 26.0
	var hh := Sim.HALF_Y + 26.0
	# arena: stands fading out from the boards
	for k in 6:
		var grow := 30.0 + k * 34.0
		draw_colored_polygon(_round_rect_points(hw + grow, hh + grow, Sim.CORNER + 26.0 + grow), Color(Palette.SURFACE, 0.16))
	# boards (outer)
	draw_colored_polygon(_round_rect_points(hw, hh, Sim.CORNER + 26.0), BOARDS)
	# ice
	draw_colored_polygon(_round_rect_points(hw - 8.0, hh - 8.0, Sim.CORNER), ICE)
	# center red line
	draw_line(Vector2(0, -hh + 8), Vector2(0, hh - 8), Color(RED_LINE, 0.85), 6.0)
	# blue lines
	for sx in [-1.0, 1.0]:
		draw_line(Vector2(sx * 460.0, -hh + 8), Vector2(sx * 460.0, hh - 8), Color(BLUE_LINE, 0.7), 6.0)
	# faceoff circles + dots
	draw_arc(Vector2.ZERO, 105.0, 0, TAU, 48, Color(BLUE_LINE, 0.65), 4.0)
	draw_circle(Vector2.ZERO, 7.0, RED_LINE)
	for sx in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			var c := Vector2(sx * 570.0, sy * 290.0)
			draw_arc(c, 84.0, 0, TAU, 40, Color(BLUE_LINE, 0.65), 4.0)
			draw_circle(c, 6.0, RED_LINE)
	# goal creases + nets
	for sx in [-1.0, 1.0]:
		var gx: float = sx * Sim.GOAL_LINE_X
		var dir := Vector2(-sx, 0)
		# crease arc
		if sx > 0:
			draw_arc(Vector2(gx, 0), Sim.CREASE_R, PI * 0.5, PI * 1.5, 32, RED_LINE, 4.0)
		else:
			draw_arc(Vector2(gx, 0), Sim.CREASE_R, -PI * 0.5, PI * 0.5, 32, RED_LINE, 4.0)
		draw_line(Vector2(gx, -Sim.CREASE_R), Vector2(gx, -Sim.GOAL_MOUTH_HALF), RED_LINE, 3.0)
		draw_line(Vector2(gx, Sim.CREASE_R), Vector2(gx, Sim.GOAL_MOUTH_HALF), RED_LINE, 3.0)
		# goal line
		var cy: float = (hh - 8.0) - Sim.CORNER
		var dxc: float = absf(gx) - (hw - 8.0 - Sim.CORNER)
		var ylim: float = cy + sqrt(maxf(0.0, Sim.CORNER * Sim.CORNER - dxc * dxc)) - 3.0
		draw_line(Vector2(gx, -ylim), Vector2(gx, ylim), Color(RED_LINE, 0.6), 4.0)
		# net
		var back: float = gx + sx * Sim.NET_DEPTH
		draw_line(Vector2(gx, -Sim.GOAL_MOUTH_HALF), Vector2(back, -Sim.GOAL_MOUTH_HALF), BOARDS, 6.0)
		draw_line(Vector2(back, -Sim.GOAL_MOUTH_HALF), Vector2(back, Sim.GOAL_MOUTH_HALF), BOARDS, 6.0)
		draw_line(Vector2(back, Sim.GOAL_MOUTH_HALF), Vector2(gx, Sim.GOAL_MOUTH_HALF), BOARDS, 6.0)
		draw_rect(Rect2(Vector2(minf(gx, back), -Sim.GOAL_MOUTH_HALF), Vector2(Sim.NET_DEPTH, Sim.GOAL_MOUTH_HALF * 2.0)), Color(BOARDS, 0.15))

func _round_rect_points(hw: float, hh: float, r: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var cx := hw - r
	var cy := hh - r
	var corners := [
		[Vector2(cx, cy), 0.0], [Vector2(-cx, cy), PI * 0.5],
		[Vector2(-cx, -cy), PI], [Vector2(cx, -cy), PI * 1.5],
	]
	for c in corners:
		var center: Vector2 = c[0]
		var a0: float = c[1]
		for i in 13:
			var a := a0 + (PI * 0.5) * i / 12.0
			pts.append(center + Vector2(cos(a), sin(a)) * r)
	return pts

func _draw_player(pos: Vector2, p: Sim.Player, controlled: bool, charge: float) -> void:
	var r := Sim.GOALIE_R if p.is_goalie else Sim.SKATER_R
	var a := _anim_of(p.slot)
	# movement since last frame drives the stride cycle (and facing when online)
	var moved: Vector2 = pos - a.prev
	a.prev = pos
	var dt := maxf(get_process_delta_time(), 0.001)
	if moved.length() > 60.0:
		moved = Vector2.ZERO     # teleport (faceoff reset): don't animate it
	a.speed = lerpf(a.speed, moved.length() / dt, 0.25)
	a.stride = fmod(a.stride + moved.length() / STRIDE_LEN, 4.0)
	var want: float = a.angle
	if mode == Mode.LOCAL:
		want = p.facing.angle()
	elif moved.length() > 0.5 and not p.is_goalie:
		want = moved.angle()
	elif p.is_goalie or a.speed < 30.0:
		var to_puck: Vector2 = sim.puck.pos - pos
		if to_puck.length() > 1.0:
			want = to_puck.angle()
	var prev_angle: float = a.angle
	a.angle = lerp_angle(a.angle, want, 0.35 if mode == Mode.LOCAL else 0.2)
	# Carve lean: tilt into the turn, scaled by how fast the skater is turning
	# and how fast they are going (slow pivots don't lean).
	var turn := wrapf(a.angle - prev_angle, -PI, PI)
	var lean_target := clampf(turn * 5.0, -0.4, 0.4) * minf(a.speed / 320.0, 1.0)
	a.lean = lerpf(a.lean, lean_target, 0.22)
	_update_spray(pos, p, a, dt)
	_draw_spray(pos, a)
	# pick the pose
	var frame: int = F.GLIDE
	var row := 0
	if p.is_goalie:
		row = 1
		frame = G.STANCE
		if a.save > 0.0:
			frame = G.BUTTERFLY
		elif sim.puck.carrier == p.slot:
			frame = G.GLOVE
	elif a.down > 0.0 or (mode == Mode.LOCAL and p.stun > 0.0):
		frame = F.DOWN
	elif a.check > 0.0 or p.check_t > 0.0:
		frame = F.CHECK
	elif a.shot > 0.0:
		frame = F.FOLLOW
	elif charge > 0.0 or p.charge > 0.0 or p.ai_hold_shoot > 0.0:
		frame = F.WINDUP
	elif a.speed > 45.0 and (p.pushing or (mode == Mode.ONLINE and not controlled)):
		# Only stride while the skates are actually digging in; a released
		# stick GLIDES across the ice instead of running on the spot.
		frame = STRIDE[int(a.stride) % 4]
	if p.check_t > 0.0 or a.check > 0.0:
		# motion streak
		var back := Vector2.from_angle(a.angle)
		draw_line(pos - back * 40.0, pos - back * 16.0, Color(1, 1, 1, 0.5), 8.0)
	# soft shadow on the ice
	draw_set_transform(pos + Vector2(3, 5), 0.0, Vector2(1.0, 0.8))
	draw_circle(Vector2.ZERO, r + 2.0, Color(0.05, 0.1, 0.18, 0.18))
	draw_set_transform(pos, a.angle + a.lean * 0.6, Vector2(SPRITE_SCALE, SPRITE_SCALE))
	var src := Rect2(frame * FRAME_PX, row * FRAME_PX, FRAME_PX, FRAME_PX)
	var tint := Color(1, 1, 1, 0.6) if (mode == Mode.LOCAL and p.stun > 0.0 and frame != F.DOWN) else Color.WHITE
	draw_texture_rect_region(SHEETS[p.team], Rect2(-FRAME_PX / 2.0, -FRAME_PX / 2.0, FRAME_PX, FRAME_PX), src, tint)
	draw_set_transform(Vector2.ZERO)
	if sim.puck.carrier == p.slot and p.team != my_team and not p.is_goalie:
		draw_arc(pos, r + 10.0, 0, TAU, 40, Color("ffd85c"), 3.0)
	if controlled:
		var pulse := 0.75 + 0.25 * sin(_local_time * 6.0)
		draw_arc(pos, r + 8.0, 0, TAU, 40, Color(0, 0, 0, 0.6), 9.0)
		draw_arc(pos, r + 8.0, 0, TAU, 40, Color(1, 1, 1, pulse), 5.0)
		var tip := pos + Vector2(0, -r - 16)
		draw_polygon(PackedVector2Array([tip, tip + Vector2(-13, -18), tip + Vector2(13, -18)]), PackedColorArray([Color.WHITE]))
		draw_polyline(PackedVector2Array([tip, tip + Vector2(-13, -18), tip + Vector2(13, -18), tip]), Color(0, 0, 0, 0.7), 2.0)
		if p.check_cd > 0.0 and sim.puck.carrier != p.slot:
			# check recharging
			var f := 1.0 - p.check_cd / (Sim.CHECK_TIME + Sim.CHECK_COOLDOWN)
			draw_arc(pos, r + 15.0, -PI * 0.5, -PI * 0.5 + TAU * f, 24, Color(1, 1, 1, 0.35), 3.0)
		if charge > 0.0:
			draw_arc(pos, r + 14.0, -PI * 0.5, -PI * 0.5 + TAU * charge, 32, Color("ffd85c"), 6.0)

## Ice spray: hard pushes and hard carves kick up snow behind the skates.
func _update_spray(pos: Vector2, p: Sim.Player, a: Dictionary, dt: float) -> void:
	var puffs: Array = a.puffs
	for puff in puffs:
		puff.life -= dt
		puff.pos += puff.vel * dt
		puff.vel *= 0.92
	var carving: bool = absf(a.lean) > 0.18 and a.speed > 180.0
	var pushing: bool = a.speed > 140.0 and (p.pushing or (mode == Mode.ONLINE and not (p.slot == _human_slot)))
	if carving or pushing:
		var back := -Vector2.from_angle(a.angle)
		var side := back.orthogonal() * (1.0 if fmod(_local_time * 22.0 + float(p.slot) * 1.7, 2.0) < 1.0 else -1.0)
		puffs.append({"pos": pos + back * (Sim.SKATER_R * 0.9) + side * 7.0,
			"vel": back * (a.speed * 0.12) + Vector2(randf_range(-12, 12), randf_range(-12, 12)),
			"life": 0.4})
	if puffs.size() > 16:
		puffs = puffs.slice(puffs.size() - 16)
	a.puffs = puffs

func _draw_spray(pos: Vector2, a: Dictionary) -> void:
	for puff in a.puffs:
		if puff.life <= 0.0:
			continue
		var t: float = puff.life / 0.4
		draw_circle(puff.pos, 2.5 + 3.5 * (1.0 - t), Color(1, 1, 1, 0.5 * t))

func _draw_puck(pos: Vector2, players: Array) -> void:
	var carried := false
	for item in players:
		var p: Sim.Player = item[1]
		if sim.puck.carrier == p.slot:
			carried = true
	draw_circle(pos + Vector2(1.5, 1.5), Sim.PUCK_R, Color(0, 0, 0, 0.25))
	draw_circle(pos, Sim.PUCK_R, Color("111111"))
	draw_circle(pos + Vector2(-2.5, -2.5), Sim.PUCK_R * 0.3, Color(1, 1, 1, 0.6 if carried else 0.85))


## Faceoff: the ref holds the puck over the dot, a ring closes in during SET,
## and flashes when the puck hits the ice. Returns true if it drew the puck.
func _draw_faceoff(puck_pos: Vector2) -> bool:
	if sim.phase == Sim.Phase.FACEOFF_WAIT:
		var setting: bool = sim.phase_t <= Sim.FACEOFF_SET
		var k: float = clampf(sim.phase_t / Sim.FACEOFF_SET, 0.0, 1.0) if setting else 1.0
		if setting:
			draw_arc(Vector2.ZERO, 14.0 + 70.0 * k, 0, TAU, 40, Color(DRAW_GOLD, 0.35 + 0.5 * (1.0 - k)), 5.0)
		# puck held above the ice: shadow on the dot, puck lifted toward the camera
		var lift := 30.0 if not setting else 30.0 * k + 6.0
		draw_circle(Vector2(2, 2), Sim.PUCK_R * (0.7 + 0.3 * (1.0 - lift / 36.0)), Color(0, 0, 0, 0.22))
		var pp := Vector2(0, -lift)
		draw_circle(pp, Sim.PUCK_R * 1.15, Color("111111"))
		draw_circle(pp + Vector2(-2.5, -2.5), Sim.PUCK_R * 0.35, Color(1, 1, 1, 0.85))
		return true
	if sim.draw_t > 0.0:
		var k: float = 1.0 - sim.draw_t / maxf(0.01, sim.draw_window)
		draw_arc(Vector2.ZERO, 16.0 + 40.0 * k, 0, TAU, 40, Color(1, 1, 1, 0.8 * (1.0 - k)), 4.0)
	return false

# ---------------- HUD ----------------

## Push the current match state into the HUD (it ignores unchanged values).
func _update_hud() -> void:
	if sim == null:
		return
	hud.set_score(sim.score[0], sim.score[1])
	hud.set_clock(sim.period, sim.overtime, sim.clock)
	hud.set_penalties(sim.penalties, my_team, _human_slot if mode == Mode.LOCAL else sim.active[my_team])
	hud.set_in_play(not sim.match_over)
	hud.set_hint("" if overlays.has_screen() else _context_hint())
	if sim.phase == Sim.Phase.FACEOFF_WAIT and not sim.match_over and not overlays.has_screen():
		var setting: bool = sim.phase_t <= Sim.FACEOFF_SET
		hud.show_faceoff("SET" if setting else "FACEOFF", DRAW_GOLD if setting else Palette.TEXT, setting)
	else:
		hud.hide_faceoff()

func _set_draw_msg(txt: String, t: float) -> void:
	_draw_msg = txt
	_draw_msg_t = t

## What the two main buttons do right now, in the active device's words.
func _context_hint() -> String:
	if sim.match_over:
		return ""
	var me: int = sim.active[my_team]
	if me < 0:
		return ""
	var pad := _last_device == "pad"
	var touch := _last_device == "touch"
	var k_shoot := "A" if pad else ("SHOOT" if touch else "SPACE")
	var k_pass := "B" if pad else ("PASS" if touch else "E")
	var k_check := "X" if pad else ("CHECK" if touch else "SPACE")
	var k_switch := "Y" if pad else ("SWITCH" if touch else "E")
	if _draw_msg_t > 0.0:
		return _draw_msg
	if sim.phase == Sim.Phase.FACEOFF_WAIT and _draws_won < 2:
		return "Tap %s the moment the puck drops to win the draw" % k_shoot
	var p: Sim.Player = sim.players[me]
	var mate := sim.teammate_of(p)
	if sim.puck.carrier == me:
		return "%s  hold to charge a shot      %s  pass" % [k_shoot, k_pass]
	if sim.puck.carrier == mate.slot:
		return "%s  call for the pass      skate to get open" % k_pass
	var opp_has := sim.puck.carrier >= 0 and sim.players[sim.puck.carrier].team != my_team \
		and not sim.players[sim.puck.carrier].is_goalie
	if opp_has:
		return "%s  check the puck carrier      %s  switch skater" % [k_check, k_switch]
	return "skate onto the loose puck      %s  switch skater" % k_switch

# ---------------- results / pause ----------------

func _show_results(winner: int) -> void:
	hud.clear_messages()
	overlays.clear()
	get_tree().paused = false
	var title := "TIE GAME"
	var col := Palette.TEXT
	if winner >= 0:
		var won := winner == my_team
		title = "YOU WIN!" if won else "YOU LOSE"
		col = Palette.ACCENT if won else Palette.TEXT_DIM
	_results = overlays.push(ResultsScreen, {
		"title": title, "color": col, "names": _team_names(),
		"score": [sim.score[0], sim.score[1]], "my_team": my_team,
		"online": mode == Mode.ONLINE,
	})
	_results.rematch.connect(_rematch)
	_results.menu.connect(_to_menu)

func _open_pause() -> void:
	if sim == null or sim.match_over or overlays.has_screen() or CrazySDK.ad_in_progress:
		return
	hud.clear_messages()
	if mode == Mode.LOCAL:
		get_tree().paused = true
	var ps: UiScreen = overlays.push(PauseScreen, {"online": mode == Mode.ONLINE})
	ps.resume.connect(_close_pause)
	ps.restart.connect(func():
		overlays.clear()
		_restart_local())
	ps.quit.connect(_to_menu)
	if not overlays.emptied.is_connected(_on_overlays_emptied):
		overlays.emptied.connect(_on_overlays_emptied)

func _close_pause() -> void:
	overlays.clear()

func _on_overlays_emptied() -> void:
	if _results == null:
		get_tree().paused = false
	_release_touch()

func _release_touch() -> void:
	player_input.touch_shoot = false
	player_input.touch_pass = false
	player_input.touch_check = false
	player_input.touch_switch = false

func _on_touch_action(action: String, down: bool) -> void:
	_last_device = "touch"
	match action:
		"shoot": player_input.touch_shoot = down
		"pass":
			player_input.touch_pass = down
			if down and sim != null and sim.match_over and _results != null:
				_rematch()
		"check": player_input.touch_check = down
		"switch": player_input.touch_switch = down

# ---------------- input ----------------

var _touch_ids := {}
var _stick_origin := Vector2.ZERO
var _stick_vec := Vector2.ZERO
var _last_device := "kb"         # kb / pad / touch: picks the hint wording

func _input(event: InputEvent) -> void:
	if event is InputEventJoypadButton or (event is InputEventJoypadMotion and absf(event.axis_value) > 0.4):
		_last_device = "pad"
	elif event is InputEventKey or event is InputEventMouseButton:
		_last_device = "kb"
	elif event is InputEventScreenTouch:
		_last_device = "touch"

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		player_input.mouse_moved(_to_world(event.position))
	# touch stick: drag anywhere on the left half
	if event is InputEventScreenTouch:
		if event.pressed and event.position.x < get_viewport_rect().size.x * 0.5:
			_touch_ids[event.index] = true
			_stick_origin = event.position
			_stick_vec = Vector2.ZERO
		elif not event.pressed and _touch_ids.has(event.index):
			_touch_ids.erase(event.index)
			_stick_vec = Vector2.ZERO
			player_input.touch_move = Vector2.ZERO
	elif event is InputEventScreenDrag and _touch_ids.has(event.index):
		var v: Vector2 = (event.position - _stick_origin) / 90.0
		_stick_vec = v.limit_length(1.0)
		player_input.touch_move = _stick_vec
	# Pause / menu. Esc, M and Start all open it; while it is open the screen
	# stack handles Esc (back = resume), and M / Start close it again.
	if event.is_action_pressed("pause") and not event.is_echo():
		if overlays.has_screen():
			if overlays.top() != _results and overlays.size_() == 1:
				get_viewport().set_input_as_handled()
				_close_pause()
		else:
			get_viewport().set_input_as_handled()
			_open_pause()

func _to_menu() -> void:
	if CrazySDK.ad_in_progress:
		return
	if mode == Mode.ONLINE and net != null:
		net.leave()
	CrazySDK.set_gameplay(false)
	Router.goto("res://scenes/main.tscn")

func _to_world(screen: Vector2) -> Vector2:
	return get_global_transform().affine_inverse() * screen
