extends Node
## Thin bridge to the community multiplayer mod, if it is installed.
##
## It sends one extra chat line per move ("DO:MOVENIA:<id>") and, on the other
## side, turns that line back into "paint this move on that player's body".
## The mp mod already hides "DO:" lines from chat and ignores unknown verbs, so a
## client without this mod drops the message and keeps playing normally.

signal remote_move(inst: Node, id: String)

const PREFIX := "MOVENIA:"

var attached := false

var _mp: Node = null
var _wait := 0
var _sent := ""


func _process(_delta: float) -> void:
	if attached:
		return
	_wait += 1
	if _wait >= 120:
		_wait = 0
		_try_attach()


func _try_attach() -> void:
	var mp := get_tree().get_first_node_in_group("mp")
	if mp == null:
		return
	var client := _find_client(mp)
	if client == null or not client.has_signal("player_message"):
		return
	_mp = mp
	client.connect("player_message", _on_message)
	attached = true
	ModLoaderLog.info("multiplayer bridge attached", "nianiania-MoreMovesForNia:Main")


func send(id: String) -> void:
	if id == _sent:
		return
	_sent = id
	var client := _find_client(_mp) if _mp != null else null
	if client == null or not client.has_method("send_chat_message"):
		return
	client.call("send_chat_message", "DO:" + PREFIX + id)


func _on_message(player_id: int, message: String, _who: String) -> void:
	if not message.begins_with("DO:" + PREFIX):
		return
	var puppet := _puppet(player_id)
	if puppet == null:
		return
	var inst: Node = puppet.get("nia_instance")
	if inst != null:
		remote_move.emit(inst, message.substr(3 + PREFIX.length()))


func _find_client(n: Node) -> Node:
	if n == null:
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
	if n == null:
		return null
	if n.has_method("get_puppet"):
		return n
	for c in n.get_children():
		var hit := _find_puppet_manager(c)
		if hit != null:
			return hit
	return null
