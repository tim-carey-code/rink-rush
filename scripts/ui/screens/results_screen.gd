extends UiScreen
## Final whistle: winner, labelled score, rematch or menu.

signal rematch
signal menu

const CONFIRM := preload("res://scenes/ui/confirm_dialog.tscn")

func _ready() -> void:
	dim_below = true
	handles_back = true     # pad B also means "rematch" in the match; never leave by accident
	%Rematch.pressed.connect(func(): rematch.emit())
	%Menu.pressed.connect(func(): menu.emit())

## args: {title, color, names:[2], score:[2], my_team, online}
func on_enter(args: Dictionary) -> void:
	%Title.text = str(args.get("title", "FINAL"))
	%Title.add_theme_color_override("font_color", args.get("color", Palette.TEXT))
	var names: Array = args.get("names", ["HOME", "AWAY"])
	var score: Array = args.get("score", [0, 0])
	%HomeName.text = names[0]
	%AwayName.text = names[1]
	%HomeScore.text = str(score[0])
	%AwayScore.text = str(score[1])
	%Rematch.text = "VOTE REMATCH" if args.get("online", false) else "REMATCH"
	%Status.text = ""
	%Status.visible = false

func set_status(t: String) -> void:
	%Status.text = t
	%Status.visible = t != ""
