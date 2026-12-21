class_name SimAI
extends RefCounted
## Fills per-player input intents for everyone the sim does not get human input for.
## Understandable behaviors: carry -> drive/pass/shoot, off-puck -> get open or defend,
## goalie -> hold the crease angle, freeze and clear.

const REACTION := 0.3              # bots wait this long after a puck drop (human reaction time)
# Defensive checking: tuned so a human carrier gets a fair window to make a play.
const CHECK_RANGE := 115.0         # bots only throw a hit from this close
const CARRIER_GRACE := 0.5         # no bot hit on someone who just got the puck
const CHECK_PAUSE_MIN := 0.4       # bots wait this long between check decisions...
const CHECK_PAUSE_MAX := 0.9
const CHECK_COMMIT := 0.9          # ...and only commit to some of them (else stick/skate)
# Opponent bot strength in rookie mode. 1.0 = rookie plays like full strength. Since the
# goalie rework, full strength is already far easier than master's rookie preset
# (playtest_probe newbie, 64 seeded matches: PR full 57-7 vs master rookie 22-42), and
# the skill-scaled bits no longer make bots easier: skipping the goalie's shot read and
# shooting with more patience both help the bots against close-in human shots. Kept at
# 1.0 until rookie mode gets new levers.
const ROOKIE_SKILL := 1.0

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
	p.ai_check_wait = maxf(0.0, p.ai_check_wait - dt)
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
		# Long shots rarely beat a goalie who is square to the puck, so with an open
		# lane bots skate in to the slot first; under pressure they still let it go.
		var in_slot := dist_net < 330.0
		# Weaker bots need more settled possession before they pull the trigger.
		var patience := (1.0 - sk) * 3.0
		if p.shooting or (good_spot and ((lane_open and (in_slot or hold > 1.5 + patience)) or (pressured and in_slot) or hold > 2.5 + patience)):
			# Wind up and fire. Charge less when someone is closing in.
			var want := 0.5 if pressured else 0.8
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
			_defend(p, carrier, inp, dt)
	else:
		# Loose puck: closest player on each team chases.
		var chasers := _closest_to_puck()
		if p.slot in chasers:
			_merge(inp, _steer(sim.puck.pos + sim.puck.vel * 0.25, p, false))
		else:
			var mid := (sim.puck.pos + own_net) * 0.5
			_merge(inp, _steer(mid, p, false))

func _defend(p: Sim.Player, carrier: Sim.Player, inp: Dictionary, dt: float) -> void:
	var chasers := _closest_to_puck()
	if p.slot in chasers:
		# Chase the carrier; body-check only when they hold the puck.
		var lead := carrier.pos + carrier.facing * 55.0
		_merge(inp, _steer(lead, p, false))
		var d := p.pos.distance_to(carrier.pos)
		# Give a fresh carrier a moment to look up, and don't throw a hit every
		# time the cooldown ends: a defender picks their moment.
		if d < CHECK_RANGE * _skill(p) and sim.puck.carrier == carrier.slot and p.check_cd <= 0.0 \
				and p.ai_check_wait <= 0.0 and carrier.poss_t > CARRIER_GRACE and _path_clear(p, carrier):
			p.ai_check_wait = sim.rng.randf_range(CHECK_PAUSE_MIN, CHECK_PAUSE_MAX)
			if sim.rng.randf() < CHECK_COMMIT:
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
	if sim.puck.carrier == g.slot:
		# Freeze, then clear to the teammate.
		g.ai_hold_shoot -= dt
		inp.mx = 0.0; inp.my = 0.0
		if g.ai_hold_shoot <= 0.0:
			sim.goalie_clear(g)
		return
	var target := goalie_spot(g)
	var move := target - g.pos
	if move.length() > 2.0:
		# Full push when far from the spot, ease in as the goalie arrives (no wobble).
		var v := move.normalized() * clampf(move.length() / 18.0, 0.15, 1.0)
		inp.mx = v.x; inp.my = v.y

## Where the goalie wants to stand this tick. Public so tests can check positioning.
## - On the line from the puck to the middle of the net, so the shooter sees as little
##   net as possible (cutting the angle).
## - Further out (top of the crease) when the shooter is in the slot, deeper when
##   they're far away or at a sharp angle, hugging the post when the puck is behind
##   the goal line.
## - Free pucks (passes, rebounds) are read ahead so the goalie is already moving
##   across when the pass arrives.
## - Once a shot is on the way, slide to where it will cross the goalie's line.
func goalie_spot(g: Sim.Player) -> Vector2:
	var net := sim.own_net(g.team)
	var out := 1.0 if g.team == 0 else -1.0
	var puck := sim.puck
	var pv := puck.vel
	var shot_on := puck.carrier < 0 and pv.length() > 400.0 and puck.flight_t < 1.0 \
		and pv.dot(net - puck.pos) > 0.0 and absf(pv.x) > 1.0
	var look := puck.pos
	if puck.carrier < 0 and not shot_on:
		look += pv * 0.22
	var rel := look - net
	if rel.length() < 1.0:
		# Puck sitting on the goal line dead centre (a goal): stay home.
		return net + Vector2(out * 16.0, 0.0)
	var ahead := rel.x * out                 # how far in front of the goal line
	var target: Vector2
	var beside := absf(rel.y) > Sim.GOAL_MOUTH_HALF
	# Seal weight: 1 behind the net or on the goal line beside it, fading to 0 over the
	# 12 px before 24 so the target does not jump when the puck moves out from beside the
	# net (it was a 29 px step). Fading beyond 24 px cost ~3 points of save % in goalie_probe.
	var seal_w := 0.0
	if ahead < 0.0:
		seal_w = 1.0
	elif beside:
		seal_w = clampf((24.0 - ahead) / 12.0, 0.0, 1.0)
	# A loose puck just in front of the crease in the mouth is never sealed; the goalie goes to it.
	var seal_pt := Vector2.ZERO
	if seal_w > 0.0:
		# Seal the near post.
		var side := signf(rel.y) if absf(rel.y) > 1.0 else 1.0
		seal_pt = net + Vector2(out * 16.0, side * (Sim.GOAL_MOUTH_HALF - 20.0))
	if seal_w >= 1.0:
		target = seal_pt
	else:
		# Split the angle between the two posts as the shooter sees them: where that
		# line meets the goal line is the spot to cover. Straight out front it is the
		# middle of the net; from a sharp angle it slides toward the near post.
		var post_a := Vector2(net.x, -Sim.GOAL_MOUTH_HALF)
		var post_b := Vector2(net.x, Sim.GOAL_MOUTH_HALF)
		var bis := ((post_a - look).normalized() + (post_b - look).normalized()).normalized()
		var anchor := net
		if absf(bis.x) > 0.01:
			anchor = look + bis * ((net.x - look.x) / bis.x)
		var rel_a := look - anchor
		var dist := maxf(rel_a.length(), 0.001)
		var dir := rel_a / dist
		# 0 at the goal line, 1 straight out front.
		var square := clampf(ahead / rel.length(), 0.0, 1.0)
		var depth := minf(clampf(dist * 0.2, 60.0, 96.0) * lerpf(0.55, 1.0, square), dist * 0.6)
		target = anchor + dir * depth
		if seal_w > 0.0:
			target = target.lerp(seal_pt, seal_w)
	target.y = clampf(target.y, -(Sim.GOAL_MOUTH_HALF + 14.0), Sim.GOAL_MOUTH_HALF + 14.0)
	# Goalies below full strength skip the shot read (only reachable via the skill dial).
	if shot_on and puck.flight_t > 0.05 and _skill(g) >= 1.0:
		var t := (g.pos.x - puck.pos.x) / pv.x
		if t > 0.0 and t < 0.7:
			var cross_y := puck.pos.y + pv.y * t
			if absf(cross_y) < Sim.GOAL_MOUTH_HALF + 30.0:
				target = Vector2(g.pos.x, cross_y)
	return target

func _merge(inp: Dictionary, src: Dictionary) -> void:
	for k in src:
		inp[k] = src[k]
