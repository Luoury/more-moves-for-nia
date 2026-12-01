extends Node
## More Moves for Nia — a hold-to-open move wheel.
##
## Every move reuses a vanilla animation state ("sit"/"smile") and only swaps the
## clip inside it, so the state name that goes over the network never changes.
## Each player node gets its own copies of the AnimationLibrary and the
## AnimationTree state machine before anything is swapped; the resources in the
## .tscn are shared between every Nia on screen, so patching them in place would
## repaint other players' characters too.

const MOD_DIR_NAME := "nianiania-MoreMovesForNia"
const MMFN_LOG := "nianiania-MoreMovesForNia:Main"
const REGISTRY_GROUP := "more_moves_registry"
const HOLD_MS := 350.0
const NET_PREFIX := "MOVENIA:"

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

const VEIL_COLOR := Color(0.74, 0.74, 0.77, 1.0)
const RING_COLOR := Color(0.86, 0.86, 0.88, 0.75)
const BG_COLOR := Color(0.02, 0.02, 0.02, 0.62)
const DIV_COLOR := Color(0.55, 0.55, 0.58, 0.45)
const TEXT_COLOR := Color(0.90, 0.90, 0.92, 1.0)
const TEXT_HOT := Color(1.0, 1.0, 1.0, 1.0)

var _mod_dir := ""
var _actions: Array = []
var _clips := {}

var _player: Node = null
var _tree: AnimationTree = null
var _lock_on := false

var _holding := false
var _press_ms := 0.0
var _layer: CanvasLayer = null
var _veil: ColorRect = null
var _radial: Control = null
var _hover := -1
var _open_ms := 0
var _time := 0.0
var _saved_mouse := 0
var _saved_paused := false

var _sent_id := ""
var _mp: Node = null
var _mp_wait := 0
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
	_connect_multiplayer()
	_mp_wait = 0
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
	if _radial != null:
		_radial.queue_redraw()
	return true


func get_actions() -> Array:
	return _actions.duplicate(true)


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


# ------------------------------------------------------------------ wheel input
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
		if _radial != null:
			var slot := _slot_under_pointer()
			_close()
			_execute(slot)


func _process(delta: float) -> void:
	_time += delta
	if _holding and _radial == null and Time.get_ticks_msec() - _press_ms >= HOLD_MS:
		if _can_open():
			_open()
		else:
			_holding = false
	if _radial != null and _phone_open():
		_close()
		return
	if _lock_on:
		_zero_motion()
	if _mp == null:
		_retry_mp()
	if _radial != null:
		if not _demo_mode:
			var h := _slot_under_pointer()
			if h != _hover:
				_hover = h
		if _veil != null:
			_veil.modulate.a = _pop()
		_radial.queue_redraw()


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


# --------------------------------------------------------------------- wheel UI
func _viewport_size() -> Vector2:
	# stretch mode is "viewport", so drawing space is always 640x480, not the
	# window size -- using the window size pushes the wheel off canvas in fullscreen
	return _radial.get_viewport_rect().size


func _open() -> void:
	if _radial != null:
		return
	_saved_mouse = int(Input.mouse_mode)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_saved_paused = bool(_player.get("is_paused"))
	_player.set("is_paused", true)

	_layer = CanvasLayer.new()
	_layer.layer = 128
	add_child(_layer)

	_veil = ColorRect.new()
	_veil.color = VEIL_COLOR
	_veil.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_veil.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_veil.modulate.a = 0.0
	_layer.add_child(_veil)

	_radial = Control.new()
	_radial.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_radial.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_radial.draw.connect(_draw)
	_layer.add_child(_radial)

	_hover = -1
	_open_ms = Time.get_ticks_msec()


func _close() -> void:
	if _layer != null:
		_layer.queue_free()
		_layer = null
	_radial = null
	_veil = null
	_hover = -1
	Input.mouse_mode = _saved_mouse
	if _alive():
		_player.set("is_paused", _saved_paused)


func _slot_count() -> int:
	return _actions.size() + 1


func _center() -> Vector2:
	return _viewport_size() * 0.5


func _radius() -> float:
	return min(_viewport_size().x, _viewport_size().y) * 0.30 + _slot_count() * 2.0


func _slot_angle(slot: int) -> float:
	return TAU * (float(slot) + 0.5) / float(_slot_count()) - PI * 0.5


func _slot_under_pointer() -> int:
	var d := _radial.get_local_mouse_position() - _center()
	if d.length() < _radius() * 0.35:
		return -1
	var ang := atan2(d.y, d.x) + PI * 0.5
	if ang < 0.0:
		ang += TAU
	return int(ang / TAU * float(_slot_count())) % _slot_count()


func _pop() -> float:
	var age := float(Time.get_ticks_msec() - _open_ms) / 165.0
	return clamp(1.0 - pow(1.0 - age, 3.0), 0.0, 1.0)


func _fade(c: Color, k: float) -> Color:
	return Color(c.r, c.g, c.b, c.a * k)


func _draw() -> void:
	if _radial == null:
		return
	var c := _center()
	var r := _radius() * (0.82 + 0.18 * _pop())
	var breath := 1.0 + 0.012 * sin(_time * 2.2)
	var n := _slot_count()

	_radial.draw_circle(c, r, _fade(BG_COLOR, _pop()))
	_radial.draw_arc(c, r, 0.0, TAU, 96, _fade(RING_COLOR, _pop()), 2.0, true)
	_radial.draw_arc(c, r * 0.42, 0.0, TAU, 64, _fade(DIV_COLOR, _pop()), 1.0, true)

	for i in n:
		var a0 := _slot_angle(i) - PI / float(n) + PI * 0.5
		var hot := i == _hover
		if hot:
			var rr := r * 0.96
			_radial.draw_arc(c, rr, a0, a0 + TAU / float(n) * 0.98, 24,
				_fade(Color(0.92, 0.92, 0.95, 0.16 * breath), _pop()), 12.0, true)
		var dir := Vector2.from_angle(_slot_angle(i))
		_radial.draw_line(c + dir * r * 0.42, c + dir * r, _fade(DIV_COLOR, _pop()), 1.0)
		var label := _label_of(i)
		var font := ThemeDB.fallback_font
		var size := 14
		var w := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
		var pos := c + dir * r * (0.72 if not hot else 0.75) - Vector2(w * 0.5, -size * 0.35)
		_radial.draw_string(font, pos, label, HORIZONTAL_ALIGNMENT_LEFT, -1, size,
			_fade(TEXT_HOT if hot else TEXT_COLOR, _pop()))


func _label_of(slot: int) -> String:
	if slot >= _actions.size():
		return "CLOSE"
	return String((_actions[slot] as Dictionary).get("label", "?"))


# --------------------------------------------------------------------- execute
func _execute(slot: int) -> void:
	if slot < 0 or slot >= _actions.size():
		return
	_apply(_actions[slot] as Dictionary)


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
	_send(id)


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
	var n := sm.get_node(state)
	return n as AnimationNodeAnimation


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


# ------------------------------------------------------------------ multiplayer
## The mp mod forwards chat lines to every client. Lines starting with "DO:" are
## already hidden from the chat bubble and unknown verbs are ignored, so a
## client without this mod simply drops our payload.
func _connect_multiplayer() -> void:
	var mp := get_tree().get_first_node_in_group("mp")
	if mp == null:
		return
	var client := _find_client(mp)
	if client == null or not client.has_signal("player_message"):
		return
	_mp = mp
	client.connect("player_message", _on_net_message)
	ModLoaderLog.info("multiplayer bridge attached", MMFN_LOG)


func _find_client(n: Node) -> Node:
	if n.has_signal("player_message"):
		return n
	for c in n.get_children():
		var hit := _find_client(c)
		if hit != null:
			return hit
	return null


func _retry_mp() -> void:
	_mp_wait += 1
	if _mp_wait >= 120:
		_mp_wait = 0
		_connect_multiplayer()


func _send(id: String) -> void:
	if id == _sent_id:
		return
	_sent_id = id
	var client := _find_client(_mp) if _mp != null else null
	if client == null or not client.has_method("send_chat_message"):
		return
	client.call("send_chat_message", "DO:" + NET_PREFIX + id)


func _on_net_message(player_id: int, message: String, _who: String) -> void:
	if not message.begins_with("DO:" + NET_PREFIX):
		return
	var puppet := _puppet(player_id)
	if puppet == null:
		return
	var inst: Node = puppet.get("nia_instance")
	if inst != null:
		_apply_remote(inst, message.substr(3 + NET_PREFIX.length()))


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


func _puppet(player_id: int) -> Node:
	var pm := _find_puppet_manager(_mp)
	if pm == null or not pm.has_method("get_puppet"):
		return null
	return pm.call("get_puppet", player_id)


func _find_puppet_manager(n: Node) -> Node:
	if n == null:
		return null
	if n.has_method("get_puppet"):
		return n
	for c in n.get_children():
		var hit := _find_puppet_manager(c)
		if hit != null:
			return hit
	return null


func _find_action(id: String) -> Dictionary:
	for a in _actions:
		if String((a as Dictionary).get("id", "")) == id:
			return a
	return {}


# --------------------------------------------------------------------- self test
func _selftest() -> void:
	_open()
	ModLoaderLog.info("selftest open visible=%s slots=%d" % [str(_radial != null), _slot_count()], MMFN_LOG)
	_close()


## Proves the isolation fix: patching one Nia must not change another one's clip.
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
	var local_before: Animation = ap_a.get_animation_library("").get_animation("sit")
	_apply_remote(dup, "duck_sit")
	var local_after: Animation = ap_a.get_animation_library("").get_animation("sit")
	var duck: Animation = load(_mod_dir.path_join("duck_sit.tres")) as Animation
	ModLoaderLog.info("mp-selftest shared_resource_intact=%s" % str(shared_lib.get_animation("sit") == shared_sit), MMFN_LOG)
	ModLoaderLog.info("mp-selftest remote: other_untouched=%s remote_is_duck=%s" % [
		str(local_after == local_before),
		str((ap_b.get_animation_library("").get_animation("sit") as Animation) == duck)], MMFN_LOG)
	dup.queue_free()


func _verify() -> void:
	if not await _await_player():
		ModLoaderLog.error("[verify] no player", MMFN_LOG)
		return
	var sit := _find_action("sit")
	_apply(sit)
	await get_tree().create_timer(1.0).timeout
	var duck := _find_action("duck_sit")
	var ok := _patch(_player, "sit", String(duck.get("clip", "")), true)
	ModLoaderLog.info("[verify] duck patch=%s" % str(ok), MMFN_LOG)
	var stand := _find_action("stand")
	_apply(stand)
	var restored: String = (_tree.tree_root as AnimationNodeStateMachine).get_node("sit").animation
	ModLoaderLog.info("[verify] restored=%s expect=sit" % restored, MMFN_LOG)


func _demo() -> void:
	await get_tree().create_timer(14.0).timeout
	while true:
		_open()
		for i in 4:
			_hover = i
			if _radial != null:
				_radial.queue_redraw()
			await get_tree().create_timer(0.9).timeout
		if _radial != null:
			_close()
		await get_tree().create_timer(14.0).timeout
