extends Control
## Main menu: bot match, online rooms, join by code, and the controls panel.
## The theme and the controls panel are built here; the arena art is in
## menu_backdrop.gd.

const TITLE_FONT := preload("res://assets/fonts/RussoOne-Regular.ttf")
const BODY_FONT := preload("res://assets/fonts/BarlowCondensed-SemiBold.ttf")
const NAVY_DEEP := Color("0a1422")
const ICE := Color("e6eff5")
const GOLD := Color("ffd85c")
const MUTED := Color("9fb3c8")

@onready var status: Label = %Status

func _ready() -> void:
	theme = _make_theme()
	_build_controls()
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
	%Tagline.text = "Two-on-two arcade hockey against the bots." if not rooms \
		else "Two-on-two arcade hockey. Play the bots or a friend."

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
	_set_status("Connecting...")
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
	_set_status("Connecting...")
	var net := get_tree().root.get_node("Net")
	net.join(%ServerEdit.text.strip_edges())
	await get_tree().create_timer(0.6).timeout
	net.c2s_hello.rpc_id(1, "Guest", %CodeEdit.text.strip_edges().to_upper())
	await get_tree().create_timer(0.6).timeout
	if net.my_slot < 0:
		net.c2s_hello.rpc_id(1, "Guest", %CodeEdit.text.strip_edges().to_upper())

## Sets the status line. Only errors/room codes pass a colour; any other
## message drops a previous override so it can't stay red after a failure.
func _set_status(txt: String, col := Color(0, 0, 0, 0)) -> void:
	status.text = txt
	if col.a > 0.0:
		status.add_theme_color_override("font_color", col)
	else:
		status.remove_theme_color_override("font_color")

func _on_room(info: Dictionary) -> void:
	if info.state == "waiting":
		_set_status("ROOM CODE: %s  —  share it with your friend!" % info.code, GOLD)
	else:
		_set_status("Opponent found! Starting...")
		get_tree().set_meta("match_mode", "online")
		get_tree().change_scene_to_file.call_deferred("res://scenes/match.tscn")

func _on_fail(msg: String) -> void:
	_set_status("FAILED: %s" % msg, Color("ff7c5c"))

func _on_opponent(state: String) -> void:
	match state:
		"match_start":
			get_tree().set_meta("match_mode", "online")
			get_tree().change_scene_to_file("res://scenes/match.tscn")
		"opponent_left":
			_set_status("Opponent left. Room still open: waiting for a new player...")
			get_tree().set_meta("match_mode", "online")

func _on_event(e: Dictionary) -> void:
	if e.kind == "start" or e.kind == "restart":
		if get_tree().current_scene != null and get_tree().current_scene.name != "Match":
			get_tree().set_meta("match_mode", "online")
			get_tree().change_scene_to_file("res://scenes/match.tscn")

# ---------------- look ----------------

func _box(bg: Color, border := Color.TRANSPARENT, bw := 0, radius := 6) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(bw)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = 18
	sb.content_margin_right = 18
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	return sb

func _make_theme() -> Theme:
	var t := Theme.new()
	t.default_font = BODY_FONT
	t.default_font_size = 22
	# Secondary buttons: outlined, light on the dark arena.
	t.set_font("font", "Button", TITLE_FONT)
	t.set_font_size("font_size", "Button", 20)
	t.set_color("font_color", "Button", ICE)
	t.set_color("font_hover_color", "Button", Color.WHITE)
	t.set_color("font_focus_color", "Button", Color.WHITE)
	t.set_color("font_pressed_color", "Button", NAVY_DEEP)
	t.set_stylebox("normal", "Button", _box(Color(1, 1, 1, 0.04), Color(ICE, 0.45), 2))
	t.set_stylebox("hover", "Button", _box(Color(1, 1, 1, 0.12), ICE, 2))
	t.set_stylebox("pressed", "Button", _box(ICE, ICE, 2))
	var focus := _box(Color.TRANSPARENT, GOLD, 3, 8)
	focus.expand_margin_left = 4; focus.expand_margin_right = 4
	focus.expand_margin_top = 4; focus.expand_margin_bottom = 4
	t.set_stylebox("focus", "Button", focus)
	# The main call to action: goal-light gold.
	t.add_type("PrimaryButton")
	t.set_type_variation("PrimaryButton", "Button")
	t.set_font_size("font_size", "PrimaryButton", 34)
	t.set_color("font_color", "PrimaryButton", NAVY_DEEP)
	t.set_color("font_hover_color", "PrimaryButton", NAVY_DEEP)
	t.set_color("font_focus_color", "PrimaryButton", NAVY_DEEP)
	t.set_color("font_pressed_color", "PrimaryButton", NAVY_DEEP)
	var gold_shadow := _box(GOLD)
	gold_shadow.shadow_color = Color(GOLD, 0.25)
	gold_shadow.shadow_size = 14
	t.set_stylebox("normal", "PrimaryButton", gold_shadow)
	t.set_stylebox("hover", "PrimaryButton", _box(GOLD.lightened(0.25)))
	t.set_stylebox("pressed", "PrimaryButton", _box(GOLD.darkened(0.15)))
	t.add_type("QuietButton")
	t.set_type_variation("QuietButton", "Button")
	t.set_font_size("font_size", "QuietButton", 16)
	t.set_color("font_color", "QuietButton", MUTED)
	t.set_stylebox("normal", "QuietButton", _box(Color.TRANSPARENT))
	t.set_stylebox("hover", "QuietButton", _box(Color(1, 1, 1, 0.08)))
	# Rookie toggle: a plain row with a switch, not a button box.
	var flat := _box(Color.TRANSPARENT)
	flat.content_margin_left = 2
	t.set_font("font", "CheckButton", BODY_FONT)
	t.set_font_size("font_size", "CheckButton", 22)
	t.set_color("font_color", "CheckButton", MUTED)
	t.set_color("font_hover_color", "CheckButton", ICE)
	t.set_color("font_pressed_color", "CheckButton", ICE)
	t.set_color("font_hover_pressed_color", "CheckButton", Color.WHITE)
	t.set_color("font_focus_color", "CheckButton", ICE)
	for st in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		t.set_stylebox(st, "CheckButton", flat)
	# Switch turns goal-light gold when on.
	t.set_icon("checked", "CheckButton", _switch_icon(true))
	t.set_icon("unchecked", "CheckButton", _switch_icon(false))
	t.set_stylebox("focus", "CheckButton", _box(Color.TRANSPARENT, GOLD, 2, 6))
	# Text fields
	t.set_font("font", "LineEdit", TITLE_FONT)
	t.set_font_size("font_size", "LineEdit", 20)
	t.set_color("font_color", "LineEdit", Color.WHITE)
	t.set_color("font_placeholder_color", "LineEdit", Color(MUTED, 0.8))
	t.set_color("caret_color", "LineEdit", GOLD)
	t.set_stylebox("normal", "LineEdit", _box(Color(0, 0, 0, 0.35), Color(ICE, 0.25), 2))
	t.set_stylebox("focus", "LineEdit", _box(Color.TRANSPARENT, GOLD, 3))
	t.add_type("SmallEdit")
	t.set_type_variation("SmallEdit", "LineEdit")
	t.set_font("font", "SmallEdit", BODY_FONT)
	t.set_font_size("font_size", "SmallEdit", 18)
	# Labels
	t.set_color("font_color", "Label", ICE)
	t.add_type("Tagline")
	t.set_type_variation("Tagline", "Label")
	t.set_font_size("font_size", "Tagline", 24)
	t.set_color("font_color", "Tagline", MUTED)
	t.add_type("PanelTitle")
	t.set_type_variation("PanelTitle", "Label")
	t.set_font("font", "PanelTitle", TITLE_FONT)
	t.set_font_size("font_size", "PanelTitle", 20)
	t.set_color("font_color", "PanelTitle", GOLD)
	t.add_type("Note")
	t.set_type_variation("Note", "Label")
	t.set_font_size("font_size", "Note", 17)
	t.set_color("font_color", "Note", MUTED)
	t.add_type("Key")
	t.set_type_variation("Key", "Label")
	t.set_font("font", "Key", TITLE_FONT)
	t.set_font_size("font_size", "Key", 15)
	t.set_color("font_color", "Key", NAVY_DEEP)
	return t

## A 48x26 toggle switch drawn from signed distances (anti-aliased edges).
func _switch_icon(on: bool) -> ImageTexture:
	var w := 48
	var h := 26
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var track := GOLD if on else Color(MUTED, 0.35)
	var knob_c := Vector2(w - h * 0.5, h * 0.5) if on else Vector2(h * 0.5, h * 0.5)
	for y in h:
		for x in w:
			var p := Vector2(x + 0.5, y + 0.5)
			# capsule distance
			var cx := clampf(p.x, h * 0.5, w - h * 0.5)
			var d_track := p.distance_to(Vector2(cx, h * 0.5)) - h * 0.5
			var d_knob := p.distance_to(knob_c) - (h * 0.5 - 3.0)
			var c := Color(0, 0, 0, 0)
			var a_t := clampf(0.5 - d_track, 0.0, 1.0)
			if a_t > 0.0:
				c = Color(track, track.a * a_t)
			var a_k := clampf(0.5 - d_knob, 0.0, 1.0)
			if a_k > 0.0:
				var kc := NAVY_DEEP if on else ICE
				c = c.blend(Color(kc, a_k))
			img.set_pixel(x, y, c)
	return ImageTexture.create_from_image(img)

# ---------------- controls panel ----------------

## Shown on the boards under the ice, before anyone plays, so the in-game HUD
## doesn't have to teach the buttons. Touch devices get the on-screen buttons.
func _build_controls() -> void:
	var box: VBoxContainer = %Controls
	var title := Label.new()
	title.theme_type_variation = "PanelTitle"
	title.text = "How to play"

	box.add_child(title)
	var touch := CrazySDK.wants_touch_controls()
	var rows: Array
	if touch:
		rows = [
			[["Drag left"], "Skate"],
			[["CHECK"], "Check the puck carrier"],
			[["SHOOT"], "Shoot (hold to charge)"],
			[["SWITCH"], "Switch skater"],
			[["PASS"], "Pass"],
			[["SHOOT"], "Win the faceoff"],
		]
	else:
		# The grid fills left to right: left column is attack, right is defence.
		rows = [
			[["W", "A", "S", "D"], "Skate (or arrows)"],
			[["Space"], "Check the puck carrier"],
			[["Space"], "Shoot (hold to charge)"],
			[["E"], "Switch skater"],
			[["E"], "Pass"],
			[["Space"], "Win the faceoff"],
			[["Mouse"], "Aim shots and passes"],
			[["M"], "Menu"],
		]
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 26)
	grid.add_theme_constant_override("v_separation", 2)
	box.add_child(grid)
	for r in rows:
		grid.add_child(_control_row(r[0], r[1]))
	var note := Label.new()
	note.theme_type_variation = "Note"
	var faceoff := "Faceoff: tap %s the moment the puck hits the ice. Too early and you lose it." % ("SHOOT" if touch else "Space")
	note.text = faceoff + "\nOnly check the player with the puck. Hitting anyone else is a penalty."
	if not touch:
		note.text += "\nGamepad: stick skates, A shoots or checks, B passes or switches."
	box.add_child(note)

func _control_row(keys: Array, what: String) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	row.custom_minimum_size = Vector2(290, 29)
	var caps := HBoxContainer.new()
	caps.add_theme_constant_override("separation", 3)
	caps.custom_minimum_size = Vector2(104, 0)
	caps.alignment = BoxContainer.ALIGNMENT_END
	for k in keys:
		caps.add_child(_keycap(k))
	row.add_child(caps)
	var l := Label.new()
	l.text = what
	l.add_theme_font_size_override("font_size", 21)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(l)
	return row

func _keycap(txt: String) -> Control:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = ICE
	sb.set_corner_radius_all(5)
	sb.border_color = Color("8fa4b8")
	sb.border_width_bottom = 3
	sb.content_margin_left = 7
	sb.content_margin_right = 7
	sb.content_margin_top = 1
	sb.content_margin_bottom = 1
	p.add_theme_stylebox_override("panel", sb)
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var l := Label.new()
	l.theme_type_variation = "Key"
	l.text = txt
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.custom_minimum_size = Vector2(14, 0)
	p.add_child(l)
	return p
