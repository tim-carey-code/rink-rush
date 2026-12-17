class_name PlayerInput
extends RefCounted
## Gathers one human's intent from keyboard, gamepad, mouse and touch.
## Returns the sim input dict: {mx,my,ax,ay,sh,ps,ck,sw}

var mouse_aim := Vector2.ZERO   # world position of mouse, set by the view
var mouse_on := false
var external_aim := Vector2.ZERO  # aim direction set by the view (mouse/touch)
var touch_shoot := false
var touch_pass := false
var touch_check := false
var touch_switch := false
var touch_move := Vector2.ZERO
var use_mouse_aim := false      # becomes true on mouse move
var last_aim := Vector2.ZERO

func gather() -> Dictionary:
	var move := Input.get_vector("move_left", "move_right", "move_up", "move_down")
	if move == Vector2.ZERO and touch_move != Vector2.ZERO:
		move = touch_move
	var aim := Vector2.ZERO
	var shoot := false
	var pass_ := false
	var check := false
	var switch := false

	if Input.get_connected_joypads().size() > 0:
		var ax := Input.get_joy_axis(0, JOY_AXIS_RIGHT_X)
		var ay := Input.get_joy_axis(0, JOY_AXIS_RIGHT_Y)
		if Vector2(ax, ay).length() > 0.4:
			aim = Vector2(ax, ay).normalized()
		shoot = shoot or Input.is_joy_button_pressed(0, JOY_BUTTON_A)
		pass_ = pass_ or Input.is_joy_button_pressed(0, JOY_BUTTON_B)
		check = check or Input.is_joy_button_pressed(0, JOY_BUTTON_X)
		switch = switch or Input.is_joy_button_pressed(0, JOY_BUTTON_Y)

	if shoot:
		shoot = true
	shoot = shoot or Input.is_action_pressed("shoot")
	pass_ = pass_ or Input.is_action_pressed("pass")
	check = check or Input.is_action_pressed("check")
	switch = switch or Input.is_action_just_pressed("switch")

	if mouse_on:
		shoot = shoot or Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)

	# Touch fallback (also serves touchscreens without the buttons)
	if touch_shoot:
		shoot = true
	if touch_pass:
		pass_ = true
	if touch_check:
		check = true
	if touch_switch:
		switch = true

	if aim == Vector2.ZERO:
		aim = external_aim if external_aim != Vector2.ZERO else last_aim
	else:
		last_aim = aim
	return {
		"mx": move.x, "my": move.y,
		"ax": aim.x, "ay": aim.y,
		"sh": shoot, "ps": pass_, "ck": check, "sw": switch,
	}
