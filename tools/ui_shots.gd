extends SceneTree
## UI screenshot sweep. Needs a display (xvfb-run works):
##   xvfb-run -a godot --path . --resolution 1280x720 --script res://tools/ui_shots.gd -- out_dir [WxH]
## Walks every menu screen, then a local match (play, pause, results),
## saving one PNG per state.

var out := "user://ui_shots"
var size := Vector2i(1280, 720)

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out = args[0]
	if args.size() > 1:
		var p := args[1].split("x")
		size = Vector2i(int(p[0]), int(p[1]))
	DirAccess.make_dir_recursive_absolute(out)
	_run.call_deferred()

func _wait(frames: int) -> void:
	for i in frames:
		await process_frame

func _shot(name: String) -> void:
	await _wait(3)
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	img.save_png(out.path_join(name + ".png"))
	print("shot ", name)

func _stack():
	return current_scene.find_child("Screens", true, false)

func _run() -> void:
	root.size = size
	DisplayServer.window_set_size(size)
	change_scene_to_file("res://scenes/main.tscn")
	await _wait(40)
	await _shot("01_title")
	var st = _stack()
	for item in [["02_play", "res://scenes/ui/play_screen.tscn"],
			["03_online", "res://scenes/ui/online_screen.tscn"],
			["05_settings", "res://scenes/ui/settings_screen.tscn"],
			["06_how_to_play", "res://scenes/ui/how_to_play_screen.tscn"]]:
		st.push(load(item[1]))
		await _wait(20)
		await _shot(item[0])
		st.pop()
		await _wait(10)
	# online: failure state
	var on = st.push(load("res://scenes/ui/online_screen.tscn"))
	await _wait(10)
	on._fail("Online play is unavailable right now. Check your connection and try again.")
	await _shot("03b_online_error")
	st.pop()
	var lobby = st.push(load("res://scenes/ui/lobby_screen.tscn"), {"code": "K7QX"})
	await _wait(20)
	await _shot("04_lobby")
	st.clear()
	await _wait(5)
	# match
	set_meta("match_mode", "local")
	root.get_node("Router").goto("res://scenes/match.tscn")
	await _wait(60)
	await _shot("07_match_faceoff")
	await create_timer(5.0).timeout
	await _shot("08_match_play")
	var mv: Node = current_scene
	mv._open_pause()
	await _wait(20)
	await _shot("09_pause")
	mv._close_pause()
	await _wait(10)
	# penalties: one on each team (freeze the sim so they stay)
	mv.set_physics_process(false)
	var SimS = load("res://scripts/sim/sim.gd")
	var away_slot := -1
	for p in mv.sim.players:
		if p.team == 1 and not p.is_goalie:
			away_slot = p.slot
	for pair in [[1, away_slot, 6.2], [0, mv._human_slot, 3.4]]:
		var pen = SimS.Penalty.new()
		pen.team = pair[0]
		pen.slot = pair[1]
		pen.time_left = pair[2]
		mv.sim.penalties.append(pen)
	mv._handle_event({"kind": "penalty", "team": 1, "slot": away_slot, "reason": "interference"})
	await _wait(30)
	await _shot("10a_penalty")
	mv._handle_event({"kind": "goal", "team": 0, "slot": mv._human_slot})
	mv._handle_event({"kind": "penalty_over", "team": 0, "slot": mv._human_slot})
	await _wait(25)
	await _shot("10_goal_banner")
	mv.sim.penalties.clear()
	mv.set_physics_process(true)
	mv.sim.score[0] = 3
	mv.sim.score[1] = 2
	mv.sim.match_over = true
	mv._show_results(0)
	await _wait(25)
	await _shot("11_results")
	quit()
