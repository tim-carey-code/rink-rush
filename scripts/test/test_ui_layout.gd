## UI layout gate: boots the menu and the match scene at several window sizes
## and asserts every visible control stays on-screen, nothing overlaps the
## prompt bar, and keyboard focus always has a home. Run headless in CI:
##   godot --headless --path . -s scripts/test/test_ui_layout.gd
## (Scripts are loaded dynamically and left untyped: classes that use
## autoloads cannot be compiled before the autoloads exist.)
extends SceneTree

const SIZES := [Vector2i(1280, 720), Vector2i(1600, 900), Vector2i(1024, 600), Vector2i(1920, 1080), Vector2i(2560, 1080)]
const MENU_SCREENS := [
	"res://scenes/ui/play_screen.tscn",
	"res://scenes/ui/online_screen.tscn",
	"res://scenes/ui/settings_screen.tscn",
	"res://scenes/ui/how_to_play_screen.tscn",
	"res://scenes/ui/lobby_screen.tscn",
]

var failures := 0
var checks := 0

func _init() -> void:
	_run.call_deferred()

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _run() -> void:
	# ---- menu ----
	var menu = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(menu)
	await _frames(4)
	var stack = menu.find_child("Screens", true, false)
	var prompts = menu.find_child("Prompts", true, false)
	_check(stack != null and stack.top() != null, "menu shows the title screen")
	for size in SIZES:
		await _resize(size)
		var tag := "@%dx%d" % [size.x, size.y]
		_check_screen(stack.top(), prompts, "title " + tag)
		for path in MENU_SCREENS:
			stack.push(load(path), {"code": "AB12"})
			await _frames(4)
			_check_screen(stack.top(), prompts, path.get_file().get_basename() + " " + tag)
			stack.pop()
			await _frames(2)
	await _resize(SIZES[0])
	# back from a sub screen returns focus to the button that opened it
	var title = stack.top()
	var play_btn: Control = title.get_node("%Play")
	play_btn.grab_focus()
	play_btn.pressed.emit()
	await _frames(3)
	_check(stack.size_() == 2, "PLAY opens the play screen")
	stack.top().back_requested.emit()
	await _frames(3)
	_check(stack.size_() == 1 and root.gui_get_focus_owner() == play_btn, "back restores focus to PLAY")
	menu.queue_free()
	await _frames(2)

	# ---- match (local vs bots) ----
	set_meta("match_mode", "local")
	var mv = (load("res://scenes/match.tscn") as PackedScene).instantiate()
	root.add_child(mv)
	await _frames(5)
	_check(mv.hud != null and mv.overlays != null, "match HUD and overlay stack exist")
	for size in SIZES:
		await _resize(size)
		var vr: Rect2 = root.get_visible_rect()
		var top: Control = mv.hud.get_node("%Top")
		_check(_inside(top.get_global_rect(), vr), "scorebug on screen @%dx%d" % [size.x, size.y])
		# the rink stays between the HUD bars
		var rink_top: float = mv.position.y - mv.FIT_HALF.y * mv.scale.y
		var rink_bot: float = mv.position.y + mv.FIT_HALF.y * mv.scale.y
		_check(rink_top >= top.get_global_rect().end.y - 2.0 and rink_bot <= vr.end.y + 1.0,
			"rink fits between HUD bars @%dx%d" % [size.x, size.y])
		var rink_rect := Rect2(mv.position.x - mv.FIT_HALF.x * mv.scale.x, rink_top,
			mv.FIT_HALF.x * 2.0 * mv.scale.x, rink_bot - rink_top)
		var bad := []
		for path in ["%Top/Row1", "%Lane", "%HintBar"]:
			var c: Control = mv.hud.get_node(path)
			if c.get_global_rect().grow(-1.0).intersects(rink_rect):
				bad.append(path)
		_check(bad.is_empty(), "HUD bars clear of the rink @%dx%d %s" % [size.x, size.y, bad])
		# the GOAL banner stays above the centre faceoff circle
		mv.hud.show_goal(0, "YOU SCORE")
		await _frames(30)
		var plate: Control = mv.hud.get_node("%BannerPlate")
		var circle_top: float = mv.position.y - 105.0 * mv.scale.y
		_check(plate.get_global_rect().end.y < circle_top and _inside(plate.get_global_rect(), vr),
			"GOAL banner above centre ice @%dx%d" % [size.x, size.y])
		mv.hud.clear_messages()
	await _resize(SIZES[0])
	# ---- banner priorities, scorer line, penalty chips, notice lane ----
	var hud = mv.hud
	mv.set_physics_process(false)
	hud.clear_messages()
	mv._handle_event({"kind": "goal", "team": 0, "slot": mv._human_slot})
	_check(hud.banner_text() == "GOAL!" and hud.banner_sub() == "YOU SCORE", "goal banner names the scorer (you)")
	mv._handle_event({"kind": "penalty", "team": 1, "slot": 3, "reason": "interference"})
	_check(hud.banner_text() == "GOAL!" and hud.queued_count() == 1, "penalty during GOAL keeps GOAL and queues")
	mv._handle_event({"kind": "whistle"})
	_check(hud.banner_text() == "GOAL!" and hud.queued_count() == 1, "whistle during GOAL is dropped")
	await create_timer(2.5).timeout
	_check(hud.banner_text() == "PENALTY", "queued PENALTY shows after GOAL")
	hud.clear_messages()
	var mate := -1
	for p in mv.sim.players:
		if p.team == 0 and not p.is_goalie and p.slot != mv._human_slot:
			mate = p.slot
	mv._handle_event({"kind": "goal", "team": 0, "slot": mate})
	_check(hud.banner_sub() == "TEAMMATE SCORES", "goal banner names a teammate")
	hud.clear_messages()
	mv._handle_event({"kind": "goal", "team": 1, "slot": 3})
	_check(hud.banner_sub() == "BOTS SCORE", "goal banner names the bots")
	hud.clear_messages()
	var SimS = load("res://scripts/sim/sim.gd")
	var pen = SimS.Penalty.new()
	pen.team = 1
	pen.slot = 3
	pen.time_left = 5.0
	mv.sim.penalties.append(pen)
	await _frames(3)
	_check(hud.chip_count() == 1 and hud.get_node("%AwayChips").get_child_count() == 1, "penalty chip appears for the boxed skater")
	mv.sim.penalties.clear()
	await _frames(3)
	_check(hud.chip_count() == 0, "penalty chip goes away with the penalty")
	mv._handle_event({"kind": "penalty_over", "team": 0, "slot": mv._human_slot})
	mv._handle_event({"kind": "ot_start"})
	_check(hud.notice_text() == "BACK TO FULL STRENGTH", "short notices go to the lane")
	await create_timer(2.2).timeout
	_check(hud.notice_text().begins_with("SUDDEN DEATH"), "lane notices queue, one at a time")
	hud.clear_messages()
	hud.show_status("CONNECTING…", "")
	mv._handle_event({"kind": "whistle"})
	await create_timer(1.0).timeout
	_check(hud.banner_text() == "CONNECTING…" and hud.status_active(), "status plate persists")
	hud.clear_status()
	_check(hud.banner_text() == "", "status plate clears")
	mv.set_physics_process(true)
	mv._open_pause()
	await _frames(4)
	_check(paused and mv.overlays.has_screen(), "local match pauses")
	_check_screen(mv.overlays.top(), null, "pause menu")
	mv._close_pause()
	await _frames(4)
	_check(not paused and not mv.overlays.has_screen(), "local match resumes")
	mv.sim.score[0] = 2
	mv.sim.score[1] = 1
	mv.sim.match_over = true
	mv._show_results(0)
	await _frames(4)
	_check(mv._results != null and mv.overlays.top() == mv._results, "results screen shown")
	_check_screen(mv._results, null, "results")
	var f := root.gui_get_focus_owner()
	_check(f != null and f.name == "Rematch", "results focus starts on REMATCH")
	# pause is unavailable once the match is over
	mv._open_pause()
	await _frames(2)
	_check(mv.overlays.size_() == 1, "no pause over the results")
	mv.queue_free()
	await _frames(2)

	await _match_regressions()

	# ---- attract mode (menu backdrop) ----
	var am = (load("res://scenes/match.tscn") as PackedScene).instantiate()
	am.attract = true
	root.add_child(am)
	await _frames(3)
	_check(not am.hud.visible and am.sim != null and am.ai.human_slots.is_empty(), "attract: no HUD, all bots")
	var p0: Vector2 = am.sim.puck.pos
	var t0: float = am.sim.clock
	await create_timer(2.0).timeout
	_check(am.sim.clock < t0 or am.sim.puck.pos != p0, "attract: the match plays")
	var old_sim = am.sim
	am.sim.match_over = true
	await create_timer(3.2).timeout
	_check(am.sim != old_sim and not am.sim.match_over, "attract: restarts after match_over")
	am.attract_paused = true
	var c0: float = am.sim.clock
	await create_timer(0.6).timeout
	_check(am.sim.clock == c0, "attract: pauses")
	am.queue_free()
	await _frames(2)
	# the backdrop pauses under a full-cover screen
	var menu2 = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(menu2)
	await _frames(5)
	var bd = menu2.get_node("Backdrop")
	_check(bd.is_running(), "menu backdrop runs behind the title")
	menu2.get_node("Screens").push(load("res://scenes/ui/settings_screen.tscn"))
	await _frames(3)
	_check(not bd.is_running(), "menu backdrop pauses behind Settings")
	menu2.get_node("Screens").pop()
	await _frames(3)
	_check(bd.is_running(), "menu backdrop resumes")
	var bar = menu2.get_node("%Prompts")
	var jb := InputEventJoypadButton.new()
	jb.button_index = JOY_BUTTON_A
	jb.pressed = false
	bar._input(jb)
	await _frames(2)
	var caps := []
	for item in bar.get_children():
		if not item.is_queued_for_deletion():
			caps.append(item.get_child(0).get_child(0).text)
	_check(caps == ["D-PAD", "A", "B"], "prompts switch to gamepad glyphs %s" % [caps])
	var kb := InputEventKey.new()
	bar._input(kb)
	await _frames(2)
	caps = []
	for item in bar.get_children():
		if not item.is_queued_for_deletion():
			caps.append(item.get_child(0).get_child(0).text)
	_check(caps == ["ARROWS", "ENTER", "ESC"], "prompts switch back to keys %s" % [caps])
	menu2.queue_free()
	await _frames(2)

	print("ui layout: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)

## Resize the window the way a player would, and prove the UI really got it.
## Paths that only show up through the real tick loop and net signals.
func _match_regressions() -> void:
	set_meta("match_mode", "local")
	var mv = (load("res://scenes/match.tscn") as PackedScene).instantiate()
	root.add_child(mv)
	await _frames(5)
	var SimS = load("res://scripts/sim/sim.gd")
	# each sim event is handled once, though physics runs faster than the sim
	mv.sim.phase = SimS.Phase.PLAY
	var pen = SimS.Penalty.new()
	pen.team = 0
	pen.slot = 1
	pen.time_left = 0.01
	mv.sim.penalties.append(pen)
	mv.sim.players[1].in_box = true
	for i in 8:
		await physics_frame
	await process_frame
	_check(mv.hud.notice_text() == "BACK TO FULL STRENGTH" and mv.hud._lane_queue.is_empty(),
		"tick events are handled exactly once")

	# faceoff timing cue
	mv.set_physics_process(false)
	mv.hud.clear_messages()
	mv.sim.phase = SimS.Phase.FACEOFF_WAIT
	mv.sim.phase_t = SimS.FACEOFF_WAIT
	await _frames(2)
	_check(mv.hud.banner_text() == "FACEOFF", "faceoff plate during the lineup")
	mv.sim.phase_t = SimS.FACEOFF_SET * 0.5
	await _frames(2)
	_check(mv.hud.banner_text() == "SET", "plate says SET before the drop")
	mv._handle_event({"kind": "draw_early", "team": 0, "slot": 0})
	await _frames(2)
	_check(mv.hud.get_node("%HintText").text.begins_with("Too early"), "early draw is explained")
	mv.sim.phase = SimS.Phase.PLAY
	await _frames(2)

	# a status plate keeps its priority when messages are cleared
	mv.hud.show_status("CONNECTING…", "")
	mv.hud.clear_messages()
	mv.hud.show_banner("WHISTLE", Color.WHITE, 1.0, mv.hud.PRI_WHISTLE)
	_check(mv.hud.banner_text() == "CONNECTING…", "clear_messages keeps the status plate")
	mv.hud.clear_status()

	# online: menu neutralises input, and a new match resets the view
	var net = load("res://scripts/net/net.gd").new()
	mv.setup_online(net, 0)
	mv.set_physics_process(true)
	Input.action_press("move_right")
	Input.action_press("shoot")
	await physics_frame
	await physics_frame
	_check(net.latest_intent.mx > 0.5 and net.latest_intent.sh, "online input reaches the server")
	mv._open_pause()
	await physics_frame
	await physics_frame
	_check(net.latest_intent.mx == 0.0 and not net.latest_intent.sh, "online menu sends neutral input")
	mv._close_pause()
	Input.action_release("move_right")
	Input.action_release("shoot")
	await _frames(3)

	mv._show_results(0)
	net.s2c_event({"kind": "restart"})
	await _frames(3)
	_check(mv._results == null and not mv.overlays.has_screen(), "online rematch dismisses the results")
	net.s2c_event({"kind": "opponent_left"})
	_check(mv.hud.status_active(), "waiting plate when the opponent leaves")
	net.s2c_event({"kind": "start"})
	_check(not mv.hud.status_active(), "waiting plate clears for the new opponent")
	mv.queue_free()
	net.free()
	await _frames(2)

	# server: a replacement takes whichever team is free
	var srv = load("res://scripts/net/net.gd").new()
	_check(srv._free_team({"teams": {5: 1}}) == 0 and srv._free_team({"teams": {5: 0}}) == 1,
		"replacement player joins the free team")
	srv.free()

func _resize(size: Vector2i) -> void:
	root.size = size
	root.content_scale_size = Vector2i(1280, 720)
	await _frames(3)
	var got: Vector2 = root.get_visible_rect().size
	var k := minf(size.x / 1280.0, size.y / 720.0)
	_check((got - Vector2(size) / k).length() < 2.0, "viewport follows the window @%dx%d (got %s)" % [size.x, size.y, got])

func _check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: ", what)

func _inside(r: Rect2, vr: Rect2) -> bool:
	return r.position.x >= vr.position.x - 1.0 and r.position.y >= vr.position.y - 1.0 \
		and r.end.x <= vr.end.x + 1.0 and r.end.y <= vr.end.y + 1.0

## Every visible button / label of the screen is on screen, clear of the
## prompt bar, and the screen owns keyboard focus.
func _check_screen(screen: Control, prompts, what: String) -> void:
	if screen == null:
		_check(false, what + ": screen exists")
		return
	var vr: Rect2 = root.get_visible_rect()
	var bar := Rect2()
	if prompts != null and prompts.is_visible_in_tree():
		bar = prompts.get_global_rect()
	var bad: Array[String] = []
	for c in _controls(screen):
		if not (c is BaseButton or c is Label or c is LineEdit or c is Range):
			continue
		if c.get_parent() is ScrollContainer or _in_scroll(c):
			continue   # scrolled content may extend past the view by design
		var r: Rect2 = c.get_global_rect()
		if r.size.x < 1.0 or r.size.y < 1.0:
			continue
		if not _inside(r, vr):
			bad.append("%s off-screen %s" % [c.name, r])
		elif bar.size != Vector2.ZERO and c is BaseButton and r.intersects(bar.grow(-2.0)):
			bad.append("%s under the prompt bar" % c.name)
	_check(bad.is_empty(), "%s layout %s" % [what, ", ".join(bad)])
	var f := root.gui_get_focus_owner()
	_check(f != null and screen.is_ancestor_of(f), "%s owns keyboard focus" % what)

func _in_scroll(c: Node) -> bool:
	var p := c.get_parent()
	while p != null:
		if p is ScrollContainer:
			return true
		p = p.get_parent()
	return false

func _controls(n: Node) -> Array:
	var out := []
	for c in n.get_children():
		if c is Control and c.is_visible_in_tree():
			out.append(c)
			out.append_array(_controls(c))
	return out
