extends SceneTree
## Goalie probe: full AI-vs-AI matches (or a human-like shooter on team 0) and measures
## how well both goalies defend: save %, how often they face the puck, how far they sit
## off the puck-to-net line, and how far out they challenge.
## godot --headless --path . -s scripts/test/goalie_probe.gd -- [matches]

func _init() -> void:
	var n := 6
	var args := OS.get_cmdline_user_args()
	if args.size() > 0: n = int(args[0])
	var shots := [0, 0]
	var goals := [0, 0]
	var face_ok := 0
	var face_n := 0
	var line_err := 0.0
	var depth_sum := 0.0
	var depth_n := 0
	var lat_speed := 0.0
	for m in n:
		var sim := Sim.new()
		sim.rng.seed = 1000 + m
		var ai := SimAI.new(sim)
		while not sim.match_over and sim.tick < 30 * 600:
			ai.set_humans([])
			sim.step(Sim.TICK, ai.gather_inputs(Sim.TICK))
			for e in sim.events:
				if e.kind == "shot": shots[sim.players[e.slot].team] += 1
				if e.kind == "goal":
					goals[e.team] += 1
					if OS.get_environment("GDEBUG") != "":
						var g := sim.goalie_of(1 - e.team)
						print("GOAL ft=%.2f ls=%d puck=%s vel=%.0f goalie=%s gvel=%s" % [sim.puck.flight_t, sim.puck.last_shooter, sim.puck.pos.round(), sim.puck.vel.length(), g.pos.round(), g.vel.round()])
			if sim.phase != Sim.Phase.PLAY:
				continue
			for t in 2:
				var g := sim.goalie_of(t)
				if sim.puck.carrier == g.slot:
					continue
				var net := sim.own_net(t)
				var out := 1.0 if t == 0 else -1.0
				var rel := sim.puck.pos - net
				# Only judge while the puck is in the goalie's end, in front of the net.
				if rel.x * out < 40.0 or rel.length() > 700.0:
					continue
				face_n += 1
				var to := (sim.puck.pos - g.pos).normalized()
				if g.facing.dot(to) > cos(deg_to_rad(35.0)):
					face_ok += 1
				# distance of the goalie from the puck->net-center line
				var dir := rel.normalized()
				var gp := g.pos - net
				line_err += absf(gp.cross(dir))
				depth_sum += gp.dot(dir)
				depth_n += 1
				lat_speed += absf(g.vel.y)
		print("match %d: %d-%d shots %d-%d" % [m, sim.score[0], sim.score[1], sim.shots[0], sim.shots[1]])
	var s: int = shots[0] + shots[1]
	var gl: int = goals[0] + goals[1]
	print("GOALIES: sv%% %.1f (%d goals on %d shots) | goals/match %.1f | facing puck %.0f%% | off-angle %.1f px | depth %.0f px | lateral speed %.0f" % [
		100.0 * (1.0 - float(gl) / maxf(1, s)), gl, s, float(gl) / n, 100.0 * face_ok / maxf(1, face_n),
		line_err / maxf(1, depth_n), depth_sum / maxf(1, depth_n), lat_speed / maxf(1, depth_n)])
	quit()
