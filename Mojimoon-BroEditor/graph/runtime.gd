extends Node

# 蓝图运行时：常驻在 mod 节点下。战斗开始时 start_wave(main)，波次结束时 end_wave()。
# 原版事件（击杀 / 受击 / 升级 / 拾取 / 商店刷新……）经脚本扩展转发到 fire()，
# 从对应扳机节点出发沿路径走：条件节点决定是否继续，效果节点执行后继续沿出线走；
# 一个节点的多条出线按目标节点的纵坐标从上到下依次走（GraphEffect.outgoing）。
# 状态扳机（静止 / 移动 / 低血 / 满血）每 0.2 秒轮询：进入状态时执行，离开时撤销本次加的本波属性与本波获得的效果。
# 载荷实现参考 AutoAnthony 的 aa/runtime.gd。

const Catalog = preload("res://mods-unpacked/Mojimoon-BroEditor/catalog.gd")
const GraphEffect = preload("res://mods-unpacked/Mojimoon-BroEditor/graph/graph_effect.gd")
const EnemyBehavior = preload("res://mods-unpacked/Mojimoon-BroEditor/graph/enemy_behavior.gd")
const Formula = preload("res://mods-unpacked/Mojimoon-BroEditor/graph/formula.gd")
const EXPLOSION_EFFECT_PATH = "res://items/all/00_base_game/rip_and_tear/rip_and_tear_effect_1.tres"
const MAX_DEPTH = 24

var mod = null
var main = null
var wave_over := true
# 敌袭结束（计时器到点）到离开战斗场景之间的清场阶段：自动拾取的消耗品、结算升级等事件仍会触发蓝图，
# 但不再走计时 / 状态 / 每帧扳机，也不执行作用于战场的效果（爆炸、伤害、生成敌人……，见 FIELD_PAYLOADS）
var cleaning := false
const FIELD_PAYLOADS = ["damage", "explode", "hp_dmg", "ignite", "slow", "vuln", "charm", "spawn", "fruit", "slow_time"]
# 每个玩家：[{effect, g, by_id, st: {节点 id: 状态}, granted: [本波获得的效果]}]
var entries: Array = [[], [], [], []]
var _elapsed := 0.0
var _poll := 0.0
var _steps: Array = [0.0, 0.0, 0.0, 0.0]
var _wave_serial := 0
var _explosion_effect = null
var _spawn_queue: Array = []	# 分批生成的敌人：[{scene, p, left, every, acc}]（见 _spawn）
var _timed_list: Array = []	# 持续 N 秒的效果：[{p, u: 撤销列表}]
var _transforms: Array = []	# 待执行的道具变化：[{p, src: 移除的道具或 null, id: 加入的道具 id 或 "", self: 是否为道具变为}]（敌袭结束 / 商店中执行）


func _ready() -> void:
	name = "BroEditorRuntime"


func start_wave(p_main: Node) -> void:
	main = p_main
	wave_over = false
	cleaning = false
	_elapsed = 0.0
	_wave_serial += 1
	rebuild_all()
	# 时间扭曲的持续时间（原版固定为计时器的 3 秒）：加上 be_time_shift_secs
	for p in RunData.get_player_count():
		var extra = RunData.get_player_effects(p).get(Keys.generate_hash("be_time_shift_secs"), 0)
		var pl = _player(p)
		if extra != 0 and pl != null and "_shift_timer" in pl and pl._shift_timer != null:
			pl._shift_timer.wait_time = max(0.2, pl._shift_timer.wait_time + float(extra))


# 敌袭结束（原版 _on_WaveTimer_timeout 之前）：撤销状态扳机与持续 N 秒的效果，进入清场阶段
func begin_cleanup() -> void:
	if wave_over or cleaning:
		return
	cleaning = true
	_wave_serial += 1
	_spawn_queue = []
	_revert_states()
	for rec in _timed_list:
		_revert(rec.p, rec.u)
		rec.u = []
	_timed_list = []


func _revert_states() -> void:
	for p in entries.size():
		for en in entries[p]:
			for id in en.st:
				var st = en.st[id]
				if st.get("active", false):
					_revert(p, st.get("hold", []))
				for ps in st.get("paths", {}).values():
					if ps.active:
						_revert(p, ps.hold)
				st.paths = {}
				st.active = false
				st.hold = []
				st.fired = 0
				st.count = 0
				st.acc = 0.0


# 本波结束：离开战斗场景时（extensions/main.gd 的 _exit_tree）。completed：打完了这一波（进入过清场阶段）；
# 中途退出 / 死亡只撤销本波获得的效果，不执行待定的道具变化、不检查解锁
func end_wave(completed: bool = true) -> void:
	_wave_serial += 1
	wave_over = true
	cleaning = false
	_spawn_queue = []
	_revert_states()
	for p in entries.size():
		for en in entries[p]:
			_revert(p, en.granted)
			en.granted = []
	for rec in _timed_list:
		_revert(rec.p, rec.u)
		rec.u = []
	_timed_list = []
	if completed:
		_flush_transforms()
	else:
		_transforms = []
	if completed and mod != null and is_inside_tree():
		mod.check_unlocks()
	main = null


func _exit_tree() -> void:
	if not wave_over:
		end_wave(cleaning)


# 收集玩家角色、道具、武器上的全部蓝图效果（保留已有节点状态）
func rebuild_all() -> void:
	if mod != null:
		mod.graph_dirty = false
	var rd = RunData
	for p in entries.size():
		var old = {}
		for en in entries[p]:
			old[en.effect.get_instance_id()] = en
		var list = []
		if p < rd.get_player_count():
			for src in rd.get_player_items_ref(p) + rd.get_player_weapons_ref(p):
				for e in src.effects:
					if e is GraphEffect:
						var en = old.get(e.get_instance_id())
						if en == null:
							var g = e.live_graph()
							en = {"effect": e, "g": g, "nodes": GraphEffect.sorted_nodes(g), "by_id": GraphEffect.nodes_by_id(g), "st": {}, "granted": [], "src": src, "sp": {}}
						list.push_back(en)
		entries[p] = list


func _check_dirty() -> void:
	if mod != null and mod.graph_dirty:
		rebuild_all()


func _state(en: Dictionary, id: int) -> Dictionary:
	if not en.st.has(id):
		en.st[id] = {"count": 0, "fired": 0, "last": -9999.0, "acc": 0.0, "active": false, "hold": []}
	return en.st[id]


func has_any(player_index: int) -> bool:
	return player_index < entries.size() and not entries[player_index].empty()


# ============================================================
# 事件
# ============================================================
# target：有目标敌人的事件（命中、暴击、点燃）；info：{hp_pct：目标的生命百分比, stats：伤害类型（缩放属性 key）}
func fire(event: String, player_index: int, pos = null, target = null, info = null) -> void:
	if player_index < 0 or player_index >= RunData.get_player_count():
		return
	if wave_over and not event in Catalog.SHOP_TRIGGERS:
		return
	_check_dirty()
	if entries[player_index].empty():
		return
	var ctx = {"pos": pos, "target": target, "hold": null, "info": info if info is Dictionary else {}}
	for en in entries[player_index]:
		if ctx.info.has("weapon_pos") and en.src is WeaponData and RunData.get_player_weapons_ref(player_index).find(en.src) != int(ctx.info.weapon_pos):
			continue
		for n in en.nodes:
			if n.kind == event and (event != "steps" or _every_n_steps(en, _resolved(en, n, player_index, ctx))):
				_walk(en, int(n.id), player_index, ctx, 0)


# 扳机"获得时"：蓝图效果被应用（获得持有者）后延迟调用，只触发这一个蓝图。
# 同一帧里最多 MAX_GAIN 次：互相"获得道具"的蓝图不会无限循环
const MAX_GAIN = 100
var _gain_frame := -1
var _gain_count := 0


func fire_gain(effect, player_index: int) -> void:
	if player_index < 0 or player_index >= RunData.get_player_count():
		return
	if Engine.get_idle_frames() != _gain_frame:
		_gain_frame = Engine.get_idle_frames()
		_gain_count = 0
	_gain_count += 1
	if _gain_count > MAX_GAIN:
		return
	rebuild_all()
	for en in entries[player_index]:
		if en.effect == effect:
			var ctx = {"pos": null, "target": null, "hold": null, "info": {}}
			for n in en.nodes:
				if n.kind == "gain":
					_walk(en, int(n.id), player_index, ctx, 0)
			return


# 扳机"每走 N 步"：每个扳机节点单独计数
func _every_n_steps(en: Dictionary, n: Dictionary) -> bool:
	var st = _state(en, int(n.id))
	st.count += 1
	if st.count < max(1, int(_param(n, "n", 1))):
		return false
	st.count = 0
	return true


func _walk(en: Dictionary, from_id: int, p: int, ctx: Dictionary, depth: int) -> void:
	if depth > MAX_DEPTH:
		return
	for to in _outgoing(en, from_id):
		var n = en.by_id.get(to)
		if n == null:
			continue
		match Catalog.node_type(n.kind):
			"cond":
				if _pass(en, n, p, ctx):
					_walk(en, to, p, ctx, depth + 1)
			"effect":
				_execute(en, n, p, ctx)
				_walk(en, to, p, ctx, depth + 1)


# 出线目标（按执行顺序，缓存在条目里）
func _outgoing(en: Dictionary, id: int) -> Array:
	if not en.has("out"):
		en.out = {}
	if not en.out.has(id):
		en.out[id] = GraphEffect.outgoing(en.g, id, en.by_id)
	return en.out[id]


func _param(n: Dictionary, k: String, default = 0):
	return n.get("params", {}).get(k, default)


# 整数参数里的公式（见 graph/formula.gd）：算出数值后的节点副本；没有公式时就是原节点
var _int_keys: Dictionary = {}	# 节点类型 -> [整数参数名]
var _formulas: Dictionary = {}	# 公式文本 -> 编译结果（null = 不合法）


func _resolved(en: Dictionary, n: Dictionary, p: int, ctx: Dictionary) -> Dictionary:
	if not _int_keys.has(n.kind):
		var keys = []
		var d = Catalog.node_def(n.kind)
		for prm in d[2] if d != null else []:
			if prm[1] == "int":
				keys.push_back(prm[0])
		_int_keys[n.kind] = keys
	var out = n
	for k in _int_keys[n.kind]:
		var v = n.get("params", {}).get(k)
		if v is String:
			if out == n:
				out = {"id": n.id, "kind": n.kind, "params": n.params.duplicate()}
			out.params[k] = eval_formula(v, p, en, ctx)
	return out


func eval_formula(text: String, p: int, en: Dictionary, ctx: Dictionary) -> int:
	if not _formulas.has(text):
		_formulas[text] = Formula.compile(text)
	var c = _formulas[text]
	if c == null:
		return 0
	var values = []
	for ref in c.refs:
		values.push_back(_ref_value(ref, p, en, ctx))
	return Formula.run(c, values)


func _ref_value(ref: String, p: int, en: Dictionary, ctx: Dictionary) -> int:
	if not ref.begins_with("@"):
		return GraphEffect.get_var(p, _var_key(en, ref))
	var k = ref.substr(1)
	var src = en.get("src")
	match k:
		"gold":
			return RunData.get_player_gold(p)
		"wave":
			return RunData.current_wave
		"level":
			return RunData.get_player_level(p)
		"hp":
			var pl = _player(p)
			return int(pl.current_stats.health) if pl != null else RunData.get_player_current_health(p)
		"max_hp":
			return RunData.get_player_max_health(p)
		"hp_pct":
			return int(_hp_pct(p))
		"enemies":
			return main._entity_spawner.get_all_enemies(false).size() if main != null and is_instance_valid(main) else 0
		"weapons":
			return RunData.get_player_weapons_ref(p).size()
		"items":
			return RunData.get_player_items_ref(p).size()
		"difficulty":
			return RunData.current_difficulty
		"time":
			return int(_elapsed)
		"meca_parts":
			return RunData.get_player_meca_parts(p)
		"tier":
			return int(src.tier) if src != null else 0
		"name":
			# 持有者的名称当作整数（"0021" -> 21；不是数字为 0）
			return tr(str(src.name)).to_int() if src != null else 0
		"target_hp":
			var hp = _target_hp(ctx)
			return int(hp) if hp != null else 0
	if k.begins_with("count:") or k.begins_with("tag:"):
		var id = k.substr(k.find(":") + 1)
		var c = 0
		for it in RunData.get_player_items(p):
			if (id in it.tags) if k.begins_with("tag:") else it.my_id == id:
				c += 1
		if k.begins_with("count:"):
			for w in RunData.get_player_weapons(p):
				if w.weapon_id == id or w.my_id == id:
					c += 1
		return c
	var h = Keys.generate_hash(k)
	if Utils.is_stat_key(h):
		return int(Utils.get_stat(h, p))
	var v = RunData.get_player_effects(p).get(h)
	return int(v) if typeof(v) in [TYPE_INT, TYPE_REAL] else 0


# 变量名 -> 存储用的名称：以 _ 开头的是本蓝图的局部变量（同内容的蓝图共用，同"仅一次"令牌）
func _var_key(en: Dictionary, name: String) -> String:
	name = name.strip_edges()
	if not name.begins_with("_"):
		return name
	if not en.has("scope"):
		en.scope = en.effect.once_token(0)
	return name + "#" + str(en.scope)


# 任何条件都可以取反（params.not）
func _pass(en: Dictionary, n: Dictionary, p: int, ctx: Dictionary) -> bool:
	# 不认识的条件（来自更新的版本）不放行
	if Catalog.node_def(n.kind) == null:
		return false
	return _pass_raw(en, _resolved(en, n, p, ctx), p, ctx) != bool(_param(n, "not", false))


func _pass_raw(en: Dictionary, n: Dictionary, p: int, ctx: Dictionary) -> bool:
	var st = _state(en, int(n.id))
	match n.kind:
		"chance":
			return randf() * 100.0 < float(_param(n, "pct", 100))
		"stat_chance":
			# 同原版浪漫之人：几率 = 初始值 + max(1, 属性 × pct%)%（原版初始值为 0）
			var stat_v = Utils.get_stat(Keys.generate_hash(str(_param(n, "stat", ""))), p)
			return randf() * 100.0 < float(_param(n, "base", 0)) + max(1.0, float(_param(n, "pct", 100)) / 100.0 * stat_v)
		"every":
			st.count += 1
			if st.count >= max(1, int(_param(n, "n", 1))):
				st.count = 0
				return true
			return false
		"cap":
			if st.fired < int(_param(n, "n", 1)):
				st.fired += 1
				return true
			return false
		"cooldown":
			if _elapsed - st.last >= float(_param(n, "secs", 1)):
				st.last = _elapsed
				return true
			return false
		"hp_below":
			return _hp_pct(p) < float(_param(n, "pct", 50))
		"hp_above":
			return _hp_pct(p) >= float(_param(n, "pct", 50))
		"wave_min":
			return RunData.current_wave >= int(_param(n, "n", 1))
		"wave_max":
			return RunData.current_wave <= int(_param(n, "n", 1))
		"diff_min":
			return RunData.current_difficulty >= int(_param(n, "n", 0))
		"diff_max":
			return RunData.current_difficulty <= int(_param(n, "n", 0))
		"stat_min":
			return Utils.get_stat(Keys.generate_hash(str(_param(n, "stat", ""))), p) >= float(_param(n, "n", 0))
		"stat_max":
			return Utils.get_stat(Keys.generate_hash(str(_param(n, "stat", ""))), p) <= float(_param(n, "n", 0))
		"if_moving":
			var pl = _player(p)
			return pl != null and pl._current_movement != Vector2.ZERO
		"if_still":
			var pl = _player(p)
			return pl != null and pl._current_movement == Vector2.ZERO
		"enemy_hp_above":
			var hp = _target_hp(ctx)
			return hp != null and hp >= float(_param(n, "pct", 50))
		"enemy_hp_below":
			var hp = _target_hp(ctx)
			return hp != null and hp < float(_param(n, "pct", 50))
		"dmg_type":
			return str(_param(n, "stat", "")) in ctx.get("info", {}).get("stats", [])
		"target_evolved":
			var t = ctx.target
			if t == null or not is_instance_valid(t) or not "_is_meca" in t:
				return false
			match str(_param(n, "camp", "any")):
				"meca":
					return t._is_meca
				"mutant":
					return t._is_mutant
			return t._is_meca or t._is_mutant
		"evo_camp":
			return _on_camp(p, str(_param(n, "camp", "meca")))
		"own_tag":
			var tag = str(_param(n, "tag", ""))
			var c = 0
			for it in RunData.get_player_items(p):
				if tag in it.tags:
					c += 1
			return _cmp(n, c)
		"own_item":
			# 道具按 my_id；武器按家族（weapon_id，任意等级）或指定等级（my_id）
			var oid = str(_param(n, "id", ""))
			var c = 0
			for it in RunData.get_player_items(p):
				if it.my_id == oid:
					c += 1
			for w in RunData.get_player_weapons(p):
				if w.weapon_id == oid or w.my_id == oid:
					c += 1
			return _cmp(n, c)
		"var_cmp":
			return _cmp(n, GraphEffect.get_var(p, _var_key(en, str(_param(n, "var", "")))))
		"obj_state":
			# 锁定商品的扳机下是那件商品，否则是持有者
			var o = _good(ctx)
			if o == null:
				o = en.get("src")
			if o == null:
				return false
			return o.is_cursed if str(_param(n, "state", "cursed")) == "cursed" else (o.is_meca or o.is_mutant)
		"or":
			# 或门：同一次触发里只放行第一次到达
			# ponytail: 状态扳机按路径分别轮询，或门在那里不合并（每条路径各执行一次）；要合并需按节点而不是按路径记录进入状态
			if not ctx.has("seen"):
				ctx["seen"] = {}
			var k = str(en.effect.get_instance_id()) + ":" + str(n.id)
			if ctx.seen.has(k):
				return false
			ctx.seen[k] = true
			return true
		"weapon_kinds":
			var kinds = {}
			for w in RunData.get_player_weapons(p):
				kinds[w.weapon_id] = true
			return _cmp(n, kinds.size())
		"own_set":
			var sid = str(_param(n, "set", ""))
			var c = 0
			for w in RunData.get_player_weapons(p):
				for s in w.sets:
					if s.my_id == sid:
						c += 1
			return _cmp(n, c)
		"once":
			var tokens = GraphEffect.once_list(p)
			return tokens != null and GraphEffect.take_once(tokens, en.effect.once_token(int(n.id)))
	return true


# 玩家的进化方向（史前惧兽）：机械 = 进化值为正（或只能机械进化），异变 = 为负（或只能异变）；
# 双进化（疯狂科学家）进化值不为 0 时两边都算
func _on_camp(p: int, camp: String) -> bool:
	var evo = RunData.get_player_effect(Keys.stat_evolution_hash, p)
	if RunData.is_dual_evolution(p):
		return evo != 0
	if camp == "mutant":
		return RunData.is_mutant_only(p) or (evo < 0 and not RunData.is_meca_only(p))
	return RunData.is_meca_only(p) or (evo > 0 and not RunData.is_mutant_only(p))


# 数量比较：至少 / 至多 / 恰好 n
func _cmp(n: Dictionary, c: int) -> bool:
	var want = int(_param(n, "n", 1))
	match str(_param(n, "cmp", "at_least")):
		"at_most":
			return c <= want
		"exactly":
			return c == want
	return c >= want


# 目标敌人的生命百分比：命中事件为命中前，其余为当前；没有目标敌人为 null
func _target_hp(ctx: Dictionary):
	if ctx.get("info", {}).has("hp_pct"):
		return float(ctx.info.hp_pct)
	var t = ctx.get("target")
	if t != null and is_instance_valid(t) and "current_stats" in t:
		return 100.0 * t.current_stats.health / max(1.0, float(t.max_stats.health))
	return null


func _hp_pct(p: int) -> float:
	var pl = _player(p)
	if pl != null:
		return 100.0 * pl.current_stats.health / max(1.0, pl.max_stats.health)
	return 100.0 * RunData.get_player_current_health(p) / max(1.0, RunData.get_player_max_health(p))


# ============================================================
# 效果
# ============================================================
func _execute(en: Dictionary, n: Dictionary, p: int, ctx: Dictionary) -> void:
	if cleaning and n.kind in FIELD_PAYLOADS:
		return
	n = _resolved(en, n, p, ctx)
	var hp_before = RunData.get_player_max_health(p)
	var stat = str(_param(n, "stat", ""))
	var h = Keys.generate_hash(stat) if stat != "" else Keys.empty_hash
	var v = int(_param(n, "value", 0))
	match n.kind:
		"temp_stat":
			var u = _add_temp(h, v, p)
			if ctx.hold != null:
				ctx.hold.push_back(u)
			elif u[0] == "eff":
				en.granted.push_back(u)
		"perm_stat":
			if Utils.is_stat_key(h):
				RunData.add_stat(h, v, p)
			else:
				_add_effect(h, v, p)
			_refresh(p)
		"timed_stat":
			_timed(p, [_add_temp(h, v, p)], _param(n, "secs", 1))
		"vuln":
			_vuln(n, ctx.target)
		"heal_hp":
			RunData.emit_signal("healing_effect", v, p, Keys.empty_hash)
		"add_gold":
			if v < 0:
				RunData.remove_gold(-v, p)
			else:
				RunData.add_gold(v, p)
		"xp":
			RunData.add_xp(v, p)
		"rand_stats":
			# 负数：随机失去主要属性
			for _i in abs(v):
				RunData.add_stat(RunData.get_random_primary_stats(), 1 if v > 0 else -1, p)
			LinkedStats.reset_player(p)
		"damage":
			_deal_damage(n, p)
		"explode":
			_explode(n, p, ctx.pos)
		"hp_dmg":
			_hp_damage(n, p, ctx.target)
		"ignite":
			_ignite(n, p, ctx.target)
		"slow":
			_slow(n, ctx.target)
		"fruit":
			call_deferred("_drop_fruit", v, ctx.pos if ctx.pos != null else _player_pos(p))
		"transform":
			_transform(en, n, p)
		"gain_item":
			_gain_item(n, p)
		"lose_item":
			_lose_item(n, p)
		"charm":
			_charm(p, ctx.target, float(_param(n, "secs", Utils.CHARM_DURATION)))
		"spawn":
			_spawn(n, p)
		"break":
			_break(en, v, p)
		"shop_add", "shop_remove":
			if mod != null:
				mod.run_shop_change(p, _param(n, "items", []), n.kind == "shop_add")
		"grant":
			_grant(en, n, p, ctx)
		"shop_force":
			if mod != null:
				mod.queue_shop_force(p, _param(n, "items", []))
		"group_unlock", "group_lock":
			if mod != null:
				mod.set_group_locked(str(_param(n, "group", "")), n.kind == "group_lock")
		"obj_unlock", "obj_lock":
			var key = str(_param(n, "target", ""))
			if mod != null and key.find(":") > 0:
				mod.set_obj_locked(key.get_slice(":", 0), key.substr(key.find(":") + 1), n.kind == "obj_lock")
		"var_set":
			_var_set(en, n, p, v, ctx)
		"weapon_dmg":
			_weapon_dmg(en, n, p, v, ctx)
		"curse_locked":
			var good = ctx.get("info", {}).get("good")
			var dlc = _dlc("abyssal_terrors")
			if _good(ctx) != null and dlc != null:
				good[0][good[1]][0] = dlc.curse_item(good[0][good[1]][0], p)
		"curse_self", "evolve_self":
			_evolve_self(en, p, "curse" if n.kind == "curse_self" else "evolve")
		"meca_parts":
			if v < 0:
				RunData.remove_meca_parts(-v, p)
			else:
				RunData.add_meca_parts(v, p)
		"mutate":
			# 同原版异变果：本波结束时结算（需要史前惧兽启用、进化值为负 / 双进化，见 RunData.mutate_random_item）
			RunData.players_data[p].pending_mutations += max(0, int(_param(n, "n", 1)))
		"slow_time":
			if not wave_over:
				var pct = clamp(float(_param(n, "pct", 50)), 0.0, 95.0)
				EntityService.slow_enemy_time(1.0 - pct / 100.0, max(0.1, float(_param(n, "secs", 3))))
	_sync_lost_max_hp(p, hp_before)


# 锁定商品的扳机（lock_leave / locked_cursed）里的那件商品；没有为 null
func _good(ctx: Dictionary):
	var good = ctx.get("info", {}).get("good")
	if good is Array and good[1] < good[0].size():
		return good[0][good[1]][0]
	return null


# 诅咒 / 进化操作：对应 DLC 套组启用，且（1.2.0.5 起）没有在物品套组里关闭诅咒 / 进化机制
func _dlc(id: String):
	if mod == null or not mod.set_active(id):
		return null
	if (id == "abyssal_terrors" and not mod.curse_active()) or (id == "primal_dread" and not mod.evolution_active()):
		return null
	return ItemService.get_dlc_data_by_id(id)


# 时效：永久不记录；持续 N 秒到时撤销；直至敌袭结束随状态扳机 / 波次结束撤销
func _keep(en: Dictionary, n: Dictionary, p: int, ctx: Dictionary, u: Array, default_mode: String) -> void:
	match str(_param(n, "mode", default_mode)):
		"perm":
			pass
		"timed":
			_timed(p, [u], _param(n, "secs", 5))
		_:
			if ctx.get("hold") != null:
				ctx.hold.push_back(u)
			else:
				en.granted.push_back(u)


# 武器基础伤害：原版 weapon_type_bonus 表里加一行（同原版"近战 / 远程武器伤害 +X"）
func _weapon_dmg(en: Dictionary, n: Dictionary, p: int, v: int, ctx: Dictionary) -> void:
	var list = RunData.get_player_effects(p).get(Keys.weapon_type_bonus_hash)
	if v == 0 or not list is Array:
		return
	var scope = str(_param(n, "scope", "all_weapons"))
	var rows = []
	for t in [0, 1]:	# WeaponType.MELEE / RANGED
		if scope == "all_weapons" or (scope == "melee") == (t == 0):
			rows.push_back([t, Keys.generate_hash("damage"), v])
	list.append_array(rows)
	_refresh(p)
	_keep(en, n, p, ctx, ["wb", rows], "temp")


# 持有者（道具 / 武器，角色除外）被诅咒 / 进化：同道具变化，敌袭中等到敌袭结束
func _evolve_self(en: Dictionary, p: int, op: String) -> void:
	var src = en.get("src")
	if src == null or src is CharacterData:
		return
	for t in _transforms:
		if t.src == src and t.p == p:
			return
	_transforms.push_back({"p": p, "src": src, "id": "", "self": true, "op": op})
	if wave_over:
		_flush_transforms()


func _do_evolve(t: Dictionary) -> void:
	var p: int = t.p
	var src = t.src
	var is_weapon = src is WeaponData
	var owned: Array = RunData.get_player_weapons_ref(p) if is_weapon else RunData.get_player_items_ref(p)
	if not src in owned:
		return
	var new_data = null
	if t.op == "curse":
		var dlc = _dlc("abyssal_terrors")
		if dlc != null and ItemService.can_item_be_cursed(src):
			new_data = dlc.curse_item(src, p)
	elif _dlc("primal_dread") == null:
		return
	elif is_weapon:
		if ItemService.can_weapon_be_mechanized(src):
			new_data = _dlc("primal_dread").meca_item(src, p, true)
	elif ItemService.can_item_be_mutated(src):
		# 原版异变（含复制效果到肿瘤）
		mod.after_mutation(p, RunData.mutate_item(src, p))
		return
	if new_data == null or new_data == src:
		return
	# 换成新的副本：同原版异变，不算再次获得（"获得时"不触发、"仅一次"令牌沿用）
	RunData._is_mutating = true
	if is_weapon:
		var i = owned.find(src)
		var tracked = RunData.remove_weapon(src, p)
		var w = RunData.add_weapon(new_data, p)
		if i >= 0 and i < owned.size() - 1:
			owned.erase(w)
			owned.insert(i, w)
		w.tracked_value = tracked
		w.dmg_dealt_last_wave = src.dmg_dealt_last_wave
	else:
		RunData.remove_item(src, p, false, false)
		RunData.add_item(new_data, p)
	RunData._is_mutating = false
	mod.after_mutation(p, null)


# 离开商店时（extensions/ui/menus/shop）：每件锁定的商品触发一次 lock_leave；返回各商品此前是否已被诅咒
func locked_leave() -> Array:
	if wave_over:
		rebuild_all()
	var snap = []
	for p in RunData.get_player_count():
		var list: Array = RunData.locked_shop_items[p]
		var flags = []
		for g in list:
			flags.push_back(g[0].is_cursed)
		snap.push_back(flags)
		for i in list.size():
			fire("lock_leave", p, null, null, {"good": [list, i]})
	return snap


# 原版（鱼钩）处理完之后：本次离开商店时被诅咒的锁定商品各触发一次 locked_cursed
func locked_cursed(snap: Array) -> void:
	for p in min(snap.size(), RunData.get_player_count()):
		var list: Array = RunData.locked_shop_items[p]
		for i in min(list.size(), snap[p].size()):
			if list[i][0].is_cursed and not snap[p][i]:
				fire("locked_cursed", p, null, null, {"good": [list, i]})


# 修改变量（除以 0 时不变）。时效不是永久时，到时撤销这次的改变量
func _var_set(en: Dictionary, n: Dictionary, p: int, v: int, ctx: Dictionary) -> void:
	var name = _var_key(en, str(_param(n, "var", "")))
	var cur = GraphEffect.get_var(p, name)
	var old = cur
	match str(_param(n, "op", "add")):
		"set":
			cur = v
		"sub":
			cur -= v
		"mul":
			cur *= v
		"div":
			if v != 0:
				cur = cur / v
		_:
			cur += v
	GraphEffect.set_var(p, name, cur)
	_keep(en, n, p, ctx, ["var", name, cur - old], "perm")


# 道具变为：持有者是道具时，换成列表中随机一件；列表为空时移除它（原版 remove_item 换成"移除后变成"的道具）
func _transform(en: Dictionary, n: Dictionary, p: int) -> void:
	var ids = _param(n, "items", [])
	var src = en.get("src")
	if not ids is Array or not src is ItemData or src is CharacterData:
		return
	for t in _transforms:
		if t.src == src and t.p == p and t.self:
			return
	_queue_item_change(p, src, _pick_id(ids), true)


# 获得道具：列表中随机一件；列表为空时为本波商店里可能出现的随机道具
func _gain_item(n: Dictionary, p: int) -> void:
	var ids = _param(n, "items", [])
	var id = _pick_id(ids)
	if id == "":
		var it = ItemService.get_rand_item_for_wave(RunData.current_wave, p)
		if it == null or not it is ItemData:
			return
		id = it.my_id
	_queue_item_change(p, null, id, false)


# 失去道具：已拥有的、列表中的道具里随机一件（列表为空时为任意已拥有的道具）；原版照常换成"移除后变成"
func _lose_item(n: Dictionary, p: int) -> void:
	var ids = _param(n, "items", [])
	ids = ids if ids is Array else []
	var owned = []
	var queued = []
	for t in _transforms:
		queued.push_back(t.src)
	for it in RunData.get_player_items_ref(p):
		if (ids.empty() or it.my_id in ids) and not it in queued and not it is CharacterData:
			owned.push_back(it)
	if not owned.empty():
		_queue_item_change(p, owned[randi() % owned.size()], "", false)


func _pick_id(ids) -> String:
	return str(ids[randi() % ids.size()]) if ids is Array and not ids.empty() else ""


func _queue_item_change(p: int, src, id: String, is_self: bool) -> void:
	_transforms.push_back({"p": p, "src": src, "id": id, "self": is_self})
	if wave_over:
		_flush_transforms()


func _flush_transforms() -> void:
	var list = _transforms
	_transforms = []
	for t in list:
		var target = mod.find_target("item", t.id) if mod != null and t.id != "" else null
		if (t.id != "" and target == null) or t.p >= RunData.get_player_count():
			continue
		if t.get("op", "") != "":
			_do_evolve(t)
		elif t.src != null:
			if not t.src in RunData.get_player_items_ref(t.p):
				continue
			# 道具变为：没有指定道具时由原版换成"移除后变成"；指定了道具时只换成该道具
			var rep = t.src.replaced_by
			if target != null and t.self:
				t.src.replaced_by = null
			RunData.remove_item(t.src, t.p)
			t.src.replaced_by = rep
		if target != null:
			RunData.add_item(target, t.p)
		# 商店中：刷新装备栏
		var scene = get_tree().current_scene if is_inside_tree() else null
		if scene != null and scene.has_method("_get_gear_container"):
			var gear = scene._get_gear_container(t.p)
			if gear != null:
				gear.set_items_data(RunData.get_player_items(t.p))
				if t.src is WeaponData:
					gear.set_weapons_data(RunData.get_player_weapons(t.p))


# 魅惑（同浪漫之人：原版魅惑行为，每名玩家最多同时 5 个）；敌人身上没有魅惑行为时补上
const CHARM_SCENE = "res://effect_behaviors/enemies/charm_enemy_effect_behavior.tscn"


func _charm(p: int, target, secs: float = Utils.CHARM_DURATION) -> void:
	if target == null or not is_instance_valid(target) or target.dead or not "effect_behaviors" in target:
		return
	if target is Boss or target.is_loot or not target.can_be_charmed:
		return
	var b = null
	for c in target.effect_behaviors.get_children():
		if "charmed" in c:
			b = c
	if b == null:
		if not ResourceLoader.exists(CHARM_SCENE):
			return
		b = load(CHARM_SCENE).instance().init(target)
		target.effect_behaviors.add_child(b)
	if b.charmed or RunData.current_charmed_enemies[p] >= b.max_charm_count:
		return
	# 持续时间：原版的魅惑计时器在 charm() 里启动，临时改等待时间后还原（原版魅惑仍为 8 秒）
	var t = b.get_node_or_null("CharmTimer")
	var old = t.wait_time if t != null else 0.0
	if t != null:
		t.wait_time = max(0.1, secs)
	b.charm(p)
	if t != null:
		# 其他 mod（如 Capybara）在 charm() 里会重设等待时间：启动后再按本节点的时长重启一次
		t.start(max(0.1, secs))
		t.wait_time = old


# 生成敌人：地图上随机位置（原版出生标记）
# 生成敌人：一次最多 SPAWN_MAX 个；"秒" > 0 时在这段时间内均匀生成（敌袭结束时未生成的作废）
const SPAWN_MAX = 300


func _spawn(n: Dictionary, p: int) -> void:
	if main == null or not is_instance_valid(main) or mod == null:
		return
	var scene = mod.enemy_scene(str(_param(n, "enemy", "")))
	if scene == null:
		return
	var count = int(clamp(int(_param(n, "n", 1)), 0, SPAWN_MAX))
	var secs = float(_param(n, "secs", 0))
	if secs > 0 and count > 1:
		_spawn_queue.push_back({"scene": scene, "p": p, "left": count, "every": secs / count, "acc": secs / count})
		return
	for _i in count:
		_spawn_one(scene, p)


func _spawn_one(scene, p: int) -> void:
	var req = SpawnRequest.new(EntityType.ENEMY, scene, ZoneService.get_rand_pos())
	req.player_index = p
	main._entity_spawner.spawn_entity_birth(req)


func _tick_spawns(delta: float) -> void:
	var i = 0
	while i < _spawn_queue.size():
		var q = _spawn_queue[i]
		q.acc += delta
		while q.left > 0 and q.acc + 0.0001 >= q.every:
			q.acc -= q.every
			q.left -= 1
			_spawn_one(q.scene, q.p)
		if q.left <= 0:
			_spawn_queue.remove(i)
		else:
			i += 1


# 损坏：持有者是武器时，这把武器损坏并掉落材料（同原版砖块）
func _break(en: Dictionary, gold: int, p: int) -> void:
	var src = en.get("src")
	var pl = _player(p)
	if not src is WeaponData or pl == null:
		return
	var pos = RunData.get_player_weapons_ref(p).find(src)
	for w in pl.current_weapons:
		if w.weapon_pos == pos:
			pl.call_deferred("on_weapon_wanted_to_break", w, max(0, gold))
			return


func _grant(en: Dictionary, n: Dictionary, p: int, ctx: Dictionary) -> void:
	var ref = _param(n, "ref", null)
	if mod == null or not ref is Dictionary:
		return
	var g = mod.make_effect(ref)
	if g == null:
		return
	g.value = g.value * int(_param(n, "n", 1))
	g.apply(p)
	match str(_param(n, "mode", "temp")):
		"perm":
			pass
		"timed":
			_timed(p, [["grant", g]], _param(n, "secs", 5))
		_:
			if ctx.hold != null:
				ctx.hold.push_back(["grant", g])
			else:
				en.granted.push_back(["grant", g])
	_refresh(p)


# 本波属性：原版临时属性表里有的 key 走 TempStats（原版波末清空）；其余（敌人数量、价格…）直接改玩家效果表，由本运行时撤销
func _add_temp(h: int, v: int, p: int) -> Array:
	if TempStats.player_stats[p].has(h):
		TempStats.add_stat(h, v, p)
		return ["temp", h, v]
	_add_effect(h, v, p)
	return ["eff", h, v]


func _add_effect(h: int, v: int, p: int) -> void:
	var effects = RunData.get_player_effects(p)
	if typeof(effects.get(h)) in [TYPE_INT, TYPE_REAL]:
		effects[h] += v
	_refresh(p)


# 持续 N 秒：到时撤销；波次提前结束时由 end_wave 撤销
func _timed(p: int, undo: Array, secs) -> void:
	var rec = {"p": p, "u": undo}
	_timed_list.push_back(rec)
	var timer = get_tree().create_timer(max(0.1, float(secs)), false)
	timer.connect("timeout", self, "_on_timed_out", [rec])


func _on_timed_out(rec: Dictionary) -> void:
	_revert(rec.p, rec.u)
	rec.u = []


# 撤销：["temp", hash, 数值] / ["eff", hash, 数值] / ["var", 名称, 改变量] / ["wb", weapon_type_bonus 的行] / ["grant", 效果]
func _revert(p: int, undo: Array) -> void:
	if undo.empty() or p >= RunData.get_player_count():
		return
	var hp_before = RunData.get_player_max_health(p)
	for u in undo:
		match u[0]:
			"temp":
				TempStats.remove_stat(u[1], u[2], p)
			"eff":
				_add_effect(u[1], -u[2], p)
			"var":
				GraphEffect.set_var(p, u[1], GraphEffect.get_var(p, u[1]) - u[2])
			"wb":
				var list = RunData.get_player_effects(p).get(Keys.weapon_type_bonus_hash)
				for row in u[1]:
					list.erase(row)
			_:
				u[1].unapply(p)
	_refresh(p)
	_sync_lost_max_hp(p, hp_before)


func _refresh(p: int) -> void:
	Utils.reset_stat_cache(p)
	RunData._are_player_stats_dirty[p] = true
	LinkedStats.reset_player(p)
	EntityService.reset_cache()


# 最大生命被临时降低时，当前生命不超过新上限（同 AutoAnthony）
func _sync_lost_max_hp(p: int, before: int) -> void:
	var now = RunData.get_player_max_health(p)
	if now >= before:
		return
	var pl = _player(p)
	if pl == null or pl.dead or pl.current_stats.health <= now:
		return
	pl.current_stats.health = now
	pl.emit_signal("health_updated", pl, pl.current_stats.health, pl.max_stats.health)


func _scaled_damage(n: Dictionary, p: int) -> int:
	var stat_val = Utils.get_stat(Keys.generate_hash(str(_param(n, "stat", ""))), p)
	var extra = float(_param(n, "damage", 0)) + WeaponService.sum_scaling_stat_values(_extra_scaling(n), p)
	var base = max(1.0, floor(float(_param(n, "pct", 100)) / 100.0 * stat_val + extra))
	return int(max(1.0, round(base * (1.0 + Utils.get_stat(Keys.stat_percent_damage_hash, p) / 100.0))))


# 详细信息里的额外属性加成：[[属性哈希, 系数]...]
func _extra_scaling(n: Dictionary) -> Array:
	var out = []
	var rows = _param(n, "scaling_stats", [])
	for row in rows if rows is Array else []:
		out.push_back([Keys.generate_hash(str(row[0])), float(row[1])])
	return out


func _deal_damage(n: Dictionary, p: int) -> void:
	if main == null or not is_instance_valid(main):
		return
	var enemies: Array = main._entity_spawner.get_all_enemies(false)
	if enemies.empty():
		return
	var target = enemies[randi() % enemies.size()]
	if target == null or not is_instance_valid(target) or target.dead:
		return
	var _r = target.take_damage(_scaled_damage(n, p), TakeDamageArgs.new(p))


func _explode(n: Dictionary, p: int, pos) -> void:
	if main == null or not is_instance_valid(main):
		return
	if _explosion_effect == null:
		_explosion_effect = load(EXPLOSION_EFFECT_PATH)
	if pos == null:
		pos = _player_pos(p)
		if pos == null:
			return
	var dmg = _scaled_damage(n, p)
	dmg = int(max(1, round(dmg * (1.0 + Utils.get_stat(Keys.explosion_damage_hash, p) / 100.0))))
	var args = WeaponServiceExplodeArgs.new()
	args.pos = pos
	args.damage = dmg
	args.accuracy = float(_param(n, "accuracy", 100)) / 100.0
	args.crit_chance = float(_param(n, "crit_chance", 0)) / 100.0 + Utils.get_capped_stat(Keys.stat_crit_chance_hash, p) / 100.0
	args.crit_damage = float(_param(n, "crit_damage", 1.5))
	args.burning_data = BurningData.new()
	args.scaling_stats = []
	args.from_player_index = p
	args.damage_tracking_key_hash = Keys.empty_hash
	args.set_meta("be_bp", true)
	# 范围写在效果上；共用的原版爆炸不能改，改过范围的节点用副本
	var fx = _explosion_effect
	var scale = float(_param(n, "scale", fx.scale))
	if scale != fx.scale:
		fx = fx.duplicate()
		fx.scale = scale
	WeaponService.call_deferred("explode", fx, args)


# 使目标敌人受到的伤害提高 X%，持续 N 秒（敌人身上的效果行为；同一节点不叠层，取较大值并刷新时间）
func _vuln(n: Dictionary, target) -> void:
	if target == null or not is_instance_valid(target) or target.dead:
		return
	var b = EnemyBehavior.find_on(target)
	if b != null:
		b.add_vuln(int(_param(n, "pct", 10)), max(0.1, float(_param(n, "secs", 3))), str(n.id) + JSON.print(n.params))


func _hp_damage(n: Dictionary, p: int, target) -> void:
	if target == null or not is_instance_valid(target) or target.dead or target.current_stats.health <= 0:
		return
	var factor = target._get_health_effect_percent_factor() if target.has_method("_get_health_effect_percent_factor") else 100.0
	var dmg = int(max(1, target.current_stats.health * (float(_param(n, "pct", 1)) / factor)))
	var args = TakeDamageArgs.new(p)
	args.armor_applied = false
	args.dodgeable = false
	var _r = target.take_damage(dmg, args)


func _ignite(n: Dictionary, p: int, target) -> void:
	if target == null or not is_instance_valid(target) or target.dead:
		return
	var base = BurningData.new()
	base.chance = 1.0
	base.damage = int(max(1, int(_param(n, "value", 1))))
	base.duration = int(max(1, int(_param(n, "secs", 3))))
	base.spread = int(max(0, int(_param(n, "spread", 0))))
	base.scaling_stats = [[Keys.generate_hash(str(_param(n, "stat", "stat_elemental_damage"))), float(_param(n, "pct", 100)) / 100.0]] + _extra_scaling(n)
	var bd = WeaponService.init_burning_data(base, p)
	bd.from = _player(p)
	target.apply_burning(bd)


func _slow(n: Dictionary, target) -> void:
	if target == null or not is_instance_valid(target) or target.dead or not "current_stats" in target:
		return
	# 每次降低最大速度的 pct%，最多降到 (1 - 4 × pct%)（不低于 10%）；负数为加速，最多加到 (1 + 4 × |pct|%)。
	# 持续时间 > 0 时到时还原这次的改变，0 为永久
	var pct = float(_param(n, "pct", 10))
	var mx = target.max_stats.speed
	var before = target.current_stats.speed
	if pct >= 0:
		var floor_speed = mx * (1.0 - min(0.9, 4.0 * pct / 100.0))
		if before > floor_speed:
			target.current_stats.speed = max(floor_speed, before - mx * pct / 100.0)
	else:
		var ceil_speed = mx * (1.0 + 4.0 * -pct / 100.0)
		if before < ceil_speed:
			target.current_stats.speed = min(ceil_speed, before - mx * pct / 100.0)
	var secs = float(_param(n, "secs", 0))
	var b = EnemyBehavior.find_on(target)
	if secs > 0 and b != null and target.current_stats.speed != before:
		b.add_speed_restore(before - target.current_stats.speed, secs)


func _drop_fruit(count: int, pos) -> void:
	if main == null or not is_instance_valid(main) or pos == null or main._cleaning_up:
		return
	for _i in max(0, count):
		var data = ItemService.get_consumable_for_tier(Tier.COMMON)
		if data == null:
			return
		var consumable = main.get_node_from_pool(main._consumable_pool_id, main._consumables_container)
		if consumable == null:
			consumable = main.consumable_scene.instance()
			main._consumables_container.add_child(consumable)
			var _err = consumable.connect("picked_up", main, "on_consumable_picked_up")
		consumable.already_picked_up = false
		consumable.consumable_data = data
		consumable.set_texture(data.icon)
		consumable.drop(pos, 0, ZoneService.get_rand_pos_in_area(pos, rand_range(50, 100), 0))
		main._consumables.push_back(consumable)


func _player(p: int):
	if main == null or not is_instance_valid(main) or p >= main._players.size():
		return null
	var pl = main._players[p]
	return pl if pl != null and is_instance_valid(pl) else null


func _player_pos(p: int):
	var pl = _player(p)
	return pl.global_position if pl != null else null


# ============================================================
# 轮询：状态扳机、每隔 N 秒、计步
# ============================================================
func _physics_process(delta: float) -> void:
	if wave_over or cleaning or main == null or not is_instance_valid(main):
		return
	_elapsed += delta
	if not _spawn_queue.empty():
		_tick_spawns(delta)
	_count_steps(delta)
	_tick()
	_poll += delta
	if _poll < 0.2:
		return
	var step = _poll
	_poll = 0.0
	_check_dirty()
	for p in min(entries.size(), RunData.get_player_count()):
		var pl = _player(p)
		if pl == null or pl.dead:
			continue
		for en in entries[p]:
			for n in en.nodes:
				if n.kind == "interval":
					var st = _state(en, int(n.id))
					st.acc += step
					var ictx = {"pos": null, "target": null, "hold": null, "info": {}}
					if st.acc + 0.001 >= max(0.2, float(_param(_resolved(en, n, p, ictx), "secs", 1))):
						st.acc = 0.0
						_walk(en, int(n.id), p, ictx, 0)
				elif n.kind in Catalog.STATE_TRIGGERS:
					poll_state(en, n, p, pl)


# 扳机"每帧检查"：每帧走一遍（不像状态扳机只在进入时执行一次）。
# 路径上有针对敌人的条件或效果（敌人生命、魅惑、燃烧……）时，对每个存活的敌人各走一遍，目标为该敌人
const TARGET_KINDS = ["enemy_hp_above", "enemy_hp_below", "charm", "ignite", "slow", "vuln", "hp_dmg"]


func _tick() -> void:
	_check_dirty()
	var enemies = null
	for p in min(entries.size(), RunData.get_player_count()):
		var pl = _player(p)
		if pl == null or pl.dead:
			continue
		for en in entries[p]:
			for n in en.nodes:
				if n.kind != "tick":
					continue
				if not _tick_targets(en, int(n.id)):
					_walk(en, int(n.id), p, {"pos": null, "target": null, "hold": null, "info": {}}, 0)
					continue
				if enemies == null:
					enemies = main._entity_spawner.get_all_enemies(false)
				for e in enemies:
					if is_instance_valid(e) and not e.dead:
						_walk(en, int(n.id), p, {"pos": e.global_position, "target": e, "hold": null, "info": {}}, 0)


func _tick_targets(en: Dictionary, trig_id: int) -> bool:
	if not en.has("tt"):
		en.tt = {}
	if not en.tt.has(trig_id):
		var any = false
		for path in _state_paths(en, trig_id):
			for id in path:
				if en.by_id[id].kind in TARGET_KINDS:
					any = true
		en.tt[trig_id] = any
	return en.tt[trig_id]


# 状态扳机：每条路径单独记录是否已进入。扳机状态与路径上的状态条件都满足时进入：检查其余条件（只此一次），
# 通过则执行效果；任一状态不再满足时撤销本次的本波属性与本波获得
func poll_state(en: Dictionary, trig: Dictionary, p: int, pl) -> void:
	var st = _state(en, int(trig.id))
	if not st.has("paths"):
		st.paths = {}
	var on = _state_holds(_resolved(en, trig, p, {}), pl)
	for path in _state_paths(en, int(trig.id)):
		var key = str(path)
		if not st.paths.has(key):
			st.paths[key] = {"active": false, "hold": []}
		var ps = st.paths[key]
		var want = on and _state_conds_hold(en, path, p)
		if want == ps.active:
			continue
		ps.active = want
		if not want:
			_revert(p, ps.hold)
			ps.hold = []
			continue
		var ctx = {"pos": null, "target": null, "hold": [], "info": {}}
		var ok = true
		for i in range(1, path.size() - 1):
			var c = en.by_id[path[i]]
			# 经过的效果由它自己的路径执行
			if Catalog.node_type(c.kind) != "cond":
				continue
			if not c.kind in Catalog.STATE_CONDS and not _pass(en, c, p, ctx):
				ok = false
				break
		if ok:
			_execute(en, en.by_id[path[-1]], p, ctx)
		ps.hold = ctx.hold


func _state_paths(en: Dictionary, trig_id: int) -> Array:
	if not en.has("sp"):
		en.sp = {}
	if not en.sp.has(trig_id):
		var out = []
		for path in GraphEffect.paths(en.g):
			if path[0] == trig_id:
				out.push_back(path)
		en.sp[trig_id] = out
	return en.sp[trig_id]


func _state_conds_hold(en: Dictionary, path: Array, p: int) -> bool:
	var ctx = {"pos": null, "target": null, "hold": null, "info": {}}
	for i in range(1, path.size() - 1):
		var c = en.by_id[path[i]]
		if c.kind in Catalog.STATE_CONDS and not _pass(en, c, p, ctx):
			return false
	return true


func _state_holds(n: Dictionary, pl) -> bool:
	match n.kind:
		"still":
			return pl._current_movement == Vector2.ZERO
		"moving":
			return pl._current_movement != Vector2.ZERO
		"low_hp":
			return pl.current_stats.health < pl.max_stats.health * float(_param(n, "pct", 50)) / 100.0
		"full_hp":
			return pl.current_stats.health >= pl.max_stats.health
		"in_puddle":
			# 站在汽油 / 酸液泥潭里（史前惧兽，同泥巴爱好者）
			return ("petrol_in_puddle" in pl and pl.petrol_in_puddle) or ("acid_in_puddle" in pl and pl.acid_in_puddle)
		"always":
			return true
	return false


# 计步（同原版徒步旅行者：移动时长 × 2 / 移动动画时长）
func _count_steps(delta: float) -> void:
	for p in min(entries.size(), RunData.get_player_count()):
		if entries[p].empty():
			continue
		var pl = _player(p)
		if pl == null or pl.dead or pl._current_movement == Vector2.ZERO:
			continue
		var anim_len = 0.5
		if "_animation_player" in pl and pl._animation_player != null and pl._animation_player.has_animation(pl.animation_move):
			anim_len = pl._animation_player.get_animation(pl.animation_move).length / max(0.01, pl._animation_player.playback_speed)
		var before = _steps[p]
		_steps[p] += 2.0 * delta / max(0.05, anim_len)
		for _i in range(int(before), int(_steps[p])):
			fire("steps", p)
