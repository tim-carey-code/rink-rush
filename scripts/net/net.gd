extends Node
## Shared RPC surface for online play. Lives at /root/Net on BOTH the client
## (created by the menu) and the dedicated server (scenes/server.tscn), so the
## RPC node path matches everywhere. The server simulates everything:
## possession, goals, penalties and the clock. Clients only send intents.

signal connected_to_room(info: Dictionary)     # {code, slot, team}
signal connection_failed(reason: String)
signal disconnected(reason: String)
signal opponent_state(state: String)           # waiting / opponent joined / left / rematch
signal snapshot_received(snap: Dictionary)
signal event_received(e: Dictionary)

@export var role := "client"     # "server" when the dedicated server scene hosts this node

var is_server := false
var my_slot := -1
var my_team := 0
var room_code := ""
var latest_intent := {}                        # set by the match view each physics frame

# ---------- server-only state ----------
var PORT := 8787
var rooms := {}                                # code -> room dict

const MAX_TICK_AHEAD := 5
# The faceoff draw window online: reaction + round trip + snapshot delay has to
# fit, or players on 200 ms ping mostly see the puck squirt loose.
const ONLINE_DRAW_WINDOW := 1.0
# Inputs go out on the unreliable channel as levels, so a very short SHOOT tap
# could fall between packets. At faceoffs (where a tap is the whole point) a
# fresh press is held for at least this long. Outside faceoffs taps go out
# untouched so quick tap shots keep their local-game charge and rapid taps
# are never merged.
const SHOOT_TAP_HOLD := 0.12
var _sh_was := false
var _sh_hold_until := 0.0
## Set by the match view each frame from the snapshot-synced sim: true while
## the faceoff is being set up or the draw window is open.
var faceoff_active := false
## Draw window length for this match, delivered once in the `start` event.
var draw_window := Sim.DRAW_WINDOW

func _ready() -> void:
	is_server = role == "server"
	if "--server" in OS.get_cmdline_user_args():
		# Dedicated-server mode via launch args, so the exported binary works
		# without a scene override (template builds reject `-- scene.tscn`).
		is_server = true
	if is_server:
		_start_server()
	else:
		multiplayer.peer_connected.connect(func(id: int): print("[net] peer_connected ", id))
		multiplayer.peer_disconnected.connect(_on_peer_disconnected)
		multiplayer.connected_to_server.connect(func(): print("[net] connected_to_server"))
		multiplayer.connection_failed.connect(func(): connection_failed.emit("Could not reach the server"))
		multiplayer.server_disconnected.connect(func(): disconnected.emit("Server closed"))

func _start_server() -> void:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if args[i] == "--port" and i + 1 < args.size():
			PORT = int(args[i + 1])
	var peer := WebSocketMultiplayerPeer.new()
	var err := peer.create_server(PORT)
	if err != OK:
		push_error("Server cannot listen on port %d: %s" % [PORT, error_string(err)])
		get_tree().quit(1)
		return
	multiplayer.multiplayer_peer = peer
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	print("[server] listening on ws://0.0.0.0:%d" % PORT)

# ================= CLIENT SIDE =================

func join(url: String) -> void:
	var peer := WebSocketMultiplayerPeer.new()
	var err := peer.create_client(url)
	if err != OK:
		connection_failed.emit("Bad address: %s" % url)
		return
	multiplayer.multiplayer_peer = peer

func leave() -> void:
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	my_slot = -1
	room_code = ""

func send_rematch() -> void:
	if multiplayer.multiplayer_peer != null and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
		c2s_rematch.rpc_id(1)

var _sim_accum := 0.0                            # physics frames vs Sim.TICK pacing

func _physics_process(_dt: float) -> void:
	if is_server:
		_server_tick()
		return
	# Clients stream their intent at physics rate (~60 Hz), unreliable channel.
	if my_slot < 0 or latest_intent.is_empty():
		return
	if multiplayer.multiplayer_peer == null or multiplayer.multiplayer_peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return
	c2s_input.rpc(_apply_shoot_hold(latest_intent, Time.get_ticks_msec() / 1000.0))

## Faceoff-only SHOOT tap hold (see SHOOT_TAP_HOLD); a no-op outside faceoffs.
func _apply_shoot_hold(it: Dictionary, now: float) -> Dictionary:
	var sh: bool = it.get("sh", false)
	if not faceoff_active:
		_sh_was = sh
		_sh_hold_until = 0.0
		return it
	if sh and not _sh_was:
		_sh_hold_until = now + SHOOT_TAP_HOLD
	_sh_was = sh
	if not sh and now < _sh_hold_until:
		it = it.duplicate()
		it["sh"] = true
	return it

# ================= SERVER SIDE =================

func _on_peer_connected(id: int) -> void:
	print("[server] peer connected ", id)

func _on_peer_disconnected(id: int) -> void:
	if is_server:
		var room: Dictionary = _room_of_peer(id)
		if not room.is_empty():
			room.peers.erase(id)
			room.teams.erase(id)
			room.names.erase(id)
			room.intents.erase(id)
			if room.peers.is_empty():
				room.state = "empty"
			elif room.state in ["playing", "over"]:
				room.state = "waiting"
				room.rematch = {}
				broadcast_event(room, {"kind": "opponent_left"})
			print("[server] peer %d left room %s (%d in room)" % [id, room.code, room.peers.size()])

func _room_of_peer(id: int) -> Dictionary:
	for code in rooms:
		if rooms[code].peers.has(id):
			return rooms[code]
	return {}

func _make_code() -> String:
	var alphabet := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
	while true:
		var c := ""
		for i in 4:
			c += alphabet[randi() % alphabet.length()]
		if not rooms.has(c):
			return c
	return "ZZZZ"

@rpc("any_peer", "call_remote", "reliable")
func c2s_hello(player_name: String, join_code: String) -> void:
	if not multiplayer.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	var room: Dictionary = {}
	join_code = join_code.strip_edges().to_upper()
	if join_code != "":
		if not rooms.has(join_code):
			s2c_error.rpc_id(id, "No room with code %s" % join_code)
			return
		room = rooms[join_code]
		if room.peers.size() >= 2 or room.state != "waiting":
			s2c_error.rpc_id(id, "Room %s is full" % join_code)
			return
		var team := _free_team(room)
		room.peers[id] = team
		room.names[id] = player_name
		room.teams[id] = team
		room.state = "playing"
		_start_match(room)
	else:
		# Create or reuse an empty waiting room (public queue).
		for code in rooms:
			if rooms[code].state == "waiting" and rooms[code].peers.size() < 2:
				room = rooms[code]
				break
		if room.is_empty():
			var code := _make_code()
			room = _new_room(code)
			rooms[code] = room
		var id_slot := _free_team(room)
		room.peers[id] = id_slot
		room.names[id] = player_name
		room.teams[id] = id_slot
		if room.peers.size() >= 2:
			room.state = "playing"
			_start_match(room)
		else:
			room.state = "waiting"
	_room_hello(room)

## The team nobody in the room holds (the player who stayed may be team 1).
func _free_team(room: Dictionary) -> int:
	return 1 if 0 in room.teams.values() else 0

func _new_room(code: String) -> Dictionary:
	return {"code": code, "peers": {}, "names": {}, "teams": {}, "state": "waiting", "sim": null, "rematch": {}, "intents": {}}

func _room_hello(room: Dictionary) -> void:
	for id in room.peers:
		s2c_room.rpc_id(id, {"code": room.code, "slot": room.peers[id], "team": room.teams[id],
			"state": room.state, "names": room.names.values()})

func _start_match(room: Dictionary) -> void:
	room.sim = Sim.new()
	_human_draws(room)
	room.rematch = {}
	room.intents = {}
	room.state = "playing"
	var e := {"kind": "start", "names": room.names.values(), "draw_window": room.sim.draw_window}
	broadcast_event(room, e)
	print("[server] room %s match started" % room.code)

## Teams with a human take faceoffs with the SHOOT button; bot teams react on their own.
func _human_draws(room: Dictionary) -> void:
	for id in room.teams:
		room.sim.auto_draw[room.teams[id]] = false
	room.sim.draw_window = ONLINE_DRAW_WINDOW

@rpc("any_peer", "call_remote", "unreliable")
func c2s_input(intent: Dictionary) -> void:
	if not multiplayer.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	var room: Dictionary = _room_of_peer(id)
	if room.is_empty() or room.state != "playing":
		return
	room.intents[id] = _sanitize_intent(intent)

# Never trust a client dictionary: rebuild with known keys, clamp ranges.
func _sanitize_intent(raw: Dictionary) -> Dictionary:
	var out := {}
	for k in ["mx", "my", "ax", "ay"]:
		var v = raw.get(k, 0.0)
		out[k] = clampf(float(v) if (v is float or v is int) else 0.0, -1.0, 1.0)
	for k in ["sh", "ps", "ck", "sw"]:
		out[k] = bool(raw.get(k, false))
	return out

@rpc("any_peer", "call_remote", "reliable")
func c2s_rematch() -> void:
	if not multiplayer.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	var room: Dictionary = _room_of_peer(id)
	if room.is_empty():
		return
	# Votes count during play (early reset) and after the match ("over"):
	# _server_tick flips the room to "over" when sim.match_over, which used to
	# lock out post-game rematches entirely.
	if room.state != "playing" and room.state != "over":
		return
	room.rematch[id] = true
	if room.rematch.size() >= room.peers.size():
		room.sim = Sim.new()
		_human_draws(room)
		room.rematch = {}
		room.state = "playing"
		broadcast_event(room, {"kind": "restart", "draw_window": room.sim.draw_window})
		print("[server] room %s rematch" % room.code)
	else:
		broadcast_event(room, {"kind": "rematch_request"})

func _server_tick() -> void:
	# Physics runs at 60 Hz but the sim is authored at Sim.TICK (30 Hz).
	# Stepping every frame used to run matches at double speed and drain the
	# game clock twice as fast; accumulate and step on the sim's schedule.
	_sim_accum += 1.0 / 60.0
	if _sim_accum < Sim.TICK:
		return
	_sim_accum -= Sim.TICK
	for code in rooms:
		var room: Dictionary = rooms[code]
		if room.state != "playing" or room.sim == null:
			continue
		var sim: Sim = room.sim
		var ai := SimAI.new(sim)
		var hs := []
		for id in room.teams:
			var team: int = room.teams[id]
			hs.append(sim.active[team])
		ai.set_humans(hs)
		var inputs := ai.gather_inputs(Sim.TICK)
		for id in room.intents:
			var team: int = room.teams[id]
			var hslot: int = sim.active[team]
			var it: Dictionary = room.intents[id]
			inputs[hslot] = it
		sim.step(Sim.TICK, inputs)
		# events
		for e in sim.events:
			broadcast_event(room, e)
		if sim.match_over:
			room.state = "over"
		broadcast_snapshot(room)

func broadcast_event(room: Dictionary, e: Dictionary) -> void:
	for id in room.peers:
		s2c_event.rpc_id(id, e)

func broadcast_snapshot(room: Dictionary) -> void:
	var sim: Sim = room.sim
	var pos := PackedFloat32Array()
	for p in sim.players:
		pos.append(p.pos.x)
		pos.append(p.pos.y)
	var charges := [sim.players[sim.active[0]].charge, sim.players[sim.active[1]].charge]
	var boxed := []
	var stun := PackedFloat32Array()
	for p in sim.players:
		boxed.append(p.in_box)
		stun.append(p.stun)
	var pens := []
	for pen in sim.penalties:
		pens.append({"team": pen.team, "slot": pen.slot, "time_left": pen.time_left})
	var snap := {
		"v": Sim.SNAPSHOT_VERSION,
		"t": Time.get_ticks_msec() / 1000.0,
		"players": pos,          # flat [x0,y0,x1,y1,...] per slot
		"puck": [sim.puck.pos.x, sim.puck.pos.y],
		"carrier": sim.puck.carrier,
		"score": [sim.score[0], sim.score[1]],
		"clock": sim.clock,
		"period": sim.period,
		"phase": sim.phase,
		"phase_t": sim.phase_t,
		"draw_t": sim.draw_t,
		"overtime": sim.overtime,
		"match_over": sim.match_over,
		"winner": sim.winner,
		"active": [sim.active[0], sim.active[1]],
		"boxed": boxed,
		"stun": stun,            # per slot, seconds left (checks, lost faceoffs)
		"penalties": pens,
		"charges": charges,      # [team0 active charge, team1 active charge]
	}
	for id in room.peers:
		s2c_snap.rpc_id(id, snap)

# ================= SHARED (client-side receivers) =================

@rpc("authority", "call_remote", "reliable")
func s2c_room(info: Dictionary) -> void:
	my_slot = info.slot
	my_team = info.team
	room_code = info.code
	connected_to_room.emit(info)
	print("[net] in room ", info.code, " team ", info.team)

@rpc("authority", "call_remote", "reliable")
func s2c_error(msg: String) -> void:
	connection_failed.emit(msg)

@rpc("authority", "call_remote", "unreliable")
func s2c_snap(snap: Dictionary) -> void:
	snapshot_received.emit(snap)

@rpc("authority", "call_remote", "reliable")
func s2c_event(e: Dictionary) -> void:
	match e.kind:
		"start", "restart":
			# Fixed for the whole match, so it travels here rather than in
			# every snapshot. A missing field (older server) keeps the default.
			draw_window = float(e.get("draw_window", Sim.DRAW_WINDOW))
			opponent_state.emit("match_start")
		"opponent_left":
			opponent_state.emit("opponent_left")
		"rematch_request":
			opponent_state.emit("rematch_request")
		_:
			event_received.emit(e)
