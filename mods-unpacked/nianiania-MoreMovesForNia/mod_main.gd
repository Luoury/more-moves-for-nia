extends Node
## More Moves for Nia -- the move table, the hold-to-open input and the patching.
##
## Every move reuses a vanilla animation state ("sit"/"smile") and only swaps the
## clip inside it, so the state name that travels over the network never changes.
## Each player node is given its own copies of the AnimationLibrary and the state
## machine before anything is swapped: the resources in the .tscn are shared by
## every Nia on screen, so patching them in place would repaint everyone else.

const WheelUI := preload("wheel_ui.gd")
const NetBridge := preload("net_bridge.gd")

const MOD_DIR_NAME := "nianiania-MoreMovesForNia"
const MMFN_LOG := "nianiania-MoreMovesForNia:Main"
const REGISTRY_GROUP := "more_moves_registry"
const HOLD_MS := 350.0

## id, label, state, clip_file, sitting, camera, lock, flag
const DEFAULT_ACTIONS: Array = [
	{"id": "duck_sit", "label": "DUCK SIT", "state": "sit", "sitting": true, "camera": true,
		"clip_file": "duck_sit.tres"},
	{"id": "v_sit", "label": "V SIT", "state": "sit", "sitting": true, "camera": true,
		"clip_file": "v_sit.tres"},
	{"id": "chair_sit", "label": "CHAIR SIT", "state": "sit", "sitting": true, "camera": true,
		"clip_file": "chair_sit.tres"},
	{"id": "hi_everynia", "label": "HI EVERY NIA", "state": "smile", "sitting": false, "camera": false,
		"clip_file": "hi_everynia.tres", "flag": {"name": "is_smiling", "value": true}},
	{"id": "sit", "label": "SIT", "state": "sit", "sitting": true, "camera": true},
	{"id": "smile", "label": "SMILE", "state": "smile", "sitting": false, "lock": true,
		"flag": {"name": "is_smiling", "value": true}},
	{"id": "stand", "label": "STAND", "state": "idle_walk_run", "sitting": false},
]

var _mod_dir := ""
var _actions: Array = []
var _clips := {}

var _player: Node = null
var _tree: AnimationTree = null
var _lock_on := false

var _wheel: CanvasLayer = null
var _net: Node = null

var _holding := false
var _press_ms := 0.0
var _saved_mouse := 0
var _saved_paused := false

var _demo_mode := false


func _init() -> void:
	_mod_dir = ModLoaderMod.get_unpacked_dir().path_join(MOD_DIR_NAME)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_demo_mode = "--radial-demo" in OS.get_cmdline_args()
	_actions = _default_actions()
	add_to_group(REGISTRY_GROUP)
	get_tree().node_added.connect(_on_node_added)
	_bind_player()

	_net = NetBridge.new()
	add_child(_net)
	_net.remote_move.connect(_apply_remote)

	ModLoaderLog.info("ready (moves=%d)" % _actions.size(), MMFN_LOG)

	if _arg("--radial-selftest"):
		_selftest()
	elif _arg("--radial-demo"):
		_demo()
	elif _arg("--wheel-verify"):
		_verify()
	elif _arg("--mp-selftest"):
		_mp_selftest()


func _arg(name: String) -> bool:
	return name in OS.get_cmdline_args()


func _default_actions() -> Array:
	var out: Array = []
	for a in DEFAULT_ACTIONS:
		var e: Dictionary = (a as Dictionary).duplicate(true)
		if e.has("clip_file"):
			e["clip"] = _mod_dir.path_join(String(e["clip_file"]))
			e.erase("clip_file")
		out.append(e)
	return out


# ------------------------------------------------------------------ public API
func register_action(entry: Dictionary) -> bool:
	for key in ["id", "label", "state"]:
		if not entry.has(key):
			ModLoaderLog.warning("register_action: missing '%s'" % key, MMFN_LOG)
			return false
	for a in _actions:
		if String((a as Dictionary).get("id", "")) == String(entry["id"]):
			ModLoaderLog.warning("register_action: duplicate id '%s'" % entry["id"], MMFN_LOG)
			return false
	_actions.append(entry.duplicate(true))
	if _wheel != null:
		_wheel.labels = _labels()
	return true


func get_actions() -> Array:
	return _actions.duplicate(true)


func _labels() -> Array:
	var out: Array = []
	for a in _actions:
		out.append(String((a as Dictionary).get("label", "?")))
	return out


# --------------------------------------------------------------------- player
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
	n.tree_exited.connect(func() -> void:
		if _player == n:
			_player = null
			_tree = null)
	ModLoaderLog.info("player bound: %s" % n.name, MMFN_LOG)


func _alive() -> bool:
	return _player != null and is_instance_valid(_player) and _player.is_inside_tree()


func _is_sitting() -> bool:
	return _alive() and bool(_player.get("is_sitting"))


func _phone_open() -> bool:
	if not _alive():
		return false
	var pm := _player.get_node_or_null("pause_menu")
	return pm != null and (pm as CanvasItem).visible


# ---------------------------------------------------------------------- input
func _input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or key.physical_keycode != KEY_QUOTELEFT or key.echo:
		return
	if key.pressed:
		if not _holding:
			_holding = true
			_press_ms = Time.get_ticks_msec()
	elif _holding:
		_holding = false
		if _wheel != null and _wheel.is_open():
			var slot: int = _wheel.hover
			var labels := _labels()
			_close()
			if slot >= 0 and slot < labels.size():
				_apply(_actions[slot] as Dictionary)


func _process(_delta: float) -> void:
	if _holding and (_wheel == null or not _wheel.is_open()) and Time.get_ticks_msec() - _press_ms >= HOLD_MS:
		if _can_open():
			_open()
		else:
			_holding = false
	if _wheel != null and _wheel.is_open() and _phone_open():
		_close()
	if _lock_on:
		_zero_motion()


func _can_open() -> bool:
	if not _alive():
		return _deny("no player")
	if _phone_open():
		return _deny("phone open")
	# sleeping on a bed sets unconscious; sitting must still reach the wheel
	if bool(_player.get("unconscious")) and not _is_sitting():
		return _deny("player unconscious")
	var game := get_node_or_null("/root/game")
	if game == null or game.get("active_stage") == null:
		return _deny("no active stage")
	if bool(game.get("transing")):
		return _deny("game transitioning")
	return true


func _deny(why: String) -> bool:
	ModLoaderLog.info("wheel blocked: %s" % why, MMFN_LOG)
	return false


# ------------------------------------------------------------------- wheel I/O
func _open() -> void:
	if _wheel != null and _wheel.is_open():
		return
	_saved_mouse = int(Input.mouse_mode)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if _alive():
		_saved_paused = bool(_player.get("is_paused"))
		_player.set("is_paused", true)

	_wheel = WheelUI.new()
	_wheel.demo = _demo_mode
	_wheel.labels = _labels()
	add_child(_wheel)
	_wheel.open()


func _close() -> void:
	if _wheel != null:
		_wheel.queue_free()
		_wheel = null
	Input.mouse_mode = _saved_mouse
	if _alive():
		_player.set("is_paused", _saved_paused)


# --------------------------------------------------------------------- execute
func _apply(a: Dictionary) -> void:
	var id := String(a.get("id", "?"))
	var state := String(a.get("state", "sit"))
	var clip := String(a.get("clip", ""))
	var sitting := bool(a.get("sitting", state == "sit"))

	if _alive():
		_restore_all_but(state)
		var ok := clip != "" and _patch(_player, state, clip, bool(a.get("camera", sitting)))
		if clip != "" and not ok:
			ModLoaderLog.warning("%s: clip %s failed, vanilla" % [id, clip], MMFN_LOG)
		_set_lock(bool(a.get("lock", false)))
		_player.set("is_sitting", sitting)
		_player.set("is_smiling", false)
		_flag(a)
		_travel(state)
	ModLoaderLog.info("%s -> %s" % [id, state], MMFN_LOG)
	_net.send(id)


func _travel(state: String) -> void:
	if _tree != null:
		var pb = _tree.get("parameters/playback")
		if pb != null:
			pb.call("travel", state)


func _flag(a: Dictionary) -> void:
	if not a.has("flag") or not _alive():
		return
	var f: Dictionary = a["flag"]
	_player.set(String(f.get("name", "")), bool(f.get("value", true)))


func _set_lock(on: bool) -> void:
	_lock_on = on
	if on:
		_zero_motion()


## Stops walking without touching is_paused, so the camera keeps working.
func _zero_motion() -> void:
	if not _alive():
		return
	for a in ["left", "right", "up", "down", "run", "jump"]:
		if Input.is_action_pressed(a):
			Input.action_release(a)
	_player.set("_walk_vel", Vector3.ZERO)
	var v: Vector3 = _player.get("velocity")
	_player.set("velocity", Vector3(0.0, v.y, 0.0))


# ------------------------------------------------------- per-instance patching
## Give this one player node its own AnimationLibrary and state machine. Both are
## resources owned by the .tscn, so every Nia in the scene shares them; without
## this copy a swap on the local player also repaints every remote puppet.
func _isolate(p: Node) -> AnimationPlayer:
	var ap := p.get_node_or_null("anim_player") as AnimationPlayer
	if ap == null:
		return null
	var lib := ap.get_animation_library("")
	if lib != null and not lib.has_meta("mmfn_own"):
		var copy := lib.duplicate()
		copy.set_meta("mmfn_own", true)
		ap.remove_animation_library("")
		ap.add_animation_library("", copy)
	var tree := p.get_node_or_null("anim_tree") as AnimationTree
	if tree != null and tree.tree_root != null and not tree.tree_root.has_meta("mmfn_own"):
		var root := tree.tree_root.duplicate(true)
		root.set_meta("mmfn_own", true)
		tree.tree_root = root
	return ap


func _state_node(tree: AnimationTree, state: String) -> AnimationNodeAnimation:
	if tree == null:
		return null
	var sm := tree.tree_root as AnimationNodeStateMachine
	if sm == null or not sm.has_node(state):
		return null
	return sm.get_node(state) as AnimationNodeAnimation


func _patch(p: Node, state: String, clip_path: String, with_camera: bool) -> bool:
	var tree := p.get_node_or_null("anim_tree") as AnimationTree
	if tree == null or not ResourceLoader.exists(clip_path):
		return false
	var clip = load(clip_path)
	if not (clip is Animation):
		return false
	var ap := _isolate(p)
	if ap == null:
		return false
	var lib := ap.get_animation_library("")
	var node := _state_node(tree, state)
	if lib == null or node == null:
		return false
	var key := "%d:%s" % [p.get_instance_id(), state]
	if not _clips.has(key):
		_clips[key] = node.animation
	if with_camera:
		_augment(clip, lib)
	if lib.has_animation(state):
		lib.remove_animation(state)
	lib.add_animation(state, clip)
	node.animation = state
	return true


func _restore(p: Node, state: String) -> void:
	var key := "%d:%s" % [p.get_instance_id(), state]
	if not _clips.has(key):
		return
	var tree := p.get_node_or_null("anim_tree") as AnimationTree
	var node := _state_node(tree, state)
	if node != null:
		node.animation = String(_clips[key])
	_clips.erase(key)


func _restore_all_but(state: String) -> void:
	var mine := "%d:" % _player.get_instance_id()
	for k in _clips.keys():
		var key := String(k)
		if key.begins_with(mine) and key.substr(mine.length()) != state:
			_restore(_player, key.substr(mine.length()))


## The vanilla sit clip also drives cam_box:position (camera drops to 0.9 m) and
## .:unconscious; a bones-only clip would leave the camera at standing height.
func _augment(clip: Animation, lib: AnimationLibrary) -> void:
	if not lib.has_animation("sit") or lib.get_animation("sit") == clip:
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


# ------------------------------------------------------------------ remote side
## Paint one received move onto one remote body. Never touches the local player.
func _apply_remote(inst: Node, id: String) -> void:
	var act := _find_action(id)
	if act.is_empty():
		return
	var state := String(act.get("state", "sit"))
	var clip := String(act.get("clip", ""))
	if clip == "":
		_restore(inst, state)
		return
	_patch(inst, state, clip, false)
	# the puppet may already be playing that state; restart it so the new clip shows
	var tree := inst.get_node_or_null("anim_tree") as AnimationTree
	if tree != null:
		var pb = tree.get("parameters/playback")
		if pb != null and String(pb.get_current_node()) == state and pb.has_method("start"):
			pb.call("start", state)


func _find_action(id: String) -> Dictionary:
	for a in _actions:
		if String((a as Dictionary).get("id", "")) == id:
			return a
	return {}


# --------------------------------------------------------------------- self test
func _selftest() -> void:
	_open()
	ModLoaderLog.info("selftest open visible=%s slots=%d veil_blend=%d" % [
		str(_wheel != null), _wheel.slot_count(), _wheel.veil_blend_mode()], MMFN_LOG)
	_close()


func _await_player() -> bool:
	for i in 240:
		if _alive():
			return true
		if i % 4 == 0:
			_poke()
		await get_tree().create_timer(0.5).timeout
	return false


## Automated runs start on the title screen; a synthetic space press gets past it.
func _poke() -> void:
	for pressed in [true, false]:
		var ev := InputEventKey.new()
		ev.keycode = KEY_SPACE
		ev.physical_keycode = KEY_SPACE
		ev.unicode = 32
		ev.pressed = pressed
		Input.parse_input_event(ev)


## Proves the isolation fix: patching one Nia must not change another one's clip.
func _mp_selftest() -> void:
	if not await _await_player():
		ModLoaderLog.error("mp-selftest: no player", MMFN_LOG)
		return
	var a: Node = _player
	var dup := a.duplicate()
	add_child(dup)
	var ap_a := a.get_node("anim_player") as AnimationPlayer
	var ap_b := dup.get_node("anim_player") as AnimationPlayer
	var shared_lib: AnimationLibrary = ap_a.get_animation_library("")
	var shared_sit: Animation = shared_lib.get_animation("sit")
	var sit_a: Animation = ap_a.get_animation_library("").get_animation("sit")
	var sit_b: Animation = ap_b.get_animation_library("").get_animation("sit")
	var ok := _patch(dup, "sit", _mod_dir.path_join("duck_sit.tres"), false)
	var sit_a2: Animation = ap_a.get_animation_library("").get_animation("sit")
	var sit_b2: Animation = ap_b.get_animation_library("").get_animation("sit")
	ModLoaderLog.info("mp-selftest patch=%s lib_shared=%s other_changed=%s target_changed=%s" % [
		str(ok),
		str(ap_a.get_animation_library("") == ap_b.get_animation_library("")),
		str(sit_a2 != sit_a),
		str(sit_b2 != sit_b)], MMFN_LOG)
	_apply_remote(dup, "duck_sit")
	var local_after: Animation = ap_a.get_animation_library("").get_animation("sit")
	var duck: Animation = load(_mod_dir.path_join("duck_sit.tres")) as Animation
	ModLoaderLog.info("mp-selftest shared_resource_intact=%s" % str(shared_lib.get_animation("sit") == shared_sit), MMFN_LOG)
	ModLoaderLog.info("mp-selftest remote: other_untouched=%s remote_is_duck=%s" % [
		str(local_after == sit_a2),
		str((ap_b.get_animation_library("").get_animation("sit") as Animation) == duck)], MMFN_LOG)
	dup.queue_free()


func _verify() -> void:
	if not await _await_player():
		ModLoaderLog.error("[verify] no player", MMFN_LOG)
		return
	_apply(_find_action("sit"))
	await get_tree().create_timer(1.0).timeout
	var ok := _patch(_player, "sit", String(_find_action("duck_sit").get("clip", "")), true)
	ModLoaderLog.info("[verify] duck patch=%s" % str(ok), MMFN_LOG)
	_apply(_find_action("stand"))
	var restored: String = (_tree.tree_root as AnimationNodeStateMachine).get_node("sit").animation
	ModLoaderLog.info("[verify] restored=%s expect=sit" % restored, MMFN_LOG)


func _demo() -> void:
	await get_tree().create_timer(14.0).timeout
	while true:
		_open()
		for i in 4:
			if _wheel != null:
				_wheel.hover = i
			await get_tree().create_timer(0.9).timeout
		_close()
		await get_tree().create_timer(14.0).timeout
