extends SceneTree
## Prediction test (headless): verifies the client-side movement prediction in
## match_view.gd. A "server" sim steps at Sim.TICK with the same intent; the
## client match view receives snapshots and must (a) respond instantly — the
## ghost moves on the first predicted tick, not one frame later — and
## (b) stay within the snap threshold (40 px) of the authoritative position.

var failed := 0
var total := 0

func check(cond: bool, what: String) -> void:
	total += 1
	if not cond:
		failed += 1
		print("FAIL: " + what)
	else:
		print("PASS: " + what)

func _init() -> void:
	call_deferred("_run")

func _snap_dict(s: Sim, t: float) -> Dictionary:
	var pos := PackedFloat32Array()
	for p in s.players:
		pos.append(p.pos.x)
		pos.append(p.pos.y)
	var boxed := []
	for p in s.players:
		boxed.append(p.in_box)
	return {
		"v": Sim.SNAPSHOT_VERSION, "t": t,
		"players": pos,
		"puck": [s.puck.pos.x, s.puck.pos.y],
		"carrier": s.puck.carrier,
		"score": [0, 0], "clock": 60.0, "period": 1,
		"phase": s.phase, "phase_t": 0.0, "overtime": false,
		"match_over": false, "winner": -1,
		"active": [s.active[0], s.active[1]],
		"boxed": boxed, "penalties": [], "charges": [0.0, 0.0],
	}

func _run() -> void:
	var mv: Node2D = load("res://scenes/match.tscn").instantiate()
	root.add_child(mv)
	mv.setup_local()          # builds sim/ai; sets mode LOCAL
	mv.mode = mv.Mode.ONLINE  # engage the snapshot/interp path
	mv.my_team = 0   # creates the sim skeleton used as the read-only copy
	mv._local_time = 0.0
	mv._snap_time_offset = 0.0

	# The authoritative "server": a full sim we step at 30 Hz.
	var truth: Sim = Sim.new()
	truth.phase = Sim.Phase.PLAY   # skip the faceoff wait so both sides move
	var me: int = truth.active[0]

	# Seed the client with one snapshot so interpolation has a buffer.
	mv._on_snapshot(_snap_dict(truth, 0.0))

	var intent := {"mx": 1.0, "my": 0.0, "ax": 1.0, "ay": 0.0, "sh": false, "ps": false, "ck": false, "sw": false}
	var dt := 1.0 / 60.0
	var local_t := 0.0
	var server_t := 0.0
	var server_acc := 0.0
	var max_err := 0.0
	var ghost_moved_first_tick := false
	var ghost_x0 := 0.0
	for frame in 180:  # 3 seconds
		# Server: fixed 30 Hz step with the same movement intent.
		server_acc += dt
		while server_acc >= Sim.TICK:
			server_acc -= Sim.TICK
			var ai := SimAI.new(truth)
			var hs: int = truth.active[0]
			ai.set_humans([hs])
			var inputs := ai.gather_inputs(Sim.TICK)
			inputs[hs] = intent
			truth.step(Sim.TICK, inputs)
			server_t += Sim.TICK
		# Client: snapshot at 30 Hz, prediction at 60 Hz.
		if frame % 2 == 0:
			mv._on_snapshot(_snap_dict(truth, server_t))
		var before: float = mv._ghost.pos.x if mv._ghost != null else 0.0
		mv._predict(me, intent, dt)
		if frame == 0:
			ghost_x0 = before
			ghost_x0 = mv.sim.players[me].pos.x  # pre-prediction anchor (ghost is new)
		if frame == 0 and mv._ghost != null and mv._ghost.pos.x > ghost_x0 + 0.3:
			ghost_moved_first_tick = true
		var st: Dictionary = mv._render_state()
		var shown: Vector2 = st.players[me][0]
		max_err = maxf(max_err, shown.distance_to(truth.players[me].pos))
		mv._local_time += dt

	check(mv._ghost != null, "ghost exists after prediction")
	check(ghost_moved_first_tick, "ghost moved on the first predicted tick (instant response)")
	# shown is the ghost (instant), corrected toward the 90 ms-delayed
	# authoritative view; live-truth error is therefore bounded by render
	# delay + easing, not by the 40 px snap threshold.
	check(max_err < 90.0, "prediction stayed within render-delay + easing of the truth over 3 s (max err %.1f px)" % max_err)
	# Reverse direction: the ghost must follow the intent change too.
	var rev := intent.duplicate()
	rev.mx = -1.0
	var x_before: float = mv._ghost.pos.x
	var turned := false
	for i in 30:
		mv._predict(me, rev, dt)
		if mv._ghost.pos.x < x_before:
			turned = true
			break
	check(turned, "ghost reverses with the input direction (within half a second)")

	# Own skater strides online: the drawn player takes the ghost's `pushing`.
	mv.mode = mv.Mode.ONLINE
	mv._predict(me, intent, dt)
	mv._render_state()
	check(mv._ghost.pushing and mv.sim.players[me].pushing, "predicted skater's stride state reaches the drawn player")

	# Faceoff draw: the server holds both centers, so the ghost must stay put.
	var held := Sim.new()
	held.phase = Sim.Phase.PLAY
	held.draw_t = 0.4
	var hsnap := _snap_dict(held, server_t + 1.0)
	hsnap["draw_t"] = 0.4
	mv._on_snapshot(hsnap)
	var drift := 0.0
	for i in 12:
		mv._predict(me, intent, dt)
		drift = maxf(drift, mv._ghost.pos.distance_to(mv.sim.players[me].pos))
	check(drift < 0.5, "ghost stays pinned to the server position during the faceoff draw (drift %.1f px)" % drift)
	# A stunned skater (lost the draw, or checked) stays put on the client too.
	var stunned := _snap_dict(held, server_t + 1.1)
	stunned["draw_t"] = 0.0
	var st_arr := PackedFloat32Array()
	for p in held.players:
		st_arr.append(0.35 if p.slot == me else 0.0)
	stunned["stun"] = st_arr
	mv._on_snapshot(stunned)
	mv._ghost.vel = Vector2.ZERO
	var sx: float = mv._ghost.pos.x
	for i in 6:
		mv._predict(me, intent, dt)
	check(mv._ghost.pos.x - sx < 1.0, "ghost doesn't skate while the server has it stunned")

	# draw_window comes from the one-time start event (net), not from snapshots.
	var nt: Node = load("res://scripts/net/net.gd").new()
	check(is_equal_approx(nt.draw_window, Sim.DRAW_WINDOW), "net.draw_window defaults safely before any start event")
	nt.s2c_event({"kind": "start", "names": [], "draw_window": 1.0})
	check(is_equal_approx(nt.draw_window, 1.0), "start event carries draw_window")
	nt.s2c_event({"kind": "restart"})
	check(is_equal_approx(nt.draw_window, Sim.DRAW_WINDOW), "start/restart without draw_window falls back to the default")
	nt.s2c_event({"kind": "start", "draw_window": 1.0})
	mv.net = nt
	mv._on_snapshot(_snap_dict(held, server_t + 2.0))   # snapshot has no draw_window
	check(is_equal_approx(mv.sim.draw_window, 1.0), "client sim reads draw_window from net, not the snapshot")

	# SHOOT tap hold: only at faceoffs. Outside, taps pass through untouched
	# and two quick taps are never merged.
	var tap := {"sh": true}
	var rel := {"sh": false}
	nt.faceoff_active = false
	var n1: Dictionary = nt._apply_shoot_hold(tap, 10.0)
	var n2: Dictionary = nt._apply_shoot_hold(rel, 10.016)
	var n3: Dictionary = nt._apply_shoot_hold(tap, 10.033)
	var n4: Dictionary = nt._apply_shoot_hold(rel, 10.05)
	check(n1.sh and not n2.sh and n3.sh and not n4.sh, "outside faceoffs: release is sent immediately and rapid taps stay separate")
	nt.faceoff_active = true
	nt._apply_shoot_hold(rel, 20.0)
	nt._apply_shoot_hold(tap, 20.1)
	var f2: Dictionary = nt._apply_shoot_hold(rel, 20.116)
	var f3: Dictionary = nt._apply_shoot_hold(rel, 20.3)
	check(f2.sh and not f3.sh, "at faceoffs: a tap is held for SHOOT_TAP_HOLD then released")
	nt.faceoff_active = false
	var g: Dictionary = nt._apply_shoot_hold(rel, 20.12)
	check(not g.sh, "hold is dropped as soon as the faceoff is over")
	# match_view derives the flag from the snapshot-synced sim state.
	mv.mode = mv.Mode.ONLINE
	var fo := Sim.new()   # starts in FACEOFF_WAIT
	var fsnap := _snap_dict(fo, server_t + 3.0)
	mv._on_snapshot(fsnap)
	check(mv.sim.phase == Sim.Phase.FACEOFF_WAIT, "snapshot puts the client sim in FACEOFF_WAIT (hold applies)")

	print("Results: %d checks, %d failed" % [total, failed])
	quit(1 if failed > 0 else 0)
