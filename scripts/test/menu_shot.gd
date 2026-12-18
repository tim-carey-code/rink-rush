extends SceneTree
## Renders the main menu and the faceoff to PNGs for visual review.
## xvfb-run godot --rendering-driver opengl3 --resolution 1280x720 -s scripts/test/menu_shot.gd -- <out_dir> [touch]
var out := "/tmp/shots"
var touch := false
var frames := 0
var stage := "menu"
var mv: Node = null
var shots := {}

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0: out = args[0]
	touch = args.has("touch")
	DirAccess.make_dir_recursive_absolute(out)
	_start.call_deferred()

func _start() -> void:
	if touch:
		root.get_node("CrazySDK").system_info = {"device": {"type": "mobile"}}
	change_scene_to_file("res://scenes/main.tscn")

func _snap(name: String) -> void:
	if shots.has(name): return
	shots[name] = true
	var suffix := "_touch" if touch else ""
	root.get_texture().get_image().save_png("%s/%s%s.png" % [out, name, suffix])
	print("shot ", name)

func _process(_d: float) -> bool:
	frames += 1
	if stage == "menu":
		if frames == 50:
			_snap("menu")
			stage = "match"
			change_scene_to_file("res://scenes/match.tscn")
			frames = 0
		return false
	if mv == null:
		mv = current_scene if current_scene != null and current_scene.name == "Match" else null
		return false
	var sim = mv.sim
	if sim == null: return false
	if sim.phase == Sim.Phase.FACEOFF_WAIT and sim.phase_t > Sim.FACEOFF_SET + 0.2 and frames > 20:
		_snap("faceoff_lineup")
	if sim.phase == Sim.Phase.FACEOFF_WAIT and sim.phase_t < Sim.FACEOFF_SET * 0.5:
		_snap("faceoff_set")
	if sim.draw_t > 0.0 and sim.draw_t < Sim.DRAW_WINDOW - 0.1:
		Input.action_press("shoot")
	if shots.has("faceoff_set") and sim.draw_t <= 0.0 and sim.phase == Sim.Phase.PLAY:
		if not shots.has("_won_t"):
			shots["_won_t"] = frames
		if frames - shots["_won_t"] == 12:
			Input.action_release("shoot")
			_snap("faceoff_won")
		if frames - shots["_won_t"] == 200:
			_snap("in_play")
			quit()
	return false
