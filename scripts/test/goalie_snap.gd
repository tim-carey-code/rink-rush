extends SceneTree
## Runs the real match scene (human idle, bots play) and snaps the screen just after
## fast pucks, writing the defending goalie and puck positions next to each image.
## xvfb-run godot --path . --rendering-driver opengl3 -s scripts/test/goalie_snap.gd -- --out=/tmp/gshots
var mv: Node2D
var out := "/tmp/gshots"
var frames := 0
var n := 0
var wait := -1
var cool := 0
func _init() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="): out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	change_scene_to_file.call_deferred("res://scenes/match.tscn")
func _process(_d: float) -> bool:
	frames += 1
	if mv == null and current_scene != null and current_scene.name == "Match":
		mv = current_scene
	if mv == null or mv.sim == null: return false
	var sim: Sim = mv.sim
	cool -= 1
	if wait < 0 and cool <= 0 and sim.phase == Sim.Phase.PLAY and sim.puck.carrier < 0 and sim.puck.vel.length() > 500 and sim.puck.flight_t < 0.12:
		wait = 2
	if wait == 0:
		var img := root.get_viewport().get_texture().get_image()
		img.save_png("%s/full_%02d.png" % [out, n])
		var t := 0 if sim.puck.vel.x < 0.0 else 1
		var g := sim.goalie_of(t)
		var f := FileAccess.open("%s/full_%02d.txt" % [out, n], FileAccess.WRITE)
		f.store_string("%f %f %f %f" % [g.pos.x, g.pos.y, sim.puck.pos.x, sim.puck.pos.y])
		f.close()
		n += 1
		cool = 40
		print("snap ", n)
	if wait >= 0: wait -= 1
	if n >= 8 or frames > 60 * 200:
		quit()
	return false
