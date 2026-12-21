extends SceneTree
## Verifies key->action mapping and action->sim movement/shot pipeline,
## driven by sim ticks (headless _process runs uncapped).

var mv: Node2D
var stage := 0
var start_pos := Vector2.ZERO
var tick0 := -1
var failed := 0

func _init() -> void:
	change_scene_to_file.call_deferred("res://scenes/match.tscn")

func _sim() -> Sim:
	return mv.sim if mv != null else null

func check(ok: bool, label: String) -> void:
	if not ok:
		failed += 1
	print(label, ": ", "PASS" if ok else "FAIL")

func _process(_d: float) -> bool:
	if mv == null and current_scene != null and current_scene.name == "Match":
		mv = current_scene
		print("scene=", mv.name)
	if mv == null:
		return false
	var sim := _sim()
	match stage:
		0:
			# Layer 1: InputMap physical-key mapping
			var ev := InputEventKey.new()
			ev.physical_keycode = KEY_D
			check(InputMap.event_is_action(ev, "move_right"), "KEYMAP D->move_right")
			stage = 1
		1:
			if sim == null:
				return false
			# wait out the faceoff draw (centers are held, the loser is briefly beaten)
			if sim.phase == Sim.Phase.PLAY and sim.draw_t <= 0.0 and sim.players[sim.active[0]].stun <= 0.0:
				var hs: int = sim.active[0]
				sim.players[hs].pos = Vector2(-600, 300)   # open lane, away from the faceoff scrum
				start_pos = sim.players[hs].pos
				tick0 = sim.tick
				Input.action_press("move_right")
				print("PLAY began, action held at ", start_pos)
				stage = 2
		2:
			if sim.tick >= tick0 + 60:
				var hs: int = sim.active[0]
				var p: Sim.Player = sim.players[hs]
				var moved: float = p.pos.x - start_pos.x
				print("moved dx=%.0f (v=%.0f)" % [moved, p.vel.length()])
				check(moved > 80.0 and p.vel.length() > 250.0, "INPUT move")
				Input.action_release("move_right")
				sim.puck.carrier = hs
				sim.players[hs].pos = Vector2(500, 0)
				sim.players[hs].facing = Vector2.RIGHT
				for o in sim.players:
					if o.team == 1 and not o.is_goalie:
						o.pos = Vector2(-700, -300 + o.slot * 100)   # keep defenders out of this check
				tick0 = sim.tick
				stage = 3
		3:
			var hs: int = sim.active[0]
			if sim.puck.carrier == hs:
				Input.action_press("shoot")
				tick0 = sim.tick
				stage = 4
			else:
				sim.puck.carrier = hs
				sim.players[hs].pos = Vector2(500, 0)
		4:
			if sim.tick >= tick0 + 30:
				Input.action_release("shoot")
				tick0 = sim.tick
				stage = 5
		5:
			if sim.tick >= tick0 + 10:
				var puck: Sim.Puck = sim.puck
				var flying: bool = sim.shots[0] > 0 and puck.carrier != sim.active[0]
				print(" (v=%.0f carrier=%d)" % [puck.vel.length(), puck.carrier])
				check(flying, "INPUT shot")
				stage = 6
		6:
			print("Results: 3 checks, %d failed" % failed)
			quit(1 if failed > 0 else 0)
	if Time.get_ticks_msec() > 30000:
		print("INPUT TIMEOUT at stage ", stage)
		quit(1)
	return false
