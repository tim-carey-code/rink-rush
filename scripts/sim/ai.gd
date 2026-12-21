class_name SimAI
extends RefCounted
## Fills per-player input intents for everyone the sim does not get human input for.
## Understandable behaviors: carry -> drive/pass/shoot, off-puck -> get open or defend,
## goalie -> hold the crease angle, freeze and clear.

const REACTION := 0.3              # bots wait this long after a puck drop (human reaction time)
const ROOKIE_SKILL := 0.75          # opponent bot strength in rookie mode (tuned: newbie 8-match probe GF 3.9 GA 4.2, shots 28-33 — winnable without being a walkover; 0.6 gave 8-0, 1.0 gave 1W-7L)

var sim: Sim
var human_slots: Array[int] = []   # slots receiving real input this match
var _edge := {}                    # slot -> last rising-edge state for edge-triggered actions
var _aim_seed := {}
var _carry_t := {}                 # slot -> seconds carrying the puck

func _init(sim_: Sim) -> void:
	sim = sim_

func set_human(slot: int) -> void:
	if not human_slots.has(slot):
		human_slots.append(slot)

## Replace the set of human-driven slots (call every tick: control moves between skaters).
func set_humans(slots: Array) -> void:
	human_slots.clear()
	for s in slots:
		human_slots.append(s)

func _skill(p: Sim.Player) -> float:
	return clampf(sim.bot_skill[p.team], 0.4, 1.0) if p.team < sim.bot_skill.size() else 1.0

func _rising(slot: int, key: String, want: bool) -> bool:
	var k := "%d_%s" % [slot, key]
	var prev: bool = _edge.get(k, false)
	_edge[k] = want
	return want and not prev

## Returns Array of input dicts indexed by slot.
func gather_inputs(dt: float) -> Array:
	var inputs := []
	inputs.resize(sim.players.size())
	for p in sim.players:
		var inp := {"mx": 0.0, "my": 0.0, "ax": 0.0, "ay": 0.0, "sh": false, "ps": false, "ck": false, "sw": false}
		if not human_slots.has(p.slot):
			if p.is_goalie:
				_goalie(p, inp, dt)
			elif sim.phase == Sim.Phase.PLAY and sim.play_t >= REACTION / _skill(p):
				_skater(p, inp, dt)
		inputs[p.slot] = inp
	return inputs

func _nearest_opponent(p: Sim.Player) -> Sim.Player:
	var best: Sim.Player = null
	var bd := INF
	for o in sim.players:
		if o.team == p.team or o.in_box:
			continue
		var d := o.pos.distance_to(p.pos)
		if d < bd:
			bd = d
			best = o
	return best

func _steer(target: Vector2, p: Sim.Player, avoid: bool) -> Dictionary:
	var dir := target - p.pos
	if dir.length() < 24.0:
		return {"mx": 0.0, "my": 0.0}
	var v := dir.normalized()
	if avoid:
		for o in sim.players:
			if o.team == p.team or o.in_box or o.is_goalie:
				continue
			var to := p.pos - o.pos
			var d := to.length()
			if d < 120.0:
				v += (to / d) * (1.0 - d / 120.0) * 1.4
	if v.length() < 0.05:
		v = dir.normalized()
	v = v.normalized()
	return {"mx": v.x, "my": v.y}

func _skater(p: Sim.Player, inp: Dictionary, dt: float) -> void:
	var sk := _skill(p)
	if sk < 1.0 and sim.rng.randf() > sk:
		# Hesitation: rookie bots coast on some ticks, so they shoot, check
		# and chase less overall instead of just aiming worse.
		return
	var mate := sim.teammate_of(p)
	var opp_net := sim.opposite_net(p.team)
	if sim.puck.carrier != p.slot:
		_carry_t[p.slot] = 0.0
	var own_net := sim.own_net(p.team)

	if sim.puck.carrier == p.slot:
		var attack_dir := signf(opp_net.x)
		var dist_net := p.pos.distance_to(opp_net)
		var opp := _nearest_opponent(p)
		var pressured := opp != null and opp.pos.distance_to(p.pos) < 110.0
		var hold: float = _carry_t.get(p.slot, 0.0) + dt
		_carry_t[p.slot] = hold
		var lane_open := _lane_clear(p.pos, opp_net, p.team)
		var good_spot := dist_net < 560.0 and absf(p.pos.x) < Sim.GOAL_LINE_X - 40.0
		# Weaker bots need more settled possession before they pull the trigger.
		if p.shooting or (good_spot and (lane_open or pressured or hold > 2.5 + (1.0 - sk) * 3.0)):
			# Wind up and fire. Charge less when someone is closing in.
			var want := 0.35 if pressured else 0.7
			if p.charge < want:
				inp.sh = true
			var aim := (opp_net - p.pos).normalized()
			if sk < 1.0:
				# Spray: aim wanders off target in proportion to weakness.
				aim.y += sim.rng.randf_range(-1.0, 1.0) * (1.0 - sk) * 1.1
				aim = aim.normalized()
			inp.ax = aim.x; inp.ay = aim.y
			var keep := _steer(opp_net, p, true)
			inp.mx = keep.mx * 0.4; inp.my = keep.my * 0.4
		elif pressured and mate and not mate.in_box \
				and mate.pos.distance_to(opp_net) + 60.0 < dist_net \
				and mate.pos.distance_to(p.pos) > 160.0 \
				and _lane_clear(p.pos, mate.pos, p.team):
			inp.ps = true
		else:
			# Drive to the slot, weaving; never get stuck behind the goal line.
			var slot_pt := Vector2(opp_net.x - attack_dir * 300.0, sin(sim.tick * 0.05 + p.slot) * 110.0)
			if absf(p.pos.x) > Sim.GOAL_LINE_X - 80.0:
				slot_pt = Vector2(opp_net.x - attack_dir * 260.0, signf(p.pos.y) * 60.0)
			_merge(inp, _steer(slot_pt, p, true))
	elif sim.puck.carrier >= 0:
		var carrier := sim.players[sim.puck.carrier]
		if carrier.team == p.team:
			# Get open ahead of the play.
			var lane := (opp_net - carrier.pos).normalized()
			var side := 1.0 if p.slot % 2 == 0 else -1.0
			var target := carrier.pos + lane * 260.0 + Vector2(0, side * 170.0)
			target.x = clampf(target.x, -Sim.HALF_X + 120.0, Sim.HALF_X - 120.0)
			target.y = clampf(target.y, -Sim.HALF_Y + 120.0, Sim.HALF_Y - 120.0)
			_merge(inp, _steer(target, p, false))
		else:
			_defend(p, carrier, inp)
	else:
		# Loose puck: closest player on each team chases.
		var chasers := _closest_to_puck()
		if p.slot in chasers:
			_merge(inp, _steer(sim.puck.pos + sim.puck.vel * 0.25, p, false))
		else:
			var mid := (sim.puck.pos + own_net) * 0.5
			_merge(inp, _steer(mid, p, false))

func _defend(p: Sim.Player, carrier: Sim.Player, inp: Dictionary) -> void:
	var chasers := _closest_to_puck()
	if p.slot in chasers:
		# Chase the carrier; body-check only when they hold the puck.
		var lead := carrier.pos + carrier.facing * 55.0
		_merge(inp, _steer(lead, p, false))
		var d := p.pos.distance_to(carrier.pos)
		if d < 130.0 * _skill(p) and sim.puck.carrier == carrier.slot and p.check_cd <= 0.0 and _path_clear(p, carrier):
			inp.ck = not p.prev_ck   # tap, so the sim sees a fresh press
	else:
		# Cover the passing lane between puck and own net.
		var own_net := sim.own_net(p.team)
		var mid := (sim.puck.pos + own_net) * 0.5
		_merge(inp, _steer(mid, p, false))

## No other skater in the way, so a check cannot clip the wrong player.
func _path_clear(p: Sim.Player, target: Sim.Player) -> bool:
	for o in sim.players:
		if o.slot == p.slot or o.slot == target.slot or o.is_goalie or o.in_box:
			continue
		if o.pos.distance_to(p.pos) < 120.0:
			return false
	return true

## No opposing skater stands within ~34 px of the straight line a -> b.
func _lane_clear(a: Vector2, b: Vector2, team: int) -> bool:
	var ab := b - a
	var L := ab.length()
	if L < 1.0:
		return true
	var dir := ab / L
	for o in sim.players:
		if o.team == team or o.in_box or o.is_goalie:
			continue
		var t := (o.pos - a).dot(dir)
		if t < 0.0 or t > L:
			continue
		if absf((o.pos - a).cross(dir)) < 34.0:
			return false
	return true

func _closest_to_puck() -> Array:
	var out := []
	for t in 2:
		var best := -1
		var bd := INF
		for p in sim.players:
			if p.team != t or p.is_goalie or p.in_box:
				continue
			var d := p.pos.distance_to(sim.puck.pos)
			if d < bd:
				bd = d
				best = p.slot
		if best >= 0:
			out.append(best)
	return out

func _goalie(g: Sim.Player, inp: Dictionary, dt: float) -> void:
	var sk := _skill(g)
	if sim.puck.carrier == g.slot:
		# Freeze, then clear to the teammate.
		g.ai_hold_shoot -= dt
		inp.mx = 0.0; inp.my = 0.0
		if g.ai_hold_shoot <= 0.0:
			sim.goalie_clear(g)
		return
	var net_center := sim.own_net(g.team)
	var to_puck := (sim.puck.pos - net_center)
	var dir := to_puck.normalized()
	if dir.length() < 0.05 or is_nan(dir.x):
		dir = Vector2.RIGHT if g.team == 0 else Vector2.LEFT
	# Stand slightly out on the crease arc along the puck line.
	var depth := clampf(to_puck.length() * 0.14, 40.0, 78.0)
	var target := net_center + dir * depth
	# A shot is coming: slide to where it will cross the goalie's line.
	var pv := sim.puck.vel
	var toward_net := pv.dot(net_center - sim.puck.pos) > 0.0
	# Rookie goalies react to the puck on the way, not to the shot itself.
	if sk >= 1.0 and sim.puck.carrier < 0 and pv.length() > 400.0 and toward_net and absf(pv.x) > 1.0 and sim.puck.flight_t > 0.15:
		var t := (g.pos.x - sim.puck.pos.x) / pv.x
		if t > 0.0 and t < 0.6:
			var cross_y := sim.puck.pos.y + pv.y * t
			if absf(cross_y) < Sim.GOAL_MOUTH_HALF + 30.0:
				target = Vector2(g.pos.x, cross_y)
	# Track puck Y to cut angles; clamp so the goalie hugs the mouth.
	target.y = clampf(target.y, -Sim.GOAL_MOUTH_HALF * 1.35, Sim.GOAL_MOUTH_HALF * 1.35)
	var move := target - g.pos
	if move.length() > 3.0:
		var v := move.normalized() * clampf(move.length() / 25.0, 0.2, 1.0)
		inp.mx = v.x; inp.my = v.y

func _merge(inp: Dictionary, src: Dictionary) -> void:
	for k in src:
		inp[k] = src[k]
