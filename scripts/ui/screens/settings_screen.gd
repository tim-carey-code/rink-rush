extends UiScreen
## Settings: audio, display, gameplay, and the server address (Advanced).

func _ready() -> void:
	_slider(%Master, "master_volume")
	_slider(%Effects, "sfx_volume")
	_slider(%Interface, "ui_volume")
	_toggle(%FullOn, %FullOff, "fullscreen")
	_toggle(%ShakeOn, %ShakeOff, "screen_shake")
	%Server.text = Settings.server_url
	%Server.text_submitted.connect(func(_t): _save_server())
	%Server.focus_exited.connect(_save_server)
	%ResetServer.pressed.connect(func():
		%Server.text = Settings.DEFAULT_SERVER
		_save_server())
	%Back.pressed.connect(func(): back_requested.emit())
	%FullscreenRow.visible = not OS.has_feature("web")
	%Advanced.visible = not CrazySDK.on_crazygames()

func on_exit() -> void:
	_save_server()

func _save_server() -> void:
	var url: String = %Server.text.strip_edges()
	if url == "":
		url = Settings.DEFAULT_SERVER
	if url != Settings.server_url:
		Settings.set_value("server_url", url)

func _slider(s: HSlider, key: String) -> void:
	s.min_value = 0
	s.max_value = 100
	s.step = 5
	s.value = roundf(float(Settings.get(key)) * 100.0)
	var lbl: Label = s.get_parent().get_node("Value")
	lbl.text = "%d%%" % int(s.value)
	s.value_changed.connect(func(v):
		lbl.text = "%d%%" % int(v)
		Settings.set_value(key, v / 100.0)
		Sfx.ui("move"))

func _toggle(on_btn: Button, off_btn: Button, key: String) -> void:
	var g := ButtonGroup.new()
	on_btn.button_group = g
	off_btn.button_group = g
	on_btn.button_pressed = bool(Settings.get(key))
	off_btn.button_pressed = not bool(Settings.get(key))
	on_btn.toggled.connect(func(on): if on: Settings.set_value(key, true))
	off_btn.toggled.connect(func(on): if on: Settings.set_value(key, false))
