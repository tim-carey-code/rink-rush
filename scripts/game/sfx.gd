extends Node
## Procedural sound effects — no audio files, keeps the web build tiny.
## Autoload "Sfx". All sounds are generated 16-bit mono WAVs at startup.

const RATE := 22050

var _streams := {}
var _players: Array[AudioStreamPlayer] = []
var _ui_players: Array[AudioStreamPlayer] = []
var _ui_last := {}

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS   # UI sounds play in pause menus
	for i in 6:
		var p := AudioStreamPlayer.new()
		p.bus = "SFX"
		add_child(p)
		_players.append(p)
	for i in 3:
		var p := AudioStreamPlayer.new()
		p.bus = "UI"
		add_child(p)
		_ui_players.append(p)
	_streams["whistle"] = _whistle()
	_streams["horn"] = _horn()
	_streams["buzzer"] = _buzzer()
	_streams["shot"] = _shot()
	_streams["pass"] = _pass()
	_streams["hit"] = _hit()
	_streams["drop"] = _drop()
	_streams["penalty"] = _penalty()
	_streams["charge"] = _charge()
	_streams["ui_move"] = _ui_tick(1450.0, 0.035, 0.22)
	_streams["ui_select"] = _ui_chirp(700.0, 1250.0, 0.09)
	_streams["ui_back"] = _ui_chirp(900.0, 520.0, 0.08)

## Interface sounds: "move" (focus), "select" (confirm), "back".
## Rate-limited so a burst of focus changes does not machine-gun.
func ui(kind: String) -> void:
	var key := "ui_" + kind
	if not _streams.has(key):
		return
	var now := Time.get_ticks_msec()
	if now - int(_ui_last.get(key, -1000)) < 45:
		return
	_ui_last[key] = now
	for p in _ui_players:
		if not p.playing:
			p.stream = _streams[key]
			p.volume_db = -8.0
			p.play()
			return

func play(name: String, volume_db := 0.0, pitch := 1.0) -> void:
	if not _streams.has(name):
		return
	for p in _players:
		if not p.playing:
			p.stream = _streams[name]
			p.volume_db = volume_db
			p.pitch_scale = pitch
			p.play()
			return

# ---------- generators ----------

func _buf(seconds: float) -> PackedFloat32Array:
	var b := PackedFloat32Array()
	b.resize(int(seconds * RATE))
	return b

func _to_stream(b: PackedFloat32Array) -> AudioStreamWAV:
	var data := PackedByteArray()
	data.resize(b.size() * 2)
	for i in b.size():
		var v := int(clampf(b[i], -1.0, 1.0) * 32767.0)
		data.encode_s16(i * 2, v)
	var s := AudioStreamWAV.new()
	s.format = AudioStreamWAV.FORMAT_16_BITS
	s.mix_rate = RATE
	s.stereo = false
	s.data = data
	return s

func _env(b: PackedFloat32Array, a: float, r: float) -> void:
	var n := b.size()
	var an := int(a * RATE)
	var rn := int(r * RATE)
	for i in n:
		var e := 1.0
		if i < an:
			e = float(i) / maxf(1.0, an)
		if i > n - rn:
			e = minf(e, float(n - i) / maxf(1.0, rn))
		b[i] *= e

func _whistle() -> AudioStreamWAV:
	var b := _buf(0.75)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	for i in b.size():
		var t := float(i) / RATE
		var vib := 1.0 + 0.035 * sin(TAU * 26.0 * t)
		var v := 0.5 * sin(TAU * 2100.0 * t * vib)
		v += 0.25 * sin(TAU * 2650.0 * t * vib)
		v += 0.18 * (rng.randf() * 2.0 - 1.0) * 0.5
		b[i] = v * 0.6
	_env(b, 0.02, 0.2)
	return _to_stream(b)

func _horn() -> AudioStreamWAV:
	var b := _buf(1.4)
	for i in b.size():
		var t := float(i) / RATE
		var f := 233.0
		var v := 0.0
		for m in [1.0, 1.005, 2.02, 3.01]:
			var ph := fmod(t * f * m, 1.0)
			v += (1.0 if ph < 0.5 else -1.0) * 0.22
		b[i] = v
	_env(b, 0.03, 0.4)
	return _to_stream(b)

func _buzzer() -> AudioStreamWAV:
	var b := _buf(1.0)
	for i in b.size():
		var t := float(i) / RATE
		var ph := fmod(t * 180.0, 1.0)
		b[i] = (1.0 if ph < 0.5 else -1.0) * 0.4 + sin(TAU * 360.0 * t) * 0.15
	_env(b, 0.01, 0.1)
	return _to_stream(b)

func _shot() -> AudioStreamWAV:
	var b := _buf(0.18)
	var rng := RandomNumberGenerator.new()
	rng.seed = 2
	for i in b.size():
		var t := float(i) / RATE
		var v := (rng.randf() * 2.0 - 1.0) * exp(-t * 26.0)
		v += sin(TAU * 190.0 * t) * exp(-t * 30.0) * 0.7
		b[i] = v * 0.8
	_env(b, 0.002, 0.1)
	return _to_stream(b)

func _pass() -> AudioStreamWAV:
	var b := _buf(0.08)
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	for i in b.size():
		var t := float(i) / RATE
		b[i] = ((rng.randf() * 2.0 - 1.0) * 0.5 + sin(TAU * 900.0 * t) * 0.4) * exp(-t * 40.0)
	_env(b, 0.002, 0.05)
	return _to_stream(b)

func _hit() -> AudioStreamWAV:
	var b := _buf(0.22)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4
	for i in b.size():
		var t := float(i) / RATE
		b[i] = (sin(TAU * 120.0 * t) * 0.7 + (rng.randf() * 2.0 - 1.0) * 0.35) * exp(-t * 18.0)
	_env(b, 0.002, 0.12)
	return _to_stream(b)

func _drop() -> AudioStreamWAV:
	var b := _buf(0.14)
	for i in b.size():
		var t := float(i) / RATE
		b[i] = sin(TAU * (600.0 + 900.0 * t) * t) * 0.5 * exp(-t * 14.0)
	_env(b, 0.004, 0.08)
	return _to_stream(b)

func _penalty() -> AudioStreamWAV:
	var b := _buf(0.5)
	for i in b.size():
		var t := float(i) / RATE
		var f := 520.0 if fmod(t, 0.3) < 0.15 else 380.0
		b[i] = sin(TAU * f * t) * 0.45
	_env(b, 0.01, 0.15)
	return _to_stream(b)

func _charge() -> AudioStreamWAV:
	var b := _buf(0.1)
	for i in b.size():
		var t := float(i) / RATE
		b[i] = sin(TAU * 300.0 * t) * 0.3 * exp(-t * 20.0)
	_env(b, 0.002, 0.05)
	return _to_stream(b)

func _ui_tick(freq: float, len: float, amp: float) -> AudioStreamWAV:
	var b := _buf(len)
	for i in b.size():
		var t := float(i) / RATE
		b[i] = sin(TAU * freq * t) * amp * exp(-t * 90.0)
	_env(b, 0.001, 0.01)
	return _to_stream(b)

func _ui_chirp(f0: float, f1: float, len: float) -> AudioStreamWAV:
	var b := _buf(len)
	var ph := 0.0
	for i in b.size():
		var t := float(i) / RATE
		var f := lerpf(f0, f1, t / len)
		ph += TAU * f / RATE
		b[i] = (sin(ph) * 0.3 + sin(ph * 2.0) * 0.08) * exp(-t * 30.0)
	_env(b, 0.002, 0.02)
	return _to_stream(b)
