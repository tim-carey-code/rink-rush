extends SceneTree
var frames := 0
func _init() -> void:
	change_scene_to_file.call_deferred("res://scenes/match.tscn")
func _process(_d: float) -> bool:
	frames += 1
	if frames == 240 or frames == 700 or frames == 1200:
		var img := root.get_viewport().get_texture().get_image()
		img.save_png("/home/tim/Projects/rink-rush/.shots/m%d.png" % frames)
		print("saved ", frames)
	if frames >= 1250:
		quit(0)
	return false
