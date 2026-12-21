extends UiScreen
## In-match pause menu. Local matches freeze; online matches keep running
## on the server, so this is a menu over live play.

signal resume
signal restart
signal quit

const HOW_TO := preload("res://scenes/ui/how_to_play_screen.tscn")
const SETTINGS := preload("res://scenes/ui/settings_screen.tscn")
const CONFIRM := preload("res://scenes/ui/confirm_dialog.tscn")

var online := false

func _ready() -> void:
	dim_below = true
	handles_back = true
	back_requested.connect(func(): resume.emit())
	%Resume.pressed.connect(func(): resume.emit())
	%Restart.pressed.connect(_confirm_restart)
	%HowTo.pressed.connect(func(): stack.push(HOW_TO))
	%Settings.pressed.connect(func(): stack.push(SETTINGS))
	%Quit.pressed.connect(_confirm_quit)

func on_enter(args: Dictionary) -> void:
	online = args.get("online", false)
	%Restart.visible = not online
	%Title.text = "MENU" if online else "PAUSED"
	%Note.visible = online
	%Quit.text = "LEAVE MATCH" if online else "QUIT TO MENU"

func _confirm_restart() -> void:
	var d: UiScreen = stack.push(CONFIRM, {"title": "RESTART MATCH?", "body": "The score goes back to 0–0.", "confirm": "RESTART", "danger": false})
	d.confirmed.connect(func(): restart.emit())

func _confirm_quit() -> void:
	var body := "You leave the room and your match ends." if online else "This match will be lost."
	var d: UiScreen = stack.push(CONFIRM, {"title": "LEAVE MATCH?" if online else "QUIT TO MENU?", "body": body, "confirm": "LEAVE" if online else "QUIT"})
	d.confirmed.connect(func(): quit.emit())
