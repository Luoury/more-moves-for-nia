extends Node

const MOD_DIR_NAME := "nianiania-MoreMovesForNia"
const MMFN_LOG := "nianiania-MoreMovesForNia:Main"

var _mod_dir := ""
const HOLD_MS := 350.0
const REGISTRY_GROUP := "more_moves_registry"

const DEFAULT_ACTIONS: Array = [
	{"id": "duck_sit", "label": "DUCK SIT", "state": "sit", "sitting": true, "camera": true,
	"clip_file": "duck_sit.tres"},
	{"id": "v_sit", "label": "V SIT", "state": "sit", "sitting": true, "camera": true,
	"clip_file": "v_sit.tres"},
	{"id": "chair_sit", "label": "CHAIR SIT", "state": "sit", "sitting": true, "camera": true,
	"clip_file": "chair_sit.tres"},
	{"id": "hi_everynia", "label": "HI EVERY NIA", "state": "smile", "sitting": false, "camera": false,
	"clip_file": "hi_everynia.tres",
	"flag": {"name": "is_smiling", "value": true}},
	{"id": "sit", "label": "SIT", "state": "sit", "sitting": true},
	{"id": "smile", "label": "SMILE", "state": "smile", "sitting": false, "lock": true,
		"flag": {"name": "is_smiling", "value": true}},
	{"id": "stand", "label": "STAND", "state": "idle_walk_run", "sitting": false},
]

const VEIL_COLOR := Color(0.74, 0.74, 0.77, 1.0)
const RING_COLOR := Color(0.86, 0.86, 0.88, 0.75)
const BG_COLOR := Color(0.02, 0.02, 0.02, 0.62)
const DIV_COLOR := Color(0.55, 0.55, 0.58, 0.45)
const TEXT_COLOR := Color(0.90, 0.90, 0.92, 1.0)
const TEXT_HOT := Color(1.0, 1.0, 1.0, 1.0)

var _actions: Array = []
var _holding := false
var _press_ms := 0.0
var _layer: CanvasLayer = null
var _veil: ColorRect = null
var _radial: Control = null
var _hover := -1
var _selftest := false
var _demo := false
var _time := 0.0
var _open_ms := 0
var _player: Node = null
var _tree: AnimationTree = null
var _saved_mouse_mode: int = Input.MOUSE_MODE_CAPTURED
var _saved_paused := false
var _hold_denied := ""
var _test_id := ""
var _lock_on := false
var _paused_before_lock := false
var _verify := false
var _patched := {}

func _init() -> void:
	_mod_dir = ModLoaderMod.get_unpacked_dir().path_join(MOD_DIR_NAME)
func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(true)
	_selftest = "--radial-selftest" in OS.get_cmdline_args()
	for a in OS.get_cmdline_args():
		if a.begins_with("--wheel-test="):
			_test_id = a.split("=")[1]
	_demo = "--radial-demo" in OS.get_cmdline_args()
	_actions = _default_actions()
	if "--wheel-verify" in OS.get_cmdline_args():
		_run_verify()
	add_to_group(REGISTRY_GROUP)
	get_tree().node_added.connect(_on_node_added)
	_bind_player()
	ModLoaderLog.info("More Moves for Nia ready (moves=%d, selftest=%s)" % [_actions.size(), str(_selftest)], MMFN_LOG)
	if _selftest:
		_run_selftest()
	elif _demo:
		_run_demo()
	elif _test_id != "":
		_run_action_test()


func _default_actions() -> Array:
	var out: Array = []
	for a in DEFAULT_ACTIONS:
		var e: Dictionary = (a as Dictionary).duplicate(true)
		if e.has("clip_file"):
			e["clip"] = _mod_dir.path_join(String(e["clip_file"]))
			e.erase("clip_file")
		out.append(e)
	return out


# ------------------------------------------------------------ public API
## Register one more move. Returns false when the entry is invalid or a duplicate.
## Callable from other mods:
##   var wheel = get_tree().get_first_node_in_group("more_moves_registry")
##   wheel.register_action({"id": "wave", "label": "WAVE", "state": "wave"})
func register_action(entry: Dictionary) -> bool:
	for key in ["id", "label", "state"]:
		if not entry.has(key):
			ModLoaderLog.warning("register_action: missing '%s'" % key, MMFN_LOG)
			return false
	for a in _actions:
		if String((a as Dictionary).get("id", "")) == String(entry["id"]):
			ModLoaderLog.warning("register_action: duplicate id '%s'" % String(entry["id"]), MMFN_LOG)
			return false
	_actions.append(entry.duplicate(true))
	if _radial != null:
		_radial.queue_redraw()
	ModLoaderLog.info("registered move '%s'" % String(entry["id"]), MMFN_LOG)
	return true


func get_actions() -> Array:
	return _actions.duplicate(true)


# ------------------------------------------------------------ input
func _process(delta: float) -> void:
	_time += delta
	if _holding and _radial == null and Time.get_ticks_msec() - _press_ms >= HOLD_MS:
		if _verify:
			ModLoaderLog.info("[verify] hold reached, gate=%s" % str(_can_open()), MMFN_LOG)
		if _can_open():
			_open_radial()
			if _verify:
				ModLoaderLog.info("[verify] open returned radial=%s" % str(_radial != null), MMFN_LOG)
		else:
			_holding = false
	for st in _patched.keys():
		if not _state_active(String(st)):
			_restore_clip(String(st))
			ModLoaderLog.info("left %s state -> vanilla clip restored" % String(st), MMFN_LOG)
	if _radial != null and _phone_open():
		ModLoaderLog.info("phone opened -> closing the wheel", MMFN_LOG)
		_close_radial()
		return
	if _lock_on:
		_zero_motion()
	if _radial != null:
		if not _demo:
			var h := _slot_under_pointer()
			if h != _hover:
				_hover = h
		if _veil != null:
			_veil.modulate.a = _pop()
		_radial.queue_redraw()


func _input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or key.physical_keycode != KEY_QUOTELEFT or key.echo:
		return
	if key.pressed:
		_on_key_down()
	else:
		_on_key_up()


func _on_key_down() -> void:
	if _holding:
		return
	_holding = true
	_press_ms = Time.get_ticks_msec()


func _on_key_up() -> void:
	if not _holding:
		return
	_holding = false
	if _radial != null:
		var slot := _slot_under_pointer()
		_close_radial()
		_execute(slot)
	else:
		ModLoaderLog.info("tap -> nothing (wheel is hold-only)", MMFN_LOG)


# ------------------------------------------------------------ player binding
func _on_node_added(n: Node) -> void:
	if _player == null and n.is_in_group("player"):
		_bind_to(n)


func _bind_player() -> void:
	var ps := get_tree().get_nodes_in_group("player")
	if ps.size() > 0:
		_bind_to(ps[0])


func _bind_to(n: Node) -> void:
	_player = n
	_tree = n.get_node_or_null("anim_tree") as AnimationTree
	if not n.tree_exited.is_connected(_on_player_gone):
		n.tree_exited.connect(_on_player_gone)
	ModLoaderLog.info("player bound: %s" % str(n.name), MMFN_LOG)


## A stage swap frees the player; touching a freed object from here is a hard
## crash (that is what killed the wheel on the title screen).
func _player_alive() -> bool:
	return _player != null and is_instance_valid(_player) and _player.is_inside_tree()


func _on_player_gone() -> void:
	if _player != null and is_instance_valid(_player) and not _player.is_inside_tree():
		_player = null
		_tree = null


func _is_sitting() -> bool:
	return _player_alive() and bool(_player.get("is_sitting"))


func _set_sitting(v: bool) -> void:
	if _player != null:
		_player.set("is_sitting", v)


func _travel(state: String) -> bool:
	if _tree == null:
		return false
	var pb = _tree.get("parameters/playback")
	if pb == null:
		return false
	pb.call("travel", state)
	return true


# ------------------------------------------------------------ wheel UI
## Only usable once the player is really in a stage and nothing else owns the screen.
func _can_open() -> bool:
	if _player == null or not is_instance_valid(_player) or not _player.is_inside_tree():
		return _deny("no player")
	if _phone_open():
		return _deny("phone open")
	# sitting on a bed sends the player to sleep (unconscious = true); that must not
	# lock the wheel out, only a real cutscene should
	if bool(_player.get("unconscious")) and not _is_sitting():
		return _deny("player unconscious")
	var game := get_node_or_null("/root/game")
	if game == null:
		return _deny("no /root/game")
	if game.get("active_stage") == null:
		return _deny("no active_stage")
	if bool(game.get("transing")):
		return _deny("game transitioning")
	return true


func _deny(why: String) -> bool:
	if _hold_denied != why:
		_hold_denied = why
		ModLoaderLog.info("wheel blocked: %s" % why, MMFN_LOG)
	return false


func _phone_open() -> bool:
	if _player == null:
		return false
	var pm := _player.get_node_or_null("pause_menu")
	return pm != null and (pm as CanvasItem).visible


func _open_radial() -> void:
	if _radial != null:
		return

	_saved_mouse_mode = int(Input.mouse_mode)
	_saved_paused = bool(_player.get("is_paused")) if _player != null else false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	# player.gd re-captures the mouse on its own input, so hold it paused while the
	# wheel is up: that is what keeps the camera from spinning under the cursor
	if _player_alive():
		_player.set("is_paused", true)

	# layer 1 sits inside the game's own UI stack (phone is higher), so the phone
	# always wins when it is open
	_layer = CanvasLayer.new()
	_layer.layer = 128
	add_child(_layer)

	# the dimming uses multiply so the scene darkens instead of being washed out
	_veil = ColorRect.new()
	_veil.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_veil.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mul := CanvasItemMaterial.new()
	mul.blend_mode = CanvasItemMaterial.BLEND_MODE_MUL
	_veil.material = mul
	_veil.color = VEIL_COLOR
	_veil.modulate.a = 0.0
	_layer.add_child(_veil)

	_radial = Control.new()
	_radial.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_radial.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_radial.draw.connect(_draw_radial)
	_layer.add_child(_radial)
	_open_ms = Time.get_ticks_msec()
	if _demo:
		print("[wheel] sizes ctrl=%s vp=%s win=%s" % [str(_radial.size), str(_viewport_size()), str(get_window().size)])
	_hover = _slot_under_pointer()
	_radial.queue_redraw()
	var sit_txt := str(_player.get("is_sitting")) if _player_alive() else "n/a"
	var pause_txt := str(_player.get("is_paused")) if _player_alive() else "n/a"
	ModLoaderLog.info("wheel opened (slots=%d, moves=%d, sitting=%s, paused=%s)" % [_slot_count(), _actions.size(), sit_txt, pause_txt], MMFN_LOG)


func _close_radial() -> void:
	if _radial == null:
		return
	Input.mouse_mode = _saved_mouse_mode
	if _player != null and is_instance_valid(_player):
		_player.set("is_paused", _saved_paused)
	if _layer != null:
		_layer.queue_free()
		_layer = null
	else:
		_radial.queue_free()
	_radial = null
	_veil = null
	_hover = -1
	_holding = false


## Canvas space, not window space: with stretch mode "viewport" the canvas is always
## 640x480 and the engine scales it, so using window pixels breaks in fullscreen.
func _viewport_size() -> Vector2:
	if _radial != null and is_instance_valid(_radial):
		return _radial.get_viewport_rect().size
	return get_viewport().get_visible_rect().size


func _slot_count() -> int:
	return _actions.size() + 1  # last slot is always CLOSE


func _draw_radial() -> void:
	var c := _radial
	if c == null:
		return
	var vp: Vector2 = _viewport_size()
	var center: Vector2 = vp * 0.5
	var n := _slot_count()
	var base: float = min(vp.x, vp.y) * 0.20
	var radius: float = base * (1.0 + 0.06 * float(max(0, n - 4)))
	var outer: float = radius * 1.28

	# pop-in easing, then a slow breath so the wheel never looks frozen
	var pop: float = _pop()
	var grow: float = lerp(0.82, 1.0, pop)
	var breath: float = 1.0 + 0.012 * sin(float(Time.get_ticks_msec()) * 0.0022)
	radius *= grow * breath
	outer *= grow * breath
	var fade: float = pop

	var font: Font = ThemeDB.fallback_font
	var fs := int(max(11.0, radius * 0.15))

	c.draw_circle(center, outer, _fade(BG_COLOR, fade))

	if _hover >= 0:
		var a0: float = -PI * 0.5 + TAU * float(_hover) / float(n)
		var a1: float = a0 + TAU / float(n)
		var pts := PackedVector2Array()
		pts.append(center)
		for k in 13:
			var a: float = lerp(a0, a1, float(k) / 12.0)
			pts.append(center + Vector2(cos(a), sin(a)) * outer)
		var pulse: float = 0.10 + 0.06 * (0.5 + 0.5 * sin(float(Time.get_ticks_msec()) * 0.006))
		c.draw_colored_polygon(pts, Color(0.92, 0.92, 0.95, pulse * fade))

	c.draw_arc(center, outer, 0.0, TAU, 128, _fade(RING_COLOR, fade), 2.0, true)
	c.draw_arc(center, radius * 0.42, 0.0, TAU, 64, _fade(Color(0.55, 0.55, 0.58, 0.45), fade), 1.0, true)

	for i in n:
		var a: float = -PI * 0.5 + TAU * float(i) / float(n)
		var p1: Vector2 = center + Vector2(cos(a), sin(a)) * radius * 0.46
		var p2: Vector2 = center + Vector2(cos(a), sin(a)) * outer
		c.draw_line(p1, p2, _fade(DIV_COLOR, fade), 1.0, true)

	for i in n:
		var a: float = -PI * 0.5 + TAU * (float(i) + 0.5) / float(n)
		var hot: bool = i == _hover
		var r: float = radius * (0.86 + (0.03 if hot else 0.0))
		var pos: Vector2 = center + Vector2(cos(a), sin(a)) * r
		var text: String = _label_of(i)
		var size_i: int = fs + (2 if hot else 0)
		var w: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size_i).x
		var col: Color = TEXT_HOT if hot else TEXT_COLOR
		c.draw_string(font, pos - Vector2(w * 0.5, 0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size_i, _fade(col, fade))



func _pop() -> float:
	var age: float = clamp(float(Time.get_ticks_msec() - _open_ms) / 165.0, 0.0, 1.0)
	return 1.0 - pow(1.0 - age, 3.0)


func _fade(col: Color, k: float) -> Color:
	return Color(col.r, col.g, col.b, col.a * clamp(k, 0.0, 1.0))


func _label_of(slot: int) -> String:
	if slot < _actions.size():
		return String((_actions[slot] as Dictionary).get("label", "?"))
	return "CLOSE"


# ------------------------------------------------------------ selection
func _slot_under_pointer() -> int:
	if _radial == null:
		return -1
	var center: Vector2 = _viewport_size() * 0.5
	var d: Vector2 = _radial.get_local_mouse_position() - center

	var stick := Input.get_vector("look_left", "look_right", "look_up", "look_down")
	if stick.length() > 0.35:
		d = stick

	if d.length() < 12.0:
		return -1
	var n := _slot_count()
	var ang: float = d.angle() + PI * 0.5
	if ang < 0.0:
		ang += TAU
	return int(floor(ang / (TAU / float(n)))) % n


func _execute(slot: int) -> void:
	if slot < 0:
		ModLoaderLog.info("released with no slot -> nothing", MMFN_LOG)
		return
	if slot >= _actions.size():
		ModLoaderLog.info("CLOSE (no state change)", MMFN_LOG)
		return
	_apply_action(_actions[slot] as Dictionary)


func _apply_action(a: Dictionary) -> void:
	var id := String(a.get("id", "?"))
	var state := String(a.get("state", "sit"))
	var sitting := bool(a.get("sitting", state == "sit"))
	var clip_path := String(a.get("clip", ""))
	var camera := bool(a.get("camera", sitting))

	# every patched state except the one this move needs goes back to vanilla first
	for st in _patched.keys():
		if String(st) != state:
			_restore_clip(String(st))

	if clip_path != "" and _install_clip(clip_path, state, id, camera):
		ModLoaderLog.info("%s -> travel(\"%s\") with clip %s" % [id, state, clip_path.get_file()], MMFN_LOG)
	else:
		if clip_path != "":
			ModLoaderLog.warning("%s: clip %s failed to load, falling back to vanilla" % [id, clip_path], MMFN_LOG)
		if _patched.has(state):
			_restore_clip(state)
		ModLoaderLog.info("%s -> travel(\"%s\") vanilla" % [id, state], MMFN_LOG)

	_set_lock(bool(a.get("lock", false)))
	_set_sitting(sitting)
	_clear_flags()
	_apply_flag(a)
	_travel(state)


## Some states are driven by a bool on player.gd (is_smiling); the state machine
## leaves them again as soon as the flag drops, so set it and clear it after a beat.
## player.gd only stops walking while is_paused, so a "locked" move borrows that
## flag. It is restored the moment another move is picked.
func _set_lock(on: bool) -> void:
	if _player == null or not is_instance_valid(_player):
		return
	if on and not _lock_on:
		_lock_on = true
		_zero_motion()
		ModLoaderLog.info("movement lock on (camera stays free)", MMFN_LOG)
	elif not on and _lock_on:
		_lock_on = false
		ModLoaderLog.info("movement lock off", MMFN_LOG)


## Stops walking without touching is_paused, so the camera keeps working.
func _zero_motion() -> void:
	if _player == null or not is_instance_valid(_player):
		return
	for a in ["left", "right", "up", "down", "run", "jump"]:
		if Input.is_action_pressed(a):
			Input.action_release(a)
	_player.set("_walk_vel", Vector3.ZERO)
	var v: Vector3 = _player.get("velocity")
	_player.set("velocity", Vector3(0.0, v.y, 0.0))


func _clear_flags() -> void:
	if _player == null:
		return
	_player.set("is_smiling", false)


func _apply_flag(a: Dictionary) -> void:
	if not a.has("flag") or _player == null:
		return
	var f: Dictionary = a["flag"]
	var key := String(f.get("name", ""))
	if key == "":
		return
	_player.set(key, bool(f.get("value", true)))
	var wait := float(f.get("clear_after", 0.0))
	if wait <= 0.0:
		return
	await get_tree().create_timer(wait).timeout
	if _player != null and is_instance_valid(_player):
		_player.set(key, false)


## Swap the clip played by an existing vanilla state; the state name itself is
## untouched, so players without this mod still see the vanilla animation.
func _install_clip(path: String, state: String, clip_name: String, with_camera: bool) -> bool:
	if _player == null or _tree == null:
		return false
	if not ResourceLoader.exists(path):
		return false
	var clip = load(path)
	if not (clip is Animation):
		return false
	var ap := _player.get_node_or_null("anim_player") as AnimationPlayer
	if ap == null:
		return false
	var lib := ap.get_animation_library("")
	if lib == null:
		return false
	if with_camera:
		_augment_clip(clip, lib)
	if not lib.has_animation(clip_name):
		lib.add_animation(clip_name, clip)
	var sm := _tree.tree_root as AnimationNodeStateMachine
	if sm == null or not sm.has_node(state):
		return false
	var node := sm.get_node(state)
	if not (node is AnimationNodeAnimation):
		return false
	var anim_node := node as AnimationNodeAnimation
	if not _patched.has(state):
		_patched[state] = anim_node.animation
	anim_node.animation = clip_name
	return true


## The vanilla "sit" clip also drives cam_box:position (camera drops to 0.9 m) and
## .:unconscious. A modded clip that only moves bones leaves the camera at standing
## height, so copy those two value tracks over before installing it.
func _augment_clip(clip: Animation, lib: AnimationLibrary) -> void:
	if clip == null or lib == null or not lib.has_animation("sit"):
		return
	var vanilla: Animation = lib.get_animation("sit")
	for t in vanilla.get_track_count():
		var path: NodePath = vanilla.track_get_path(t)
		var text := str(path)
		if text != "cam_box:position" and text != ".:unconscious":
			continue
		var type := vanilla.track_get_type(t)
		if clip.find_track(path, type) != -1:
			continue
		var idx := clip.add_track(type)
		clip.track_set_path(idx, path)
		clip.track_set_interpolation_type(idx, vanilla.track_get_interpolation_type(t))
		for k in vanilla.track_get_key_count(t):
			clip.track_insert_key(idx, vanilla.track_get_key_time(t, k), vanilla.track_get_key_value(t, k))
		ModLoaderLog.info("clip patched: %s copied from vanilla sit" % text, MMFN_LOG)


func _restore_clip(state: String) -> void:
	if not _patched.has(state):
		return
	var original: StringName = _patched[state]
	_patched.erase(state)
	if _tree == null:
		return
	var sm := _tree.tree_root as AnimationNodeStateMachine
	if sm == null or not sm.has_node(state):
		return
	var node := sm.get_node(state)
	if node is AnimationNodeAnimation:
		(node as AnimationNodeAnimation).animation = original


## True while the state the player is in is still the one driving this patch.
func _state_active(state: String) -> bool:
	if state == "sit":
		return _is_sitting()
	if state == "smile":
		if _player == null or not is_instance_valid(_player):
			return false
		return bool(_player.get("is_smiling"))
	return false


# ------------------------------------------------------------ dev: verify
func _state_anim(state: String) -> String:
	if _tree == null:
		return "?"
	var sm := _tree.tree_root as AnimationNodeStateMachine
	if sm == null or not sm.has_node(state):
		return "?"
	var node = sm.get_node(state)
	if node is AnimationNodeAnimation:
		return (node as AnimationNodeAnimation).animation
	return "?"


func _sit_state_anim() -> String:
	return _state_anim("sit")


## Feed one synthetic "any key" into the input system: the title screen only
## advances on real input events, not on polling.
func _poke_any_key() -> void:
	var press := InputEventKey.new()
	press.keycode = KEY_SPACE
	press.physical_keycode = KEY_SPACE
	press.pressed = true
	Input.parse_input_event(press)
	var release := InputEventKey.new()
	release.keycode = KEY_SPACE
	release.physical_keycode = KEY_SPACE
	release.pressed = false
	Input.parse_input_event(release)


func _log_v(tag: String, ok: bool, extra: String = "") -> void:
	ModLoaderLog.info("[verify] %s %s %s" % [tag, "PASS" if ok else "FAIL", extra], MMFN_LOG)


func _run_verify() -> void:
	_verify = true
	ModLoaderLog.info("[verify] start", MMFN_LOG)
	# the game sits on the title screen until a key arrives, so nudge it: this is
	# what makes the whole self test runnable without a human at the keyboard
	for i in 240:
		await get_tree().create_timer(0.5).timeout
		_bind_player()
		if _player_alive():
			break
		if i % 4 == 0:
			_poke_any_key()
	if _player == null:
		ModLoaderLog.warning("[verify] no player", MMFN_LOG)
		return
	await get_tree().create_timer(3.0).timeout

	# A) vanilla sit stays vanilla until DUCK SIT is picked
	_set_sitting(true)
	_travel("sit")
	await get_tree().process_frame
	_log_v("A1-vanilla-sit", _sit_state_anim() == "sit", "node=%s" % _sit_state_anim())

	# B) every clip move swaps the clip of its vanilla state, state name untouched
	var cbox := _player.get_node_or_null("cam_box") as Node3D
	for want in ["duck_sit", "v_sit", "chair_sit", "hi_everynia"]:
		var act := _find_action(want)
		if act.is_empty():
			_log_v("B-%s" % want, false, "action missing")
			continue
		var st := String(act.get("state", "sit"))
		_apply_action(act)
		await get_tree().create_timer(1.2).timeout
		var anim := _state_anim(st)
		_log_v("B-%s" % want, anim == want and _patched.has(st),
			"state=%s node=%s patched=%s" % [st, anim, str(_patched.has(st))])
		if bool(act.get("camera", false)):
			_log_v("B-%s-camera" % want, cbox != null and cbox.position.y < 1.1,
				"cam_box.y=%s" % (str(cbox.position.y) if cbox else "?"))
	var clip_tracks := 0
	if _tree != null:
		var ap := _player.get_node_or_null("anim_player") as AnimationPlayer
		if ap != null:
			var l := ap.get_animation_library("")
			if l != null and l.has_animation("duck_sit"):
				clip_tracks = l.get_animation("duck_sit").get_track_count()
	ModLoaderLog.info("[verify] duck_sit runtime tracks=%d" % clip_tracks, MMFN_LOG)

	# C) standing up puts every vanilla clip back, so the base game is untouched
	_set_sitting(false)
	_clear_flags()
	await get_tree().create_timer(0.3).timeout
	_log_v("C1-restored-on-stand", _patched.is_empty() and _sit_state_anim() == "sit",
		"node=%s patched=%s" % [_sit_state_anim(), str(_patched.keys())])

	# D) the wheel opens while the player is sitting
	_set_sitting(true)
	_travel("sit")
	await get_tree().create_timer(0.2).timeout
	var gate := _can_open()
	_on_key_down()
	await get_tree().create_timer(0.6).timeout
	var opened: bool = _radial != null
	_log_v("D1-open-while-sitting", opened, "gate=%s radial=%s sitting=%s" % [
		str(gate), str(opened), str(_is_sitting())])
	_on_key_up()
	await get_tree().create_timer(0.3).timeout
	_log_v("D2-closed-after-release", _radial == null and not _holding, "")


func _find_action(id: String) -> Dictionary:
	for a in _actions:
		if String((a as Dictionary).get("id", "")) == id:
			return a as Dictionary
	return {}


# ------------------------------------------------------------ dev: apply one move
func _run_action_test() -> void:
	# the game sits on the title screen until a key arrives, so nudge it: this is
	# what makes the whole self test runnable without a human at the keyboard
	for i in 240:
		await get_tree().create_timer(0.5).timeout
		_bind_player()
		if _player_alive():
			break
		if i % 4 == 0:
			_poke_any_key()
	if _player == null:
		ModLoaderLog.warning("test: no player after 60s", MMFN_LOG)
		return
	await get_tree().create_timer(14.0).timeout
	ModLoaderLog.info("test: before paused=%s sitting=%s" % [
		str(_player.get("is_paused")), str(_player.get("is_sitting"))], MMFN_LOG)
	for want in _test_id.split(","):
		var found := false
		for a in _actions:
			if String((a as Dictionary).get("id", "")) != want:
				continue
			found = true
			_apply_action(a as Dictionary)
			await get_tree().create_timer(0.6).timeout
			ModLoaderLog.info("test applied %s paused=%s smiling=%s sitting=%s" % [
				want, str(_player.get("is_paused")), str(_player.get("is_smiling")),
				str(_player.get("is_sitting"))], MMFN_LOG)
		if not found:
			ModLoaderLog.warning("test: no action '%s'" % want, MMFN_LOG)
		await get_tree().create_timer(3.0).timeout


# ------------------------------------------------------------ demo (screenshots)
func _run_demo() -> void:
	for round_i in 4:
		await get_tree().create_timer(14.0).timeout
		_open_radial()
		for i in 4:
			if _radial == null:
				break
			_hover = (round_i * 4 + i) % _slot_count()
			print("[wheel] demo hover %d" % _hover)
			await get_tree().create_timer(0.9).timeout
		_close_radial()


# ------------------------------------------------------------ selftest
func _run_selftest() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	print("[wheel] registry moves=%d ids=%s" % [_actions.size(), str(_ids())])
	var added: bool = register_action({"id": "selftest_move", "label": "TEST", "state": "sit"})
	var dup: bool = register_action({"id": "sit", "label": "DUP", "state": "sit"})
	print("[wheel] register ok=%s duplicate_rejected=%s" % [str(added), str(not dup)])
	_open_radial()
	await get_tree().process_frame
	print("[wheel] open visible=%s slots=%d" % [str(_radial != null and _radial.visible), _slot_count()])
	print("[wheel] player=%s tree=%s" % [str(_player != null), str(_tree != null)])
	for i in _slot_count():
		print("[wheel] slot %d = %s" % [i, _label_of(i)])
	_execute(_slot_count() - 1)
	_execute(2)
	_execute(0)
	await get_tree().process_frame
	_close_radial()
	await get_tree().process_frame
	print("[wheel] closed=%s" % str(_radial == null))


func _ids() -> String:
	var out := PackedStringArray()
	for a in _actions:
		out.append(String((a as Dictionary).get("id", "?")))
	return ", ".join(out)
