extends UiScreen
## Play vs bots. The Rookie/Pro picker is hidden while SimAI.ROOKIE_SKILL is 1.0
## (see the rookie balance section in docs/RUNBOOK.md).

const BLURB := {
	true: "Slower bots that give you time to learn passing, shooting and checking.",
	false: "Full-speed bots that pressure the puck and punish loose passes.",
}

func _ready() -> void:
	var group := ButtonGroup.new()
	%Rookie.button_group = group
	%Pro.button_group = group
	%Rookie.button_pressed = Settings.rookie
	%Pro.button_pressed = not Settings.rookie
	%Rookie.toggled.connect(func(on): if on: _set_rookie(true))
	%Pro.toggled.connect(func(on): if on: _set_rookie(false))
	%Start.pressed.connect(_start)
	%Back.pressed.connect(func(): back_requested.emit())
	_refresh()

func _set_rookie(on: bool) -> void:
	Settings.set_value("rookie", on)
	_refresh()

func _refresh() -> void:
	%Blurb.text = BLURB[Settings.rookie]

func _start() -> void:
	get_tree().set_meta("match_mode", "local")
	get_tree().set_meta("rookie", Settings.rookie)
	Router.goto("res://scenes/match.tscn")
