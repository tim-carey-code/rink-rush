extends SceneTree
## Network probe client. Run twice (creator + joiner) against the server scene.
## godot --headless -s scripts/test/net_probe.gd -- --role=creator
## godot --headless -s scripts/test/net_probe.gd -- --role=joiner

var net: Node
var role := "creator"
var frames := 0
var snaps := 0
var started := false
var room := ""
var input_t := 0

func _init() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--role="):
			role = a.substr(7)
	call_deferred("_boot")

func _boot() -> void:
	net = Node.new()
	net.name = "Net"
	net.set_script(load("res://scripts/net/net.gd"))
	root.add_child(net)
	net.connected_to_room.connect(_on_room)
	net.opponent_state.connect(_on_opp)
	net.snapshot_received.connect(func(_s): snaps += 1)
	net.join("ws://127.0.0.1:8799")

var said_hello := false

func _on_room(info: Dictionary) -> void:
	room = info.code
	print("[%s] room=%s slot=%d state=%s" % [role, info.code, info.slot, info.state])
	if role == "creator":
		var f := FileAccess.open("res://.room_code", FileAccess.WRITE)
		if f:
			f.store_line(info.code)

func _try_hello() -> void:
	if said_hello or net.my_slot >= 0:
		return
	said_hello = true
	if role == "creator":
		net.c2s_hello.rpc_id(1, "Creator", "")
	else:
		var code := room
		var f := FileAccess.open("res://.room_code", FileAccess.READ)
		if f:
			code = f.get_line().strip_edges()
		print("[%s] joining with code %r" % [role, code])
		net.c2s_hello.rpc_id(1, "Joiner", code)

func _on_opp(state: String) -> void:
	if state == "match_start":
		started = true
		print("[%s] MATCH START" % role)

func _process(_d: float) -> bool:
	frames += 1
	input_t += 1
	if started and input_t % 20 == 0 and net.my_slot >= 0:
		var dir := 1.0 if role == "creator" else -1.0
		net.latest_intent = {"mx": dir, "my": 0.4, "ax": dir, "ay": 0.0, "sh": false, "ps": false, "ck": false, "sw": false}
		if frames % 90 == 0:
			net.latest_intent.ps = true
	var t := Time.get_ticks_msec()
	if t > 800 and t % 500 < 20:
		_try_hello()
	if t > 13000:
		print("[%s] DONE started=%s snaps=%d slot=%d t=%d" % [role, started, snaps, net.my_slot, t])
		quit(0 if (started and snaps > 10) else 1)
	return false
