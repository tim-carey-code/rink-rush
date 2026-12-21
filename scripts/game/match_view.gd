extends Node2D
## Renders the authoritative sim, runs it locally (bot match) or follows
## server snapshots (online). Owns HUD, touch controls and event sounds.

enum Mode { LOCAL, ONLINE }

const TEAM_COLORS := [Color("2f7fd6"), Color("e2622f")]
const TEAM_DARK := [Color("1d4f85"), Color("8f3a18")]
const ICE := Color("eef3f7")
const BOARDS := Color("16222e")
const RED_LINE := Color("d64550")
const BLUE_LINE := Color("3a6fd8")
const VIEW_W := 1280.0
const VIEW_H := 720.0
const SNAP_DELAY := 0.09    # interpolation buffer (seconds)
const DRAW_GOLD := Color("ffd85c")
const HUD_FONT := preload("res://assets/fonts/RussoOne-Regular.ttf")
const BODY_FONT := preload("res://assets/fonts/BarlowCondensed-SemiBold.ttf")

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
var _flash := 0.0                 # white flash on goal
var _shake := 0.0
var _banner := ""                 # big center text
var _banner_t := 0.0
var _banner_col := Color.WHITE
var _last_shoot_held := false
var _over := false
var _human_slot := 0
var _sub := ""                    # smaller explanation line under the banner
var _sub_t := 0.0
var _ad_pending := false          # CrazyGames: show a midgame ad at the next safe point
var _ad_after_goal := false

@onready var hud_layer: CanvasLayer = $HUD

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
	scale = Vector2(0.67, 0.67)
	position = Vector2(VIEW_W / 2.0, VIEW_H / 2.0 + 10.0)
	_build_hud()
	var online: bool = get_tree().get_meta("match_mode", "local") == "online" \
		and get_tree().root.has_node("Net") \
		and get_tree().root.get_node("Net").my_slot >= 0
	if online:
		var net := get_tree().root.get_node("Net")
		setup_online(net, net.my_team)
		_set_banner("WAITING FOR SERVER...", Color.WHITE, 1.0)
	else:
		setup_local(get_tree().get_meta("rookie", false))
	CrazySDK.set_gameplay(true)

func _process(delta: float) -> void:
	_local_time += delta
	player_input.now = _local_time
	if _sub_t > 0.0:
		_sub_t -= delta
	_flash = maxf(0.0, _flash - delta * 2.0)
	_shake = maxf(0.0, _shake - delta * 3.0)
	if _banner_t > 0.0:
		_banner_t -= delta
	_draw_msg_t = maxf(0.0, _draw_msg_t - delta)
	for a in _anim.values():
		for k in ["shot", "check", "down", "save"]:
			a[k] = maxf(0.0, a[k] - delta)
	queue_redraw()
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
		"rookie": get_tree().get_meta("rookie", false),
	})
	JavaScriptBridge.eval(js, true)
	JavaScriptBridge.eval("window.render_game_to_text = function(){ return window.__rr_state || ''; };", true)

func _physics_process(_dt: float) -> void:
	if sim == null:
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
		if sim.match_over and Input.is_action_just_pressed("pass"):
			_rematch()
	elif mode == Mode.ONLINE and net != null:
		var me: int = sim.active[my_team]
		_human_slot = me
		var it: Dictionary = player_input.gather(sim.players[me].pos if me >= 0 else Vector2.ZERO)
		net.latest_intent = it
		# Only faceoffs get the SHOOT tap hold; everywhere else taps go out as-is.
		net.faceoff_active = sim.phase == Sim.Phase.FACEOFF_WAIT or sim.draw_t > 0.0
		_predict(me, it, get_physics_process_delta_time())
		# quick rematch
		if sim.match_over and Input.is_action_just_pressed("pass"):
			_rematch()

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
		return
	if CrazySDK.ad_in_progress:
		return
	CrazySDK.request_midgame(func():
		setup_local(get_tree().get_meta("rookie", false))
		_over = false
		CrazySDK.set_gameplay(true))

# ---------------- events ----------------

func _consume_events() -> void:
	for e in sim.events:
		_handle_event(e)

func _on_net_event(e: Dictionary) -> void:
	_handle_event(e)

func _on_opponent_state(state: String) -> void:
	match state:
		"opponent_left":
			_set_banner("OPPONENT LEFT — waiting for a new one", Color("ff9c5c"), 4.0)
		"rematch_request":
			_set_banner("OPPONENT WANTS A REMATCH — press E to accept", Color("ffd85c"), 3.0)

func _anim_of(slot: int) -> Dictionary:
	if not _anim.has(slot):
		_anim[slot] = {"angle": 0.0 if sim.players[slot].team == 0 else PI, "prev": sim.players[slot].pos,
			"speed": 0.0, "stride": 0.0, "shot": 0.0, "check": 0.0, "down": 0.0, "save": 0.0}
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
			_flash = 1.0
			_shake = 1.0
			_set_banner("GOAL!", Color("ffd85c"), 2.0)
			if mode == Mode.LOCAL and not sim.match_over:
				_ad_after_goal = true
		"faceoff":
			if _ad_after_goal:
				_ad_after_goal = false
				_ad_pending = true
		"whistle":
			Sfx.play("whistle")
			if _banner_t <= 0.0:
				_set_banner("WHISTLE!", Color.WHITE, 1.2)
		"penalty":
			Sfx.play("penalty")
			var mine: bool = e.team == my_team
			var you: bool = mine and e.slot == _human_slot
			var who := "YOU" if you else ("YOUR TEAMMATE" if mine else "OPPONENT")
			var reason: String = str(e.get("reason", "interference")).to_upper()
			_set_banner("PENALTY: %s — %s" % [who, reason], Color("ff9c5c") if mine else Color("7fe07f"), 3.0)
			if mine:
				_set_sub("Checked a player who was nowhere near the puck.\nOnly hit the puck carrier (yellow ring). %d s in the box." % int(Sim.PENALTY_TIME), 4.5)
			else:
				_set_sub("POWER PLAY! You have an extra skater for %d seconds." % int(Sim.PENALTY_TIME), 4.0)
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
		"draw_early":
			if e.team == my_team:
				_set_draw_msg("Too early! Wait for the puck to hit the ice.", Color("ff9c5c"), 1.6)
		"draw_won":
			Sfx.play("pass", -5.0, 1.15)
			_anim_of(e.slot).shot = 0.18
			if e.team == my_team:
				_draws_won += 1
				_set_draw_msg("You won the draw!", Color("7fe07f"), 1.1)
			else:
				_set_draw_msg("Lost the draw", Color(1, 1, 1, 0.75), 1.0)
		"period":
			Sfx.play("buzzer", -2.0)
			_set_banner("PERIOD %d" % e.period, Color.WHITE, 1.6)
			if mode == Mode.LOCAL:
				_ad_pending = true
				_ad_after_goal = false
		"ot_start":
			Sfx.play("buzzer", -2.0)
			_set_banner("SUDDEN DEATH OVERTIME", Color("ff9c5c"), 2.2)
		"match_over":
			_over = true
			Sfx.play("buzzer", -2.0)
			var txt := "TIE GAME"
			if e.winner >= 0:
				if mode == Mode.ONLINE:
					txt = "YOU WIN!" if e.winner == my_team else "YOU LOSE"
				else:
					txt = "YOU WIN!" if e.winner == 0 else "BOTS WIN!"
			_set_banner(txt, Color("ffd85c"), 6.0)
			CrazySDK.set_gameplay(false)
			if e.winner >= 0 and e.winner == my_team:
				CrazySDK.happytime()
		"switch":
			Sfx.play("pass", -10.0, 1.3)
		"goalie_hold":
			Sfx.play("hit", -8.0, 0.7)
		"clear":
			Sfx.play("pass", -4.0, 0.8)
		"restart", "start":
			_snaps.clear()
			_snap_time_offset = INF
			_ghost = null
			_over = false
			CrazySDK.set_gameplay(true)
			_set_banner("MATCH START", Color.WHITE, 1.4)
			Sfx.play("drop")
		"opponent_left":
			pass

func _set_sub(txt: String, t: float) -> void:
	_sub = txt
	_sub_t = t

func _set_banner(txt: String, col: Color, t: float) -> void:
	_banner = txt
	_banner_t = t
	_banner_col = col

# ---------------- online snapshots ----------------

func _on_snapshot(snap: Dictionary) -> void:
	# Ignore snapshots from an incompatible server contract.
	if snap.get("v", 0) != 1:
		return
	if _snap_time_offset == INF:
		# The server stamps snapshots with ITS uptime; align it with ours once.
		_snap_time_offset = snap.t - _local_time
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
	if _shake > 0.0:
		shake = Vector2(randf_range(-1, 1), randf_range(-1, 1)) * 8.0 * _shake
	_draw_rink()
	var hs: int = sim.active[my_team]
	for item in st.players:
		var pos: Vector2 = item[0]
		var p: Sim.Player = item[1]
		if p.in_box:
			continue   # shown in the HUD instead (the box is off-screen)
		_draw_player(pos, p, p.slot == hs, st.charge if p.slot == hs else 0.0)
	if not _draw_faceoff(st.puck):
		_draw_puck(st.puck, st.players)
	if _flash > 0.0:
		draw_rect(Rect2(Vector2(-1050, -560), Vector2(2100, 1120)), Color(1, 1, 1, 0.35 * _flash))
	# shake by offsetting? Node2D has no offset in _draw; apply via position
	position = Vector2(VIEW_W / 2.0, VIEW_H / 2.0 + 10.0) + shake

func _draw_rink() -> void:
	var hw := Sim.HALF_X + 26.0
	var hh := Sim.HALF_Y + 26.0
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
	a.angle = lerp_angle(a.angle, want, 0.35 if mode == Mode.LOCAL else 0.2)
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
	elif a.speed > 45.0:
		frame = STRIDE[int(a.stride) % 4]
	if p.check_t > 0.0 or a.check > 0.0:
		# motion streak
		var back := Vector2.from_angle(a.angle)
		draw_line(pos - back * 40.0, pos - back * 16.0, Color(1, 1, 1, 0.5), 8.0)
	# soft shadow on the ice
	draw_set_transform(pos + Vector2(3, 5), 0.0, Vector2(1.0, 0.8))
	draw_circle(Vector2.ZERO, r + 2.0, Color(0.05, 0.1, 0.18, 0.18))
	draw_set_transform(pos, a.angle, Vector2(SPRITE_SCALE, SPRITE_SCALE))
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

func _draw_boxed(p: Sim.Player) -> void:
	var pos := sim.box_pos(p.team)
	draw_circle(pos, Sim.SKATER_R, Color(TEAM_COLORS[p.team], 0.35))
	var f := ThemeDB.fallback_font
	draw_string(f, pos + Vector2(-40, -34), "%d s" % int(ceil(maxf(0.0, _penalty_left(p)))), HORIZONTAL_ALIGNMENT_CENTER, 80, 18, Color.WHITE)
	draw_string(f, pos + Vector2(-40, 50), "PENALTY BOX", HORIZONTAL_ALIGNMENT_CENTER, 80, 13, Color(1, 1, 1, 0.7))

func _penalty_left(p: Sim.Player) -> float:
	for pen in sim.penalties:
		if pen.slot == p.slot:
			return pen.time_left
	return 0.0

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

var lbl_score: Label
var lbl_clock: Label
var lbl_period: Label
var banner: Label
var lbl_hint: Label
var lbl_draw: Label
var lbl_menu: Label
var _draw_msg := ""
var _draw_msg_t := 0.0
var _draw_msg_col := Color.WHITE
var _draws_won := 0        # stop explaining the faceoff once the player has the hang of it
var sub_label: Label
var pp_label: Label

func _build_hud() -> void:
	var f := ThemeDB.fallback_font
	lbl_score = _mk_label(Vector2(0, 6), 44, Color.WHITE)
	lbl_score.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl_score.set_anchors_preset(Control.PRESET_TOP_WIDE)
	lbl_clock = _mk_label(Vector2(0, 56), 26, Color("ffd85c"))
	lbl_clock.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl_clock.set_anchors_preset(Control.PRESET_TOP_WIDE)
	lbl_period = _mk_label(Vector2(10, 10), 20, Color(1, 1, 1, 0.85))
	pp_label = _mk_label(Vector2(0, 92), 18, Color("ff9c5c"), true)
	pp_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	pp_label.set_anchors_preset(Control.PRESET_TOP_WIDE)
	banner = _mk_label(Vector2(0, 250), 64, Color.WHITE)
	banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner.set_anchors_preset(Control.PRESET_TOP_WIDE)
	sub_label = _mk_label(Vector2(0, 335), 22, Color.WHITE, true)
	sub_label.size.y = 70
	sub_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub_label.set_anchors_preset(Control.PRESET_TOP_WIDE)
	lbl_draw = _mk_label(Vector2(0, 452), 24, Color.WHITE, true)
	lbl_draw.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	# Controls are taught on the menu; in play this line only appears when the
	# match is over (rematch prompt), so the bottom of the screen stays still.
	lbl_hint = _mk_label(Vector2(0, 676), 20, Color(1, 1, 1, 0.85), true)
	lbl_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl_hint.text = ""
	if not CrazySDK.wants_touch_controls():
		lbl_menu = _mk_label(Vector2(VIEW_W - 170, 12), 16, Color(1, 1, 1, 0.45), true)
		lbl_menu.size.x = 160
		lbl_menu.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		lbl_menu.text = "M  menu"
	_build_touch()

## body = true uses the condensed text face for sentences; headings use Russo One.
func _mk_label(pos: Vector2, size: int, col: Color, body := false) -> Label:
	var l := Label.new()
	var ls := LabelSettings.new()
	ls.font = BODY_FONT if body else HUD_FONT
	ls.font_size = size + (4 if body else 0)
	ls.font_color = col
	ls.outline_size = 8
	ls.outline_color = Color(0, 0, 0, 0.85)
	l.label_settings = ls
	l.position = pos
	l.size = Vector2(VIEW_W, size + 18)
	hud_layer.add_child(l)
	return l

func _update_hud() -> void:
	if sim == null:
		return
	var names := ["YOU", "BOTS"] if mode == Mode.LOCAL else (["YOU", "THEM"] if my_team == 0 else ["THEM", "YOU"])
	lbl_score.text = "%s   %d  :  %d   %s" % [names[0], sim.score[0], sim.score[1], names[1]]
	var t := int(ceil(sim.clock))
	lbl_clock.text = "%d:%02d" % [t / 60, t % 60]
	if sim.overtime:
		lbl_period.text = "OVERTIME — next goal wins"
	else:
		lbl_period.text = "PERIOD %d / 3" % sim.period
	var pp := ""
	for pen in sim.penalties:
		var mine: bool = pen.team == my_team
		pp += "%s  %ds    " % ["PENALTY KILL — you're a skater down" if mine else "POWER PLAY — they're a skater down", int(ceil(pen.time_left))]
	pp_label.text = pp
	banner.text = _banner if _banner_t > 0.0 else ""
	sub_label.text = _sub if _sub_t > 0.0 else ""
	lbl_hint.text = _end_hint()
	banner.label_settings.font_color = _banner_col
	if sim.phase == Sim.Phase.FACEOFF_WAIT and _banner_t <= 0.0:
		var setting: bool = sim.phase_t <= Sim.FACEOFF_SET
		banner.text = "SET" if setting else "FACEOFF"
		banner.label_settings.font_color = DRAW_GOLD if setting else Color.WHITE
	_update_draw_label()

func _update_draw_label() -> void:
	if _draw_msg_t > 0.0:
		lbl_draw.text = _draw_msg
		lbl_draw.label_settings.font_color = _draw_msg_col
	elif sim.phase == Sim.Phase.FACEOFF_WAIT and _draws_won < 2 and not sim.match_over:
		var key := "SHOOT" if CrazySDK.wants_touch_controls() else "SPACE"
		lbl_draw.text = "Tap %s the moment the puck drops to win the draw" % key
		lbl_draw.label_settings.font_color = Color(1, 1, 1, 0.9)
	else:
		lbl_draw.text = ""

func _set_draw_msg(txt: String, col: Color, t: float) -> void:
	_draw_msg = txt
	_draw_msg_col = col
	_draw_msg_t = t

## Shown only once the match is over.
func _end_hint() -> String:
	if not sim.match_over:
		return ""
	if CrazySDK.wants_touch_controls():
		return "Tap PASS for a %s" % ("rematch vote" if mode == Mode.ONLINE else "rematch")
	return "Press E for a %s, or M for the menu" % ("rematch vote" if mode == Mode.ONLINE else "rematch")

# ---------------- touch ----------------

var _touch_ids := {}
var _stick_origin := Vector2.ZERO
var _stick_vec := Vector2.ZERO

func _build_touch() -> void:
	# Simple on-screen buttons; visible only on phones and tablets (CrazyGames
	# device type when the SDK is present, touch support otherwise).
	if not CrazySDK.wants_touch_controls():
		return
	var menu := Button.new()
	menu.text = "MENU"
	menu.position = Vector2(1160, 8)
	menu.size = Vector2(100, 48)
	menu.pressed.connect(_to_menu)
	hud_layer.add_child(menu)
	var defs := [
		["SHOOT", Vector2(1080, 560), Color("ffd85c")],
		["PASS", Vector2(960, 620), Color("7fd65c")],
		["CHECK", Vector2(1160, 640), Color("e2622f")],
		["SWITCH", Vector2(860, 540), Color("7fb0ff")],
	]
	for d in defs:
		var b := Button.new()
		b.text = d[0]
		b.position = d[1] - Vector2(44, 28)
		b.size = Vector2(88, 56)
		var key: String = d[0]
		b.button_down.connect(func():
			if key == "SHOOT": player_input.touch_shoot = true
			elif key == "PASS":
				player_input.touch_pass = true
				if sim != null and sim.match_over: _rematch()
			elif key == "CHECK": player_input.touch_check = true
			elif key == "SWITCH": player_input.touch_switch = true)
		b.button_up.connect(func():
			if key == "SHOOT": player_input.touch_shoot = false
			elif key == "PASS": player_input.touch_pass = false
			elif key == "CHECK": player_input.touch_check = false
			elif key == "SWITCH": player_input.touch_switch = false)
		hud_layer.add_child(b)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		player_input.mouse_moved(_to_world(event.position))
	# touch stick: left half drag
	if event is InputEventScreenTouch:
		if event.pressed and event.position.x < VIEW_W * 0.5:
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
	# Back to menu. M works everywhere; Esc also exits browser fullscreen, so
	# it can't be the only way out on CrazyGames.
	if event.is_action_pressed("ui_cancel") \
		or (event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_M):
		_to_menu()

func _to_menu() -> void:
	if CrazySDK.ad_in_progress:
		return
	CrazySDK.set_gameplay(false)
	get_tree().change_scene_to_file("res://scenes/main.tscn")


func _to_world(screen: Vector2) -> Vector2:
	# view node sits centered with scale 0.67; invert
	var scale := 0.67
	return (screen - Vector2(VIEW_W / 2.0, VIEW_H / 2.0 + 10.0)) / scale
