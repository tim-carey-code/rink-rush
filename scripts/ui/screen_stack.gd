class_name ScreenStack
extends Control
## Holds UI screens as a stack. Only the top screen takes input and focus;
## popping restores focus to where it was. Push/pop animate (fade + slide).
## Back (ui_cancel: Esc, pad B) always goes to the top screen.

signal emptied
signal screen_changed(top: UiScreen)

var _stack: Array[UiScreen] = []
var _focus_memory: Array[Control] = []
var _dims: Dictionary = {}       # screen -> its dim ColorRect

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func top() -> UiScreen:
	return null if _stack.is_empty() else _stack.back()

func size_() -> int:
	return _stack.size()

func has_screen() -> bool:
	return not _stack.is_empty()

## Push a screen (PackedScene, path, or an instanced UiScreen).
func push(what: Variant, args: Dictionary = {}) -> UiScreen:
	var s: UiScreen = _instance(what)
	var prev := top()
	var fo := get_viewport().gui_get_focus_owner()
	_focus_memory.append(fo)
	if prev != null:
		_set_interactive(prev, false)
		if not s.keep_below_visible:
			_set_shown(prev, false)
	if s.dim_below:
		var dim := ColorRect.new()
		dim.color = Color(Palette.BG_DEEP, 0.72)
		dim.set_anchors_preset(Control.PRESET_FULL_RECT)
		dim.mouse_filter = Control.MOUSE_FILTER_STOP
		add_child(dim)
		_dims[s] = dim
		dim.modulate.a = 0.0
		create_tween().tween_property(dim, "modulate:a", 1.0, Palette.T_SCREEN)
	s.stack = self
	s.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(s)
	_stack.append(s)
	_wire_sounds(s)
	s.back_requested.connect(_on_back.bind(s))
	s.on_enter(args)
	_animate_in(s)
	s.focus_default.call_deferred()
	screen_changed.emit(s)
	return s

## Replace the top screen.
func replace(what: Variant, args: Dictionary = {}) -> UiScreen:
	if not _stack.is_empty():
		_remove_top(false)
	return push(what, args)

## Pop the top screen and restore focus beneath it.
func pop() -> void:
	if _stack.is_empty():
		return
	_remove_top(true)
	var t := top()
	if t != null:
		_set_shown(t, true)
		_set_interactive(t, true)
		t.on_resume()
	screen_changed.emit(t)
	if _stack.is_empty():
		emptied.emit()

## Pop everything.
func clear() -> void:
	var had := not _stack.is_empty()
	while not _stack.is_empty():
		_remove_top(false)
	screen_changed.emit(null)
	if had:
		emptied.emit()

## Pop until `screen` is on top.
func pop_to(screen: UiScreen) -> void:
	while not _stack.is_empty() and top() != screen:
		pop()

func _remove_top(restore_focus: bool) -> void:
	var s: UiScreen = _stack.pop_back()
	var fo: Control = _focus_memory.pop_back()
	s.on_exit()
	if _dims.has(s):
		var dim: ColorRect = _dims[s]
		_dims.erase(s)
		var tw := dim.create_tween()
		tw.tween_property(dim, "modulate:a", 0.0, Palette.T_SCREEN * 0.7)
		tw.tween_callback(dim.queue_free)
	_set_interactive(s, false)
	# Bound to the stack, not the screen: the screen is now process-disabled,
	# and a tween owned by it would never run (or free it).
	var tw2 := create_tween()
	tw2.tween_property(s, "modulate:a", 0.0, Palette.T_SCREEN * 0.7)
	tw2.tween_callback(s.queue_free)
	if restore_focus:
		_restore_focus.call_deferred(fo)

func _restore_focus(fo: Control) -> void:
	var t := top()
	if t == null:
		return
	if is_instance_valid(fo) and fo.is_visible_in_tree() and t.is_ancestor_of(fo) and fo.focus_mode != Control.FOCUS_NONE:
		fo.grab_focus()
	else:
		t.focus_default()

func _unhandled_input(event: InputEvent) -> void:
	var t := top()
	if t == null or not is_visible_in_tree():
		return
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		Sfx.ui("back")
		t.back_requested.emit()

func _on_back(s: UiScreen) -> void:
	if s != top() or s.handles_back:
		return
	pop()

func _set_shown(s: UiScreen, on: bool) -> void:
	s.visible = on
	if _dims.has(s):
		_dims[s].visible = on

func _instance(what: Variant) -> UiScreen:
	if what is UiScreen:
		return what
	var ps: PackedScene = what if what is PackedScene else load(str(what))
	return ps.instantiate()

func _set_interactive(s: Control, on: bool) -> void:
	s.process_mode = Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_DISABLED
	s.mouse_filter = Control.MOUSE_FILTER_STOP if on else Control.MOUSE_FILTER_IGNORE
	_set_focus_enabled(s, on)

func _set_focus_enabled(n: Node, on: bool) -> void:
	for c in n.get_children():
		if c is Control:
			if not on and c.focus_mode != Control.FOCUS_NONE:
				c.set_meta("_fm", c.focus_mode)
				c.focus_mode = Control.FOCUS_NONE
			elif on and c.has_meta("_fm"):
				c.focus_mode = c.get_meta("_fm")
				c.remove_meta("_fm")
		_set_focus_enabled(c, on)

func _animate_in(s: Control) -> void:
	s.modulate.a = 0.0
	var content := s.get_node_or_null("Content") as Control
	var tw := s.create_tween().set_parallel(true)
	tw.tween_property(s, "modulate:a", 1.0, Palette.T_SCREEN)
	if content != null:
		var y := content.position.y
		content.position.y = y + 24.0
		tw.tween_property(content, "position:y", y, Palette.T_SCREEN) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

## Every button in a screen gets focus/confirm sounds, and hover = focus so
## mouse and keyboard never show two highlighted buttons.
func _wire_sounds(n: Node) -> void:
	for c in n.get_children():
		if c is BaseButton:
			var b: BaseButton = c
			b.focus_entered.connect(func(): Sfx.ui("move"))
			b.pressed.connect(func(): Sfx.ui("select"))
			b.mouse_entered.connect(func():
				if b.focus_mode != Control.FOCUS_NONE and not b.disabled and b.is_visible_in_tree():
					b.grab_focus())
		_wire_sounds(c)
