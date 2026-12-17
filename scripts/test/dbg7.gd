extends SceneTree
func _init() -> void:
	var sim := Sim.new()
	sim.phase = Sim.Phase.PLAY
	var p := sim.players[0]
	p.pos = Vector2(560, 0)
	sim.puck.carrier = 0
	sim.players[5].pos = Vector2(-840, 300)
	var inp := {"mx": 0.0, "my": 0.0, "ax": 1.0, "ay": 0.0, "sh": true, "ps": false, "ck": false, "sw": false}
	var ai := SimAI.new(sim)
	ai.set_human(0); ai.set_human(5)
	for i in 100:
		var inputs := ai.gather_inputs(Sim.TICK)
		inputs[0] = inp.duplicate()
		inp.sh = i < 40
		sim.step(Sim.TICK, inputs)
		if i % 4 == 0 or sim.events.size() > 0:
			print("i=%d ph=%d puck=(%.0f,%.0f) v=%.0f car=%d ch=%.2f ev=%s" % [i, sim.phase, sim.puck.pos.x, sim.puck.pos.y, sim.puck.vel.length(), sim.puck.carrier, p.charge, sim.events])
		if sim.phase != Sim.Phase.PLAY: break
	quit(0)
