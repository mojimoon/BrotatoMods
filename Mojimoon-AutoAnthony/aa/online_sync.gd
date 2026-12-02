extends Node

# 联机 mod BrotatoOnline（six666-BrotatoOnline，创意工坊 3741034628）适配：本局内容由房主决定。
#
# BrotatoOnline 按道具 ID 同步：客户端从自己的 ItemService 按 ID 取道具，各自生成的重组内容就会和房主不一样。
# 房主每次生成 / 撤销本局内容时，经 BrotatoOnline 的公开 API（节点组 brotato_online_api）广播
# { state: 本局状态（种子 + 设置）, env: 生成环境（各玩家角色、启用的套组、诅咒 / 进化开关、地图） }；
# 客户端不再自己生成，按房主的状态与环境重建同一套内容（生成只依赖这些输入，与读档重建同理）。
# 未安装 BrotatoOnline 或不在联机中时，本节点什么都不做。

const MOD_ID = "Mojimoon-AutoAnthony"
const API_GROUP = "brotato_online_api"
const ROUTE_STATE = "state"		# 房主 -> 全体：{ state, env }（state 为 null = 本局未启用 / 已撤销）
const ROUTE_REQUEST = "request"	# 客户端 -> 房主：请求重发当前状态（中途加入、尚未收到时）

var _mod = null
var _api = null
var _scan_left := 0.0
# 客户端：最近收到的房主内容
var host_payload = null
var has_host_payload := false
var _requested := false


func setup(mod: Node) -> void:
	_mod = mod


func _ready() -> void:
	set_process(true)


# BrotatoOnline 的 API 节点在它自己的 _ready 里加入节点组，加载顺序不定：找到为止每秒查一次
func _process(delta: float) -> void:
	if _api != null and is_instance_valid(_api):
		set_process(false)
		return
	_scan_left -= delta
	if _scan_left > 0.0:
		return
	_scan_left = 1.0
	var nodes = get_tree().get_nodes_in_group(API_GROUP)
	if nodes.empty():
		return
	var api = nodes[0]
	if not api.has_method("broadcast") or not api.has_signal("mod_message_received"):
		return
	_api = api
	_api.connect("mod_message_received", self, "_on_message")
	if _api.has_signal("phase_changed"):
		_api.connect("phase_changed", self, "_on_phase_changed")
	set_process(false)
	if is_client():
		request_state()


func _get_api():
	if _api != null and not is_instance_valid(_api):
		_api = null
		set_process(true)
	return _api


func is_online() -> bool:
	var api = _get_api()
	return api != null and bool(api.is_online())


func is_host() -> bool:
	return is_online() and bool(_api.is_host())


func is_client() -> bool:
	return is_online() and bool(_api.is_client())


# 房主：广播当前状态（_activate / 撤销后调用；收到客户端请求时重发）
func publish() -> void:
	if _mod == null or not is_host():
		return
	var state = _mod.active_state
	var payload = {"state": null, "env": {}}
	if state is Dictionary:
		payload.state = state.duplicate(true)
		payload.env = _mod.active_env.duplicate(true) if _mod.active_env is Dictionary else {}
	_api.broadcast(MOD_ID, ROUTE_STATE, payload, {"reliable": true})


# 客户端：还没收到房主内容时请求一次（每个联机会话 / 阶段变化最多一次）
func request_state() -> void:
	if has_host_payload or _requested or not is_client():
		return
	_requested = true
	_api.send_to_host(MOD_ID, ROUTE_REQUEST, {}, {"reliable": true})


func _on_message(mod_id: String, route: String, payload: Dictionary, _meta: Dictionary) -> void:
	if mod_id != MOD_ID or _mod == null:
		return
	if route == ROUTE_REQUEST:
		if is_host():
			publish()
	elif route == ROUTE_STATE:
		# broadcast 也会投递给房主自己：只有客户端跟随
		if not is_client():
			return
		host_payload = payload.duplicate(true)
		has_host_payload = true
		_mod.apply_host_payload()


func _on_phase_changed(_old_phase: String, new_phase: String, _context) -> void:
	if new_phase == "offline":
		# 离开联机：不再跟随房主，撤销按房主内容重建的资源
		var was_following = has_host_payload
		host_payload = null
		has_host_payload = false
		_requested = false
		if was_following and _mod != null:
			_mod.leave_host_content()
		return
	_requested = false
	request_state()
