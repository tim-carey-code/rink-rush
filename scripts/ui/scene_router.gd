extends CanvasLayer
## Autoload "Router": scene changes with a fade through the arena colour, plus
## a "rotate your device" overlay for phones held upright.

var _fade: ColorRect
var _rotate: Control
var _busy := false

func _ready() -> void:
	layer = 100
	process_mode = Node.PROCESS_MODE_ALWAYS
	_fade = ColorRect.new()
	_fade.color = Palette.BG_DEEP
	_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fade.modulate.a = 0.0
	add_child(_fade)
	_rotate = _build_rotate_overlay()
	add_child(_rotate)
	get_viewport().size_changed.connect(_check_orientation)
	_check_orientation()

## Fades out, swaps the scene, fades back in.
func goto(path: String) -> void:
	if _busy:
		return
	_busy = true
	_fade.mouse_filter = Control.MOUSE_FILTER_STOP
	var tw := create_tween()
	tw.tween_property(_fade, "modulate:a", 1.0, Palette.T_SCENE * 0.5)
	await tw.finished
	get_tree().paused = false
	get_tree().change_scene_to_file(path)
	await get_tree().process_frame
	await get_tree().process_frame
	var tw2 := create_tween()
	tw2.tween_property(_fade, "modulate:a", 0.0, Palette.T_SCENE * 0.5)
	await tw2.finished
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_busy = false

func is_busy() -> bool:
	return _busy

func _check_orientation() -> void:
	var s := get_viewport().get_visible_rect().size
	_rotate.visible = s.y > s.x * 1.05 and CrazySDK.wants_touch_controls()

func _build_rotate_overlay() -> Control:
	var root := ColorRect.new()
	root.color = Palette.BG_DEEP
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.visible = false
	var c := CenterContainer.new()
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(c)
	var vb := VBoxContainer.new()
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 16)
	c.add_child(vb)
	var icon := Label.new()
	icon.text = "⟳"
	icon.theme_type_variation = &"TitleLabel"
	icon.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(icon)
	var t := Label.new()
	t.text = "ROTATE YOUR DEVICE"
	t.theme_type_variation = &"HeadingLabel"
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(t)
	var s := Label.new()
	s.text = "Rink Rush plays in landscape."
	s.theme_type_variation = &"CaptionLabel"
	s.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(s)
	return root
