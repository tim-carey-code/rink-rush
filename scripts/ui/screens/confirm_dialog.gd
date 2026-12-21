extends UiScreen
## Yes/no dialog. push(CONFIRM, {title, body, confirm, cancel, danger}).
## Back cancels.

signal confirmed
signal cancelled

func _ready() -> void:
	dim_below = true
	handles_back = true
	back_requested.connect(_cancel)
	%Confirm.pressed.connect(func():
		stack.pop()
		confirmed.emit())
	%Cancel.pressed.connect(_cancel)

func on_enter(args: Dictionary) -> void:
	%Title.text = str(args.get("title", "ARE YOU SURE?"))
	%Body.text = str(args.get("body", ""))
	%Body.visible = %Body.text != ""
	%Confirm.text = str(args.get("confirm", "YES"))
	%Cancel.text = str(args.get("cancel", "CANCEL"))
	%Confirm.theme_type_variation = &"DangerButton" if args.get("danger", true) else &"PrimaryButton"

func _cancel() -> void:
	stack.pop()
	cancelled.emit()
