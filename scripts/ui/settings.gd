extends Node
## Autoload "Settings": player options, saved to user://settings.cfg.
## Screens read and write these; `changed` lets live views react.

signal changed(key: String)

const PATH := "user://settings.cfg"
const DEFAULT_SERVER := "ws://127.0.0.1:8787"

var master_volume := 0.8      # 0..1
var sfx_volume := 1.0         # 0..1
var ui_volume := 0.7          # 0..1
var fullscreen := false
var screen_shake := true
var rookie := true            # Rookie (easier) vs Pro bots
var server_url := DEFAULT_SERVER

func _ready() -> void:
	for bus_name in ["SFX", "UI"]:
		if AudioServer.get_bus_index(bus_name) < 0:
			AudioServer.add_bus()
			var idx := AudioServer.bus_count - 1
			AudioServer.set_bus_name(idx, bus_name)
			AudioServer.set_bus_send(idx, "Master")
	load_settings()
	apply()

func load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(PATH) != OK:
		return
	master_volume = cfg.get_value("audio", "master", master_volume)
	sfx_volume = cfg.get_value("audio", "sfx", sfx_volume)
	ui_volume = cfg.get_value("audio", "ui", ui_volume)
	fullscreen = cfg.get_value("video", "fullscreen", fullscreen)
	screen_shake = cfg.get_value("video", "screen_shake", screen_shake)
	rookie = cfg.get_value("game", "rookie", rookie)
	server_url = cfg.get_value("net", "server", server_url)

func save() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("audio", "master", master_volume)
	cfg.set_value("audio", "sfx", sfx_volume)
	cfg.set_value("audio", "ui", ui_volume)
	cfg.set_value("video", "fullscreen", fullscreen)
	cfg.set_value("video", "screen_shake", screen_shake)
	cfg.set_value("game", "rookie", rookie)
	cfg.set_value("net", "server", server_url)
	cfg.save(PATH)

## Sets one option, applies it, saves, and notifies listeners.
func set_value(key: String, value: Variant) -> void:
	set(key, value)
	# Only touch the window when asked to, so a volume change cannot drop a
	# player out of fullscreen they entered through the OS.
	apply(key == "fullscreen")
	save()
	changed.emit(key)

func apply(window := true) -> void:
	_set_bus("Master", master_volume)
	_set_bus("SFX", sfx_volume)
	_set_bus("UI", ui_volume)
	if window and DisplayServer.get_name() != "headless" and not OS.has_feature("web"):
		var want := DisplayServer.WINDOW_MODE_FULLSCREEN if fullscreen else DisplayServer.WINDOW_MODE_WINDOWED
		if DisplayServer.window_get_mode() != want and not (not fullscreen and DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_MAXIMIZED):
			DisplayServer.window_set_mode(want)

func _set_bus(bus_name: String, v: float) -> void:
	var idx := AudioServer.get_bus_index(bus_name)
	if idx < 0:
		return
	AudioServer.set_bus_mute(idx, v <= 0.001)
	AudioServer.set_bus_volume_db(idx, linear_to_db(maxf(v, 0.001)))
