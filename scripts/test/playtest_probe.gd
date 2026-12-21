extends SceneTree
## Headless playtest: a scripted "newcomer" drives the human slot through the same
## path as match_view (context buttons: Space = shoot/check, E = pass/switch),
## AI fills everyone else. Prints per-match stats and penalty causes.
## godot --headless --path . -s scripts/test/playtest_probe.gd -- [matches] [style]
## style: newbie (mashes Space near opponents) | careful | idle (does nothing)

var style := "newbie"

func _init() -> void:
	var n := 8
	var args := OS.get_cmdline_user_args()
	if args.size() > 0: n = int(args[0])
	if args.size() > 1: style = args[1]
	var T := {"gf":0,"ga":0,"pen_me":0,"pen_mate":0,"pen_opp":0,"shots_me":0,"shots_team":0,"shots_opp":0,
		"saves":0,"pokes":0,"hits_carrier":0,"hits_free":0,"passes":0,"turnovers":0,
		"poss_team":0,"poss_opp":0,"play_ticks":0,"mate_idle":0,"human_has_puck":0,"wins":0,"me_stripped":0,"me_poked":0,"losses":0,"ties":0,"switches":0}
	var reasons := {}
	for m in n:
		var sim := Sim.new()
		sim.rng.seed = 1000 + m   # seeded so balance numbers are reproducible
		if OS.get_environment("ROOKIE") != "":
			sim.bot_skill[1] = OS.get_environment("ROOKIE").to_float()
		var ai := SimAI.new(sim)
		var space_hold := 0
		while not sim.match_over and sim.tick < 30 * 600:
			var hs: int = sim.active[0]
			ai.set_humans([] if style == "ai" else [hs])
			var inputs := ai.gather_inputs(Sim.TICK)
			if style != "ai":
				inputs[hs] = _human(sim, hs)
			sim.step(Sim.TICK, inputs)
			if OS.get_environment("TRACE") != "" and sim.tick % 15 == 0 and sim.tick < 1500:
				var hp: Sim.Player = sim.players[sim.active[0]]
				print("t=%d ph=%d act=%d pos=%s car=%d puck=%s p2=%s p3=%s cd2=%.1f in2=%s" % [sim.tick, sim.phase, sim.active[0], hp.pos.round(), sim.puck.carrier, sim.puck.pos.round(), sim.players[2].pos.round(), sim.players[3].pos.round(), sim.players[2].check_cd, inputs[2]])
			if sim.phase == Sim.Phase.PLAY:
				T.play_ticks += 1
				if sim.puck.carrier >= 0 and sim.puck.carrier < 4:
					if sim.players[sim.puck.carrier].team == 0: T.poss_team += 1
					else: T.poss_opp += 1
				if sim.puck.carrier == sim.active[0]: T.human_has_puck += 1
				var mate := sim.teammate_of(sim.players[sim.active[0]])
				if not mate.in_box and mate.vel.length() < 15.0: T.mate_idle += 1
			for e in sim.events:
				match e.kind:
					"goal":
						var kind := "carry" if sim.puck.flight_t > 3.0 else ("shot" if sim.puck.last_shooter >= 0 and sim.puck.last_shooter < 4 else "rebound/other")
						var gk := "goal_%s" % kind
						if kind != "shot" and OS.get_environment("GTRACE") != "": print("GOAL other: team=%d ls=%d lt=%d puck=%s vel=%s ft=%.2f g=%s" % [e.team, sim.puck.last_shooter, sim.puck.last_team, sim.puck.pos.round(), sim.puck.vel.round(), sim.puck.flight_t, sim.goalie_of(1-e.team).pos.round()])
						reasons[gk] = reasons.get(gk, 0) + 1
						if OS.get_environment("SHOTTRACE") != "": print("GOAL team %d %s | puck=%s ft=%.2f g_now=%s" % [e.team, _last_shot, sim.puck.pos.round(), sim.puck.flight_t, sim.goalie_of(1 - e.team).pos.round()])
						var g := sim.goalie_of(1 - e.team)
						var gk2 := "goalie_dist_%d" % int(g.pos.distance_to(sim.own_net(g.team)) / 25.0)
						reasons[gk2] = reasons.get(gk2, 0) + 1
						var gk3 := "puck_y_%d" % int(sim.puck.pos.y / 20.0)
						reasons[gk3] = reasons.get(gk3, 0) + 1
						if e.team == 0: T.gf += 1
						else: T.ga += 1
					"shot":
						if OS.get_environment("SHOTTRACE") == "opp" and sim.players[e.slot].team == 1: print("OPPSHOT from %s ch=%.2f g=%s" % [sim.players[e.slot].pos.round(), e.power, sim.goalie_of(0).pos.round()])
						_last_shot = "from %s ch=%.2f g=%s" % [sim.players[e.slot].pos.round(), e.power, sim.goalie_of(1 - sim.players[e.slot].team).pos.round()]
						if e.slot == hs: T.shots_me += 1
						if sim.players[e.slot].team == 0: T.shots_team += 1
						else: T.shots_opp += 1
					"save": T.saves += 1
					"poke":
						T.pokes += 1
						if sim.players[e.slot].team == 1: T.me_poked += 1
					"hit":
						if e.carrier and e.victim == hs and not e.get("kept", false): T.me_stripped += 1
						if e.carrier: T.hits_carrier += 1
						else: T.hits_free += 1
					"pass": T.passes += 1
					"switch": if e.team == 0: T.switches += 1
					"possession": if e.turnover: T.turnovers += 1
					"penalty":
						if e.extended: continue
						var who := "opp"
						if e.team == 0: who = "me" if e.slot == hs else "mate"
						T["pen_" + who] += 1
						var k := "%s:%s" % [who, e.reason]
						reasons[k] = reasons.get(k, 0) + 1
		if sim.winner == 0: T.wins += 1
		elif sim.winner == 1: T.losses += 1
		else: T.ties += 1
		print("match %d: %d-%d  shots %d-%d" % [m, sim.score[0], sim.score[1], sim.shots[0], sim.shots[1]])
	print("TOTALS over %d matches (%s): " % [n, style], T)
	print("per match: GF %.1f GA %.1f | my penalties %.2f mate %.2f opp %.2f | shots team %.1f opp %.1f | sv%% %.0f" % [
		float(T.gf)/n, float(T.ga)/n, float(T.pen_me)/n, float(T.pen_mate)/n, float(T.pen_opp)/n,
		float(T.shots_team)/n, float(T.shots_opp)/n, 100.0 * (1.0 - float(T.gf + T.ga) / maxf(1, T.shots_team + T.shots_opp))])
	print("possession team %.0f%% opp %.0f%% | teammate idle %.0f%% | human carries %.0f%% of play" % [
		100.0*T.poss_team/maxf(1,T.play_ticks), 100.0*T.poss_opp/maxf(1,T.play_ticks), 100.0*T.mate_idle/maxf(1,T.play_ticks), 100.0*T.human_has_puck/maxf(1,T.play_ticks)])
	print("human lost the puck to: body checks %.1f/match, stick pokes %.1f/match" % [float(T.me_stripped)/n, float(T.me_poked)/n])
	print("penalty reasons: ", reasons)
	quit()

var _last_shot := ""
var _sp := false
var _sp_t := 0
var _e := false
var _cool := 0
func _human(sim: Sim, hs: int) -> Dictionary:
	var p: Sim.Player = sim.players[hs]
	var inp := {"mx":0.0,"my":0.0,"ax":0.0,"ay":0.0,"sh":false,"ps":false,"ck":false,"sw":false}
	if style == "idle":
		return inp
	var tgt: Vector2 = sim.puck.pos
	var mine := sim.puck.carrier == hs
	var mate := sim.teammate_of(p)
	if mine:
		var net := sim.opposite_net(0)
		tgt = net + Vector2(-60, 0)
		# shoot: newcomer taps Space somewhere in the zone; careful player charges in the slot
		if style == "newbie":
			if p.pos.x > 420 and not _sp and _cool <= 0:
				_sp = true; _sp_t = 6; _cool = 14
		else:
			if p.pos.x > 520 and absf(p.pos.y) < 220 and not _sp and _cool <= 0:
				_sp = true; _sp_t = 16; _cool = 24
		# pressured with an open teammate ahead: pass (careful only)
		if style == "careful":
			for o in sim.players:
				if o.team == 1 and not o.is_goalie and o.pos.distance_to(p.pos) < 90 and mate.pos.x > p.pos.x + 60:
					inp.ps = true
	elif sim.puck.carrier == mate.slot:
		tgt = mate.pos + Vector2(260, -signf(mate.pos.y + 0.1) * 160)
	else:
		tgt = sim.puck.pos + sim.puck.vel * 0.2
		# newcomer mashes Space whenever an opponent is close; careful only at the carrier
		for o in sim.players:
			if o.team == 1 and not o.is_goalie and not o.in_box and o.pos.distance_to(p.pos) < 110:
				if style == "newbie" or sim.puck.carrier == o.slot:
					if sim.tick % 8 == 0: inp.sh = true
	_cool -= 1
	if _sp:
		inp.sh = true
		_sp_t -= 1
		if _sp_t <= 0: _sp = false
	var d := tgt - p.pos
	if d.length() > 12.0:
		# 8-way keyboard movement
		var v := d.normalized()
		inp.mx = signf(v.x) if absf(v.x) > 0.38 else 0.0
		inp.my = signf(v.y) if absf(v.y) > 0.38 else 0.0
	return inp
