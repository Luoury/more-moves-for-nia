extends Node
## More Moves for Nia -- the move table, the hold-to-open input and the state work.
##
## Every move is its own animation state ("duck_sit", "v_sit", ...) that this mod
## registers at runtime inside the state machine of each Nia on screen. The vanilla
## states ("sit", "smile") are never modified, so picking SIT can never leave a
## duck pose behind.
##
## A client without this mod has no such states: it receives the state name, does
## not know it, and simply keeps its current pose ("stands still") -- no error, no
## crash, no weird replacement.

const WheelUI := preload("wheel_ui.gd")
const NetBridge := preload("net_bridge.gd")

const MOD_DIR_NAME := "nianiania-MoreMovesForNia"
const MMFN_LOG := "nianiania-MoreMovesForNia:Main"
const REGISTRY_GROUP := "more_moves_registry"
const HOLD_MS := 350.0
## Custom clips live in this extra library so the "" library stays 100% vanilla.
const CLIP_LIB := "mmfn"
## Same blend the game uses between its own states.
const XFADE_TIME := 0.3

## id, label, state, clip_file, sitting, camera, lock, flag
const DEFAULT_ACTIONS: Array = [
	{"id": "duck_sit", "label": "DUCK SIT", "state": "duck_sit", "sitting": true, "camera": true,
		"clip_file": "duck_sit.tres"},
	{"id": "v_sit", "label": "V SIT", "state": "v_sit", "sitting": true, "camera": true,
		"clip_file": "v_sit.tres"},
	{"id": "chair_sit", "label": "CHAIR SIT", "state": "chair_sit", "sitting": true, "camera": true,
		"clip_file": "chair_sit.tres"},
	{"id": "hi_everynia", "label": "HI EVERY NIA", "state": "hi_everynia", "sitting": false, "camera": false,
		"clip_file": "hi_everynia.tres", "flag": {"name": "is_smiling", "value": true}},
	{"id": "sit", "label": "SIT", "state": "sit", "sitting": true, "camera": true},
	{"id": "smile", "label": "SMILE", "state": "smile", "sitting": false, "lock": true,
		"flag": {"name": "is_smiling", "value": true}},
	{"id": "stand", "label": "STAND", "state": "idle_walk_run", "sitting": false},
]

var _mod_dir := ""
var _actions: Array = []

var _player: Node = null
var _tree: AnimationTree = null
var _lock_on := false
## Name of the custom state we are in right now, "" while in a vanilla one.
var _custom := ""
## While this timestamp is in the future, a sit toggled by the game is reverted:
## pressing 1 to leave a custom pose must not drop us into the vanilla sit.
var _sit_guard := 0

var _cam_default := 1.2
var _cam_saved := false

var _wheel: CanvasLayer = null
var _net: Node = null
var _hb: Timer = null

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
	_hb = Timer.new()
	_hb.wait_time = 4.0
	_hb.autostart = true
	add_child(_hb)
	_hb.timeout.connect(_on_heartbeat)

	ModLoaderLog.info("ready (moves=%d)" % _actions.size(), MMFN_LOG)

	if _arg("--radial-selftest"):
		_selftest()
	elif _arg("--radial-demo"):
		_demo()
	elif _arg("--wheel-verify"):
		_verify()
	elif _arg("--mp-selftest"):
		_mp_selftest()
	elif _arg("--state-test"):
		_state_test()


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


# ---------------------------------------------------------------------- player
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
	var node := n
	n.tree_exited.connect(func() -> void:
		if _player == node:
			_player = null
			_tree = null
			_custom = "")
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


# ----------------------------------------------------------------------- input
func _input(event: InputEvent) -> void:
	# the vanilla sit key also steps out of a custom pose instead of switching to
	# the vanilla sit -- the guard below undoes the toggle the game applies anyway
	if _custom != "" and event.is_action_pressed("sit"):
		_sit_guard = Time.get_ticks_msec() + 400
		_exit_custom()
		return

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
			var count := _actions.size()
			_close()
			if slot >= 0 and slot < count:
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
	if _sit_guard != 0 and Time.get_ticks_msec() < _sit_guard and _custom == "":
		if _alive() and bool(_player.get("is_sitting")):
			_player.set("is_sitting", false)
			_travel("idle_walk_run")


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


# -------------------------------------------------------------------- wheel I/O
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


# ---------------------------------------------------------------------- execute
func _apply(a: Dictionary) -> void:
	var id := String(a.get("id", "?"))
	var state := String(a.get("state", "sit"))
	var clip := String(a.get("clip", ""))
	var sitting := bool(a.get("sitting", state == "sit"))

	if _alive():
		if clip != "":
			_capture_cam()
			if _ensure_states(_player) == null:
				ModLoaderLog.warning("%s: could not register state %s" % [id, state], MMFN_LOG)
			_custom = state
			_sit_guard = 0
		else:
			_custom = ""
			_reset_cam()
		_set_lock(bool(a.get("lock", false)))
		_player.set("is_sitting", sitting)
		_player.set("is_smiling", false)
		_flag(a)
		_travel(state)
		_body_low(_player, clip != "" and sitting)
	ModLoaderLog.info("%s -> %s" % [id, state], MMFN_LOG)
	_net.send(id)


## Leave a custom pose: back to idle, flags off, camera height restored.
## The peer's body is rebuilt on every reconnect and its first state packet only
## arrives when something changes, so the current pose is restated every few
## seconds. Cheap (one chat line) and it makes a disconnect a non-event.
func _on_heartbeat() -> void:
	if _custom != "":
		_net.send(_custom, true)


func _exit_custom() -> void:
	if _custom == "":
		return
	_custom = ""
	if not _alive():
		return
	_player.set("is_sitting", false)
	_player.set("is_smiling", false)
	_set_lock(false)
	_travel("idle_walk_run")
	_reset_cam()
	_body_low(_player, false)


func _capture_cam() -> void:
	if _cam_saved or not _alive():
		return
	var c := _player.get_node_or_null("cam_box") as Node3D
	if c != null:
		_cam_default = c.position.y
		_cam_saved = true


func _reset_cam() -> void:
	if not _cam_saved or not _alive():
		return
	var c := _player.get_node_or_null("cam_box") as Node3D
	if c != null:
		c.position.y = _cam_default


func _travel(state: String) -> void:
	if _tree == null:
		return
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


# --------------------------------------------------------- per-instance states
## Register one state per move inside this body's own state machine. The state
## machine and its library are resources owned by the .tscn, i.e. shared by every
## Nia on screen, so each body gets its own copies first.
func _ensure_states(p: Node) -> AnimationTree:
	var tree := p.get_node_or_null("anim_tree") as AnimationTree
	# the tree plays through whatever AnimationPlayer it points at, which is not
	# always the sibling of the same name (puppets are wrappers around nia.tscn)
	var ap := _tree_player(tree)
	if ap == null:
		ap = p.get_node_or_null("anim_player") as AnimationPlayer
	if tree == null or ap == null or tree.tree_root == null:
		return null
	# States are added to the state machine in place, never by swapping tree_root:
	# AnimationTree caches its playback object when the tree is first used, so a
	# replaced root leaves every cached playback (this mod's, the game's and the
	# multiplayer puppet's) talking to a dead node and travel() silently does nothing.
	var sm := tree.tree_root as AnimationNodeStateMachine
	if sm == null:
		return null

	var lib := ap.get_animation_library(CLIP_LIB)
	if lib == null:
		lib = AnimationLibrary.new()
		ap.add_animation_library(CLIP_LIB, lib)

	var vanilla := ap.get_animation_library("")
	for a in _actions:
		var clip_path := String((a as Dictionary).get("clip", ""))
		if clip_path == "":
			continue
		var state := String(a.get("state", ""))
		if state == "":
			continue
		if not lib.has_animation(state):
			var clip = load(clip_path)
			if not (clip is Animation):
				ModLoaderLog.warning("clip missing: %s" % clip_path, MMFN_LOG)
				continue
			if bool(a.get("camera", false)):
				_augment(clip, vanilla)
			lib.add_animation(state, clip)
		if not sm.has_node(state):
			var node := AnimationNodeAnimation.new()
			node.animation = CLIP_LIB + "/" + state
			sm.add_node(state, node, Vector2.ZERO)
	_ensure_transitions(sm)
	return tree


func _tree_player(tree: AnimationTree) -> AnimationPlayer:
	if tree == null:
		return null
	var path: NodePath = tree.get("anim_player")
	if path == NodePath() or str(path) == "":
		return null
	var n := tree.get_node_or_null(path)
	return n as AnimationPlayer


## travel() blends through the transition it uses, so every edge we may take has
## to exist with the game's own 0.3 s xfade. The edges are marked AUTO with the
## expression `false`, i.e. they never fire on their own -- travel() is the only
## thing that walks them -- so vanilla behaviour is unchanged.
func _ensure_transitions(sm: AnimationNodeStateMachine) -> void:
	var all: Array = ["idle_walk_run", "sit", "smile"]
	for a in _actions:
		var state := String((a as Dictionary).get("state", ""))
		if String((a as Dictionary).get("clip", "")) != "" and not all.has(state):
			all.append(state)
	for from in all:
		for to in all:
			if from == to or not sm.has_node(from) or not sm.has_node(to):
				continue
			if not _is_custom(from) and not _is_custom(to):
				continue
			if _transition_index(sm, from, to) != -1:
				continue
			var edge := AnimationNodeStateMachineTransition.new()
			edge.xfade_time = XFADE_TIME
			edge.advance_mode = AnimationNodeStateMachineTransition.ADVANCE_MODE_AUTO
			edge.advance_expression = "false"
			sm.add_transition(from, to, edge)

func _is_custom(state: String) -> bool:
	for a in _actions:
		if String((a as Dictionary).get("state", "")) == state:
			return String((a as Dictionary).get("clip", "")) != ""
	return false


func _transition_index(sm: AnimationNodeStateMachine, from: String, to: String) -> int:
	for i in sm.get_transition_count():
		if str(sm.get_transition_from(i)) == from and str(sm.get_transition_to(i)) == to:
			return i
	return -1


## The vanilla sit clip also drives cam_box:position (the camera drops to 0.9 m)
## and .:unconscious; a bones-only clip would leave the camera at standing height.
func _augment(clip: Animation, vanilla: AnimationLibrary) -> void:
	if vanilla == null or not vanilla.has_animation("sit"):
		return
	var src: Animation = vanilla.get_animation("sit")
	if src == clip:
		return
	for t in src.get_track_count():
		var path: NodePath = src.track_get_path(t)
		var text := str(path)
		if text != "cam_box:position" and text != ".:unconscious":
			continue
		var type := src.track_get_type(t)
		if clip.find_track(path, type) != -1:
			continue
		var idx := clip.add_track(type)
		clip.track_set_path(idx, path)
		clip.track_set_interpolation_type(idx, src.track_get_interpolation_type(t))
		for k in src.track_get_key_count(t):
			clip.track_insert_key(idx, src.track_get_key_time(t, k), src.track_get_key_value(t, k))


## Sitting drops the body, so the capsule has to drop with it, otherwise the head
## still collides with doorways while the character sits on the floor. Values are
## the same ones the multiplayer puppet uses for the vanilla sit (0.8 / 0.41).
func _body_low(p: Node, low: bool) -> void:
	if p == null:
		return
	var c := p.get_node_or_null("collider") as CollisionShape3D
	if c == null or not (c.shape is CapsuleShape3D):
		return
	if not c.has_meta("mmfn_capsule"):
		c.shape = c.shape.duplicate()
		c.set_meta("mmfn_capsule", true)
	var cap := c.shape as CapsuleShape3D
	cap.height = 0.8 if low else 1.3
	c.position.y = 0.41 if low else 0.66


# ----------------------------------------------------------------- remote side
## Paint one received move onto one remote body. Never touches the local player.
## A client without this mod has no such state, so its travel() is a no-op and the
## body just keeps its pose.
func _apply_remote(inst: Node, id: String) -> void:
	var act := _find_action(id)
	if act.is_empty():
		ModLoaderLog.warning("[net] apply: unknown id %s" % id, MMFN_LOG)
		return
	var state := String(act.get("state", "sit"))
	var tree: AnimationTree = null
	if String(act.get("clip", "")) != "":
		tree = _ensure_states(inst)
	else:
		tree = inst.get_node_or_null("anim_tree") as AnimationTree
	ModLoaderLog.info("[net] apply id=%s state=%s inst=%s tree=%s" % [
		id, state, str(inst.get_path()) if inst != null else "null",
		str(tree != null)], MMFN_LOG)
	if tree == null:
		return
	var ap := _tree_player(tree)
	var has := false
	if ap != null:
		var l := ap.get_animation_library(CLIP_LIB)
		has = l != null and l.has_animation(state)
	ModLoaderLog.info("[net] player=%s clip_ok=%s" % [
		str(ap.get_path()) if ap != null else "null", str(has)], MMFN_LOG)
	var sm := tree.tree_root as AnimationNodeStateMachine
	ModLoaderLog.info("[net] states=%d has_state=%s" % [
		sm.get_node_list().size() if sm != null else -1,
		str(sm != null and sm.has_node(state))], MMFN_LOG)
	var pb = tree.get("parameters/playback")
	if pb != null:
		pb.call("travel", state)
		_body_low(inst, String(act.get("clip", "")) != "" and bool(act.get("sitting", true)))
		ModLoaderLog.info("[net] travel %s -> now %s" % [state, str(pb.get_current_node())], MMFN_LOG)
		_follow_up(pb, state)


func _follow_up(pb: Variant, state: String) -> void:
	await get_tree().create_timer(0.45).timeout
	if pb != null:
		ModLoaderLog.info("[net] after 0.45s %s -> %s" % [state, str(pb.get_current_node())], MMFN_LOG)


func _find_action(id: String) -> Dictionary:
	for a in _actions:
		if String((a as Dictionary).get("id", "")) == id:
			return a
	return {}


# -------------------------------------------------------------------- self test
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


func _current() -> String:
	if _tree == null:
		return ""
	var pb = _tree.get("parameters/playback")
	if pb == null:
		return ""
	return str(pb.get_current_node())


## Proves the vanilla states stay vanilla and the custom states really register.
func _capsule() -> String:
	var c := _player.get_node_or_null("collider") as CollisionShape3D
	if c == null or not (c.shape is CapsuleShape3D):
		return "n/a"
	return "%s@%s" % [str((c.shape as CapsuleShape3D).height), str(c.position.y)]


func _state_test() -> void:
	if not await _await_player():
		ModLoaderLog.error("[state] no player", MMFN_LOG)
		return
	var before: Animation = _vanilla_sit()
	_apply(_find_action("duck_sit"))
	await get_tree().create_timer(0.6).timeout
	var sm := _tree.tree_root as AnimationNodeStateMachine
	var edge := _transition_index(sm, "duck_sit", "sit")
	var xf := "n/a"
	if edge >= 0 and sm.has_method("get_transition"):
		var tr = sm.get_transition(edge)
		if tr != null:
			xf = str(tr.xfade_time)
	ModLoaderLog.info("[state] edges=%d duck->sit=%d xfade=%s" % [
		sm.get_transition_count(), edge, xf], MMFN_LOG)
	ModLoaderLog.info("[state] duck has_state=%s current=%s vanilla_untouched=%s capsule=%s" % [
		str(sm.has_node("duck_sit")), _current(), str(_vanilla_sit() == before), _capsule()], MMFN_LOG)

	_apply(_find_action("sit"))
	await get_tree().create_timer(0.6).timeout
	ModLoaderLog.info("[state] sit current=%s custom='%s' vanilla_untouched=%s" % [
		_current(), _custom, str(_vanilla_sit() == before)], MMFN_LOG)

	_apply(_find_action("duck_sit"))
	await get_tree().create_timer(0.6).timeout
	_exit_custom()
	await get_tree().create_timer(0.6).timeout
	ModLoaderLog.info("[state] exit current=%s custom='%s' cam=%s capsule=%s" % [
		_current(), _custom, str(_cam_y()), _capsule()], MMFN_LOG)


func _cam_y() -> float:
	if not _alive():
		return -1.0
	var c := _player.get_node_or_null("cam_box") as Node3D
	return c.position.y if c != null else -1.0


func _vanilla_sit() -> Animation:
	if not _alive():
		return null
	var ap := _player.get_node_or_null("anim_player") as AnimationPlayer
	if ap == null:
		return null
	var lib := ap.get_animation_library("")
	if lib == null or not lib.has_animation("sit"):
		return null
	return lib.get_animation("sit")


func _mp_selftest() -> void:
	if not await _await_player():
		ModLoaderLog.error("mp-selftest: no player", MMFN_LOG)
		return
	var a: Node = _player
	var packed: PackedScene = load("res://resource/nia.tscn")
	var dup: Node = packed.instantiate()
	dup.name = "mmfn_test"
	a.get_parent().add_child(dup)
	await get_tree().create_timer(0.2).timeout
	var ap_a := a.get_node("anim_player") as AnimationPlayer
	var ap_b := dup.get_node("anim_player") as AnimationPlayer
	var ok_local := _ensure_states(a) != null
	var ok_dup := _ensure_states(dup) != null
	var lib_a := ap_a.get_animation_library(CLIP_LIB)
	var lib_b := ap_b.get_animation_library(CLIP_LIB)
	ModLoaderLog.info("mp-selftest local=%s dup=%s libs_separate=%s vanilla_clean=%s" % [
		str(ok_local), str(ok_dup),
		str(lib_a != null and lib_b != null and lib_a != lib_b),
		str(not ap_a.get_animation_library("").has_animation("duck_sit"))], MMFN_LOG)
	_apply_remote(dup, "duck_sit")
	await get_tree().create_timer(0.4).timeout
	var dup_pb = dup.get_node("anim_tree").get("parameters/playback")
	ModLoaderLog.info("mp-selftest remote=%s local=%s" % [
		str(dup_pb.get_current_node()), _current()], MMFN_LOG)
	dup.queue_free()


func _verify() -> void:
	if not await _await_player():
		ModLoaderLog.error("[verify] no player", MMFN_LOG)
		return
	_apply(_find_action("sit"))
	await get_tree().create_timer(0.8).timeout
	var sit_state := _current()
	_apply(_find_action("duck_sit"))
	await get_tree().create_timer(0.8).timeout
	var duck_state := _current()
	_apply(_find_action("sit"))
	await get_tree().create_timer(0.8).timeout
	var back := _current()
	_exit_custom()
	await get_tree().create_timer(0.8).timeout
	ModLoaderLog.info("[verify] sit=%s duck=%s back=%s custom='%s' cam=%s" % [
		sit_state, duck_state, back, _custom, str(_cam_y())], MMFN_LOG)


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
