extends UiScreen
## Lobby: show the room code big, let the player copy it, wait for a friend.

var net: Node
var _code := ""

func _ready() -> void:
	net = get_tree().root.get_node_or_null("Net")
	%Copy.pressed.connect(_copy)
	%Leave.pressed.connect(func(): back_requested.emit())
	if net != null:
		net.opponent_state.connect(_on_opponent)

func on_enter(args: Dictionary) -> void:
	_code = str(args.get("code", "----"))
	%Code.text = _code

func on_exit() -> void:
	# Leaving the lobby closes the room (unless the match is starting).
	if net != null and get_tree().get_meta("match_mode", "") == "online" and not _starting:
		net.leave()

var _starting := false

func _copy() -> void:
	DisplayServer.clipboard_set(_code)
	%Copy.text = "COPIED!"
	await get_tree().create_timer(1.4).timeout
	if is_instance_valid(self):
		%Copy.text = "COPY CODE"

func _on_opponent(state: String) -> void:
	match state:
		"match_start":
			_starting = true
			%Status.text = "Opponent found! Starting…"
		"opponent_left":
			%Status.text = "Opponent left. Waiting for a new player…"

func _process(dt: float) -> void:
	%Dot.modulate.a = 0.35 + 0.65 * absf(sin(Time.get_ticks_msec() / 400.0))
