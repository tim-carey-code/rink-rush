extends Control
## Main menu root: backdrop, the screen stack, and the button-prompt footer.
## Screens live in scenes/ui/. This script only owns things that outlive a
## single screen: the Net node and "the online match is starting".

const TITLE := preload("res://scenes/ui/title_screen.tscn")

@onready var screens: ScreenStack = $Screens
@onready var prompts: PromptBar = %Prompts

func _ready() -> void:
	get_tree().paused = false
	get_tree().set_meta("match_mode", "local")
	_ensure_net()
	CrazySDK.set_gameplay(false)
	prompts.set_prompts([["ARROWS", "D-PAD", "NAVIGATE"], ["ENTER", "A", "SELECT"], ["ESC", "B", "BACK"]])
	screens.push(TITLE)
	_setup_net.call_deferred()

func _ensure_net() -> void:
	if not get_tree().root.has_node("Net"):
		var net := Node.new()
		net.name = "Net"
		net.set_script(load("res://scripts/net/net.gd"))
		get_tree().root.add_child.call_deferred(net)

func _setup_net() -> void:
	var net := get_tree().root.get_node_or_null("Net")
	if net == null:
		return
	net.connected_to_room.connect(_on_room)
	net.opponent_state.connect(_on_opponent)
	net.event_received.connect(_on_event)

func _on_room(info: Dictionary) -> void:
	if info.get("state", "") != "waiting":
		_start_online()

func _on_opponent(state: String) -> void:
	if state == "match_start":
		_start_online()

func _on_event(e: Dictionary) -> void:
	if e.kind == "start" or e.kind == "restart":
		_start_online()

func _start_online() -> void:
	if not is_inside_tree() or Router.is_busy():
		return
	get_tree().set_meta("match_mode", "online")
	Router.goto("res://scenes/match.tscn")
