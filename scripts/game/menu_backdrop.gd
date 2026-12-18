extends Control
## Main menu backdrop: the arena on the left with the RINK RUSH title, a slab
## of center ice on the right with two players squared up for a faceoff, and
## the dasher boards along the bottom where the controls panel sits.

const NAVY := Color("0f1c2e")
const NAVY_DEEP := Color("0a1422")
const ICE := Color("e6eff5")
const ICE_SHADE := Color("cfdde8")
const BLUE := Color("2f7fd6")
const ORANGE := Color("e2622f")
const GOLD := Color("ffd85c")
const RED_LINE := Color("d64550")
const BOARD := Color("0b1726")

const ICE_LEFT := 620.0          # where the ice slab starts
const BOARDS_TOP := 452.0        # dasher boards (controls panel) start here
const DOT := Vector2(950, 236)   # center-ice faceoff dot

const TITLE_FONT := preload("res://assets/fonts/RussoOne-Regular.ttf")
const SHEETS := [preload("res://assets/sprites/team0.png"), preload("res://assets/sprites/team1.png")]
const FRAME_PX := 192.0

var _t := 0.0
var _scratches: Array = []

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var rng := RandomNumberGenerator.new()
	rng.seed = 1989
	for i in 26:
		var r := rng.randf_range(60, 220)
		var c := Vector2(rng.randf_range(ICE_LEFT + 40 + r, 1300), rng.randf_range(10 + r * 0.3, BOARDS_TOP - r - 10))
		_scratches.append([c, r, rng.randf_range(0, TAU), rng.randf_range(0.3, 1.1)])

func _process(delta: float) -> void:
	_t += delta
	queue_redraw()

func _draw() -> void:
	var w := size.x
	var h := size.y
	# Arena: dark navy, a soft wash of light from the scoreboard above the title.
	draw_rect(Rect2(0, 0, w, h), NAVY_DEEP)
	for i in 12:
		var r := 620.0 - i * 44.0
		draw_circle(Vector2(250, -120), r, Color(NAVY, 0.16 + i * 0.03))
	_draw_ice()
	_draw_boards()
	_draw_title()

func _draw_ice() -> void:
	var rect := Rect2(ICE_LEFT, -40, 1400 - ICE_LEFT, BOARDS_TOP + 40)
	var sb := StyleBoxFlat.new()
	sb.bg_color = ICE
	sb.set_corner_radius_all(0)
	sb.corner_radius_top_left = 90
	sb.border_color = BOARD
	sb.set_border_width_all(0)
	sb.border_width_left = 14
	draw_style_box(sb, rect)
	# skate scratches
	for s in _scratches:
		var c: Vector2 = s[0]
		draw_arc(c, s[1], s[2], s[2] + s[3], 18, Color(ICE_SHADE, 0.55), 1.5)
	# center red line and a blue line
	draw_rect(Rect2(DOT.x - 6, -40, 12, BOARDS_TOP + 40), Color(RED_LINE, 0.8))
	draw_rect(Rect2(ICE_LEFT + 90, -40, 12, BOARDS_TOP + 40), Color(BLUE, 0.55))
	# center circle and dot
	draw_arc(DOT, 150.0, 0, TAU, 72, Color(BLUE, 0.7), 5.0)
	draw_circle(DOT, 11.0, RED_LINE)
	# Two skaters squared up for the draw.
	_draw_skater(0, DOT + Vector2(-70, 0), 0.0)
	_draw_skater(1, DOT + Vector2(70, 0), PI)
	# The ref is about to drop the puck: a closing gold ring and a lifted puck.
	# Loops every few seconds: the ring closes, the puck falls onto the dot.
	var k := clampf(fposmod(_t, 3.0) / 2.4, 0.0, 1.0)
	if k < 1.0:
		draw_arc(DOT, 20.0 + 60.0 * (1.0 - k), 0, TAU, 40, Color(GOLD, 0.25 + 0.6 * k), 5.0)
	var lift := 30.0 * (1.0 - k * k)
	draw_circle(DOT + Vector2(3, 3), 9.0 + 3.0 * k, Color(0, 0, 0, 0.22))
	draw_circle(DOT + Vector2(0, -lift), 12.0, Color("111111"))
	draw_circle(DOT + Vector2(-3, -lift - 4), 4.0, Color(1, 1, 1, 0.8))

func _draw_skater(team: int, pos: Vector2, angle: float) -> void:
	var tex := AtlasTexture.new()
	tex.atlas = SHEETS[team]
	tex.region = Rect2(0, 0, FRAME_PX, FRAME_PX)   # glide pose: stick out front, on the dot
	var sc := 0.95
	draw_set_transform(pos, angle, Vector2(sc, sc))
	draw_texture(tex, Vector2(-FRAME_PX / 2.0, -FRAME_PX / 2.0))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

func _draw_boards() -> void:
	# Dasher boards: yellow kick plate along the ice, dark board below it.
	draw_rect(Rect2(ICE_LEFT - 30, BOARDS_TOP, 1400, size.y - BOARDS_TOP), BOARD)
	draw_rect(Rect2(ICE_LEFT - 30, BOARDS_TOP, 1400, 6), GOLD)
	draw_rect(Rect2(ICE_LEFT - 30, BOARDS_TOP + 6, 1400, 2), Color(0, 0, 0, 0.4))

func _draw_title() -> void:
	# Two words, one per team colour, leaning forward like a slapshot.
	var words := [["RINK", BLUE, 168.0], ["RUSH", ORANGE, 292.0]]
	for wd in words:
		var base := Vector2(70, wd[2])
		draw_set_transform_matrix(Transform2D(0.0, Vector2.ONE, -0.21, base))
		var fs := 132
		draw_string(TITLE_FONT, Vector2(10, 10), wd[0], HORIZONTAL_ALIGNMENT_LEFT, -1, fs, wd[1])
		draw_string_outline(TITLE_FONT, Vector2(10, 10), wd[0], HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 10, wd[1])
		draw_string_outline(TITLE_FONT, Vector2.ZERO, wd[0], HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 10, NAVY_DEEP)
		draw_string(TITLE_FONT, Vector2.ZERO, wd[0], HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)
	draw_set_transform_matrix(Transform2D.IDENTITY)
