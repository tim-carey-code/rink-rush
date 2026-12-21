class_name Palette
extends RefCounted
## Design tokens shared by the UI theme, the HUD and the rink drawing.
## See docs/ui-art-brief.md. Change a colour here and it changes everywhere.

const BG_DEEP := Color("060a12")
const BG := Color("0b1220")
const SURFACE := Color("111b2d")
const SURFACE_HI := Color("1a2840")
const SURFACE_HOVER := Color("23354f")
const LINE := Color("2b3c5a")
const TEXT := Color("f2f5fa")
const TEXT_DIM := Color("a3b0c6")
const TEXT_MUTED := Color("6b7890")
const ACCENT := Color("ffc53d")
const GOOD := Color("3fd08a")
const DANGER := Color("ff5a5a")

## Team colours match the skater sprites (assets/sprites/team0.png, team1.png).
const TEAM := [Color("2f7fd6"), Color("e2622f")]
const TEAM_LIGHT := [Color("6aa8f0"), Color("ff8f5e")]
const TEAM_DARK := [Color("1d4f85"), Color("8f3a18")]

# rink
const ICE := Color("eef3f7")
const ICE_EDGE := Color("dfe7ee")
const BOARDS := Color("101a28")
const BOARD_CAP := Color("d9e1ea")
const RED_LINE := Color("d64550")
const BLUE_LINE := Color("3a6fd8")
const NET := Color("16222e")

# spacing scale (px at 1280x720)
const S1 := 4
const S2 := 8
const S3 := 12
const S4 := 16
const S5 := 24
const S6 := 32
const S7 := 48
const S8 := 64

# motion (seconds)
const T_SCREEN := 0.18
const T_SCENE := 0.22
const T_BANNER_IN := 0.3
const T_BANNER_OUT := 0.2
const T_SCORE_PUNCH := 0.35

## Readable text colour on top of `bg`.
static func text_on(bg: Color) -> Color:
	return BG if bg.get_luminance() > 0.55 else TEXT
