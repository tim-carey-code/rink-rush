extends SceneTree
## Headless sim tests: godot --headless -s scripts/test/sim_test.gd

var failures := 0

func check(cond: bool, msg: String) -> void:
	if cond:
		print("  PASS: ", msg)
	else:
		failures += 1
		printerr("  FAIL: ", msg)

func _init() -> void:
	print("== Sim tests ==")
	test_boot_and_ai()
	test_skating()
	test_shot_goal()
	test_pass()
	test_interference()
	test_check_carrier()
	test_match_flow()
	test_no_goalie_penalty()
	test_teammate_contact()
	test_ai_after_switch()
	test_press_edges()
	test_goalie_loose_puck()
	test_goalie_ignores_passed_puck()
	print("== Done. failures=", failures)
	quit(1 if failures > 0 else 0)

func _mk_inputs(n: int) -> Array:
	var a := []
	a.resize(n)
	for i in n:
		a[i] = {"mx": 0.0, "my": 0.0, "ax": 0.0, "ay": 0.0, "sh": false, "ps": false, "ck": false, "sw": false}
	return a

func run_ticks(sim: Sim, n: int, override: Dictionary = {}) -> void:
	var ai := SimAI.new(sim)
	for i in n:
		var inputs := ai.gather_inputs(Sim.TICK)
		for k in override:
			inputs[k] = override[k]
		sim.step(Sim.TICK, inputs)

func test_boot_and_ai() -> void:
	print("- boot + AI sanity")
	var sim := Sim.new()
	run_ticks(sim, 60 * 30)
	check(sim.tick == 1800, "ran 1800 ticks")
	check(sim.clock < Sim.PERIOD_LEN, "clock ran down (t=%.1f)" % sim.clock)
	var saw_goal := false
	# fresh run, longer, with AI only: at least occasional events occur
	var sim2 := Sim.new()
	var ai2 := SimAI.new(sim2)
	var events := 0
	for i in 60 * 30 * 4:
		sim2.step(Sim.TICK, ai2.gather_inputs(Sim.TICK))
		events += sim2.events.size()
	check(events > 10, "AI produced play events (%d)" % events)
	check(sim2.score[0] + sim2.score[1] > 0, "AI match scores (%d-%d)" % [sim2.score[0], sim2.score[1]])

func test_skating() -> void:
	print("- skating")
	var sim := Sim.new()
	sim.phase = Sim.Phase.PLAY
	var p := sim.players[0]
	p.pos = Vector2(-600, 300)   # open lane, clear of the faceoff lineup
	var inp := _mk_inputs(sim.players.size())
	inp[0].mx = 1.0
	for i in 60:
		sim.step(Sim.TICK, inp)
	check(p.vel.length() > 380.0, "skater reaches high speed (v=%.0f)" % p.vel.length())
	check(p.pos.x > -520.0, "skater travels right")
	inp[0].mx = 0.0
	# Ice carries you: releasing the stick glides instead of braking dead.
	for i in 18:
		sim.step(Sim.TICK, inp)
	check(p.vel.length() > 180.0, "releasing the stick glides (v=%.0f after 0.6 s)" % p.vel.length())
	for i in 42:
		sim.step(Sim.TICK, inp)
	check(p.vel.length() < 60.0, "glide peters out (v=%.0f after 2.0 s)" % p.vel.length())

func test_shot_goal() -> void:
	print("- shot into empty net")
	var sim := Sim.new()
	sim.phase = Sim.Phase.PLAY
	# Put skater 0 with puck, goalie parked off the line.
	var p := sim.players[0]
	p.pos = Vector2(560, 0)
	sim.puck.carrier = 0
	sim.players[5].pos = Vector2(-840, 300)   # own goalie far away
	var inp := _mk_inputs(sim.players.size())
	inp[0].ax = 1.0
	var goal := false
	var ai := SimAI.new(sim)
	for s in 6:
		ai.set_human(s)   # frozen rink: only the shooter acts
	for i in 180:
		var inputs := ai.gather_inputs(Sim.TICK)
		inputs[0] = inp[0].duplicate()
		# hold shoot then release
		inp[0].sh = i < 40
		sim.step(Sim.TICK, inputs)
		for e in sim.events:
			if e.kind == "goal":
				goal = true
		if goal:
			break
	check(goal, "shot crosses goal line and scores")

func test_pass() -> void:
	print("- pass to teammate")
	var sim := Sim.new()
	sim.phase = Sim.Phase.PLAY
	var p := sim.players[0]
	var tm := sim.players[1]
	p.pos = Vector2(-200, 0)
	p.facing = Vector2.RIGHT
	tm.pos = Vector2(200, 40)
	tm.vel = Vector2.ZERO
	sim.puck.carrier = 0
	var inp := _mk_inputs(sim.players.size())
	inp[0].ps = true
	var got := false
	var ai := SimAI.new(sim)
	for s in 6:
		ai.set_human(s)   # frozen rink: passer + stationary receiver
	for i in 90:
		var inputs := ai.gather_inputs(Sim.TICK)
		inputs[0] = inp[0].duplicate()
		inp[0].ps = false
		sim.step(Sim.TICK, inputs)
		if sim.puck.carrier == 1:
			got = true
			break
	check(got, "teammate receives the pass")
	check(sim.active[0] == 1, "control switched to the receiver")

func test_interference() -> void:
	print("- interference penalty")
	var sim := Sim.new()
	sim.phase = Sim.Phase.PLAY
	var a := sim.players[0]
	var b := sim.players[2]
	a.pos = Vector2(250, 0)
	b.pos = Vector2(420, 0)   # away from the puck at center ice
	a.facing = Vector2.RIGHT
	a.check_cd = 0.0
	var inp := _mk_inputs(sim.players.size())
	inp[0].ck = true
	inp[0].mx = 1.0
	var penalized := false
	var ai := SimAI.new(sim)
	ai.set_human(0)
	ai.set_human(1)
	ai.set_human(2)
	ai.set_human(3)
	for i in 120:
		var inputs := ai.gather_inputs(Sim.TICK)
		inputs[0] = inp[0].duplicate()
		inp[0].ck = false
		sim.step(Sim.TICK, inputs)
		for e in sim.events:
			if e.kind == "penalty" and e.team == 0:
				penalized = true
		if penalized:
			break
	check(penalized, "checking a puckless opponent draws a penalty")
	check(sim.players[0].in_box, "offender in the box")
	var team0_skaters := 0
	for p in sim.players:
		if p.team == 0 and not p.is_goalie and not p.in_box:
			team0_skaters += 1
	check(team0_skaters == 1, "team plays a skater down")

func test_check_carrier() -> void:
	print("- check on carrier = legal poke")
	# Strips are a dice roll now (a carrier can ride out a hit), so try it a few times.
	var loose := 0
	var pen := false
	for trial in 20:
		var sim := Sim.new()
		sim.rng.seed = 77 + trial
		sim.phase = Sim.Phase.PLAY
		var a := sim.players[0]      # carrier
		var b := sim.players[2]      # opponent
		a.pos = Vector2(0, 0)
		a.vel = Vector2(0, 0)
		sim.puck.carrier = 0
		a.poss_t = 2.0               # has had the puck a while
		b.pos = Vector2(150, 0)
		b.facing = Vector2.LEFT
		b.vel = Vector2(-300, 0)
		b.check_cd = 0.0
		var ai := SimAI.new(sim)
		ai.set_human(0)
		ai.set_human(2)
		for i in 90:
			var inputs := ai.gather_inputs(Sim.TICK)
			inputs[2].ck = true
			sim.step(Sim.TICK, inputs)
			for e in sim.events:
				if e.kind == "penalty":
					pen = true
			if sim.puck.carrier != 0:
				loose += 1
				break
	check(loose >= 12 and loose < 20, "check knocks the puck loose most of the time, not always (%d/20)" % loose)
	check(not pen, "no penalty for checking the carrier")

func test_match_flow() -> void:
	print("- match flow")
	var sim := Sim.new()
	sim.clock = 0.05
	sim.phase = Sim.Phase.PLAY
	run_ticks(sim, 40)
	check(sim.period == 2, "advances to period 2 (period=%d)" % sim.period)
	sim.clock = 0.05
	sim.phase = Sim.Phase.PLAY
	run_ticks(sim, 40)
	check(sim.period == 3, "advances to period 3")
	sim.score = [1, 1]
	sim.clock = 0.05
	sim.phase = Sim.Phase.PLAY
	run_ticks(sim, 40)
	check(sim.overtime, "enters overtime when tied")
	sim.clock = 0.05
	sim.phase = Sim.Phase.PLAY
	run_ticks(sim, 60)
	check(sim.match_over and sim.winner == -1, "OT expires to a tie")
	# golden goal
	var sim2 := Sim.new()
	sim2.overtime = true
	sim2.period = 4
	sim2.phase = Sim.Phase.PLAY
	sim2.players[0].pos = Vector2(600, 0)
	sim2.players[5].pos = Vector2(780, -300)   # pull the goalie: this tests the OT rule, not saves
	sim2.puck.carrier = 0
	var inp := _mk_inputs(sim2.players.size())
	inp[0].ax = 1.0
	inp[0].sh = true
	var ai2 := SimAI.new(sim2)
	for s in 6:
		ai2.set_human(s)
	var over := false
	for i in 200:
		var inputs := ai2.gather_inputs(Sim.TICK)
		inputs[0] = inp[0].duplicate()
		inp[0].sh = i < 40
		sim2.step(Sim.TICK, inputs)
		if sim2.match_over:
			over = true
			break
	check(over and sim2.winner == 0, "golden goal ends OT")

func test_no_goalie_penalty() -> void:
	print("- crashing the net at full speed is not a penalty")
	var sim := Sim.new()
	sim.phase = Sim.Phase.PLAY
	var p := sim.players[0]
	p.pos = Vector2(600, 0)
	var inp := _mk_inputs(sim.players.size())
	inp[0].mx = 1.0
	var pen := false
	for i in 90:
		inp[0].ck = (i == 20)   # and throw a check at the goalie on the way
		sim.step(Sim.TICK, inp)
		for e in sim.events:
			if e.kind == "penalty":
				pen = true
	check(not pen, "no goaltender-interference penalty")

func test_teammate_contact() -> void:
	print("- checking into your own teammate does nothing")
	var sim := Sim.new()
	sim.phase = Sim.Phase.PLAY
	sim.players[0].pos = Vector2(-300, 250)
	sim.players[1].pos = Vector2(-240, 250)
	sim.puck.pos = Vector2(400, -300)
	var inp := _mk_inputs(sim.players.size())
	inp[0].mx = 1.0
	inp[0].ck = true
	var bad := false
	for i in 30:
		sim.step(Sim.TICK, inp)
		for e in sim.events:
			if e.kind == "penalty" or e.kind == "hit":
				bad = true
	check(not bad, "no hit, no penalty between teammates")

func test_ai_after_switch() -> void:
	print("- AI keeps driving your teammate after control switches")
	var sim := Sim.new()
	sim.rng.seed = 20261220   # deterministic CI: random draws made this flaky (~1 in 15 runs)
	var ai := SimAI.new(sim)
	var idle := 0
	for i in 30 * 40:
		var hs: int = sim.active[0]
		ai.set_humans([hs])
		var inputs := ai.gather_inputs(Sim.TICK)
		inputs[hs] = {"mx": 0.0, "my": 0.0, "ax": 0.0, "ay": 0.0, "sh": false, "ps": i % 45 == 0, "ck": false, "sw": false}
		sim.step(Sim.TICK, inputs)
		var mate := sim.teammate_of(sim.players[sim.active[0]])
		if sim.phase == Sim.Phase.PLAY and not mate.in_box and mate.vel.length() < 5.0:
			idle += 1
	check(idle < 300, "teammate isn't frozen (idle ticks=%d)" % idle)

func test_press_edges() -> void:
	print("- holding a button fires once")
	var sim := Sim.new()
	sim.phase = Sim.Phase.PLAY
	var p := sim.players[0]
	p.pos = Vector2(-500, 300)
	var inp := _mk_inputs(sim.players.size())
	inp[0].ck = true
	var checks := 0
	for i in 120:
		sim.step(Sim.TICK, inp)
		for e in sim.events:
			if e.kind == "check":
				checks += 1
	check(checks == 1, "one check per press (got %d)" % checks)

func test_goalie_loose_puck() -> void:
	print("- goalie goes to a loose puck in the crease, seals the post only when it is beside/behind the net")
	var sim := Sim.new()
	sim.phase = Sim.Phase.PLAY
	var ai := SimAI.new(sim)
	var g := sim.goalie_of(0)
	var net := sim.own_net(0)
	var out := 1.0   # team 0 defends the left net: "in front" is +x
	sim.puck.carrier = -1
	sim.puck.vel = Vector2.ZERO
	# 5-23 px in front of the line, inside the mouth: the goalie must not leave for the post.
	for ahead in [5.0, 15.0, 23.0, 30.0]:
		sim.puck.pos = net + Vector2(out * ahead, 10.0)
		var t := ai.goalie_spot(g)
		check(absf(t.y) < Sim.GOAL_MOUTH_HALF - 25.0, "loose puck %.0f px out: goalie stays in the middle (target y %.0f)" % [ahead, t.y])
	# Beside the net on the goal line: seal the post.
	sim.puck.pos = net + Vector2(out * 10.0, Sim.GOAL_MOUTH_HALF + 60.0)
	check(ai.goalie_spot(g).y > Sim.GOAL_MOUTH_HALF - 30.0, "puck beside the net: goalie seals the near post")
	# Behind the net.
	sim.puck.pos = net + Vector2(-out * 30.0, 20.0)
	check(ai.goalie_spot(g).y > Sim.GOAL_MOUTH_HALF - 30.0, "puck behind the net: goalie seals the near post")

func test_goalie_ignores_passed_puck() -> void:
	print("- a puck already past the goalie is not a guaranteed body save")
	var saves := 0
	var trials := 60
	for i in trials:
		var sim := Sim.new()
		sim.phase = Sim.Phase.PLAY
		sim.rng.seed = i
		var g := sim.goalie_of(0)
		var net := sim.own_net(0)
		# Goalie stands out front; the puck is just behind the goalie's line, still
		# heading into the net. Its line of travel passes within body width of the
		# goalie, but it is already past, so only the glove/pad chance applies.
		g.pos = net + Vector2(60.0, 0.0)
		g.vel = Vector2.ZERO
		sim.puck.carrier = -1
		sim.puck.pos = g.pos + Vector2(-30.0, 20.0)
		sim.puck.vel = Vector2(-700.0, 0.0)
		sim.puck.flight_t = 0.2   # a live shot, not the 9 s default that clamps save chance to 0.97
		sim.puck.save_cd = 0.0
		sim.events.clear()
		sim._goalie_saves()
		for e in sim.events:
			if e.kind == "save":
				saves += 1
	check(saves > 0 and saves < trials, "passed puck is saved sometimes, not always (%d/%d)" % [saves, trials])
