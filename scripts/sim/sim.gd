class_name Sim
extends RefCounted
## Authoritative ice hockey simulation. Tick-based, deterministic, no nodes.
## The same code drives offline play (bot matches) and the dedicated online server.
##
## Input dict per player slot: {mx,my,ax,ay,sh,ps,ck,sw}
##   sh = primary button  (with puck: hold to charge a shot, release to fire;
##                         without: body check, or call for a pass if your teammate has it)
##   ps = secondary button (with puck: pass;  without: switch skater, or call for a pass)
##   ck = dedicated check,  sw = dedicated switch.
## Buttons are sent as *held* state; the sim fires actions on the press edge.

const TICK := 1.0 / 30.0

# ---- Rink geometry (pixels, origin at center ice) ----
const HALF_X := 900.0            # boards half-length
const HALF_Y := 460.0            # boards half-width
const CORNER := 130.0            # rounded corner radius
const GOAL_LINE_X := 866.0       # goal line (red line the net sits on)
const GOAL_MOUTH := 144.0        # goal mouth width (total, |y| < 72)
const GOAL_MOUTH_HALF := 72.0
const CREASE_R := 96.0           # crease arc radius
const NET_DEPTH := 30.0          # interior depth of the net

# ---- Player tuning ----
const SKATER_R := 20.0
const GOALIE_R := 26.0
const SKATE_ACCEL := 2300.0
const SKATE_MAX := 440.0
const CARRY_MAX := 420.0
const STOP_DECEL := 200.0        # glide-out when the stick releases (ice carries you)
const BRAKE_DECEL := 1150.0      # hockey stop: stick hard against the motion
const TURN_GRIP := 6.0           # base turn rate; scaled down with speed so
                                 # fast skaters carve wide arcs instead of
                                 # pivoting like a runner
const ROLL_FRICTION := 220.0     # passive decel while gliding
const CHECK_SPEED := 820.0
const CHECK_ACCEL := 5200.0
const CHECK_TIME := 0.26         # burst duration
const CHECK_COOLDOWN := 0.9
const CHECK_STUN := 0.55
const CHECK_HOMING_R := 230.0    # a check lunges at an opponent within this range
const CARRIER_HIT_STUN := 0.6    # stun on a puck carrier who gets checked
const STRIP_BASE := 0.6          # chance a body check knocks the puck loose...
const STRIP_CLOSING := 1400.0    # ...plus closing speed / this (head-on hits strip more)
const STRIP_MAX := 0.8
# ---- Puck tuning ----
const PUCK_R := 9.0
const PUCK_FRICTION := 230.0
const PUCK_WALL_E := 0.72
const PUCK_MAX := 1150.0
const GRAB_R := 36.0             # control radius
const PASS_GRAB_R := 56.0        # larger for the intended receiver
const GRAB_SPEED_MAX := 560.0
const PASS_GRAB_SPEED_MAX := 950.0
const CARRY_OFFSET := 28.0       # puck rides in front of the carrier
const SHOT_MIN := 640.0
const SHOT_MAX := 1080.0
const CHARGE_TIME := 0.6
const SHOOTER_NO_REGRAB := 0.38
const POKE_REACH := 16.0         # stick reach past the puck for a poke check
const POKE_RATE := 3.0           # scales the per-tick poke chance (was 6: pokes felt constant)
const POKE_GRACE := 0.4          # seconds after a pickup before a poke can land
const PASS_MIN := 520.0
const PASS_MAX := 900.0
const AIM_ASSIST_DEG := 40.0     # shots this close to the net get pulled on target
const GOALIE_REACH := 24.0       # glove/pad reach beyond the goalie's body
const SAVE_BASE := 0.75          # save chance for a puck just off the goalie's body...
const SAVE_EDGE_DROP := 0.5     # ...falling this much at the very tip of the glove/pad
const SAVE_MOVING_DROP := 0.001  # a goalie still sliding across is easier to beat (per px/s)
const GOALIE_ACCEL := 2000.0     # quick lateral pushes in the crease
const GOALIE_MAX := 330.0

# ---- Rules ----
## Online contract. Bump when the snapshot or predicted movement changes, so a
## mismatched client and server refuse to mix instead of silently mispredicting.
const SNAPSHOT_VERSION := 2
const PERIOD_LEN := 60.0
const PERIODS := 3
const OT_LEN := 120.0
const FACEOFF_WAIT := 1.6         # players line up, then the ref holds the puck over the dot
const FACEOFF_SET := 0.6          # last part of the wait: pressing SHOOT now is too early
const DRAW_WINDOW := 0.6          # after the drop, first center to press SHOOT wins the draw
const BOT_DRAW_MIN := 0.20        # bot reaction time to the drop (seconds); humans are ~0.2-0.3
const BOT_DRAW_MAX := 0.45
const DRAW_LOSER_STUN := 0.35    # the beaten center can't move or grab the puck for a moment
const GOAL_CELEB := 2.4
const PENALTY_STOP := 1.8
const PERIOD_BREAK := 2.2
const PENALTY_TIME := 10.0
const CHECK_SHIELD := 1.0        # after losing the puck, a check on you is still legal this long
const INTERFERENCE_DIST := 320.0 # a check is interference only this far from the puck
const AUTO_SWITCH_MARGIN := 110.0

enum Phase { FACEOFF_WAIT, PLAY, GOAL_CELEB, PENALTY_STOP, PERIOD_BREAK, GAME_OVER }

class Player:
	var slot: int          # index into sim.players
	var team: int          # 0 = left/home, 1 = right/away
	var is_goalie := false
	var pos := Vector2.ZERO
	var vel := Vector2.ZERO
	var facing := Vector2.RIGHT
	var stun := 0.0
	var check_t := 0.0     # time left in check burst
	var check_cd := 0.0
	var check_dir := Vector2.ZERO
	var shield := 0.0      # interference shield timer
	var charge := 0.0      # shot windup
	var shooting := false
	var in_box := false    # serving a penalty
	var box_t := 0.0
	var ai_hold_shoot := 0.0  # internal AI windup timer
	var pushing := false      # stick pressed: skates digging in (stride anim)
	var poss_t := 0.0      # seconds this player has carried the puck
	var ai_check_wait := 0.0  # bots pause between check attempts
	var prev_sh := false
	var prev_ps := false
	var prev_ck := false
	var prev_sw := false

class Puck:
	var pos := Vector2.ZERO
	var vel := Vector2.ZERO
	var carrier := -1      # player slot or -1
	var last_shooter := -1
	var last_team := -1    # team that last touched the puck
	var no_regrab := 0.0
	var pass_target := -1  # intended receiver slot or -1
	var pass_t := 0.0
	var save_cd := 0.0     # goalie can't save the same puck twice in a row instantly
	var flight_t := 9.0    # seconds since the last shot left the stick

class Penalty:
	var team: int
	var slot: int          # offending player slot
	var time_left: float

# ---- World state ----
var players: Array[Player] = []
var puck := Puck.new()
var phase: int = Phase.FACEOFF_WAIT
var phase_t := FACEOFF_WAIT
var clock := PERIOD_LEN
var period := 1
var score := [0, 0]
var shots := [0, 0]
var penalties: Array[Penalty] = []
var tick := 0
var play_t := 0.0           # seconds since the last puck drop
var rng := RandomNumberGenerator.new()
var goal_scorer_slot := -1
var last_goal_team := -1
var overtime := false
var match_over := false
var winner := -1            # -1 tie, else team index
var active := [-1, -1]      # per team: slot of the human/AI-controlled skater
# Per-team AI strength (1.0 = full-strength bots). Rookie mode lowers the
# OPPONENT's team so new players get a fair first run; the human's own
# teammate stays at full strength so the game still feels like hockey.
var bot_skill := [1.0, 1.0]
var events: Array[Dictionary] = []   # consumed by caller each tick
# Faceoff draw. Hosts set auto_draw[team] = false for a team a human controls;
# bot teams react after a random delay instead of reading SHOOT.
var auto_draw := [true, true]
var draw_t := 0.0                  # time left in the draw window (0 = no draw on)
var draw_window := DRAW_WINDOW     # hosts widen this online to absorb ping
var draw_slots := [-1, -1]         # the two centers taking the draw
var draw_early := [false, false]   # jumped the drop: can't win this draw
var _draw_react := [INF, INF]

func _init() -> void:
	rng.randomize()
	# Slots 0,1 = team 0 skaters; 2,3 = team 1 skaters; 4,5 = goalies.
	for t in 2:
		for i in 2:
			var p := Player.new()
			p.slot = players.size()
			p.team = t
			players.append(p)
	for t in 2:
		var g := Player.new()
		g.slot = players.size()
		g.team = t
		g.is_goalie = true
		players.append(g)
		active[t] = t * 2      # first skater of each team starts controlled
	setup_faceoff(true)

func slot_of(team: int, index: int) -> int:
	return team * 2 + index

func controlled(team: int) -> Player:
	var s: int = active[team]
	return players[s] if s >= 0 and not players[s].in_box else _fallback_skater(team)

func _fallback_skater(team: int) -> Player:
	for i in 2:
		var p := players[slot_of(team, i)]
		if not p.in_box:
			return p
	return players[slot_of(team, 0)]

func teammate_of(p: Player) -> Player:
	return players[slot_of(p.team, 1 - (p.slot % 2))]

func opposite_net(team: int) -> Vector2:
	return Vector2(GOAL_LINE_X + 10.0, 0.0) if team == 0 else Vector2(-GOAL_LINE_X - 10.0, 0.0)

func own_net(team: int) -> Vector2:
	return Vector2(-GOAL_LINE_X, 0.0) if team == 0 else Vector2(GOAL_LINE_X, 0.0)

func goalie_of(team: int) -> Player:
	return players[4 + team]

## Where a goalie looks: at the puck, but never back into their own net. With the
## puck behind the goal line they look along the line toward it.
func goalie_look(g: Player) -> Vector2:
	var out := Vector2.RIGHT if g.team == 0 else Vector2.LEFT
	var to := puck.pos - g.pos
	if to.length() < 1.0:
		return out
	var d := to.normalized()
	if d.dot(out) < 0.15:
		d = (out * 0.15 + Vector2(0.0, signf(to.y) if to.y != 0.0 else 1.0)).normalized()
	return d

## Hand the human/active control of a team to another skater. Button history moves
## with it so a key that is still held doesn't fire again on the new skater.
func set_active(team: int, slot: int) -> void:
	var old: int = active[team]
	if old == slot:
		return
	if old >= 0:
		var o := players[old]
		var n := players[slot]
		n.prev_sh = o.prev_sh; n.prev_ps = o.prev_ps; n.prev_ck = o.prev_ck; n.prev_sw = o.prev_sw
		# The skater that was being driven by a held shoot key stops winding up.
		if o.shooting and puck.carrier != o.slot:
			o.shooting = false
			o.charge = 0.0
	active[team] = slot
	events.append({"kind": "switch", "team": team, "slot": slot})

# ================= Match flow =================

func setup_faceoff(first: bool) -> void:
	puck.pos = Vector2.ZERO
	puck.vel = Vector2.ZERO
	puck.carrier = -1
	puck.pass_target = -1
	puck.no_regrab = 0.0
	puck.last_team = -1
	# Left team attacks right: slot layout 0,1 = team0 skaters, 2,3 = team1, 4 = G0, 5 = G1.
	# Both centers line up the same distance from the dot so the draw is a fair race.
	var spots := [
		Vector2(-70, 0), Vector2(-260, 170),      # team 0 (attacking right)
		Vector2(70, 0), Vector2(260, -170),       # team 1 (attacking left)
	]
	var home_spots := [
		Vector2(-70, 0), Vector2(-260, 170),
		Vector2(70, 0), Vector2(260, -170),
	]
	for p in players:
		p.stun = 0.0; p.check_t = 0.0; p.charge = 0.0; p.shooting = false; p.ai_hold_shoot = 0.0; p.ai_check_wait = 0.0
		if p.is_goalie:
			p.pos = own_net(p.team) * 0.93
			p.vel = Vector2.ZERO
			p.facing = Vector2.RIGHT if p.team == 0 else Vector2.LEFT
		else:
			var idx := p.slot % 4
			p.pos = spots[idx] if first else home_spots[idx]
			p.vel = Vector2.ZERO
			p.facing = Vector2.RIGHT if p.team == 0 else Vector2.LEFT
	for p in players:
		if p.in_box:
			p.pos = box_pos(p.team)
	# Short-handed team: the remaining skater takes the draw.
	for t in 2:
		var a := players[slot_of(t, 0)]
		var b := players[slot_of(t, 1)]
		if a.in_box and not b.in_box:
			b.pos = spots[a.slot % 4]
	for t in 2:
		# The human always takes the faceoff with the center (slot 0 / 2) when available.
		var c := players[slot_of(t, 0)]
		var want := c.slot if not c.in_box else _fallback_skater(t).slot
		if active[t] != want:
			set_active(t, want)
		draw_slots[t] = want
	draw_early = [false, false]
	draw_t = 0.0

func box_pos(team: int) -> Vector2:
	# Off the ice (the HUD shows who is serving and for how long).
	return Vector2(-120 if team == 0 else 120, HALF_Y + 400)

func begin_faceoff() -> void:
	phase = Phase.FACEOFF_WAIT
	phase_t = FACEOFF_WAIT
	setup_faceoff(false)
	events.append({"kind": "faceoff"})

func score_goal(team: int, scorer_slot: int) -> void:
	score[team] += 1
	last_goal_team = team
	goal_scorer_slot = scorer_slot
	phase = Phase.GOAL_CELEB
	phase_t = GOAL_CELEB
	puck.carrier = -1
	puck.vel *= 0.2
	events.append({"kind": "goal", "team": team, "slot": scorer_slot})
	# A power-play goal ends the (first) penalty of the short-handed team.
	for pen in penalties:
		if pen.team != team:
			pen.time_left = 0.0
			break
	if overtime:
		match_over = true
		winner = team
		phase = Phase.GAME_OVER
		events.append({"kind": "match_over", "winner": team})

func _end_period() -> void:
	draw_t = 0.0
	if period >= PERIODS:
		if score[0] == score[1]:
			overtime = true
			period += 1
			clock = OT_LEN
			phase = Phase.PERIOD_BREAK
			phase_t = PERIOD_BREAK
			events.append({"kind": "ot_start"})
		else:
			match_over = true
			winner = 0 if score[0] > score[1] else 1
			phase = Phase.GAME_OVER
			events.append({"kind": "match_over", "winner": winner})
		return
	period += 1
	clock = PERIOD_LEN
	phase = Phase.PERIOD_BREAK
	phase_t = PERIOD_BREAK
	events.append({"kind": "period", "period": period})

## reason is a short human-readable cause shown in the HUD.
func call_penalty(team: int, p: Player, reason := "interference", victim := -1) -> void:
	# Only penalize skaters; never a goalie.
	if p.is_goalie or p.in_box:
		return
	for pen in penalties:
		if pen.team == team:
			pen.time_left = maxf(pen.time_left, PENALTY_TIME)
			events.append({"kind": "penalty", "team": team, "slot": p.slot, "extended": true,
				"reason": reason, "victim": victim})
			whistle_stop()
			return
	var pen := Penalty.new()
	pen.team = team
	pen.slot = p.slot
	pen.time_left = PENALTY_TIME
	penalties.append(pen)
	p.in_box = true
	p.box_t = PENALTY_TIME
	p.pos = box_pos(team)
	p.vel = Vector2.ZERO
	if active[team] == p.slot:
		set_active(team, _fallback_skater(team).slot)
	if puck.carrier == p.slot:
		release_puck(Vector2.ZERO)
	events.append({"kind": "penalty", "team": team, "slot": p.slot, "extended": false,
		"reason": reason, "victim": victim})
	whistle_stop()

func whistle_stop() -> void:
	draw_t = 0.0
	if phase == Phase.PLAY:
		phase = Phase.PENALTY_STOP
		phase_t = PENALTY_STOP
		release_puck(Vector2.ZERO)
		events.append({"kind": "whistle"})

# ================= Main step =================

## inputs: array of {mx,my,ax,ay,sh,ps,ck,sw} indexed by player slot (AI/human filled).
func step(dt: float, inputs: Array) -> void:
	events.clear()
	tick += 1

	match phase:
		Phase.FACEOFF_WAIT, Phase.GOAL_CELEB, Phase.PENALTY_STOP, Phase.PERIOD_BREAK:
			phase_t -= dt
			_update_boxes(dt)
			if phase == Phase.FACEOFF_WAIT and phase_t <= FACEOFF_SET:
				_check_early_draw(inputs)
			# Keep button history fresh so a key held through a stoppage doesn't
			# fire the instant play resumes.
			for i in players.size():
				_remember_buttons(players[i], inputs[i] if i < inputs.size() else {})
			if phase == Phase.FACEOFF_WAIT and phase_t <= 0.0:
				phase = Phase.PLAY
				play_t = 0.0
				puck.pos = Vector2.ZERO
				puck.vel = Vector2.ZERO
				draw_t = draw_window
				for t in 2:
					# Weaker bots (rookie mode) react more slowly to the drop.
					var skill := clampf(bot_skill[t], 0.4, 1.0)
					_draw_react[t] = minf(rng.randf_range(BOT_DRAW_MIN, BOT_DRAW_MAX) / skill, draw_window - 0.05) \
						if auto_draw[t] else INF
				events.append({"kind": "drop"})
			elif phase == Phase.GOAL_CELEB and phase_t <= 0.0:
				begin_faceoff()
			elif phase == Phase.PENALTY_STOP and phase_t <= 0.0:
				begin_faceoff()
			elif phase == Phase.PERIOD_BREAK and phase_t <= 0.0:
				phase = Phase.FACEOFF_WAIT
				phase_t = FACEOFF_WAIT
				setup_faceoff(true)
				events.append({"kind": "faceoff"})
		Phase.PLAY:
			_play_step(dt, inputs)
		Phase.GAME_OVER:
			pass

# ================= Faceoff draw =================
# The ref holds the puck over the dot ("SET"), then drops it. The first center
# to press SHOOT after the drop wins the draw and takes the puck; the other
# center is beaten for a moment. Pressing during SET is too early and forfeits that draw. If nobody
# reacts in time the puck squirts loose to one side.

func _check_early_draw(inputs: Array) -> void:
	for t in 2:
		var s: int = draw_slots[t]
		if auto_draw[t] or s < 0 or draw_early[t]:
			continue
		var inp: Dictionary = inputs[s] if s < inputs.size() else {}
		if inp.get("sh", false) and not players[s].prev_sh:
			draw_early[t] = true
			events.append({"kind": "draw_early", "team": t, "slot": s})

## Resolves the draw and returns the inputs with the two centers held still.
var _draw_held := {}
func _draw_tick(dt: float, inputs: Array) -> Array:
	var elapsed := draw_window - draw_t
	draw_t = maxf(0.0, draw_t - dt)
	puck.pos = Vector2.ZERO
	puck.vel = Vector2.ZERO
	puck.carrier = -1
	var win := -1
	var best := INF
	for t in 2:
		var s: int = draw_slots[t]
		# A center knocked down by a check during the window can't take the draw.
		if s < 0 or players[s].in_box or players[s].stun > 0.0 or draw_early[t]:
			continue
		var when := INF
		if auto_draw[t]:
			if _draw_react[t] <= elapsed + dt:
				when = _draw_react[t]
		else:
			var inp: Dictionary = inputs[s] if s < inputs.size() else {}
			if inp.get("sh", false) and not players[s].prev_sh:
				when = elapsed + dt * 0.5   # pressed somewhere inside this tick
		# Same-tick presses (two humans online) are a coin flip, not a team-0 win.
		if when < best or (when == best and when < INF and rng.randf() < 0.5):
			best = when
			win = t
	var out := inputs.duplicate()
	_draw_held.clear()
	for t in 2:
		var s: int = draw_slots[t]
		if s < 0 or s >= out.size():
			continue
		_draw_held[s] = out[s]
		out[s] = {}
	if win >= 0:
		draw_t = 0.0
		_win_draw(win)
	elif draw_t <= 0.0:
		# Nobody took it: the puck bounces off a stick blade to one side.
		puck.vel = Vector2(rng.randf_range(-0.4, 0.4), 1.0 if rng.randf() < 0.5 else -1.0).normalized() * 110.0
		events.append({"kind": "draw_loose"})
	return out

## Keep the real button state for the held centers so a SHOOT press used for
## the draw doesn't also fire a check or a windup on the next tick.
func _after_draw_inputs(_inputs: Array) -> void:
	for s in _draw_held:
		_remember_buttons(players[s], _draw_held[s])
	_draw_held.clear()

func _win_draw(team: int) -> void:
	# The winner pulls the puck onto their stick; the loser is beaten for a beat.
	var c := players[draw_slots[team]]
	var loser_slot: int = draw_slots[1 - team]
	puck.carrier = c.slot
	puck.vel = Vector2.ZERO
	puck.pass_target = -1
	puck.last_team = team
	if active[team] != c.slot:
		set_active(team, c.slot)
	if loser_slot >= 0:
		players[loser_slot].stun = maxf(players[loser_slot].stun, DRAW_LOSER_STUN)
	events.append({"kind": "draw_won", "team": team, "slot": c.slot})
	events.append({"kind": "possession", "slot": c.slot, "turnover": false})

func _remember_buttons(p: Player, inp: Dictionary) -> void:
	p.prev_sh = inp.get("sh", false)
	p.prev_ps = inp.get("ps", false)
	p.prev_ck = inp.get("ck", false)
	p.prev_sw = inp.get("sw", false)

func _update_boxes(dt: float) -> void:
	for pen in penalties:
		pen.time_left -= dt
	var expired := false
	for pen in penalties.duplicate():
		if pen.time_left <= 0.0:
			var p := players[pen.slot]
			if p != null:
				p.in_box = false
				# Re-enter from the bench door at center ice on their own side.
				p.pos = Vector2(-60.0 if p.team == 0 else 60.0, HALF_Y - SKATER_R - 4.0)
				p.vel = Vector2(0, -120)
			penalties.erase(pen)
			expired = true
			events.append({"kind": "penalty_over", "team": pen.team, "slot": pen.slot})
	if expired:
		events.append({"kind": "even_strength"})

func _play_step(dt: float, inputs: Array) -> void:
	clock -= dt
	play_t += dt
	if clock <= 0.0:
		clock = 0.0
		if overtime:
			match_over = true
			winner = -1
			phase = Phase.GAME_OVER
			events.append({"kind": "match_over", "winner": -1})
			return
		whistle_stop()
		_end_period()
		return

	if draw_t > 0.0:
		inputs = _draw_tick(dt, inputs)
	for i in players.size():
		_player_tick(players[i], inputs[i] if i < inputs.size() else {}, dt)
	_after_draw_inputs(inputs)
	_collisions(dt)
	_puck_tick(dt)
	_update_boxes(dt)

# ---- Player physics & actions ----

func _player_tick(p: Player, inp: Dictionary, dt: float) -> void:
	p.stun = maxf(0.0, p.stun - dt)
	p.check_cd = maxf(0.0, p.check_cd - dt)
	p.shield = maxf(0.0, p.shield - dt)
	p.poss_t = p.poss_t + dt if puck.carrier == p.slot else 0.0
	var sh: bool = inp.get("sh", false)
	var ps: bool = inp.get("ps", false)
	var ck: bool = inp.get("ck", false)
	var sw: bool = inp.get("sw", false)
	var sh_press := sh and not p.prev_sh
	var ps_press := ps and not p.prev_ps
	var ck_press := ck and not p.prev_ck
	var sw_press := sw and not p.prev_sw
	_remember_buttons(p, inp)
	if p.in_box:
		p.pos = box_pos(p.team)
		p.vel = Vector2.ZERO
		return
	var move := Vector2.ZERO
	var aim := Vector2.ZERO
	var stunned := p.stun > 0.0
	if inp.size() > 0 and not stunned:
		move = Vector2(inp.get("mx", 0.0), inp.get("my", 0.0))
		aim = Vector2(inp.get("ax", 0.0), inp.get("ay", 0.0))
	if move.length() > 1.0:
		move = move.normalized()
	var has_puck := puck.carrier == p.slot and not p.is_goalie

	if not stunned and not p.is_goalie:
		if has_puck:
			# Shot: press starts the windup, holding charges, releasing fires.
			# A fresh press starts the windup. Holding the button while a pass arrives
			# in shooting range sets up a one-timer.
			if sh_press or (sh and not p.shooting and p.charge == 0.0 and p.pos.distance_to(opposite_net(p.team)) < 560.0):
				p.shooting = true
			if p.shooting:
				if sh:
					p.charge = minf(1.0, p.charge + dt / CHARGE_TIME)
				else:
					_release_shot(p, aim if aim.length() > 0.1 else move)
			if ps_press and puck.carrier == p.slot:
				p.shooting = false
				p.charge = 0.0
				_do_pass(p, aim if aim.length() > 0.1 else move)
		else:
			p.shooting = false
			p.charge = 0.0
			var mate := teammate_of(p)
			var mate_has := puck.carrier == mate.slot
			if mate_has and (sh_press or ps_press) and active[p.team] == p.slot:
				# Call for the puck: your teammate feeds you.
				_do_pass(mate, Vector2.ZERO)
			else:
				if sh_press or ck_press:
					_start_check(p, move)
				if (ps_press or sw_press) and active[p.team] == p.slot and not mate.in_box:
					set_active(p.team, mate.slot)

	# Movement integration is shared with the client-side prediction
	# (match_view.gd): identical math keeps prediction drift bounded and
	# lets snapshots correct it.
	step_move(p, move, dt, aim)

## Movement integration shared by step() and the client-side prediction:
## windup slowdown, acceleration, facing and board constraint.
func step_move(p: Player, move: Vector2, dt: float, aim := Vector2.ZERO) -> void:
	# While winding up, carrier slows down (windup commitment)
	if p.shooting and move.length() > 0.1:
		move = move * 0.5

	# Are the skates digging in? Drives the stride animation (gliding coasters
	# hold a glide pose instead of flailing their legs).
	p.pushing = move.length() > 0.05

	# Acceleration
	var accel := SKATE_ACCEL
	var vmax := SKATE_MAX
	if puck.carrier == p.slot:
		vmax = CARRY_MAX
	if p.is_goalie:
		accel = GOALIE_ACCEL
		vmax = GOALIE_MAX
	if p.check_t > 0.0:
		# The burst drives along the check direction regardless of stick input.
		p.vel = p.vel.move_toward(p.check_dir * CHECK_SPEED, CHECK_ACCEL * dt)
	elif move.length() > 0.05:
		# Hockey stop first: the stick hard against the motion brakes instead of
		# pivoting (checked before the grip lerp so it can't flip the velocity).
		var spd := p.vel.length()
		if spd > 140.0 and move.dot(p.vel) < -0.55 * spd:
			p.vel = p.vel.move_toward(Vector2.ZERO, BRAKE_DECEL * dt)
		elif spd > 1.0:
			# Turn the existing speed toward the stick (skates bite).
			var want := move.normalized() * spd
			# Less bite at speed: a fast skater carves a wide arc, a slow one pivots.
			var grip := TURN_GRIP * (1.0 - 0.45 * minf(spd / vmax, 1.0))
			p.vel = p.vel.lerp(want, minf(1.0, grip * dt))
		p.vel += move * accel * dt
		p.vel = p.vel.limit_length(vmax)
	else:
		p.vel = p.vel.move_toward(Vector2.ZERO, STOP_DECEL * dt)
	if p.check_t <= 0.0:
		p.vel = p.vel.limit_length(vmax)
		p.vel -= p.vel * minf(ROLL_FRICTION / vmax, 1.0) * dt
	p.check_t = maxf(0.0, p.check_t - dt)
	if p.is_goalie:
		# Goalies always square up to the puck, even while sliding post to post.
		p.facing = p.facing.slerp(goalie_look(p), minf(1.0, 16.0 * dt)).normalized()
	elif p.shooting:
		if aim.length() > 0.1:
			p.facing = p.facing.slerp(aim.normalized(), minf(1.0, 14.0 * dt)).normalized()
	elif p.vel.length() > 30.0:
		p.facing = p.facing.slerp(p.vel.normalized(), minf(1.0, 12.0 * dt)).normalized()
	elif aim.length() > 0.1:
		p.facing = aim.normalized()

	p.pos += p.vel * dt
	_constrain_board(p, dt)

func _start_check(p: Player, move: Vector2) -> void:
	if p.is_goalie or p.check_cd > 0.0 or p.stun > 0.0:
		return
	# Lunge at the best opponent in front of you: the puck carrier first, else the nearest.
	var dir := move.normalized() if move.length() > 0.1 else p.facing
	var best: Player = null
	var best_s := INF
	for o in players:
		if o.team == p.team or o.is_goalie or o.in_box:
			continue
		var to := o.pos - p.pos
		var d := to.length()
		if d > CHECK_HOMING_R or d < 1.0:
			continue
		if dir.dot(to / d) < 0.2:
			continue
		var s := d - (140.0 if puck.carrier == o.slot else 0.0)
		if s < best_s:
			best_s = s
			best = o
	if best != null:
		dir = (best.pos + best.vel * 0.12 - p.pos).normalized()
	p.check_dir = dir
	p.check_t = CHECK_TIME
	p.check_cd = CHECK_TIME + CHECK_COOLDOWN
	p.facing = dir
	events.append({"kind": "check", "slot": p.slot})

# ---- Passing / shooting ----

func _release_shot(p: Player, aim: Vector2) -> void:
	p.shooting = false
	var ch := p.charge
	p.charge = 0.0
	if puck.carrier != p.slot:
		return
	var dir := aim.normalized() if aim.length() > 0.1 else p.facing
	dir = _shot_assist(p, dir)
	release_puck(dir * lerpf(SHOT_MIN, SHOT_MAX, ch))
	puck.pos = p.pos + dir * (SKATER_R + PUCK_R + 2.0)
	puck.last_shooter = p.slot
	puck.no_regrab = SHOOTER_NO_REGRAB
	puck.flight_t = 0.0
	shots[p.team] += 1
	events.append({"kind": "shot", "slot": p.slot, "power": ch})

## Shots roughly toward the net get pulled onto the side the goalie is leaving open,
## so keyboard players (8 directions) can still pick corners.
func _shot_assist(p: Player, dir: Vector2) -> Vector2:
	var net := opposite_net(p.team)
	var to_net := net - p.pos
	if to_net.length() > 1100.0 or absf(to_net.x) < 20.0:
		return dir
	var ang := absf(rad_to_deg(dir.angle_to(to_net)))
	if ang > AIM_ASSIST_DEG:
		return dir
	var g := goalie_of(1 - p.team)
	# Aim at the bigger hole the goalie leaves, as the shooter sees it: the angle
	# between each post and the edge of the goalie's body.
	var base := to_net.angle()
	var gx := signf(net.x) * GOAL_LINE_X
	var a_lo := wrapf((Vector2(gx, -GOAL_MOUTH_HALF + PUCK_R + 2.0) - p.pos).angle() - base, -PI, PI)
	var a_hi := wrapf((Vector2(gx, GOAL_MOUTH_HALF - PUCK_R - 2.0) - p.pos).angle() - base, -PI, PI)
	if a_lo > a_hi:
		var tmp := a_lo
		a_lo = a_hi
		a_hi = tmp
	var to_g := g.pos - p.pos
	var g_ang := wrapf(to_g.angle() - base, -PI, PI)
	var g_half := asin(clampf((GOALIE_R + PUCK_R) / maxf(to_g.length(), 1.0), 0.0, 1.0))
	# Clamp to the mouth: a goalie way off to one side leaves the whole net open.
	var span := a_hi - a_lo
	var gap_lo := clampf((g_ang - g_half) - a_lo, 0.0, span)
	var gap_hi := clampf(a_hi - (g_ang + g_half), 0.0, span)
	var aim_ang: float
	if absf(gap_lo - gap_hi) < 0.01:
		# Goalie square: use the side the shooter's stick points to.
		var stick := signf(dir.angle_to(to_net)) if absf(dir.angle_to(to_net)) > 0.02 else (1.0 if p.slot % 2 == 0 else -1.0)
		aim_ang = a_hi - gap_hi * 0.3 if stick < 0.0 else a_lo + gap_lo * 0.3
	elif gap_hi > gap_lo:
		aim_ang = a_hi - gap_hi * 0.3
	else:
		aim_ang = a_lo + gap_lo * 0.3
	# Harder, longer shots are less accurate: they can miss the net or find the goalie.
	var err := (8.0 + to_net.length() * 0.035) * (0.6 + p.charge * 0.6)
	aim_ang += rng.randf_range(-err, err) / to_net.length()
	return Vector2.from_angle(base + aim_ang)

## pass_dir: if non-zero, pass toward the teammate only if they're roughly that way;
## otherwise the pass is a "chip" in that direction (lets you dump or rim the puck).
func _do_pass(p: Player, pass_dir: Vector2) -> void:
	if puck.carrier != p.slot:
		return
	var tm := teammate_of(p)
	if tm.in_box:
		if pass_dir.length() > 0.1:
			_chip(p, pass_dir)
		return
	if pass_dir.length() > 0.1:
		var to_tm := (tm.pos - p.pos).normalized()
		if pass_dir.normalized().dot(to_tm) < 0.25:
			_chip(p, pass_dir)
			return
	# Lead the receiver by their velocity over the pass flight time.
	var speed := clampf(p.pos.distance_to(tm.pos) * 1.6, PASS_MIN, PASS_MAX)
	var t := p.pos.distance_to(tm.pos) / speed
	var target := tm.pos + tm.vel * t * 0.85
	target.x = clampf(target.x, -HALF_X + 60.0, HALF_X - 60.0)
	target.y = clampf(target.y, -HALF_Y + 60.0, HALF_Y - 60.0)
	var dir := (target - p.pos).normalized()
	release_puck(dir * speed)
	puck.pass_target = tm.slot
	puck.pass_t = t + 0.6
	puck.no_regrab = 0.2
	puck.last_shooter = p.slot
	# Passing hands control to the receiver.
	if active[p.team] == p.slot:
		set_active(p.team, tm.slot)
	events.append({"kind": "pass", "slot": p.slot, "target": tm.slot})

func _chip(p: Player, dir: Vector2) -> void:
	release_puck(dir.normalized() * PASS_MAX * 0.85)
	puck.last_shooter = p.slot
	puck.no_regrab = 0.25
	events.append({"kind": "pass", "slot": p.slot, "target": -1})

func release_puck(vel: Vector2) -> void:
	if puck.carrier >= 0:
		var p := players[puck.carrier]
		if p != null and not p.is_goalie:
			p.shield = CHECK_SHIELD
	puck.carrier = -1
	puck.vel = vel.limit_length(PUCK_MAX)

# ---- Collisions ----

func _collisions(dt: float) -> void:
	for i in players.size():
		var a := players[i]
		if a.in_box:
			continue
		for j in range(i + 1, players.size()):
			var b := players[j]
			if b.in_box:
				continue
			_pair_contact(a, b)

func _pair_contact(a: Player, b: Player) -> void:
	var ra := GOALIE_R if a.is_goalie else SKATER_R
	var rb := GOALIE_R if b.is_goalie else SKATER_R
	var d := a.pos.distance_to(b.pos)
	var min_d := ra + rb
	if d >= min_d or d <= 0.001:
		return
	var n := (b.pos - a.pos) / d
	var overlap := min_d - d
	# Goalies are planted: skaters slide off them instead of shoving them.
	if a.is_goalie and not b.is_goalie:
		b.pos += n * overlap
	elif b.is_goalie and not a.is_goalie:
		a.pos -= n * overlap
	else:
		a.pos -= n * overlap * 0.5
		b.pos += n * overlap * 0.5
	var rel := (a.vel - b.vel).dot(n)
	if rel > 0.0:
		var imp := rel * 0.65
		if a.is_goalie:
			b.vel += n * imp
		elif b.is_goalie:
			a.vel -= n * imp
		else:
			a.vel -= n * imp * 0.5
			b.vel += n * imp * 0.5
	# Goalie contact is never a penalty; skaters just bounce off.
	if a.is_goalie or b.is_goalie:
		var sk := b if a.is_goalie else a
		sk.check_t = 0.0
		return
	# Teammates just bump. No pokes, no hits, no penalties.
	if a.team == b.team:
		return
	var checker: Player = null
	if a.check_t > 0.0 and b.check_t <= 0.0:
		checker = a
	elif b.check_t > 0.0 and a.check_t <= 0.0:
		checker = b
	elif a.check_t > 0.0 and b.check_t > 0.0:
		checker = a if a.vel.length() >= b.vel.length() else b
	if checker != null:
		var victim := b if checker == a else a
		_body_check(checker, victim)

func _body_check(checker: Player, victim: Player) -> void:
	checker.check_t = 0.0
	checker.vel *= 0.35
	if victim.stun > 0.0:
		return
	var push := (victim.pos - checker.pos).normalized()
	if puck.carrier == victim.slot:
		# A carrier skating away from the hit, or who just got the puck, can ride it
		# out: knocked off line, but still has the puck.
		var closing := (checker.vel - victim.vel).dot(push)
		var strip := clampf(STRIP_BASE + closing / STRIP_CLOSING, STRIP_BASE, STRIP_MAX)
		if rng.randf() > strip:
			victim.vel = victim.vel * 0.5 + push * 160.0
			victim.shooting = false
			victim.charge = 0.0
			events.append({"kind": "hit", "slot": checker.slot, "victim": victim.slot, "carrier": true, "kept": true})
			return
		# Clean hit on the puck carrier: puck pops loose, carrier is rattled.
		victim.stun = CARRIER_HIT_STUN
		victim.vel = push * 360.0
		release_puck((checker.check_dir.rotated(rng.randf_range(-0.5, 0.5))) * 260.0)
		puck.last_team = checker.team
		puck.no_regrab = 0.0
		events.append({"kind": "hit", "slot": checker.slot, "victim": victim.slot, "carrier": true})
		return
	victim.stun = CHECK_STUN
	victim.vel = push * 380.0
	events.append({"kind": "hit", "slot": checker.slot, "victim": victim.slot, "carrier": false})
	# Interference: flattening someone who hasn't had the puck for a while and is
	# nowhere near it. Anyone near the puck, or who just lost it, is fair game.
	var near_puck := victim.pos.distance_to(puck.pos) < INTERFERENCE_DIST
	var is_receiver := puck.pass_target == victim.slot
	if victim.shield <= 0.0 and not near_puck and not is_receiver:
		call_penalty(checker.team, checker, "interference", victim.slot)

# ---- Boards & goals ----

func _constrain_board(p: Player, dt: float) -> void:
	var r := GOALIE_R if p.is_goalie else SKATER_R
	if p.pos.x > HALF_X - r:
		p.pos.x = HALF_X - r; p.vel.x = minf(p.vel.x, 0.0) * -0.3
	elif p.pos.x < -HALF_X + r:
		p.pos.x = -HALF_X + r; p.vel.x = maxf(p.vel.x, 0.0) * -0.3
	if p.pos.y > HALF_Y - r:
		p.pos.y = HALF_Y - r; p.vel.y = minf(p.vel.y, 0.0) * -0.3
	elif p.pos.y < -HALF_Y + r:
		p.pos.y = -HALF_Y + r; p.vel.y = maxf(p.vel.y, 0.0) * -0.3
	var cx := HALF_X - CORNER
	var cy := HALF_Y - CORNER
	if absf(p.pos.x) > cx and absf(p.pos.y) > cy:
		var corner := Vector2(signf(p.pos.x) * cx, signf(p.pos.y) * cy)
		var off := p.pos - corner
		if off.length() > CORNER - r:
			var nrm := off.normalized()
			p.pos = corner + nrm * (CORNER - r)
			var vn := p.vel.dot(nrm)
			if vn > 0.0:
				p.vel -= nrm * vn * 1.3
	# Goalies stay in front of their goal line.
	if p.is_goalie:
		var min_x := GOAL_LINE_X - GOALIE_R * 0.5
		if p.team == 0 and p.pos.x < -min_x:
			p.pos.x = -min_x; p.vel.x = maxf(p.vel.x, 0.0)
		elif p.team == 1 and p.pos.x > min_x:
			p.pos.x = min_x; p.vel.x = minf(p.vel.x, 0.0)
	# Skaters can't skate through the nets.
	if not p.is_goalie:
		for sx in [-1.0, 1.0]:
			var front: float = sx * GOAL_LINE_X
			var back: float = sx * (GOAL_LINE_X + NET_DEPTH)
			var lo := minf(front, back) - r
			var hi := maxf(front, back) + r
			if p.pos.x > lo and p.pos.x < hi and absf(p.pos.y) < GOAL_MOUTH_HALF + r:
				# push out along the shallowest axis
				var dx_front := absf(p.pos.x - (front - sx * r))
				var dy := GOAL_MOUTH_HALF + r - absf(p.pos.y)
				if dx_front < dy:
					p.pos.x = front - sx * r
					p.vel.x = 0.0
				else:
					p.pos.y = signf(p.pos.y if p.pos.y != 0.0 else 1.0) * (GOAL_MOUTH_HALF + r)
					p.vel.y = 0.0

func _puck_tick(dt: float) -> void:
	var pr := PUCK_R
	if puck.no_regrab > 0.0:
		puck.no_regrab -= dt
	puck.save_cd = maxf(0.0, puck.save_cd - dt)
	puck.flight_t += dt
	if puck.pass_t > 0.0:
		puck.pass_t -= dt
		if puck.pass_t <= 0.0:
			puck.pass_target = -1
	if puck.carrier >= 0:
		var c := players[puck.carrier]
		if c == null or c.in_box:
			release_puck(Vector2.ZERO)
		else:
			var want := c.pos + c.facing * CARRY_OFFSET
			# Don't let the stick drag the puck through the boards or the back of a net.
			var b0 := _bounce_board(want, Vector2.ZERO, pr)
			want = b0[0]
			# No stuffing it in from behind or through the side of the net.
			if absf(want.x) > GOAL_LINE_X - pr and absf(c.pos.x) > GOAL_LINE_X - SKATER_R and absf(want.y) < GOAL_MOUTH_HALF + pr:
				want.y = signf(want.y if want.y != 0.0 else c.pos.y) * (GOAL_MOUTH_HALF + pr)
			puck.pos = want
			puck.vel = Vector2.ZERO
			_stick_checks(c)
			if puck.carrier >= 0:
				_check_goal()
			return
	# Free puck physics, substepped so hard shots can't tunnel through goalies.
	puck.vel -= puck.vel.normalized() * minf(PUCK_FRICTION * dt, puck.vel.length())
	var steps := 3
	for i in steps:
		var prev := puck.pos
		puck.pos += puck.vel * (dt / steps)
		var b := _bounce_board(puck.pos, puck.vel, pr)
		puck.pos = b[0]; puck.vel = b[1]
		_goalie_saves()
		_check_goal()
		if phase != Phase.PLAY:
			return
		if puck.carrier < 0:
			_pickup()
		if puck.carrier >= 0:
			return

## A defender whose stick reaches the puck while skating at it pokes it free.
func _stick_checks(c: Player) -> void:
	if c.is_goalie:
		return
	# A carrier who just picked the puck up gets a moment before sticks find it.
	if c.poss_t < POKE_GRACE:
		return
	for o in players:
		if o.team == c.team or o.is_goalie or o.in_box or o.stun > 0.0:
			continue
		var d := o.pos.distance_to(puck.pos)
		if d > SKATER_R + PUCK_R + POKE_REACH:
			continue
		var closing := (o.vel - c.vel).dot((puck.pos - o.pos).normalized())
		# Shooting means the carrier is committed; easier to poke.
		# Faster, more head-on approaches win the puck more often; a carrier who
		# stands still or winds up a shot is easy pickings.
		var chance := clampf(0.1 + closing / 900.0, 0.08, 0.7)
		if c.shooting or c.vel.length() < 120.0:
			chance += 0.15
		chance *= TICK * POKE_RATE
		if rng.randf() < chance:
			release_puck((o.pos - c.pos).normalized().rotated(rng.randf_range(-0.6, 0.6)) * -180.0 + o.vel * 0.3)
			c.shooting = false
			c.charge = 0.0
			puck.last_team = o.team
			events.append({"kind": "poke", "slot": o.slot})
			return

func _goalie_saves() -> void:
	if puck.save_cd > 0.0:
		return
	for t in 2:
		var g := goalie_of(t)
		var d := g.pos.distance_to(puck.pos)
		var spd := puck.vel.length()
		var body := GOALIE_R + PUCK_R
		var reach := body + GOALIE_REACH
		if d > reach:
			continue
		# Only stop pucks moving toward the goalie's own net.
		var toward := puck.vel.dot(own_net(t) - puck.pos) > 0.0
		if not toward and d > body:
			continue
		# How close the puck's path passes to the goalie's middle: a shot straight at the
		# chest is easy, one that just reaches the glove or pad is a coin flip.
		var miss := d
		# Only a puck still coming at the goalie can hit the body: one already past the
		# goalie and heading into the net is not a body save.
		if spd > 1.0 and toward and (g.pos - puck.pos).dot(puck.vel) > 0.0:
			miss = minf(d, absf((g.pos - puck.pos).cross(puck.vel / spd)))
		var in_body := d <= body or miss <= body - PUCK_R
		# Body = always a save. Glove/pad reach: softer shots are easy, rockets get through.
		# Quick shots from in close, and shots after a cross-ice pass while the goalie is
		# still sliding, beat the goalie more often than long, soft ones at a set goalie.
		var frac := clampf((miss - (body - PUCK_R)) / (GOALIE_REACH + PUCK_R), 0.0, 1.0)
		# Floor of 0.25: even a rocket at the very tip of the glove is stopped one time in four.
		var save_p := 1.0 if in_body else clampf(SAVE_BASE - frac * SAVE_EDGE_DROP + puck.flight_t * 0.5 - (spd - 600.0) / 2400.0 - g.vel.length() * SAVE_MOVING_DROP, 0.25, 0.97)
		if rng.randf() > save_p:
			puck.save_cd = 0.15
			continue
		puck.save_cd = 0.2
		if spd < 520.0 and puck.carrier < 0:
			# Smother it.
			puck.vel = Vector2.ZERO
			puck.carrier = g.slot
			puck.pass_target = -1
			g.ai_hold_shoot = 0.7
			events.append({"kind": "save", "slot": g.slot, "held": true})
			events.append({"kind": "goalie_hold", "slot": g.slot})
		else:
			# Kick it out to the side: a live rebound.
			var out := Vector2(-1.0 if t == 1 else 1.0, 0.0)
			var lat := signf(puck.pos.y - g.pos.y)
			if lat == 0.0:
				lat = 1.0 if rng.randf() < 0.5 else -1.0
			var dir := (out + Vector2(0, lat * rng.randf_range(0.8, 1.6))).normalized()
			puck.vel = dir * minf(spd * rng.randf_range(0.25, 0.4), 380.0)
			var push := (puck.pos - g.pos).normalized()
			if push.dot(out) < 0.2:
				push = (out + Vector2(0, lat)).normalized()
			puck.pos = g.pos + push * (body + 1.0)
			puck.last_shooter = -1
			puck.last_team = t
			events.append({"kind": "save", "slot": g.slot, "held": false})
		return

func _bounce_board(pos: Vector2, vel: Vector2, r: float) -> Array:
	var out_p := pos
	var out_v := vel
	# Goal mouths let the puck through on the goal lines.
	var in_mouth := absf(pos.y) < GOAL_MOUTH_HALF
	if out_p.x > HALF_X - r:
		out_p.x = HALF_X - r; out_v.x = -absf(out_v.x) * PUCK_WALL_E
	elif out_p.x < -HALF_X + r:
		out_p.x = -HALF_X + r; out_v.x = absf(out_v.x) * PUCK_WALL_E
	if out_p.y > HALF_Y - r:
		out_p.y = HALF_Y - r; out_v.y = -absf(out_v.y) * PUCK_WALL_E
	elif out_p.y < -HALF_Y + r:
		out_p.y = -HALF_Y + r; out_v.y = absf(out_v.y) * PUCK_WALL_E
	# Rounded corners
	var cx := HALF_X - CORNER
	var cy := HALF_Y - CORNER
	if absf(out_p.x) > cx and absf(out_p.y) > cy:
		var corner := Vector2(signf(out_p.x) * cx, signf(out_p.y) * cy)
		var off := out_p - corner
		if off.length() > CORNER - r:
			var nrm := off.normalized()
			out_p = corner + nrm * (CORNER - r)
			var vn := out_v.dot(nrm)
			if vn > 0.0:
				out_v -= nrm * vn * (1.0 + PUCK_WALL_E)
	# Net frame: back and sides are solid from behind; the mouth is open.
	for sx in [-1.0, 1.0]:
		var front: float = sx * GOAL_LINE_X
		var back: float = sx * (GOAL_LINE_X + NET_DEPTH)
		var lo := minf(front, back)
		var hi := maxf(front, back)
		var inside_x := out_p.x > lo - r and out_p.x < hi + r
		if not inside_x:
			continue
		if absf(out_p.y) < GOAL_MOUTH_HALF:
			# Inside the cage: stop at the back.
			if absf(out_p.x) > GOAL_LINE_X + NET_DEPTH - r:
				out_p.x = sx * (GOAL_LINE_X + NET_DEPTH - r)
				out_v.x = -out_v.x * 0.2
		elif absf(out_p.y) < GOAL_MOUTH_HALF + r and absf(out_p.x) > GOAL_LINE_X:
			# Hit the side of the net from outside.
			out_p.y = signf(out_p.y) * (GOAL_MOUTH_HALF + r)
			out_v.y = -out_v.y * 0.5
	if in_mouth:
		pass
	return [out_p, out_v]

func _check_goal() -> void:
	if phase != Phase.PLAY:
		return
	if absf(puck.pos.y) >= GOAL_MOUTH_HALF:
		return
	if puck.pos.x > GOAL_LINE_X + PUCK_R:
		score_goal(0, puck.carrier if puck.carrier >= 0 else puck.last_shooter)
	elif puck.pos.x < -GOAL_LINE_X - PUCK_R:
		score_goal(1, puck.carrier if puck.carrier >= 0 else puck.last_shooter)

func _pickup() -> void:
	if draw_t > 0.0:
		return
	var best := -1
	var best_score := INF
	for p in players:
		if p.in_box or p.stun > 0.0 or p.is_goalie:
			continue
		if p.slot == puck.last_shooter and puck.no_regrab > 0.0:
			continue
		var d := p.pos.distance_to(puck.pos)
		var is_target := puck.pass_target == p.slot
		var speed_lim := PASS_GRAB_SPEED_MAX if is_target else GRAB_SPEED_MAX
		if puck.vel.length() > speed_lim:
			continue
		var rad := PASS_GRAB_R if is_target else GRAB_R
		if d > rad:
			continue
		var s := d - (20.0 if is_target else 0.0)
		if s < best_score:
			best_score = s
			best = p.slot
	if best >= 0:
		var p := players[best]
		var prev_team := puck.last_team
		puck.carrier = best
		puck.vel = Vector2.ZERO
		puck.pass_target = -1
		puck.last_team = p.team
		p.shooting = false
		p.charge = 0.0
		# Whoever on a team has the puck is the skater you control.
		if active[p.team] != best:
			set_active(p.team, best)
		# On a turnover, control jumps to the defender closest to the new carrier.
		var other := 1 - p.team
		var cur := players[active[other]]
		var alt := teammate_of(cur)
		if not alt.in_box and alt.pos.distance_to(p.pos) + AUTO_SWITCH_MARGIN < cur.pos.distance_to(p.pos):
			set_active(other, alt.slot)
		events.append({"kind": "possession", "slot": best, "turnover": prev_team >= 0 and prev_team != p.team})

## Goalie clears after freezing the puck.
func goalie_clear(g: Player) -> void:
	if puck.carrier != g.slot:
		return
	var tm := players[active[g.team]]
	if tm.in_box:
		tm = _fallback_skater(g.team)
	var dir := (tm.pos - g.pos).normalized()
	# Never clear back across the own goal mouth.
	var outward := Vector2(1, 0) if g.team == 0 else Vector2(-1, 0)
	if dir.dot(outward) < 0.2:
		dir = (outward + Vector2(0, signf(tm.pos.y) * 0.8)).normalized()
	release_puck(dir * 640.0)
	puck.pos = g.pos + dir * (GOALIE_R + PUCK_R + 2.0)
	puck.pass_target = tm.slot
	puck.pass_t = 1.2
	puck.last_shooter = g.slot
	puck.no_regrab = 0.2
	events.append({"kind": "clear", "slot": g.slot})
