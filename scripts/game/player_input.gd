class_name PlayerInput
extends RefCounted
## Gathers one human's intent from keyboard, gamepad, mouse and touch.
## Returns the sim input dict: {mx,my,ax,ay,sh,ps,ck,sw}
##
## Two context buttons do almost everything (the sim decides what they mean):
##   SHOOT  (Space / J / left click / pad A): with the puck, hold to charge and release to shoot.
##          Without it: body check, or call for a pass when your teammate has the puck.
##   PASS   (E / K / right click / pad B):    with the puck, pass. Without it: switch skater.
## Dedicated keys still work: CHECK (F / L / Shift / pad X), SWITCH (Q / Tab / pad Y).

const MOUSE_AIM_TIMEOUT := 1.5   # seconds after the last mouse move that mouse aim stays on

var mouse_world := Vector2.ZERO  # mouse position in rink coordinates, set by the view
var mouse_seen_t := -100.0       # when the mouse last moved (seconds)
var now := 0.0                   # view clock, seconds
var touch_shoot := false
var touch_pass := false
var touch_check := false
var touch_switch := false
var touch_move := Vector2.ZERO

func mouse_moved(world_pos: Vector2) -> void:
	mouse_world = world_pos
	mouse_seen_t = now

func mouse_aim_active() -> bool:
	return now - mouse_seen_t < MOUSE_AIM_TIMEOUT

## player_pos: where the controlled skater is, so mouse aim can be turned into a direction.
func gather(player_pos: Vector2 = Vector2.ZERO) -> Dictionary:
	var move := Input.get_vector("move_left", "move_right", "move_up", "move_down")
	var aim := Vector2.ZERO
	var shoot := Input.is_action_pressed("shoot")
	var pass_ := Input.is_action_pressed("pass")
	var check := Input.is_action_pressed("check")
	var switch := Input.is_action_pressed("switch")

	for pad in Input.get_connected_joypads():
		var ls := Vector2(Input.get_joy_axis(pad, JOY_AXIS_LEFT_X), Input.get_joy_axis(pad, JOY_AXIS_LEFT_Y))
		if move == Vector2.ZERO and ls.length() > 0.25:
			move = ls.limit_length(1.0)
		var rs := Vector2(Input.get_joy_axis(pad, JOY_AXIS_RIGHT_X), Input.get_joy_axis(pad, JOY_AXIS_RIGHT_Y))
		if rs.length() > 0.4:
			aim = rs.normalized()
		shoot = shoot or Input.is_joy_button_pressed(pad, JOY_BUTTON_A) \
			or Input.get_joy_axis(pad, JOY_AXIS_TRIGGER_RIGHT) > 0.5
		pass_ = pass_ or Input.is_joy_button_pressed(pad, JOY_BUTTON_B)
		check = check or Input.is_joy_button_pressed(pad, JOY_BUTTON_X)
		switch = switch or Input.is_joy_button_pressed(pad, JOY_BUTTON_Y) \
			or Input.is_joy_button_pressed(pad, JOY_BUTTON_LEFT_SHOULDER)

	if move == Vector2.ZERO and touch_move != Vector2.ZERO:
		move = touch_move
	shoot = shoot or touch_shoot
	pass_ = pass_ or touch_pass
	check = check or touch_check
	switch = switch or touch_switch

	# Aim priority: right stick > recently moved mouse > the way you're skating.
	# (Empty aim lets the sim use the skate direction / facing.)
	if aim == Vector2.ZERO and mouse_aim_active():
		var d := mouse_world - player_pos
		if d.length() > 12.0:
			aim = d.normalized()
	if aim == Vector2.ZERO and move.length() > 0.2:
		aim = move.normalized()
	return {
		"mx": move.x, "my": move.y,
		"ax": aim.x, "ay": aim.y,
		"sh": shoot, "ps": pass_, "ck": check, "sw": switch,
	}
