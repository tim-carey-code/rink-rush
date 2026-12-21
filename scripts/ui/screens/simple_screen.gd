extends UiScreen
## A screen whose only action is Back (How to Play).

func _ready() -> void:
	%Back.pressed.connect(func(): back_requested.emit())
