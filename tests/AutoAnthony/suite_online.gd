extends "res://mods/tests/AutoAnthony/test_base.gd"


# online：联机 mod BrotatoOnline 适配（aa/online_sync.gd）。不在常规测试与 all 里，改动联机同步时手动跑：run_tests.sh online


# 联机 mod BrotatoOnline：房主广播种子、设置与生成环境；客户端不按本地设置生成，按房主的内容重建同一套道具
func test_315_online_client_follows_host() -> void:
	var pd = tree.root.get_node("ProgressData")
	var native_potato = _ser(_item("item_potato").effects)
	var api = load("res://mods/tests/AutoAnthony/fake_online_api.gd").new()
	api.add_to_group("brotato_online_api")
	tree.root.add_child(api)
	m.online._scan_left = 0.0
	m.online._process(0.0)
	_check(m.online._api == api, "API node discovered")
	# 房主：开局时广播
	m.cfg_characters = true
	m.cfg_weapons = true
	m.cfg_weapon_mode = "deep"
	m.cfg_w_item_effects = true
	m.cfg_w_low_tiers = true
	m.start_new_run()
	var host_sig = _plan_data(m.plan)
	var host_weapons = _weapon_data(m.plan)
	_check(m.plan.weapons.size() > 0 and not m._low_weapons.empty(), "host reassembled weapons and low tiers")
	var host_char = _ser(m.plan.characters["character_well_rounded"].effects) if m.plan.characters.has("character_well_rounded") else ""
	var last = api.sent[-1] if not api.sent.empty() else []
	_check(last.size() == 4 and last[0] == "broadcast" and last[1] == MOD_ID and last[2] == "state", "host broadcasts state")
	var payload = last[3] if last.size() == 4 else {}
	_eq(int(payload.state.seed), 42, "payload carries seed")
	_eq(payload.env.chars, ["character_well_rounded"], "payload carries characters")
	m.on_menu_reset()
	_eq(api.sent[-1][3].state, null, "host broadcasts reset")
	# 客户端：本地设置、角色、诅咒 / 进化开关都与房主不同
	api.host = false
	api.sent.clear()
	m.cfg_seed = 7
	m.cfg_avg = 200
	_setup_player("character_ranger")
	var local_stats = pd.active_dlc_stats.duplicate()
	pd.active_dlc_stats = []
	m.prepare_selection()
	_eq(m.active_state, null, "client does not generate on its own")
	_check(not api.sent.empty() and api.sent[-1][0] == "to_host" and api.sent[-1][2] == "request", "client requests host state")
	var shirt = _item("item_lumberjack_shirt")
	rd.add_item(shirt, 0)
	api.deliver(MOD_ID, "state", payload)
	_eq(int(m.active_state.seed), 42, "client adopts host seed")
	_eq(_plan_data(m.plan), host_sig, "client rebuilds host's items")
	_eq(_weapon_data(m.plan), host_weapons, "client rebuilds host's weapons")
	_check(not m._low_weapons.empty(), "client registers low-tier weapons")
	if host_char != "":
		_eq(_ser(m.plan.characters["character_well_rounded"].effects), host_char, "client rebuilds host's character")
	_eq(pd.active_dlc_stats, [], "local dlc stats restored after generation")
	_check(m.plan.items.has("item_lumberjack_shirt"), "shirt reassembled")
	_eq(_ser(rd.players_data[0].items[-1].effects), _ser(_item("item_lumberjack_shirt").effects), "owned items materialized")
	# 本地的开局 / 重置 / 选择界面不改动房主的内容
	m.start_new_run()
	m.prepare_selection()
	m.on_menu_reset()
	m.cancel_selection()
	_eq(_plan_data(m.plan), host_sig, "local hooks keep host content")
	_check(m.active_state != null, "still active after local reset")
	# 房主撤销：客户端还原
	api.deliver(MOD_ID, "state", {"state": null, "env": {}})
	_eq(m.active_state, null, "host reset restores client")
	_eq(_ser(_item("item_potato").effects), native_potato, "natives restored")
	# 离开联机：撤销房主内容，之后按本地设置
	api.deliver(MOD_ID, "state", payload)
	_check(m.active_state != null, "host content applied again")
	api.online = false
	api.emit_signal("phase_changed", "shop", "offline", {})
	_eq(m.active_state, null, "leaving the session restores")
	m.start_new_run()
	_eq(int(m.active_state.seed), 7, "offline uses local settings again")
	m.on_menu_reset()
	pd.active_dlc_stats = local_stats
	rd.players_data[0].items.clear()
	api.queue_free()
	tree.root.remove_child(api)
	m.online._api = null


# 与玩家当前属性无关的比较（描述里的 [+N]、伤害缩放数字随持有者变化）
func _ser(effects: Array) -> String:
	var out = []
	for e in effects:
		out.push_back(e.serialize())
	return JSON.print(out)


func _plan_data(plan: Dictionary) -> String:
	var ids = plan.items.keys()
	ids.sort()
	var s = ""
	for id in ids:
		s += id + ":" + _ser(plan.items[id].effects) + str(plan.items[id].get("price", 0)) + "\n"
	return s


func _weapon_data(plan: Dictionary) -> String:
	var ids = plan.weapons.keys()
	ids.sort()
	var out = []
	for id in ids:
		var pw = plan.weapons[id]
		var st = pw.get("stats")
		out.push_back([id, _ser(pw.effects), pw.get("price", 0), pw.get("sets", []).size(), st.damage if st != null else 0, st.cooldown if st != null else 0, st.scaling_stats if st != null else []])
	return str(out)
