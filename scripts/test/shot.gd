extends SceneTree
## Visual smoke: run the match for ~5 s, save screenshots, exit.
var frames := 0

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var scene := "res://scenes/match.tscn"
	for a in args:
		if a.begins_with("--scene="):
			scene = a.substr(8)
	change_scene_to_file(scene)

func _process(_d: float) -> bool:
	frames += 1
	if frames == 30 or frames == 240 or frames == 480:
		var img := root.get_viewport().get_texture().get_image()
		img.save_png("/home/tim/Projects/rink-rush/.shots/shot_%d.png" % frames)
		print("saved shot at frame ", frames)
	if frames >= 500:
		quit(0)
	return false
