class_name MatchHud
extends Control
## In-match HUD: score bug, power-play strip, banners, notices, hint bar and
## touch buttons. Driven by the match view: setters only touch nodes when a
## value actually changes, and score changes animate.

signal touch_action(action: String, down: bool)
signal pause_pressed

## Screen space the HUD bars use (px at the 720p base). The rink is fitted
## between them so the bars never cover the ice.
const TOP_RESERVED := 104.0

## Banner priorities: a lower one never replaces a higher one still on screen.
const PRI_WHISTLE := 0     # dropped if anything else is up
const PRI_PLAY := 1        # GO!, FACEOFF
const PRI_PENALTY := 2     # PENALTY, PERIOD, OVERTIME (queued behind GOAL)
const PRI_GOAL := 3
const PRI_STATUS := 4      # persistent online status plate
const MIN_SHOW := 0.6      # a banner stays at least this long before an equal one replaces it
const QUEUE_MAX_AGE := 3.0 # queued banners older than this are dropped
const BOTTOM_RESERVED := 46.0

var _score := [-1, -1]
var _clock_text := ""
var _period_text := ""
var _banner_tw: Tween
var _banner_t := 0.0
var _notice_t := 0.0
var _banner_pri := -1
var _banner_age := 0.0
var _queue: Array = []        # [{text, col, dur, pri, age}]
var _lane_t := 0.0
var _lane_queue: Array = []   # [[text, dur]]
var _status := false
var _faceoff := false          # the banner plate is showing the faceoff cue
var _chips := {}              # slot -> PenaltyChip
var _banner_scale := 1.0
var _hint := "~"
var _pp_text := "~"

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	%BannerPlate.visible = false
	%Notice.visible = false
	%PowerPlay.visible = false
	%Touch.visible = false
	%LaneNotice.visible = false
	get_viewport().size_changed.connect(_fit_banner)
	_fit_banner()
	for b in [%TouchShoot, %TouchPass, %TouchCheck, %TouchSwitch]:
		var action: String = b.get_meta("action")
		b.button_down.connect(func(): touch_action.emit(action, true))
		b.button_up.connect(func(): touch_action.emit(action, false))
	%TouchPause.pressed.connect(func(): pause_pressed.emit())

func _process(dt: float) -> void:
	_banner_age += dt
	for q in _queue:
		q.age += dt
	if _banner_t > 0.0 and not _status:
		_banner_t -= dt
		if _banner_t <= 0.0:
			_banner_pri = -1
			if not _show_next_queued():
				_hide_banner()
	if _notice_t > 0.0:
		_notice_t -= dt
		if _notice_t <= 0.0:
			%Notice.visible = false
	if _lane_t > 0.0:
		_lane_t -= dt
		if _lane_t <= 0.0:
			if _lane_queue.is_empty():
				%LaneNotice.visible = false
			else:
				var n: Array = _lane_queue.pop_front()
				_show_lane(n[0], n[1])

func set_teams(names: Array) -> void:
	%HomeName.text = names[0]
	%AwayName.text = names[1]

func set_score(home: int, away: int) -> void:
	for i in 2:
		var v: int = home if i == 0 else away
		if v == _score[i]:
			continue
		var lbl: Label = %HomeScore if i == 0 else %AwayScore
		lbl.text = str(v)
		if _score[i] >= 0:
			_punch(lbl)
		_score[i] = v

func set_clock(period: int, overtime: bool, clock: float) -> void:
	var p := "OT" if overtime else "P%d" % period
	if p != _period_text:
		_period_text = p
		%Period.text = p
	var t := int(ceil(maxf(clock, 0.0)))
	var c := "%d:%02d" % [t / 60, t % 60]
	if c != _clock_text:
		_clock_text = c
		%Clock.text = c
		%Clock.add_theme_color_override("font_color", Palette.ACCENT if t <= 10 and t > 0 else Palette.TEXT)

## penalties: [{team, slot, time_left}], shown from my team's point of view.
## Also keeps one PenaltyChip per penalised skater beside its team's panel.
func set_penalties(pens: Array, my_team: int, my_slot: int = -1) -> void:
	_update_chips(pens, my_slot)
	var txt := ""
	var col := Palette.GOOD
	if not pens.is_empty():
		var mine := 0
		var theirs := 0
		var t := 0.0
		for p in pens:
			if p.team == my_team:
				mine += 1
			else:
				theirs += 1
			t = maxf(t, p.time_left)
		if theirs > mine:
			txt = "POWER PLAY"
		elif mine > theirs:
			txt = "PENALTY KILL"
			col = Palette.DANGER
		else:
			txt = "EVEN STRENGTH"
			col = Palette.TEXT_DIM
	if txt == _pp_text:
		return
	_pp_text = txt
	%PowerPlay.visible = txt != ""
	%PPText.text = txt
	%PPText.add_theme_color_override("font_color", col)

## Big centre message on a dark plate (GOAL!, GO!, PERIOD 2…).
## Respects priorities: returns false when the banner was queued or dropped.
func show_banner(text: String, col: Color, duration: float, pri: int = PRI_PLAY,
		sub := "", stripe := Color(0, 0, 0, 0)) -> bool:
	var busy: bool = (_banner_t > 0.0 or _status) and %BannerPlate.visible
	if busy and (pri < _banner_pri or (pri == _banner_pri and _banner_age < MIN_SHOW and pri < PRI_GOAL)):
		if pri >= PRI_PENALTY:
			_queue.append({"text": text, "col": col, "dur": duration, "pri": pri, "sub": sub, "stripe": stripe, "age": 0.0})
		return false
	_present(text, col, duration, pri, sub, stripe, true)
	return true

func _present(text: String, col: Color, duration: float, pri: int, sub: String, stripe: Color, big_anim: bool) -> void:
	%BannerText.text = text
	%BannerText.add_theme_color_override("font_color", col)
	var large := pri >= PRI_PENALTY and pri != PRI_STATUS
	%BannerText.add_theme_font_size_override("font_size", int((76.0 if large else 46.0) * _banner_scale))
	%BannerSub.visible = sub != ""
	%BannerSub.text = sub
	%BannerSub.add_theme_font_size_override("font_size", int(20.0 * _banner_scale))
	%BannerStripe.visible = stripe.a > 0.0
	%BannerStripe.color = stripe
	%BannerStripe.custom_minimum_size.y = maxf(4.0, 6.0 * _banner_scale)
	%BannerPlate.visible = true
	_faceoff = false
	_banner_t = duration
	_banner_pri = pri
	_banner_age = 0.0
	var plate: Control = %BannerPlate
	plate.reset_size()
	plate.pivot_offset = plate.size / 2.0
	if _banner_tw != null and _banner_tw.is_valid():
		_banner_tw.kill()
	if not big_anim:
		plate.scale = Vector2.ONE
		plate.modulate.a = 1.0
		return
	plate.scale = Vector2(1.3, 1.3) if large else Vector2(1.12, 1.12)
	plate.modulate.a = 0.0
	_banner_tw = create_tween().set_parallel(true)
	_banner_tw.tween_property(plate, "scale", Vector2.ONE, Palette.T_BANNER_IN).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_banner_tw.tween_property(plate, "modulate:a", 1.0, Palette.T_BANNER_IN * 0.5)

func _show_next_queued() -> bool:
	while not _queue.is_empty():
		var q: Dictionary = _queue.pop_front()
		if q.age <= QUEUE_MAX_AGE:
			_present(q.text, q.col, q.dur, q.pri, q.sub, q.stripe, true)
			return true
	return false

## GOAL moment: team stripe, scorer line and a glow on the scoring team's panel.
func show_goal(team: int, scorer: String) -> void:
	_queue.clear()
	show_banner("GOAL!", Palette.TEAM_LIGHT[team], 2.2, PRI_GOAL, scorer, Palette.TEAM[team])
	var panel: Control = %HomeTeam if team == 0 else %AwayTeam
	panel.modulate = Color(1.9, 1.9, 1.9)
	var tw := create_tween()
	tw.tween_property(panel, "modulate", Color.WHITE, 1.2).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)

## Persistent plate (online "CONNECTING…"): stays until clear_status().
func show_status(text: String, sub: String) -> void:
	_status = true
	_queue.clear()
	_present(text, Palette.TEXT, INF, PRI_STATUS, sub, Color(0, 0, 0, 0), false)

func clear_status() -> void:
	if not _status:
		return
	_status = false
	_banner_t = 0.0
	_banner_pri = -1
	_hide_banner()

func status_active() -> bool:
	return _status

func banner_text() -> String:
	return %BannerText.text if %BannerPlate.visible and (_banner_t > 0.0 or _status or _faceoff) else ""

func banner_sub() -> String:
	return %BannerSub.text if %BannerSub.visible else ""

func queued_count() -> int:
	return _queue.size()

func _fit_banner() -> void:
	var vs := get_viewport_rect().size
	_banner_scale = clampf(minf(vs.y / 720.0, vs.x / 1280.0), 0.8, 1.5)

## Faceoff plate (FACEOFF, then SET), held until hide_faceoff(). SET is the
## timing cue for the draw, so `urgent` cuts through a lower-priority banner.
func show_faceoff(text: String, col: Color, urgent := false) -> void:
	if _status or (_banner_t > 0.0 and not (urgent and _banner_pri <= PRI_PLAY)):
		return
	_banner_t = 0.0
	_banner_pri = -1
	if _banner_tw != null and _banner_tw.is_valid():
		_banner_tw.kill()
	_faceoff = true
	%BannerText.text = text
	%BannerText.add_theme_color_override("font_color", col)
	%BannerText.add_theme_font_size_override("font_size", int(46.0 * _banner_scale))
	%BannerSub.visible = false
	%BannerStripe.visible = false
	%BannerPlate.visible = true
	%BannerPlate.modulate.a = 1.0
	%BannerPlate.scale = Vector2.ONE

func hide_faceoff() -> void:
	if not _faceoff:
		return
	_faceoff = false
	if _banner_t <= 0.0 and not _status and %BannerPlate.visible:
		_hide_banner()

func _hide_banner() -> void:
	_banner_t = 0.0
	if _banner_tw != null and _banner_tw.is_valid():
		_banner_tw.kill()
	_banner_tw = create_tween()
	_banner_tw.tween_property(%BannerPlate, "modulate:a", 0.0, Palette.T_BANNER_OUT)
	_banner_tw.tween_callback(func(): %BannerPlate.visible = false)

## Short notice in the lane under the score bug ("Back to full strength").
## Notices queue; at most one is visible.
func show_notice(text: String, duration: float) -> void:
	if _lane_t > 0.0:
		if _lane_queue.size() < 3:
			_lane_queue.append([text, duration])
		return
	_show_lane(text, duration)

func _show_lane(text: String, duration: float) -> void:
	%LaneText.text = text.to_upper().trim_suffix(".")
	%LaneNotice.visible = true
	_lane_t = duration

func notice_text() -> String:
	return %LaneText.text if %LaneNotice.visible else ""

## One-line explanation card near the bottom (penalty reason).
func show_card(text: String, duration: float) -> void:
	%NoticeText.text = text
	%Notice.visible = true
	_notice_t = duration

func card_text() -> String:
	return %NoticeText.text if %Notice.visible else ""

func _update_chips(pens: Array, my_slot: int) -> void:
	var seen := {}
	for p in pens:
		seen[p.slot] = true
		var chip: PenaltyChip = _chips.get(p.slot)
		if chip == null:
			chip = PenaltyChip.new()
			chip.team = p.team
			chip.label = "YOU" if p.slot == my_slot else ""
			chip.total = maxf(p.time_left, 1.0)
			(%HomeChips if p.team == 0 else %AwayChips).add_child(chip)
			_chips[p.slot] = chip
		chip.total = maxf(chip.total, p.time_left)
		chip.set_time(p.time_left)
	for slot in _chips.keys():
		if not seen.has(slot):
			_chips[slot].queue_free()
			_chips.erase(slot)

func chip_count() -> int:
	return _chips.size()

func set_hint(text: String) -> void:
	if text == _hint:
		return
	_hint = text
	%HintText.text = text
	%HintBar.visible = text != ""

## Clear every temporary message (an overlay is opening).
func clear_messages() -> void:
	_notice_t = 0.0
	_lane_t = 0.0
	_lane_queue.clear()
	_queue.clear()
	%LaneNotice.visible = false
	%Notice.visible = false
	if _status:
		return   # the status plate keeps its priority until clear_status()
	_banner_t = 0.0
	_banner_pri = -1
	_faceoff = false
	if _banner_tw != null and _banner_tw.is_valid():
		_banner_tw.kill()
	%BannerPlate.visible = false

func set_in_play(on: bool) -> void:
	%Top.visible = on
	%HintBar.visible = on and _hint != ""

func set_touch_enabled(on: bool) -> void:
	%Touch.visible = on
	%TouchPause.text = "II"

func _punch(lbl: Label) -> void:
	lbl.pivot_offset = lbl.size / 2.0
	lbl.scale = Vector2(1.5, 1.5)
	lbl.add_theme_color_override("font_color", Palette.ACCENT)
	var tw := create_tween().set_parallel(true)
	tw.tween_property(lbl, "scale", Vector2.ONE, Palette.T_SCORE_PUNCH).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.chain().tween_callback(func(): lbl.add_theme_color_override("font_color", Palette.TEXT)).set_delay(0.6)
