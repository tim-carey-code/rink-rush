extends UiScreen
## Online: create a room or join one by its 4-letter code.
## Waits for the connection before talking to the server, shows a busy
## state with Cancel, and reports errors next to the controls with Retry.

const LOBBY := preload("res://scenes/ui/lobby_screen.tscn")
const CONNECT_TIMEOUT := 6.0
const CODE_CHARS := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"

var net: Node
var _attempt := 0            # bumps on cancel so stale awaits give up
var _last_action := ""       # "create" or "join", for Retry
var _busy := false

func _ready() -> void:
	net = get_tree().root.get_node_or_null("Net")
	%Create.pressed.connect(_create)
	%Join.pressed.connect(_join)
	%Cancel.pressed.connect(_cancel)
	%Retry.pressed.connect(func(): _create() if _last_action == "create" else _join())
	%Back.pressed.connect(func(): back_requested.emit())
	%Code.text_changed.connect(_on_code_changed)
	%Code.text_submitted.connect(func(_t): if not %Join.disabled: _join())
	if net != null:
		net.connection_failed.connect(_on_failed)
		net.connected_to_room.connect(_on_room)
	_set_busy(false)
	_show_error("")
	_on_code_changed(%Code.text)

func on_exit() -> void:
	if _busy:
		_cancel()

func on_resume() -> void:
	_set_busy(false)
	_show_error("")

func _on_code_changed(t: String) -> void:
	var clean := ""
	for ch in t.to_upper():
		if CODE_CHARS.contains(ch) or ch.is_valid_int():
			clean += ch
	clean = clean.substr(0, 4)
	if clean != t:
		var col: int = %Code.caret_column
		%Code.text = clean
		%Code.caret_column = mini(col, clean.length())
	%Join.disabled = clean.length() < 4 or _busy

func _create() -> void:
	_last_action = "create"
	_connect_and_hello("Host", "")

func _join() -> void:
	if %Code.text.length() < 4:
		return
	_last_action = "join"
	_connect_and_hello("Guest", %Code.text)

func _connect_and_hello(role: String, code: String) -> void:
	if net == null:
		_show_error("Online play is unavailable in this build.")
		return
	_attempt += 1
	var my_attempt := _attempt
	_show_error("")
	_set_busy(true, "Connecting to the server…")
	get_tree().set_meta("match_mode", "online")
	net.leave()
	net.join(Settings.server_url)
	var ok := await _wait_connected(my_attempt)
	if my_attempt != _attempt:
		return
	if not ok:
		_fail("Online play is unavailable right now. Check your connection and try again.")
		return
	_set_busy(true, "Creating a room…" if role == "Host" else "Joining room %s…" % code)
	net.c2s_hello.rpc_id(1, role, code)

## Waits for the WebSocket to open (true) or fail / time out (false).
func _wait_connected(my_attempt: int) -> bool:
	var t := 0.0
	while t < CONNECT_TIMEOUT:
		if my_attempt != _attempt:
			return false
		var peer: MultiplayerPeer = net.multiplayer.multiplayer_peer
		if peer == null:
			return false
		var st := peer.get_connection_status()
		if st == MultiplayerPeer.CONNECTION_CONNECTED:
			return true
		if st == MultiplayerPeer.CONNECTION_DISCONNECTED:
			return false
		await get_tree().process_frame
		t += get_process_delta_time()
	return false

func _cancel() -> void:
	_attempt += 1
	if net != null:
		net.leave()
	_set_busy(false)

func _on_failed(msg: String) -> void:
	if not _busy or stack == null or stack.top() != self:
		return
	_fail(msg if msg != "Could not reach the server" else "Online play is unavailable right now. Check your connection and try again.")

func _fail(msg: String) -> void:
	_attempt += 1
	if net != null:
		net.leave()
	_set_busy(false)
	_show_error(msg)

func _on_room(info: Dictionary) -> void:
	if stack == null or stack.top() != self:
		return
	_set_busy(false)
	if info.get("state", "") == "waiting":
		stack.push(LOBBY, {"code": info.get("code", "")})
	# otherwise the match starts; the menu changes scene

func _set_busy(on: bool, msg := "") -> void:
	_busy = on
	%Busy.visible = on
	%BusyText.text = msg
	%Create.disabled = on
	%Code.editable = not on
	%Join.disabled = on or %Code.text.length() < 4
	%Back.disabled = on
	if on:
		%Cancel.grab_focus.call_deferred()

func _show_error(msg: String) -> void:
	%Error.visible = msg != ""
	%ErrorText.text = msg
	if msg != "":
		%Retry.grab_focus.call_deferred()

func _process(_dt: float) -> void:
	if %Busy.visible:
		%Spinner.rotation += get_process_delta_time() * TAU * 1.2
