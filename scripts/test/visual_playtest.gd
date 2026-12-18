extends SceneTree
## Visual playtest through the REAL input path (InputMap actions), with screenshots.
## xvfb-run godot --path . --rendering-driver opengl3 -s scripts/test/visual_playtest.gd -- --out=/tmp/shots
var mv: Node2D
var out := "/tmp/shots"
var frames := 0
var shots_taken := {}
var held := {}

func _init() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="): out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	change_scene_to_file.call_deferred("res://scenes/match.tscn")

func _press(action: String, on: bool) -> void:
	if on and not held.get(action, false): Input.action_press(action)
	elif not on and held.get(action, false): Input.action_release(action)
	held[action] = on

func _snap(name: String) -> void:
	if shots_taken.has(name): return
	shots_taken[name] = true
	var img := root.get_viewport().get_texture().get_image()
	img.save_png("%s/%s.png" % [out, name])
	print("shot ", name, " frame ", frames)

func _process(_d: float) -> bool:
	frames += 1
	if mv == null and current_scene != null and current_scene.name == "Match":
		mv = current_scene
	if mv == null or mv.sim == null: return false
	var sim: Sim = mv.sim
	var hs: int = sim.active[0]
	var p: Sim.Player = sim.players[hs]
	var mate := sim.teammate_of(p)
	var tgt: Vector2 = sim.puck.pos
	var shoot := false
	if sim.puck.carrier == hs:
		tgt = Vector2(560, 60)
		if p.pos.x > 300: _snap("carrying_hint")
		shoot = p.pos.x > 480 and frames % 40 < 25
	elif sim.puck.carrier == mate.slot:
		tgt = mate.pos + Vector2(240, -signf(mate.pos.y + 0.1) * 150)
		_snap("teammate_has_puck")
	elif sim.puck.carrier >= 0 and sim.players[sim.puck.carrier].team == 1:
		_snap("defending_hint")
		shoot = p.pos.distance_to(sim.players[sim.puck.carrier].pos) < 140 and frames % 30 == 0
	var d := tgt - p.pos
	_press("move_right", d.x > 20); _press("move_left", d.x < -20)
	_press("move_down", d.y > 20); _press("move_up", d.y < -20)
	_press("shoot", shoot)
	for e in sim.events:
		if e.kind == "goal": _snap("goal_%d_%d" % [sim.score[0], sim.score[1]])
		if e.kind == "save": _snap("save")
		if e.kind == "hit" and e.carrier: _snap("hit")
	if frames == 20: _snap("faceoff")
	# force a check on a puckless opponent once to capture the penalty explanation
	if frames >= 900 and frames % 30 == 0 and sim.phase == Sim.Phase.PLAY and sim.penalties.is_empty() and not shots_taken.has("penalty_a"):
		for o in sim.players:
			if o.team == 1 and not o.is_goalie and sim.puck.carrier != o.slot:
				o.pos = p.pos + Vector2(60, 0); o.vel = Vector2.ZERO; o.shield = 0.0
				sim.puck.pos = Vector2(p.pos.x - 500 if p.pos.x > 0 else p.pos.x + 500, 0); sim.puck.carrier = -1; sim.puck.vel = Vector2.ZERO
				p.check_cd = 0.0
				sim._start_check(p, Vector2.RIGHT)
				break
	if sim.penalties.size() > 0:
		if not held.has("pen_f"): held["pen_f"] = frames
		if frames - held["pen_f"] == 15: _snap("penalty_a")
		if frames - held["pen_f"] == 200: _snap("penalty_b")
	if frames >= 3600: quit(0)
	return false
