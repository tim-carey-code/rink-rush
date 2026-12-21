class_name PenaltyChip
extends Control
## One penalised skater in the score bug: team-colour chip with the time
## left (m:ss) and a draining bar.

var team := 0
var label := ""        # "YOU" for the local player, else empty
var total := 7.0
var left := 7.0

func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(88, 40)

func set_time(t: float) -> void:
	if absf(t - left) > 0.01:
		left = t
		queue_redraw()

func _draw() -> void:
	var s := size
	var col: Color = Palette.TEAM[team]
	var r := Rect2(Vector2(0, 4), Vector2(s.x, s.y - 8))
	draw_rect(r, Color(Palette.BG_DEEP, 0.88))
	draw_rect(Rect2(r.position, Vector2(4, r.size.y)), col)
	var f := get_theme_font("font", "TeamLabel")
	var t := int(ceil(maxf(left, 0.0)))
	var txt := "%d:%02d" % [t / 60, t % 60]
	var fs := 16
	var tx := r.position.x + 10
	if label != "":
		draw_string(f, Vector2(tx, r.position.y + 16), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Palette.TEXT_DIM)
		draw_string(f, Vector2(tx, r.position.y + 30), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Palette.TEXT)
	else:
		draw_string(f, Vector2(tx, r.position.y + 24), "BOX " + txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Palette.TEXT)
	var frac := clampf(left / maxf(total, 0.01), 0.0, 1.0)
	var bar := Rect2(r.position + Vector2(4, r.size.y - 3), Vector2((r.size.x - 4) * frac, 3))
	draw_rect(bar, Palette.TEAM_LIGHT[team])
