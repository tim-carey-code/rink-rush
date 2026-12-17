class_name Sim
extends RefCounted
## Authoritative ice hockey simulation. Tick-based, deterministic, no nodes.
## The same code drives offline play (bot matches) and the dedicated online server.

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
const SKATE_ACCEL := 2600.0
const SKATE_MAX := 450.0
const CARRY_MAX := 415.0
const STOP_DECEL := 1500.0       # extra decel when no input (quick stops)
const ROLL_FRICTION := 260.0     # passive decel while gliding
const CHECK_SPEED := 950.0
const CHECK_ACCEL := 4600.0
const CHECK_TIME := 0.30         # burst duration
const CHECK_COOLDOWN := 1.1
const CHECK_HIT_R := 6.0         # extra reach when resolving a check contact
const CHECK_STUN := 0.55
# ---- Puck tuning ----
const PUCK_R := 9.0
const PUCK_FRICTION := 230.0
const PUCK_WALL_E := 0.72
const PUCK_MAX := 1150.0
const GRAB_R := 36.0             # control radius
const PASS_GRAB_R := 52.0        # larger for the intended receiver
const GRAB_SPEED_MAX := 560.0
const PASS_GRAB_SPEED_MAX := 830.0
const CARRY_OFFSET := 30.0       # puck rides in front of the carrier
const SHOT_MIN := 480.0
const SHOT_MAX := 1020.0
const CHARGE_TIME := 0.75
const SHOOTER_NO_REGRAB := 0.38
const BODY_KNOCK_SPEED := 240.0  # relative speed that pokes the puck loose
const PASS_MIN := 480.0
const PASS_MAX := 900.0

# ---- Rules ----
const PERIOD_LEN := 60.0
const PERIODS := 3
const OT_LEN := 120.0
const FACEOFF_WAIT := 1.1
const GOAL_CELEB := 2.4
const PENALTY_STOP := 1.5
const PERIOD_BREAK := 2.2
const PENALTY_TIME := 12.0
const CHECK_SHIELD := 0.45       # after losing puck, can't be called for interference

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
	var hit_cd := 0.0      # per-target contact cooldown
	var shield := 0.0      # interference shield timer
	var charge := 0.0      # shot windup
	var shooting := false
	var in_box := false    # serving a penalty
	var box_t := 0.0
	var ai_hold_shoot := 0.0  # internal AI windup timer

class Puck:
	var pos := Vector2.ZERO
	var vel := Vector2.ZERO
	var carrier := -1      # player slot or -1
	var last_shooter := -1
	var no_regrab := 0.0
	var pass_target := -1  # intended receiver slot or -1
	var pass_t := 0.0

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
var penalties: Array[Penalty] = []
var pending_penalty: Penalty = null
var tick := 0
var rng := RandomNumberGenerator.new()
var goal_scorer_slot := -1
var last_goal_team := -1
var overtime := false
var match_over := false
var winner := -1            # -1 tie, else team index
var active := [-1, -1]      # per team: slot of the human/AI-controlled skater
var events: Array[Dictionary] = []   # consumed by caller each tick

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

# ================= Match flow =================

func setup_faceoff(first: bool) -> void:
	puck.pos = Vector2.ZERO
	puck.vel = Vector2.ZERO
	puck.carrier = -1
	puck.pass_target = -1
	puck.no_regrab = 0.0
	# Left team attacks right: slot layout 0,1 = team0 skaters, 2,3 = team1, 4 = G0, 5 = G1.
	var spots := [
		Vector2(-90, -40), Vector2(-90, 40),      # team 0 (attacking right)
		Vector2(90, 40), Vector2(90, -40),        # team 1 (attacking left)
	]
	var home_spots := [
		Vector2(-420, -170), Vector2(-420, 170),
		Vector2(420, 170), Vector2(420, -170),
	]
	for p in players:
		if p.is_goalie:
			p.pos = own_net(p.team) * 0.88
			p.vel = Vector2.ZERO
			p.facing = Vector2.RIGHT if p.team == 0 else Vector2.LEFT
		else:
			var idx := p.slot % 4
			p.pos = spots[idx] if first else home_spots[idx]
			p.vel = Vector2.ZERO
			p.facing = Vector2.RIGHT if p.team == 0 else Vector2.LEFT
			p.stun = 0.0; p.check_t = 0.0; p.charge = 0.0; p.shooting = false; p.ai_hold_shoot = 0.0
	for p in players:
		if p.in_box:
			p.pos = box_pos(p.team)
	var keep := active.duplicate()
	for t in 2:
		var c := players[keep[t]]
		if c.in_box:
			keep[t] = _fallback_skater(t).slot
	active = keep

func box_pos(team: int) -> Vector2:
	return Vector2(0, HALF_Y + 70) if team == 0 else Vector2(0, -HALF_Y - 70)

func begin_faceoff() -> void:
	phase = Phase.FACEOFF_WAIT
	phase_t = FACEOFF_WAIT
	setup_faceoff(false)

func score_goal(team: int, scorer_slot: int) -> void:
	score[team] += 1
	last_goal_team = team
	goal_scorer_slot = scorer_slot
	phase = Phase.GOAL_CELEB
	phase_t = GOAL_CELEB
	events.append({"kind": "goal", "team": team, "slot": scorer_slot})
	if overtime:
		match_over = true
		winner = team
		phase = Phase.GAME_OVER
		events.append({"kind": "match_over", "winner": team})

func _end_period() -> void:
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

func call_penalty(team: int, p: Player) -> void:
	# Only penalize skaters; never a goalie.
	if p.is_goalie or p.in_box:
		return
	for pen in penalties:
		if pen.team == team:
			pen.time_left = maxf(pen.time_left, PENALTY_TIME)
			events.append({"kind": "penalty", "team": team, "slot": p.slot, "extended": true})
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
		active[team] = _fallback_skater(team).slot
	if puck.carrier == p.slot:
		release_puck(Vector2.ZERO)
	events.append({"kind": "penalty", "team": team, "slot": p.slot, "extended": false})
	whistle_stop()

func whistle_stop() -> void:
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
			if phase == Phase.FACEOFF_WAIT and phase_t <= 0.0:
				phase = Phase.PLAY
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

func _update_boxes(dt: float) -> void:
	for pen in penalties:
		pen.time_left -= dt
	var expired := false
	for pen in penalties.duplicate():
		if pen.time_left <= 0.0:
			var p := players[pen.slot]
			if p != null:
				p.in_box = false
				# Re-enter near own blue line, away from the puck.
				var side := -1.0 if p.team == 0 else 1.0
				p.pos = Vector2(side * 500.0, -180.0 if side > 0.0 else 180.0)
				p.vel = Vector2.ZERO
			penalties.erase(pen)
			expired = true
			events.append({"kind": "penalty_over", "team": pen.team, "slot": pen.slot})
	if expired and phase == Phase.PLAY:
		events.append({"kind": "even_strength"})

func _play_step(dt: float, inputs: Array) -> void:
	clock -= dt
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

	for i in players.size():
		_player_tick(players[i], inputs[i] if i < inputs.size() else {}, dt)
	_collisions(dt)
	_puck_tick(dt)
	_update_boxes(dt)
	for pen in penalties:
		pen.time_left -= dt
	var expired := false
	for pen in penalties.duplicate():
		if pen.time_left <= 0.0:
			var p := players[pen.slot]
			if p != null:
				p.in_box = false
				var side := -1.0 if p.team == 0 else 1.0
				p.pos = Vector2(side * 500.0, -180.0 if side > 0.0 else 180.0)
				p.vel = Vector2.ZERO
			penalties.erase(pen)
			expired = true
			events.append({"kind": "penalty_over", "team": pen.team, "slot": pen.slot})
	if expired:
		events.append({"kind": "even_strength"})

# ---- Player physics & actions ----

func _player_tick(p: Player, inp: Dictionary, dt: float) -> void:
	p.stun = maxf(0.0, p.stun - dt)
	p.check_cd = maxf(0.0, p.check_cd - dt)
	p.shield = maxf(0.0, p.shield - dt)
	if p.in_box:
		p.pos = box_pos(p.team)
		p.vel = Vector2.ZERO
		return
	var move := Vector2.ZERO
	var aim := Vector2.ZERO
	var shoot_held := false
	var pass_req := false
	var check_req := false
	var switch_req := false
	if inp.size() > 0 and not p.stun > 0.0:
		move = Vector2(inp.get("mx", 0.0), inp.get("my", 0.0))
		aim = Vector2(inp.get("ax", 0.0), inp.get("ay", 0.0))
		shoot_held = inp.get("sh", false)
		pass_req = inp.get("ps", false)
		check_req = inp.get("ck", false)
		switch_req = inp.get("sw", false)
	if move.length() > 1.0:
		move = move.normalized()

	# Shot windup
	if puck.carrier == p.slot and p.is_goalie == false:
		if shoot_held:
			p.shooting = true
			p.charge = minf(1.0, p.charge + dt / CHARGE_TIME)
		elif p.shooting:
			_release_shot(p, aim)
	# While winding up, carrier slows down (windup commitment)
	if p.shooting and move.length() > 0.1:
		move = move * 0.55

	# Actions
	if pass_req and puck.carrier == p.slot and not p.is_goalie:
		_do_pass(p)
	if switch_req and active[p.team] == p.slot and not puck.carrier == p.slot:
		var tm := teammate_of(p)
		if not tm.in_box:
			active[p.team] = tm.slot
			events.append({"kind": "switch", "team": p.team, "slot": tm.slot})
	if check_req and not p.is_goalie and p.check_cd <= 0.0 and p.stun <= 0.0:
		p.check_t = CHECK_TIME
		p.check_cd = CHECK_TIME + CHECK_COOLDOWN

	# Acceleration
	var accel := SKATE_ACCEL
	var vmax := SKATE_MAX
	if puck.carrier == p.slot:
		vmax = CARRY_MAX
	if p.check_t > 0.0:
		accel = CHECK_ACCEL
		vmax = CHECK_SPEED
	if p.is_goalie:
		accel = 900.0
		vmax = 300.0
	if move.length() > 0.05:
		p.vel += move * accel * dt
	else:
		p.vel = p.vel.move_toward(Vector2.ZERO, STOP_DECEL * dt)
	p.vel = p.vel.limit_length(vmax)
	p.vel -= p.vel * minf(ROLL_FRICTION / vmax, 1.0) * dt
	p.check_t = maxf(0.0, p.check_t - dt)
	if p.vel.length() > 30.0 and not p.shooting:
		p.facing = p.facing.slerp(p.vel.normalized(), minf(1.0, 10.0 * dt)).normalized()
	elif aim.length() > 0.1:
		p.facing = aim.normalized()

	p.pos += p.vel * dt
	_constrain_board(p, dt)

# ---- Passing / shooting ----

func _release_shot(p: Player, aim: Vector2) -> void:
	p.shooting = false
	var ch := p.charge
	p.charge = 0.0
	if puck.carrier != p.slot:
		return
	var dir := aim.normalized() if aim.length() > 0.1 else p.facing
	release_puck(dir * lerpf(SHOT_MIN, SHOT_MAX, ch))
	puck.last_shooter = p.slot
	puck.no_regrab = SHOOTER_NO_REGRAB
	events.append({"kind": "shot", "slot": p.slot, "power": ch})

func _do_pass(p: Player) -> void:
	var tm := teammate_of(p)
	if tm.in_box:
		return
	# Lead the receiver by their velocity over the pass flight time.
	var speed := clampf(p.pos.distance_to(tm.pos) * 1.6, PASS_MIN, PASS_MAX)
	var t := p.pos.distance_to(tm.pos) / speed
	var target := tm.pos + tm.vel * t * 0.85
	var dir := (target - p.pos).normalized()
	release_puck(dir * speed)
	puck.pass_target = tm.slot
	puck.pass_t = t + 0.45
	puck.no_regrab = 0.05
	# Passing hands control to the receiver.
	if not tm.is_goalie:
		active[p.team] = tm.slot
	events.append({"kind": "pass", "slot": p.slot, "target": tm.slot})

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
	a.pos -= n * overlap * 0.5
	b.pos += n * overlap * 0.5
	var rel := (a.vel - b.vel).dot(n)
	if rel > 0.0:
		var imp := rel * 0.65
		a.vel -= n * imp * 0.5
		b.vel += n * imp * 0.5
	# Goalies cannot be checked and never lose the puck to body contact.
	if a.is_goalie or b.is_goalie:
		_goalie_contact(a, b, n, rel)
		return
	var rel_speed := (a.vel - b.vel).length()
	var carrier: Player = null
	var other: Player = null
	if puck.carrier == a.slot:
		carrier = a; other = b
	elif puck.carrier == b.slot:
		carrier = b; other = a
	if carrier != null and rel_speed > BODY_KNOCK_SPEED and other.check_t <= 0.0:
		# Skate-in poke check: knock the puck loose toward the defender's front.
		var dir := (carrier.pos - other.pos).normalized()
		release_puck(dir * 300.0)
		carrier.stun = maxf(carrier.stun, 0.25)
		events.append({"kind": "poke", "slot": other.slot})
	elif carrier == null and (a.check_t > 0.0 or b.check_t > 0.0):
		# A check burst against a puckless opponent: a hit always lands,
		# but it is only *interference* when the victim is away from the play.
		var checker := a if a.check_t > 0.0 else b
		var victim := b if checker == a else a
		if victim.stun <= 0.0:
			victim.stun = CHECK_STUN
			victim.vel += (victim.pos - checker.pos).normalized() * 380.0
			if victim.shield <= 0.0 and victim.pos.distance_to(puck.pos) > 260.0:
				call_penalty(checker.team, checker)
	elif carrier == null:
		pass  # gentle body contact between puckless players: nothing called

func _goalie_contact(a: Player, b: Player, n: Vector2, rel: float) -> void:
	# Hard contact against a goalie is a penalty (goaltender interference).
	var g := a if a.is_goalie else b
	var sk := b if a.is_goalie else a
	if sk.is_goalie:
		return
	if sk.check_t > 0.0 or rel > 420.0:
		call_penalty(sk.team, sk)
		sk.vel = -n * 300.0

# ---- Boards & goals ----

func _constrain_board(p: Player, dt: float) -> void:
	var r := GOALIE_R if p.is_goalie else SKATER_R
	# Goal crease: skaters may pass over, goalies mostly stay inside.
	p.pos.x = clampf(p.pos.x, -HALF_X + r, HALF_X - r)
	p.pos.y = clampf(p.pos.y, -HALF_Y + r, HALF_Y - r)
	var cx := HALF_X - CORNER
	var cy := HALF_Y - CORNER
	for sx in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			var corner := Vector2(sx * cx, sy * cy)
			var off := p.pos - corner
			if off.length() > CORNER - r and (absf(p.pos.x) > cx and absf(p.pos.y) > cy):
				var cl := corner + off.normalized() * (CORNER - r)
				p.pos = cl
				var n := off.normalized()
				p.vel = p.vel.bounce(n) * 0.4

func _puck_tick(dt: float) -> void:
	var pr := PUCK_R
	if puck.no_regrab > 0.0:
		puck.no_regrab -= dt
	if puck.pass_t > 0.0:
		puck.pass_t -= dt
		if puck.pass_t <= 0.0:
			puck.pass_target = -1
	if puck.carrier >= 0:
		var c := players[puck.carrier]
		if c == null or c.in_box:
			release_puck(Vector2.ZERO)
		else:
			puck.pos = c.pos + c.facing * CARRY_OFFSET
			puck.vel = Vector2.ZERO
			# Goal line check while carrying (can skate it in).
			_check_goal()
			return
	# Free puck physics
	puck.vel -= puck.vel.normalized() * minf(PUCK_FRICTION * dt, puck.vel.length())
	puck.pos += puck.vel * dt
	# Boards
	var b := _bounce_board(puck.pos, puck.vel, pr)
	puck.pos = b[0]; puck.vel = b[1]
	# Net interior: puck inside a net mouth is a goal already handled below;
	# puck can also hit net back wall.
	_check_goal()
	# Possession pickup
	if puck.carrier < 0:
		_pickup()

func _bounce_board(pos: Vector2, vel: Vector2, r: float) -> Array:
	var out_p := pos
	var out_v := vel
	# Goal mouths let the puck through on the goal lines.
	var in_mouth := absf(pos.y) < GOAL_MOUTH_HALF
	if not in_mouth or absf(pos.x) < GOAL_LINE_X:
		if out_p.x > HALF_X - r:
			out_p.x = HALF_X - r; out_v.x = -absf(out_v.x) * PUCK_WALL_E
		elif out_p.x < -HALF_X + r:
			out_p.x = -HALF_X + r; out_v.x = absf(out_v.x) * PUCK_WALL_E
	if out_p.y > HALF_Y - r:
		out_p.y = HALF_Y - r; out_v.y = -absf(out_v.y) * PUCK_WALL_E
	elif out_p.y < -HALF_Y + r:
		out_p.y = -HALF_Y + r; out_v.y = absf(out_v.y) * PUCK_WALL_E
	# Net back walls when inside the mouth beyond the goal line
	if in_mouth and absf(out_p.x) > GOAL_LINE_X + NET_DEPTH - r:
		var s := signf(out_p.x)
		out_p.x = s * (GOAL_LINE_X + NET_DEPTH - r)
		out_v.x = -absf(out_v.x) * 0.2
	return [out_p, out_v]

func _check_goal() -> void:
	if absf(puck.pos.y) >= GOAL_MOUTH_HALF:
		return
	if puck.pos.x > GOAL_LINE_X + PUCK_R:
		score_goal(0, puck.carrier if puck.carrier >= 0 else puck.last_shooter)
	elif puck.pos.x < -GOAL_LINE_X - PUCK_R:
		score_goal(1, puck.carrier if puck.carrier >= 0 else puck.last_shooter)

func _pickup() -> void:
	var best := -1
	var best_score := INF
	for p in players:
		if p.in_box or p.stun > 0.0:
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
		puck.carrier = best
		puck.vel = Vector2.ZERO
		puck.pass_target = -1
		if p.is_goalie:
			p.ai_hold_shoot = 0.9   # goalie freezes, then clears
			events.append({"kind": "goalie_hold", "slot": best})
		else:
			events.append({"kind": "possession", "slot": best})

## Goalie clears after freezing the puck.
func goalie_clear(g: Player) -> void:
	if puck.carrier != g.slot:
		return
	var tm := teammate_of(g)
	var away := own_net(g.team).normalized() if g.team == 0 else Vector2.LEFT
	var dir := (tm.pos - g.pos).normalized()
	release_puck(dir * 700.0)
	events.append({"kind": "clear", "slot": g.slot})
