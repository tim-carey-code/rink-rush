extends SceneTree
## Shot lab: AI goalie vs assisted shots from spots around the slot.
func _init() -> void:
	var spots := [Vector2(560, 0), Vector2(560, 150), Vector2(660, -220), Vector2(400, 60), Vector2(760, 90), Vector2(300, -250)]
	for sp in spots:
		for ch in [0.0, 1.0]:
			var goals := 0
			var saves := 0
			var gy := 0.0
			for trial in 60:
				var sim := Sim.new()
				var ai := SimAI.new(sim)
				sim.phase = Sim.Phase.PLAY
				for p in sim.players:
					if not p.is_goalie: p.pos = Vector2(-600, -300 + p.slot * 150)
				var s := sim.players[0]
				s.pos = sp
				s.facing = (sim.opposite_net(0) - sp).normalized()
				sim.puck.carrier = 0
				for i in 45:
					var inp := ai.gather_inputs(Sim.TICK)
					for k in 4: inp[k] = {}
					sim.step(Sim.TICK, inp)
					s.pos = sp; s.vel = Vector2.ZERO; sim.puck.carrier = 0
				gy += sim.goalie_of(1).pos.y
				s.charge = ch
				sim._release_shot(s, s.facing)
				for i in 60:
					var inp := ai.gather_inputs(Sim.TICK)
					for k in 4: inp[k] = {}
					sim.step(Sim.TICK, inp)
					var done := false
					for e in sim.events:
						if e.kind == "goal": goals += 1; done = true
						if e.kind == "save": saves += 1; done = true
					if done: break
			print("spot %s charge %.0f: goals %d/60 saves %d  goalie y avg %.0f gx %.0f" % [sp, ch, goals, saves, gy / 60.0, sim_g_x])
	quit()
var sim_g_x := 0.0
