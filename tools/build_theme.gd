extends SceneTree
## Generates assets/ui/theme.tres from the design tokens in scripts/ui/palette.gd.
## Run after changing a token:
##   godot --headless --path . --script res://tools/build_theme.gd
## The .tres is committed so the editor shows the real look.

const OUT := "res://assets/ui/theme.tres"
const P := preload("res://scripts/ui/palette.gd")

var theme := Theme.new()

func _init() -> void:
	var f_body := _font("Barlow-Medium.ttf")
	var f_semi := _font("Barlow-SemiBold.ttf")
	var f_button := _font("Barlow-Bold.ttf", 1.5)
	var f_score := _font("BarlowCondensed-ExtraBold.ttf")
	var f_display := _font("BarlowCondensed-ExtraBoldItalic.ttf", 0.5)
	var f_logo := _font("BarlowCondensed-BlackItalic.ttf", 1.0)
	var f_label := _font("Barlow-Bold.ttf", 2.5)

	theme.default_font = f_body
	theme.default_font_size = 20

	# ---------- labels ----------
	theme.set_color("font_color", "Label", P.TEXT)
	_label("TitleLabel", f_logo, 112, P.TEXT)
	_label("HeadingLabel", f_display, 44, P.TEXT)
	_label("SubheadingLabel", f_label, 16, P.TEXT_DIM)
	_label("BodyLabel", f_body, 20, P.TEXT)
	_label("CaptionLabel", f_semi, 16, P.TEXT_DIM)
	_label("MutedLabel", f_semi, 16, P.TEXT_MUTED)
	_label("ErrorLabel", f_semi, 18, P.DANGER)
	_label("ScoreLabel", f_score, 44, P.TEXT)
	_label("ClockLabel", f_score, 30, P.TEXT)
	_label("TeamLabel", f_label, 17, P.TEXT)
	_label("BannerLabel", f_display, 92, P.TEXT)
	theme.set_color("font_outline_color", "BannerLabel", Color(P.BG_DEEP, 0.9))
	theme.set_constant("outline_size", "BannerLabel", 14)
	_label("CodeLabel", f_score, 72, P.TEXT)
	_label("KeyLabel", f_label, 14, P.BG)

	# ---------- buttons ----------
	for t in ["Button"]:
		theme.set_font("font", t, f_button)
		theme.set_font_size("font_size", t, 22)
		theme.set_constant("h_separation", t, 10)
	_button("Button", P.SURFACE_HI, P.SURFACE_HOVER, P.SURFACE, P.LINE, P.TEXT, true)
	_button("PrimaryButton", P.ICE, Color.WHITE, P.ICE_EDGE.darkened(0.08), Color.TRANSPARENT, P.BG, true)
	_button("SecondaryButton", P.SURFACE_HI, P.SURFACE_HOVER, P.SURFACE, P.LINE, P.TEXT, true)
	_button("GhostButton", Color.TRANSPARENT, Color(P.TEXT, 0.06), Color(P.TEXT, 0.03), Color.TRANSPARENT, P.TEXT_DIM, false)
	theme.set_color("font_hover_color", "GhostButton", P.TEXT)
	theme.set_color("font_focus_color", "GhostButton", P.TEXT)
	_button("DangerButton", Color.TRANSPARENT, Color(P.DANGER, 0.12), Color(P.DANGER, 0.2), P.DANGER, P.DANGER, true)
	theme.set_color("font_hover_color", "DangerButton", Color("ff8080"))
	_button("SegmentButton", P.SURFACE, P.SURFACE_HOVER, P.SURFACE, P.LINE, P.TEXT_DIM, false)
	# a pressed segment reads like a Primary button
	theme.set_stylebox("pressed", "SegmentButton", _box(P.ICE, Color.TRANSPARENT, 0, 6, Vector4(20, 10, 20, 10)))
	theme.set_stylebox("hover_pressed", "SegmentButton", _box(Color.WHITE, Color.TRANSPARENT, 0, 6, Vector4(20, 10, 20, 10)))
	theme.set_color("font_pressed_color", "SegmentButton", P.BG)
	theme.set_color("font_hover_pressed_color", "SegmentButton", P.BG)
	theme.set_font_size("font_size", "SegmentButton", 19)
	_button("TouchButton", Color(P.BG, 0.55), Color(P.BG, 0.65), Color(P.TEXT, 0.25), Color(P.TEXT, 0.5), P.TEXT, false, 40)
	theme.set_font_size("font_size", "TouchButton", 18)
	theme.set_stylebox("focus", "TouchButton", StyleBoxEmpty.new())

	# ---------- panels ----------
	theme.set_stylebox("panel", "PanelContainer", StyleBoxEmpty.new())
	_panel("Card", _box(Color(P.SURFACE, 0.96), P.LINE, 1, 10, Vector4(32, 28, 32, 28)))
	_panel("HudPanel", _box(Color(P.BG, 0.88), Color(P.LINE, 0.7), 1, 6, Vector4(14, 6, 14, 6)))
	_panel("ScoreBug", _box(Color(P.BG, 0.92), Color(P.LINE, 0.8), 1, 6, Vector4(0, 0, 0, 0), 0.2))
	_panel("TeamPanelHome", _box(P.TEAM[0], Color.TRANSPARENT, 0, 4, Vector4(16, 4, 16, 4), 0.2))
	_panel("TeamPanelAway", _box(P.TEAM[1], Color.TRANSPARENT, 0, 4, Vector4(16, 4, 16, 4), 0.2))
	_panel("BannerPlate", _box(Color(P.BG_DEEP, 0.82), Color.TRANSPARENT, 0, 6, Vector4(40, 6, 40, 10), 0.2))
	_panel("NoticePanel", _box(Color(P.BG, 0.92), Color(P.LINE, 0.8), 1, 6, Vector4(18, 8, 18, 8), 0.2))
	_panel("KeyCap", _box(P.TEXT, Color.TRANSPARENT, 0, 4, Vector4(7, 1, 7, 1)))
	_panel("CodeBox", _box(P.BG_DEEP, P.ACCENT, 2, 8, Vector4(32, 8, 32, 8)))

	# ---------- inputs ----------
	var le_normal := _box(P.BG_DEEP, P.LINE, 1, 6, Vector4(14, 10, 14, 10))
	var le_focus := _box(Color.TRANSPARENT, P.ACCENT, 3, 8, Vector4(0, 0, 0, 0))
	le_focus.draw_center = false
	le_focus.expand_margin_left = 3
	le_focus.expand_margin_right = 3
	le_focus.expand_margin_top = 3
	le_focus.expand_margin_bottom = 3
	theme.set_stylebox("normal", "LineEdit", le_normal)
	theme.set_stylebox("focus", "LineEdit", le_focus)
	theme.set_stylebox("read_only", "LineEdit", le_normal)
	theme.set_font("font", "LineEdit", f_semi)
	theme.set_font_size("font_size", "LineEdit", 20)
	theme.set_color("font_color", "LineEdit", P.TEXT)
	theme.set_color("font_placeholder_color", "LineEdit", P.TEXT_MUTED)
	theme.set_color("caret_color", "LineEdit", P.ACCENT)
	theme.set_color("selection_color", "LineEdit", Color(P.ACCENT, 0.35))
	theme.set_type_variation("CodeEdit4", "LineEdit")
	theme.set_font("font", "CodeEdit4", f_score)
	theme.set_font_size("font_size", "CodeEdit4", 40)

	# slider
	var track := _box(P.BG_DEEP, P.LINE, 1, 4, Vector4(0, 4, 0, 4))
	var fill := _box(P.TEXT_DIM, Color.TRANSPARENT, 0, 4, Vector4(0, 4, 0, 4))
	var fill_f := _box(P.TEXT, Color.TRANSPARENT, 0, 4, Vector4(0, 4, 0, 4))
	theme.set_stylebox("slider", "HSlider", track)
	theme.set_stylebox("grabber_area", "HSlider", fill)
	theme.set_stylebox("grabber_area_highlight", "HSlider", fill_f)
	theme.set_icon("grabber", "HSlider", _dot(22, P.TEXT))
	theme.set_icon("grabber_highlight", "HSlider", _dot(26, P.ACCENT))
	var sl_focus := _box(Color.TRANSPARENT, P.ACCENT, 2, 6, Vector4(0, 0, 0, 0))
	sl_focus.draw_center = false
	sl_focus.expand_margin_top = 8
	sl_focus.expand_margin_bottom = 8
	sl_focus.expand_margin_left = 8
	sl_focus.expand_margin_right = 8
	theme.set_stylebox("focus", "HSlider", sl_focus)

	# scroll + separators
	theme.set_stylebox("separator", "HSeparator", _line(P.LINE))
	theme.set_constant("separation", "HSeparator", 16)
	theme.set_stylebox("scroll", "VScrollBar", _box(Color(P.BG_DEEP, 0.5), Color.TRANSPARENT, 0, 4, Vector4(4, 4, 4, 4)))
	theme.set_stylebox("grabber", "VScrollBar", _box(P.LINE, Color.TRANSPARENT, 0, 4, Vector4(4, 4, 4, 4)))
	theme.set_stylebox("grabber_highlight", "VScrollBar", _box(P.TEXT_MUTED, Color.TRANSPARENT, 0, 4, Vector4(4, 4, 4, 4)))
	theme.set_stylebox("grabber_pressed", "VScrollBar", _box(P.TEXT_DIM, Color.TRANSPARENT, 0, 4, Vector4(4, 4, 4, 4)))

	# tooltips
	theme.set_stylebox("panel", "TooltipPanel", _box(P.SURFACE_HI, P.LINE, 1, 6, Vector4(10, 6, 10, 6)))
	theme.set_color("font_color", "TooltipLabel", P.TEXT)

	# containers
	theme.set_constant("separation", "VBoxContainer", 12)
	theme.set_constant("separation", "HBoxContainer", 12)

	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://assets/ui"))
	var err := ResourceSaver.save(theme, OUT)
	print("theme saved: ", OUT, " err=", err)
	quit(0 if err == OK else 1)

func _font(file: String, spacing := 0.0) -> FontVariation:
	var base: FontFile = load("res://assets/fonts/" + file)
	var fv := FontVariation.new()
	fv.base_font = base
	fv.spacing_glyph = int(round(spacing))
	return fv

func _label(variation: String, font: Font, size: int, col: Color) -> void:
	theme.set_type_variation(variation, "Label")
	theme.set_font("font", variation, font)
	theme.set_font_size("font_size", variation, size)
	theme.set_color("font_color", variation, col)

func _panel(variation: String, sb: StyleBox) -> void:
	theme.set_type_variation(variation, "PanelContainer")
	theme.set_stylebox("panel", variation, sb)

func _box(bg: Color, border: Color, bw: int, radius: int, pad: Vector4, skew := 0.0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(bw)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = pad.x
	sb.content_margin_top = pad.y
	sb.content_margin_right = pad.z
	sb.content_margin_bottom = pad.w
	sb.skew = Vector2(skew, 0)
	sb.anti_aliasing = true
	return sb

func _line(col: Color) -> StyleBoxLine:
	var l := StyleBoxLine.new()
	l.color = col
	l.thickness = 1
	return l

func _button(variation: String, normal: Color, hover: Color, pressed: Color, border: Color, font_col: Color, bordered: bool, min_h := 52) -> void:
	if variation != "Button":
		theme.set_type_variation(variation, "Button")
	var pad := Vector4(28, 12, 28, 12)
	var bw := 1 if bordered and border.a > 0.0 else 0
	var n := _box(normal, border, bw, 6, pad)
	var h := _box(hover, border.lightened(0.25) if bw > 0 else border, bw, 6, pad)
	var p := _box(pressed, border, bw, 6, Vector4(pad.x, pad.y + 2, pad.z, pad.w - 2))
	var d := _box(Color(normal, normal.a * 0.4), Color(border, border.a * 0.4), bw, 6, pad)
	theme.set_stylebox("normal", variation, n)
	theme.set_stylebox("hover", variation, h)
	theme.set_stylebox("pressed", variation, p)
	theme.set_stylebox("hover_pressed", variation, p)
	theme.set_stylebox("disabled", variation, d)
	# focus: a gold ring OUTSIDE the button; never mistaken for hover
	var f := _box(Color.TRANSPARENT, P.ACCENT, 3, 9, Vector4(0, 0, 0, 0))
	f.draw_center = false
	f.expand_margin_left = 4
	f.expand_margin_right = 4
	f.expand_margin_top = 4
	f.expand_margin_bottom = 4
	theme.set_stylebox("focus", variation, f)
	theme.set_color("font_color", variation, font_col)
	theme.set_color("font_hover_color", variation, font_col)
	theme.set_color("font_focus_color", variation, font_col)
	theme.set_color("font_pressed_color", variation, font_col)
	theme.set_color("font_hover_pressed_color", variation, font_col)
	theme.set_color("font_disabled_color", variation, Color(font_col, 0.4))
	theme.set_constant("outline_size", variation, 0)
	theme.set_constant("h_separation", variation, 10)
	_min_h[variation] = min_h

var _min_h := {}

func _dot(d: int, col: Color) -> ImageTexture:
	var img := Image.create(d, d, false, Image.FORMAT_RGBA8)
	var r := d / 2.0
	for y in d:
		for x in d:
			var dist := Vector2(x + 0.5 - r, y + 0.5 - r).length()
			var a := clampf(r - dist, 0.0, 1.0)
			var border := dist > r - 2.5
			var c := Color(P.BG_DEEP) if border else col
			c.a = a
			img.set_pixel(x, y, c)
	return ImageTexture.create_from_image(img)
