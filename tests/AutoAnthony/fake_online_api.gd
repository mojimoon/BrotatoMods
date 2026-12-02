extends Node

# BrotatoOnline 公开 API（scripts/brotato_online_api.gd）的替身：只实现东尼算法用到的部分，记录发出的消息

signal phase_changed(old_phase, new_phase, context)
signal mod_message_received(mod_id, route, payload, meta)

var online := true
var host := true
var sent: Array = []	# [kind, mod_id, route, payload]


func is_online() -> bool:
	return online


func is_host() -> bool:
	return online and host


func is_client() -> bool:
	return online and not host


func broadcast(mod_id: String, route: String, payload: Dictionary, _options: Dictionary = {}) -> bool:
	sent.push_back(["broadcast", mod_id, route, payload.duplicate(true)])
	return true


func send_to_host(mod_id: String, route: String, payload: Dictionary, _options: Dictionary = {}) -> bool:
	sent.push_back(["to_host", mod_id, route, payload.duplicate(true)])
	return true


# 经网络（JSON）往返后投递，与真实传输一致：数字变成浮点数
func deliver(mod_id: String, route: String, payload: Dictionary) -> void:
	var wire = JSON.parse(JSON.print(payload)).result
	emit_signal("mod_message_received", mod_id, route, wire, {"from_player_index": 0, "from_role": "host", "scope": "menu"})
