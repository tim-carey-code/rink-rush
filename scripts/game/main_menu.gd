extends Control
## Main menu: bot match, online rooms, join by code.

@onready var status: Label = %Status

func _ready() -> void:
	get_tree().set_meta("match_mode", "local")
	_ensure_net()
	var cfg := ConfigFile.new()
	cfg.load("user://settings.cfg")
	var url: String = cfg.get_value("net", "server", "ws://127.0.0.1:8787")
	%ServerEdit.text = url
	%RookieCheck.button_pressed = cfg.get_value("game", "rookie", true)
	%RookieCheck.toggled.connect(_on_rookie_toggled)
	get_tree().set_meta("rookie", %RookieCheck.button_pressed)
	%PlayBots.grab_focus()
	CrazySDK.set_gameplay(false)
	_apply_platform()
	CrazySDK.ready_changed.connect(func(_ok): _apply_platform())
	_setup_net.call_deferred()

func _setup_net() -> void:
	%PlayBots.pressed.connect(_on_play_bots)
	%CreateRoom.pressed.connect(_on_create_room)
	%JoinRoom.pressed.connect(_on_join_room)
	%Quit.pressed.connect(func(): get_tree().quit())
	%CodeEdit.text_submitted.connect(func(_t): _on_join_room())
	var net := get_tree().root.get_node("Net")
	net.connected_to_room.connect(_on_room)
	net.connection_failed.connect(_on_fail)
	net.opponent_state.connect(_on_opponent)
	net.event_received.connect(_on_event)

## Portal rules: no Quit button in a browser, and no custom online rooms on
## CrazyGames (multiplayer there must go through the SDK's rooms/invites, and
## the ws:// server field can't work from an https page).
func _apply_platform() -> void:
	%Quit.visible = not OS.has_feature("web")
	var rooms := not CrazySDK.on_crazygames()
	%CreateRoom.visible = rooms
	%JoinRoom.get_parent().visible = rooms
	%ServerEdit.visible = rooms

func _ensure_net() -> void:
	if not get_tree().root.has_node("Net"):
		var net := Node.new()
		net.name = "Net"
		net.set_script(load("res://scripts/net/net.gd"))
		get_tree().root.add_child.call_deferred(net)
		print("[menu] Net node created")

func _save_server() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("net", "server", %ServerEdit.text.strip_edges())
	cfg.save("user://settings.cfg")

func _on_rookie_toggled(on: bool) -> void:
	get_tree().set_meta("rookie", on)
	var cfg := ConfigFile.new()
	cfg.load("user://settings.cfg")
	cfg.set_value("game", "rookie", on)
	cfg.save("user://settings.cfg")

func _on_play_bots() -> void:
	get_tree().set_meta("match_mode", "local")
	get_tree().set_meta("rookie", %RookieCheck.button_pressed)
	get_tree().change_scene_to_file("res://scenes/match.tscn")

func _on_create_room() -> void:
	_save_server()
	get_tree().set_meta("match_mode", "online")
	status.text = "Connecting..."
	var net := get_tree().root.get_node("Net")
	net.join(%ServerEdit.text.strip_edges())
	net.c2s_hello.rpc_id(1, "Host", "")
	# RPC needs a live connection; retry once connected via timer.
	await get_tree().create_timer(0.6).timeout
	if net.my_slot < 0:
		net.c2s_hello.rpc_id(1, "Host", "")

func _on_join_room() -> void:
	_save_server()
	get_tree().set_meta("match_mode", "online")
	status.text = "Connecting..."
	var net := get_tree().root.get_node("Net")
	net.join(%ServerEdit.text.strip_edges())
	await get_tree().create_timer(0.6).timeout
	net.c2s_hello.rpc_id(1, "Guest", %CodeEdit.text.strip_edges().to_upper())
	await get_tree().create_timer(0.6).timeout
	if net.my_slot < 0:
		net.c2s_hello.rpc_id(1, "Guest", %CodeEdit.text.strip_edges().to_upper())

func _on_room(info: Dictionary) -> void:
	if info.state == "waiting":
		status.text = "ROOM CODE: %s  —  share it with your friend!" % info.code
		status.label_settings.font_color = Color("ffd85c")
	else:
		status.text = "Opponent found! Starting..."
		get_tree().set_meta("match_mode", "online")
		get_tree().change_scene_to_file.call_deferred("res://scenes/match.tscn")

func _on_fail(msg: String) -> void:
	status.text = "FAILED: %s" % msg
	status.label_settings.font_color = Color("ff7c5c")

func _on_opponent(state: String) -> void:
	match state:
		"match_start":
			get_tree().set_meta("match_mode", "online")
			get_tree().change_scene_to_file("res://scenes/match.tscn")
		"opponent_left":
			status.text = "Opponent left. Room still open: waiting for a new player..."
			get_tree().set_meta("match_mode", "online")

func _on_event(e: Dictionary) -> void:
	if e.kind == "start" or e.kind == "restart":
		if get_tree().current_scene != null and get_tree().current_scene.name != "Match":
			get_tree().set_meta("match_mode", "online")
			get_tree().change_scene_to_file("res://scenes/match.tscn")
