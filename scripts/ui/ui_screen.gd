class_name UiScreen
extends Control
## One screen or overlay managed by a ScreenStack (menus, pause, results,
## dialogs). Subclasses set `default_focus` and override the hooks.

## Emitted by Back / Esc / pad B. The stack pops the screen unless
## `handles_back` is true, in which case the screen decides.
signal back_requested

@export var default_focus: NodePath
## Darken whatever is under this screen (overlays and dialogs).
@export var dim_below := false
## Small dialog: keep the screen underneath visible (confirm boxes).
@export var keep_below_visible := false
## Screen handles Back itself (e.g. Pause resumes the game).
@export var handles_back := false

var stack: ScreenStack

## Called after the screen is added. `args` comes from ScreenStack.push().
func on_enter(_args: Dictionary) -> void:
	pass

## Called before the screen is removed.
func on_exit() -> void:
	pass

## Called when a screen above this one is popped.
func on_resume() -> void:
	pass

func focus_default() -> void:
	var n := get_node_or_null(default_focus) as Control
	if n != null and n.is_visible_in_tree() and n.focus_mode != Control.FOCUS_NONE:
		n.grab_focus()
		return
	# fall back to the first focusable control
	var first := _first_focusable(self)
	if first != null:
		first.grab_focus()

func _first_focusable(n: Node) -> Control:
	for c in n.get_children():
		if c is Control and c.is_visible_in_tree():
			if c.focus_mode == Control.FOCUS_ALL and not (c is BaseButton and c.disabled):
				return c
			var f := _first_focusable(c)
			if f != null:
				return f
	return null
