extends SceneTree
func _init() -> void:
	var sim := Sim.new()
	var ai := SimAI.new(sim)
	var counts := {}
	for i in 60 * 30 * 3:
		sim.step(Sim.TICK, ai.gather_inputs(Sim.TICK))
		for e in sim.events:
			counts[e.kind] = counts.get(e.kind, 0) + 1
	print("score=", sim.score, " phase=", sim.phase, " period=", sim.period)
	print(counts)
	var pens := {}
	for pen in sim.penalties:
		pens[pen.team] = pens.get(pen.team, 0) + 1
	quit(0)
