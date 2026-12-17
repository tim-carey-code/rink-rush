class_name SimAI
extends RefCounted
## Fills per-player input intents for everyone the sim does not get human input for.
## Understandable behaviors: carry -> drive/pass/shoot, off-puck -> get open or defend,
## goalie -> hold the crease angle, freeze and clear.

var sim: Sim
var human_slots: Array[int] = []   # slots receiving real input this match
var _edge := {}                    # slot -> last rising-edge state for edge-triggered actions
var _aim_seed := {}

func _init(sim_: Sim) -> void:
	sim = sim_

func set_human(slot: int) -> void:
	if not human_slots.has(slot):
		human_slots.append(slot)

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
			elif sim.phase == Sim.Phase.PLAY:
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
	var mate := sim.teammate_of(p)
	var opp_net := sim.opposite_net(p.team)
	var own_net := sim.own_net(p.team)

	if sim.puck.carrier == p.slot:
		# Shooting decision: inside the slot with a rough lane.
		var dist_net := p.pos.distance_to(opp_net)
		var blocked := false
		for o in sim.players:
			if o.team != p.team and not o.is_goalie and not o.in_box:
				var to_net := opp_net - o.pos
				if to_net.length() < 240.0:
					blocked = true
		var pressured := false
		var opp := _nearest_opponent(p)
		if opp != null and opp.pos.distance_to(p.pos) < 120.0:
			pressured = true
		if dist_net < 620.0 and not blocked:
			# Wind up: hold shoot until charge is high, then fire.
			if p.charge < 0.65:
				inp.sh = true
			var jitter := Vector2(0.0, sim.rng.randf_range(-24.0, 24.0))
			var aim := (opp_net + jitter - p.pos).normalized()
			inp.ax = aim.x; inp.ay = aim.y
			inp.mx = 0.0
		elif pressured:
			# Pass only if the teammate is meaningfully closer to the net and open;
			# otherwise drive on (avoids endless ping-pong passes).
			if mate and not mate.in_box \
					and mate.pos.distance_to(opp_net) + 80.0 < p.pos.distance_to(opp_net) \
					and mate.pos.distance_to(p.pos) > 170.0:
				if _rising(p.slot, "ps", true):
					inp.ps = true
			else:
				_merge(inp, _steer(opp_net + Vector2(0.0, sin(sim.tick * 0.07 + p.slot) * 140.0), p, true))
		else:
			# Drive toward the net with a small weave.
			var weave := Vector2(0.0, sin(sim.tick * 0.05 + p.slot) * 90.0)
			_merge(inp, _steer(opp_net + weave, p, true))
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
		if d < 130.0 and sim.puck.carrier == carrier.slot and p.check_cd <= 0.0 and _path_clear(p, carrier):
			if _rising(p.slot, "ck", true):
				inp.ck = true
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
	var depth := clampf(to_puck.length() * 0.12, 34.0, 62.0)
	var target := net_center + dir * depth
	# Track puck Y to cut angles; clamp so the goalie hugs the mouth.
	target.y = clampf(target.y, -Sim.GOAL_MOUTH_HALF * 1.35, Sim.GOAL_MOUTH_HALF * 1.35)
	var move := target - g.pos
	if move.length() > 6.0:
		var v := move.normalized() * clampf(move.length() / 40.0, 0.2, 1.0)
		inp.mx = v.x; inp.my = v.y

func _merge(inp: Dictionary, src: Dictionary) -> void:
	for k in src:
		inp[k] = src[k]
