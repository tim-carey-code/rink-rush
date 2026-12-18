extends SceneTree
## Faceoff draw checks: fairness vs the bot, early presses, loose drops.
## Run: godot --headless -s scripts/test/faceoff_test.gd

var fails := 0

func check(ok: bool, msg: String) -> void:
	print(("  PASS: " if ok else "  FAIL: ") + msg)
	if not ok:
		fails += 1

## Plays one faceoff. press_at: seconds after the drop the human taps SHOOT
## (negative = during SET, i.e. early; INF = never). Returns the events seen.
func run_draw(press_at: float, seed_: int) -> Dictionary:
	var sim := Sim.new()
	sim.rng.seed = seed_
	var ai := SimAI.new(sim)
	sim.auto_draw[0] = false
	var res := {"won": -1, "early": false, "loose": false, "poss": -1, "checks": 0, "charge": 0.0}
	var dropped_at := -1
	for i in 240:
		var t_since_drop := INF if dropped_at < 0 else (i - dropped_at) * Sim.TICK
		var inputs := ai.gather_inputs(Sim.TICK)
		var hs: int = sim.active[0]
		var press := false
		if press_at < 0.0:
			press = sim.phase == Sim.Phase.FACEOFF_WAIT and sim.phase_t <= -press_at
		elif dropped_at >= 0:
			press = t_since_drop >= press_at
		inputs[hs] = {"sh": press}
		sim.step(Sim.TICK, inputs)
		for e in sim.events:
			match e.kind:
				"drop": dropped_at = i
				"draw_won": res.won = e.team
				"draw_early": res.early = true
				"draw_loose": res.loose = true
				"check": if e.slot == 0: res.checks += 1
				"possession":
					if res.poss < 0: res.poss = e.slot
		res.charge = maxf(res.charge, sim.players[0].charge)
		if res.poss >= 0 and i > 140:
			break
	return res

func _init() -> void:
	print("- reaction race vs the bot")
	for r in [0.18, 0.25, 0.32]:
		var w := 0
		for n in 200:
			if run_draw(r, n).won == 0:
				w += 1
		print("    human reacting in %.2fs wins %d%%" % [r, w / 2])
		# ~0.3 s is a typical browser reaction including input lag: about a coin flip.
		if is_equal_approx(r, 0.32):
			check(w > 70 and w < 140, "a typical reaction wins roughly half the draws (%d/200)" % w)
	print("- winning the draw")
	var won := 0
	var keep := 0
	var noisy := 0
	for n in 40:
		var d := run_draw(0.05, n)
		if d.won == 0:
			won += 1
			if d.poss == 0: keep += 1
			if d.checks > 0 or d.charge > 0.0: noisy += 1
	check(won == 40, "a fast tap always wins (%d/40)" % won)
	check(keep == 40, "the winner gets the puck on their stick (%d/40)" % keep)
	check(noisy == 0, "the tap doesn't also fire a check or a shot windup")
	print("- jumping the drop")
	var e := run_draw(-0.3, 7)
	check(e.early, "a press during SET is flagged early")
	check(e.won == 1, "the early team loses the draw (winner=%d)" % e.won)
	print("- nobody reacts")
	var s2 := Sim.new()
	s2.auto_draw = [false, false]
	var loose := false
	for i in 200:
		var inputs := []
		inputs.resize(s2.players.size())
		for k in inputs.size(): inputs[k] = {}
		s2.step(Sim.TICK, inputs)
		for ev in s2.events:
			if ev.kind == "draw_loose": loose = true
	check(loose, "with no tap the puck squirts loose")
	print("== Done. failures=%d" % fails)
	quit(1 if fails > 0 else 0)
