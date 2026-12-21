extends Control
## Menu background: a real bots-vs-bots match (match_view in attract mode)
## rendered into a SubViewport on the right of the screen, dimmed, with a
## fade on the left so the menu column reads cleanly.
##
## The match stops stepping while a full-cover screen (one that dims what is
## below it, e.g. Settings) is on top, and while the window is unfocused.

const MATCH := preload("res://scenes/match.tscn")
const RINK_FROM := 0.36          # the rink is fitted into x in [RINK_FROM, 1] of the width
const ZOOM := 1.12               # a little past "whole rink visible" so the ice fills the space
const TINT := Color(0.40, 0.45, 0.56)
const HALF_RES_ON_WEB := false   # render the backdrop at half resolution on the web build

var view: SubViewport
var container: SubViewportContainer
var match_view: Node2D
var _shade: Control
var _focused := true
var _covered := false

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	container = SubViewportContainer.new()
	container.name = "Live"
	container.stretch = true
	if HALF_RES_ON_WEB and OS.has_feature("web"):
		container.stretch_shrink = 2
	container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	container.set_anchors_preset(Control.PRESET_FULL_RECT)
	container.modulate = TINT
	add_child(container)
	view = SubViewport.new()
	view.name = "View"
	view.disable_3d = true
	view.gui_disable_input = true
	view.audio_listener_enable_2d = false
	view.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	container.add_child(view)
	match_view = MATCH.instantiate()
	match_view.attract = true
	match_view.rotation = -0.05
	view.add_child(match_view)
	_shade = Control.new()
	_shade.name = "Shade"
	_shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	_shade.draw.connect(_draw_shade)
	add_child(_shade)
	resized.connect(_fit)
	_fit.call_deferred()
	var stack := get_parent().get_node_or_null("Screens")
	if stack != null:
		stack.screen_changed.connect(_on_screen_changed)

func _fit() -> void:
	if match_view == null or not match_view.is_inside_tree():
		return
	var s := Vector2(view.size)
	match_view.fit_rect = Rect2(s.x * RINK_FROM, 0.0, s.x * (1.0 - RINK_FROM), s.y)
	match_view.fit_zoom = ZOOM
	match_view._layout()
	_shade.queue_redraw()

func _on_screen_changed(top: Control) -> void:
	_covered = top != null and top.get("dim_below") == true
	_update_running()

func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT:
			_focused = false
			_update_running()
		NOTIFICATION_APPLICATION_FOCUS_IN, NOTIFICATION_WM_WINDOW_FOCUS_IN:
			_focused = true
			_update_running()

func is_running() -> bool:
	return match_view != null and not match_view.attract_paused

func _update_running() -> void:
	if match_view == null:
		return
	var run := _focused and not _covered
	match_view.attract_paused = not run
	# keep the last frame on screen but stop re-rendering it
	view.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE if run else SubViewport.UPDATE_DISABLED
	match_view.process_mode = Node.PROCESS_MODE_INHERIT if run else Node.PROCESS_MODE_DISABLED

## Left fade (menu column), top and bottom vignette. Smooth gradients, no banding.
var _fade_tex: GradientTexture2D
var _vig_tex: GradientTexture2D

func _gradient(points: PackedFloat32Array, alphas: PackedFloat32Array, vertical: bool) -> GradientTexture2D:
	var g := Gradient.new()
	var cols := PackedColorArray()
	for a in alphas:
		cols.append(Color(Palette.BG_DEEP, a))
	g.offsets = points
	g.colors = cols
	var t := GradientTexture2D.new()
	t.gradient = g
	t.width = 1 if vertical else 256
	t.height = 256 if vertical else 1
	t.fill_from = Vector2.ZERO
	t.fill_to = Vector2(0, 1) if vertical else Vector2(1, 0)
	return t

func _draw_shade() -> void:
	if _fade_tex == null:
		_fade_tex = _gradient(PackedFloat32Array([0.0, 0.45, 0.75, 1.0]),
			PackedFloat32Array([0.98, 0.9, 0.45, 0.0]), false)
		_vig_tex = _gradient(PackedFloat32Array([0.0, 0.2, 0.8, 1.0]),
			PackedFloat32Array([0.6, 0.0, 0.0, 0.6]), true)
	var s := _shade.size
	_shade.draw_texture_rect(_vig_tex, Rect2(Vector2.ZERO, s), false)
	_shade.draw_texture_rect(_fade_tex, Rect2(0, 0, s.x * 0.66, s.y), false)
