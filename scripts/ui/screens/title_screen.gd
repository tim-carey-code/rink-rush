extends UiScreen
## Title: the main menu button stack.

const PLAY := preload("res://scenes/ui/play_screen.tscn")
const ONLINE := preload("res://scenes/ui/online_screen.tscn")
const HOW_TO := preload("res://scenes/ui/how_to_play_screen.tscn")
const SETTINGS := preload("res://scenes/ui/settings_screen.tscn")

func _ready() -> void:
	%Play.pressed.connect(func(): stack.push(PLAY))
	%Online.pressed.connect(func(): stack.push(ONLINE))
	%HowTo.pressed.connect(func(): stack.push(HOW_TO))
	%Settings.pressed.connect(func(): stack.push(SETTINGS))
	%Quit.pressed.connect(func(): get_tree().quit())
	%Version.text = "v" + str(ProjectSettings.get_setting("application/config/version", ""))
	_apply_platform()
	if not CrazySDK.ready_changed.is_connected(_on_sdk):
		CrazySDK.ready_changed.connect(_on_sdk)
	get_viewport().size_changed.connect(_fit_logo)
	_fit_logo()

## Shrink the logo lockup on short windows so the buttons still fit.
func _fit_logo() -> void:
	var h := get_viewport_rect().size.y
	var k := clampf((h - 520.0) / (720.0 - 520.0), 0.0, 1.0)
	var fs := int(lerpf(68.0, 104.0, k))
	for n in [$Content/Column/Logo/Rink, $Content/Column/Logo/Rush]:
		n.add_theme_font_size_override("font_size", fs)
	$Content/Column/Logo.add_theme_constant_override("separation", int(-36.0 * fs / 104.0))
	$Content/Column/Gap.custom_minimum_size.y = lerpf(12.0, 28.0, k)
	$Content.add_theme_constant_override("margin_top", int(lerpf(20.0, 40.0, k)))

func _on_sdk(_ok: bool) -> void:
	_apply_platform()

## Portal rules: no Quit in a browser; no custom online rooms on CrazyGames
## (multiplayer there must go through the SDK, and ws:// fails from https).
func _apply_platform() -> void:
	%Quit.visible = not OS.has_feature("web")
	%Online.visible = not CrazySDK.on_crazygames()

func on_resume() -> void:
	_apply_platform()
