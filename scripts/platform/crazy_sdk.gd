extends Node
## CrazyGames SDK v3 wrapper. Autoload "CrazySDK".
##
## Everything here is safe to call anywhere: when the SDK is absent (desktop,
## local dev, itch.io, an adblocker ate the script) every call is a no-op and
## ad requests finish immediately, so gameplay never waits on them.
##
## The SDK script itself is loaded by the "CrazyGames" export preset's
## head include. This file injects a tiny JS shim that wraps every SDK call in
## try/catch, so a "disabled" environment or a thrown error never reaches Godot.

signal ready_changed(available: bool)
signal ad_started
signal ad_finished

## "none" (no SDK script), "local", "crazygames", "disabled" or "error".
var environment := "none"
var available := false          # SDK initialised and usable
var ad_in_progress := false
var system_info: Dictionary = {}

var _js: JavaScriptObject = null
var _cbs: Array = []             # keep JS callbacks alive
var _gameplay := false
var _ad_done: Callable
var _was_paused := false
var _muted_for_ad := false

const SHIM := """
(function () {
  if (window.RinkRushCG) return;
  var st = { ready: false, env: 'none' };
  function sdk() { return (window.CrazyGames && window.CrazyGames.SDK) || null; }
  function safe(fn) { try { return fn(); } catch (e) { console.warn('[CrazySDK]', e); } }
  window.RinkRushCG = {
    init: function (done) {
      var s = sdk();
      if (!s) { done('none'); return; }
      Promise.resolve().then(function () { return s.init(); }).then(function () {
        st.env = s.environment || 'crazygames';
        st.ready = (st.env === 'crazygames' || st.env === 'local');
        done(st.env);
      }).catch(function (e) {
        console.warn('[CrazySDK] init failed', e);
        st.env = (s && s.environment) || 'error';
        done(st.env === 'disabled' ? 'disabled' : 'error');
      });
    },
    game: function (fn) {
      if (!st.ready) return;
      safe(function () { sdk().game[fn](); });
    },
    systemInfo: function () {
      if (!st.ready) return '';
      return safe(function () { return JSON.stringify(sdk().user.systemInfo || {}); }) || '';
    },
    requestAd: function (type, started, finished, failed) {
      if (!st.ready) { failed('unavailable'); return; }
      var settled = false;
      function end(cb, arg) { if (settled) return; settled = true; cb(arg); }
      try {
        sdk().ad.requestAd(type, {
          adStarted: function () { started(); },
          adFinished: function () { end(finished); },
          adError: function (e) { end(failed, (e && e.code) || 'other'); }
        });
      } catch (e) {
        console.warn('[CrazySDK] requestAd threw', e);
        end(failed, 'exception');
      }
    }
  };
})();
"""

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS   # keeps running while an ad pauses the tree
	if not OS.has_feature("web"):
		return
	JavaScriptBridge.eval(SHIM, true)
	_js = JavaScriptBridge.get_interface("RinkRushCG")
	if _js == null:
		return
	var cb := _cb(_on_init)
	_js.init(cb)

func _cb(f: Callable) -> JavaScriptObject:
	var c := JavaScriptBridge.create_callback(f)
	_cbs.append(c)
	return c

func _on_init(args: Array) -> void:
	environment = str(args[0]) if args.size() > 0 else "error"
	available = environment == "crazygames" or environment == "local"
	print("[CrazySDK] environment: ", environment)
	if available:
		var raw: String = str(_js.systemInfo())
		var parsed = JSON.parse_string(raw) if raw != "" else null
		if parsed is Dictionary:
			system_info = parsed
		if _gameplay:
			_js.game("gameplayStart")
	ready_changed.emit(available)

# ---------------- platform info ----------------

## True when the game runs on (or emulates) CrazyGames. Use it to hide
## features the portal does not allow, such as the custom online-room UI.
## The "crazygames" feature tag (set by the CrazyGames export preset) counts
## too, so the rules still apply when an adblocker stops the SDK from loading.
func on_crazygames() -> bool:
	return OS.has_feature("crazygames") or environment == "crazygames" or environment == "local"

## "desktop", "tablet", "mobile", or "" when unknown (no SDK).
func device_type() -> String:
	var d = system_info.get("device", {})
	return str(d.get("type", "")) if d is Dictionary else ""

## The guidelines ask to decide touch UI from the SDK, not from touch support
## (many laptops have touchscreens). Falls back to touch detection without SDK.
func wants_touch_controls() -> bool:
	var t := device_type()
	if t != "":
		return t == "mobile" or t == "tablet"
	return DisplayServer.is_touchscreen_available()

# ---------------- game events ----------------

## Call on every switch between active play and a break (menu, match over,
## pause). Repeated calls with the same value are ignored.
func set_gameplay(active: bool) -> void:
	if active == _gameplay:
		return
	_gameplay = active
	if available and not ad_in_progress:
		_js.game("gameplayStart" if active else "gameplayStop")

func happytime() -> void:
	if available:
		_js.game("happytime")

# ---------------- ads ----------------

## Shows a midgame ad at a natural break. The tree is paused while the ad is
## requested or playing; audio is muted only while it actually plays.
## on_done runs exactly once, after the ad or right away if none can be shown
## (no SDK, Basic Launch, adCooldown, unfilled, adblock).
func request_midgame(on_done := Callable()) -> void:
	if ad_in_progress:
		return
	if not available:
		if on_done.is_valid():
			on_done.call_deferred()
		return
	ad_in_progress = true
	_ad_done = on_done
	if _gameplay:
		_js.game("gameplayStop")
	_was_paused = get_tree().paused
	get_tree().paused = true
	_js.requestAd("midgame", _cb(_on_ad_started), _cb(_on_ad_finished), _cb(_on_ad_error))

func _on_ad_started(_args: Array) -> void:
	_muted_for_ad = not AudioServer.is_bus_mute(0)
	if _muted_for_ad:
		AudioServer.set_bus_mute(0, true)
	ad_started.emit()

func _on_ad_finished(_args: Array) -> void:
	_end_ad()

func _on_ad_error(args: Array) -> void:
	print("[CrazySDK] midgame ad skipped: ", args[0] if args.size() > 0 else "?")
	_end_ad()

func _end_ad() -> void:
	if not ad_in_progress:
		return
	# Callbacks arrive from JS; finish on the next frame inside Godot's loop.
	_finish_ad.call_deferred()

func _finish_ad() -> void:
	if not ad_in_progress:
		return
	if _muted_for_ad:
		AudioServer.set_bus_mute(0, false)
		_muted_for_ad = false
	get_tree().paused = _was_paused
	ad_in_progress = false
	# Only drop the finished callbacks once the ad is over (they are one-shot).
	if _cbs.size() > 1:
		_cbs.resize(1)
	if _gameplay:
		_js.game("gameplayStart")
	ad_finished.emit()
	if _ad_done.is_valid():
		var f := _ad_done
		_ad_done = Callable()
		f.call()
