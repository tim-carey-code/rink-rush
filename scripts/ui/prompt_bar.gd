class_name PromptBar
extends HBoxContainer
## A row of button prompts ("[ENTER] SELECT  [ESC] BACK") that follows the
## last-used device: keyboard/mouse keys or gamepad buttons. Touch hides it.

## Each prompt: [keyboard_key, gamepad_button, label]. Empty key = skip on that device.
var prompts: Array = []
var _device := "kb"   # kb | pad | touch

func _ready() -> void:
	add_theme_constant_override("separation", 22)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rebuild()

func set_prompts(p: Array) -> void:
	prompts = p
	_rebuild()

func _input(event: InputEvent) -> void:
	var d := _device
	if event is InputEventJoypadButton or (event is InputEventJoypadMotion and absf(event.axis_value) > 0.5):
		d = "pad"
	elif event is InputEventKey or event is InputEventMouseButton:
		d = "kb"
	elif event is InputEventScreenTouch:
		d = "touch"
	if d != _device:
		_device = d
		_rebuild()

func _rebuild() -> void:
	for c in get_children():
		c.queue_free()
	visible = _device != "touch" and not prompts.is_empty()
	for p in prompts:
		var key: String = p[0] if _device == "kb" else p[1]
		if key == "":
			continue
		var item := HBoxContainer.new()
		item.add_theme_constant_override("separation", 8)
		var cap := PanelContainer.new()
		cap.theme_type_variation = &"KeyCap"
		var kl := Label.new()
		kl.theme_type_variation = &"KeyLabel"
		kl.text = key
		cap.add_child(kl)
		item.add_child(cap)
		var l := Label.new()
		l.theme_type_variation = &"CaptionLabel"
		l.text = p[2]
		item.add_child(l)
		add_child(item)
