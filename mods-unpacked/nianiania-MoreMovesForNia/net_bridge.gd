extends Node
## Thin bridge to the community multiplayer mod, if it is installed.
##
## It sends one extra chat line per move ("DO:MOVENIA:<id>") and, on the other
## side, turns that line back into "paint this move on that player's body".
## The mp mod already hides "DO:" lines from chat and ignores unknown verbs, so a
## client without this mod drops the message and keeps playing normally.
##
## The mp client is rebuilt on every (re)connect, so the bridge never caches it:
## it re-attaches whenever the cached node dies or loses the signal, and replays
## the last move once a new client is up. That is what keeps a pose alive across
## a disconnect instead of freezing the body on whatever it happened to show.

signal remote_move(inst: Node, id: String)

const PREFIX := "MOVENIA:"
const LOG := "nianiania-MoreMovesForNia:Net"

var attached := false

var _mp: Node = null
var _client: Node = null
var _wait := 0
var _sent := ""
var _last := ""


func _process(_delta: float) -> void:
	if attached and not _client_alive():
		_detach("client went away")
	if attached:
		return
	_wait += 1
	if _wait >= 120:
		_wait = 0
		_try_attach()


func _client_alive() -> bool:
	if _client == null or not is_instance_valid(_client):
		return false
	if not _client.is_inside_tree():
		return false
	if not _client.is_connected("player_message", _on_message):
		return false
	return true


func _detach(why: String) -> void:
	if _client != null and is_instance_valid(_client):
		if _client.is_connected("player_message", _on_message):
			_client.disconnect("player_message", _on_message)
	attached = false
	_client = null
	_sent = ""
	ModLoaderLog.info("[net] detached (%s)" % why, LOG)


func _try_attach() -> void:
	var mp := get_tree().get_first_node_in_group("mp")
	if mp == null:
		return
	var client := _find_client(mp)
	if client == null or not client.has_signal("player_message"):
		return
	_mp = mp
	_client = client
	client.connect("player_message", _on_message)
	attached = true
	ModLoaderLog.info("multiplayer bridge attached", "nianiania-MoreMovesForNia:Main")
	if _last != "":
		ModLoaderLog.info("[net] replay %s after reconnect" % _last, LOG)
		send(_last, true)


## force=true repeats a move that was already sent, which is how a pose survives
## a reconnect: the peer's puppet is brand new and has never heard about it.
func send(id: String, force: bool = false) -> void:
	if id == "":
		return
	if not force and id == _sent:
		return
	var client := _find_client(_mp) if _mp != null else _client
	if client == null or not client.has_method("send_chat_message"):
		ModLoaderLog.info("[net] send skipped (no client) id=%s" % id, LOG)
		return
	client.call("send_chat_message", "DO:" + PREFIX + id)
	_sent = id
	_last = id
	ModLoaderLog.info("[net] send id=%s force=%s" % [id, str(force)], LOG)


func _on_message(player_id: int, message: String, _who: String) -> void:
	if not message.begins_with("DO:"):
		return
	if not message.begins_with("DO:" + PREFIX):
		ModLoaderLog.info("[net] ignored other action: %s" % message.substr(0, 48), LOG)
		return
	var id := message.substr(3 + PREFIX.length())
	ModLoaderLog.info("[net] recv from=%d id=%s" % [player_id, id], LOG)
	var puppet := _puppet(player_id)
	if puppet == null:
		ModLoaderLog.warning("[net] no puppet for player %d (yet)" % player_id, LOG)
		return
	var inst: Node = puppet.get("nia_instance")
	if inst == null:
		ModLoaderLog.warning("[net] puppet %d has no nia_instance" % player_id, LOG)
		return
	remote_move.emit(inst, id)


func _find_client(n: Node) -> Node:
	if n == null or not is_instance_valid(n):
		return null
	if n.has_signal("player_message"):
		return n
	for c in n.get_children():
		var hit := _find_client(c)
		if hit != null:
			return hit
	return null


func _puppet(player_id: int) -> Node:
	var pm := _find_puppet_manager(_mp)
	if pm == null or not pm.has_method("get_puppet"):
		return null
	return pm.call("get_puppet", player_id)


func _find_puppet_manager(n: Node) -> Node:
	if n == null or not is_instance_valid(n):
		return null
	if n.has_method("get_puppet"):
		return n
	for c in n.get_children():
		var hit := _find_puppet_manager(c)
		if hit != null:
			return hit
	return null
