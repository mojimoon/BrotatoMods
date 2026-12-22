extends Reference

# 理论 DPS（单个目标）：每把武器 = 每次攻击伤害 × 弹丸数 × 暴击期望 / 每次攻击秒数 + 武器自带燃烧（多把燃烧武器按不叠加合并，见 totals）
#   每次攻击伤害、暴击、冷却都取游戏自己算的当前武器属性（WeaponData.get_current_stats，与武器描述一致）；
#   每次攻击秒数 = 游戏 tooltip 的冷却（get_cooldown_value），每 x 发一次的换弹冷却按平均摊入。
#   不计：贯穿、弹射、爆炸范围、命中 / 击杀触发、造成伤害的道具（炮台、地雷、全局燃烧等）、临时属性。
#
# 买 / 回收 / 升级之后的 DPS：在沙盒里改玩家数据算一遍，再原样恢复（simulate）。
#   不调用 RunData.add_item / add_weapon：它们会检查挑战、计入物品统计、刷新外观、发信号；
#   这里只做影响武器属性的部分：效果 apply / unapply、套装、武器相关加成、联动属性（LinkedStats）。
#   玩家数据的相关字段换成副本，各种缓存换成空表，结束后全部换回，不发任何信号，不触发属性面板刷新。

const FPS = 60.0
const BURN_TICK = 0.5	# unit.tscn BurningTimer.wait_time

# 沙盒里会被改动的 PlayerRunData 字段（换成副本，结束后换回原对象）
const FIELDS = ["effects", "weapons", "items", "active_sets", "active_set_effects", "unique_effects", "additional_weapon_effects", "tier_iv_weapon_effects", "tier_i_weapon_effects"]


# 一把武器：{direct: 命中伤害 DPS, burn: 每跳燃烧伤害（没有自带燃烧时 0）, cover: 燃烧覆盖率, tick: 跳间隔秒数}
static func weapon_parts(w, p: int) -> Dictionary:
	var out = {"direct": 0.0, "burn": 0.0, "cover": 0.0, "tick": BURN_TICK}
	if w == null or not w is WeaponData or w.stats == null:
		return out
	var s = w.get_current_stats(p)
	var dmg = float(s.damage)
	for e in w.effects:
		if e is CarbonBowStatEffect and e.hides_damage_scaling:	# 伤害随属性变化的武器：取范围的平均
			var r = e.get_damage_range(w.stats, p, w._init_stats_args_data)
			if r.size() == 2:
				dmg = (r[0] + r[1]) / 2.0
		elif e is PlayerHealthStatEffect and e.key == "stat_damage":
			dmg += e.get_bonus_damage(p)
	var n = 1
	if s is RangedWeaponStats:
		n = max(1, s.nb_projectiles)
	var crit = 1.0 + clamp(s.crit_chance, 0.0, 1.0) * max(0.0, s.crit_damage - 1.0)
	var cd = attack_seconds(s, p, w.stats.max_range)
	if cd <= 0.0:
		return out
	out.direct = max(0.0, dmg) * n * crit / cd
	_burn_part(w, s, p, 1.0 / cd, out)
	return out


# 单独一把武器的理论 DPS（不考虑其他武器的燃烧）
static func weapon_dps(w, p: int) -> float:
	var t = weapon_parts(w, p)
	return t.direct + t.burn * t.cover / t.tick


# 每次攻击的平均秒数（游戏 tooltip 的冷却；换弹按每 x 发一次摊入）。
# 近战：tooltip 按最大范围算挥动时长（范围越大越慢），实战只挥到目标处；单目标 DPS 里范围不应有影响，按武器基础范围算
static func attack_seconds(s, p: int, base_range = null) -> float:
	if base_range != null and s is MeleeWeaponStats and not s.is_animation_driven():
		var floor_range = WeaponService.MIN_RANGE + s.min_range if s.min_range != 0 else WeaponService.MIN_RANGE
		s.max_range = int(max(floor_range, base_range))	# s 是 get_current_stats 新建的副本，可以改
	var cd = s.get_cooldown_value(p, 1.0)
	var x = s.additional_cooldown_every_x_shots
	if x > 0 and s.additional_cooldown_multiplier > 0:
		cd = (cd * (x - 1) + s.get_cooldown_value(p, s.additional_cooldown_multiplier)) / x
	return cd


# 武器自带的燃烧（火炬、火焰喷射器等；只有全局燃烧的武器不算，那是道具造成的伤害）：
# 每跳伤害 burn、跳间隔 tick；覆盖率 cover = 每秒点燃次数 × 持续秒数（最多 100%）。多把武器怎么合并见 totals
static func _burn_part(w, s, p: int, attacks_per_sec: float, out: Dictionary) -> void:
	if RunData.get_player_effect(Keys.can_burn_enemies_hash, p) <= 0:
		return
	var own = w.stats.burning_data != null and not w.stats.burning_data.is_not_burning()
	for e in w.effects:
		if e is BurningEffect and e.burning_data != null:
			own = true
	var b = s.burning_data
	if not own or b == null or b.chance <= 0 or b.damage <= 0 or b.duration <= 0:
		return
	var effects = RunData.get_player_effects(p)
	var diff = (effects.get(Keys.burning_cooldown_increase_hash, 0) - effects.get(Keys.burning_cooldown_reduction_hash, 0)) / 100.0
	out.tick = max(0.1, BURN_TICK * (1.0 + diff))
	out.burn = float(b.damage)
	out.cover = min(1.0, min(1.0, b.chance) * attacks_per_sec * b.duration * out.tick)


# 当前全部武器：{total, weapons: [[武器, DPS], ...]}（顺序同背包）
# 燃烧（Unit.apply_burning）：同一个敌人身上的燃烧默认共用一份，每跳取正在生效的最高伤害——多把燃烧武器不叠加，主要是让敌人更常处于燃烧中；
#   有“燃烧可叠加”（烈火燎原：burning_stacks）时每把武器各占一份，伤害相加。
#   共用时：武器 i 的燃烧贡献 = 伤害_i × 覆盖率_i × 所有伤害更高的武器都没在烧的概率（各武器覆盖率视为独立），合计即“最高的那份”的期望
static func totals(p: int) -> Dictionary:
	var weapons = RunData.get_player_weapons_ref(p)
	var parts = []
	for w in weapons:
		parts.push_back(weapon_parts(w, p))
	var stacks = RunData.get_player_effect(Keys.burning_stacks_hash, p) > 0
	var order = []
	for i in parts.size():
		if parts[i].burn > 0:
			order.push_back([parts[i].burn, i])
	order.sort_custom(DpsSorter, "descending")
	var burn = []
	burn.resize(parts.size())
	for i in parts.size():
		burn[i] = 0.0
	var none_higher = 1.0	# 伤害更高的燃烧都没在烧的概率
	for e in order:
		var t = parts[e[1]]
		var share = t.burn * t.cover / t.tick
		burn[e[1]] = share if stacks else share * none_higher
		none_higher *= 1.0 - t.cover
	var out = []
	var total = 0.0
	for i in parts.size():
		var d = parts[i].direct + burn[i]
		out.push_back([weapons[i], d])
		total += d
	return {"total": total, "weapons": out}


# 比较的基准：与 simulate 同样重新计算（缓存与联动属性），只是不做改动。
# 直接用 totals 不行：联动属性（如“每 25 材料 +1% 伤害”）在商店里不随材料实时刷新，沙盒里重新算后两边不一致，无关的升级也会显示 ±x%
# 同一个界面上各描述的基准相同：按玩家缓存在 mod 节点上，签名（计算会读到的数据）不变就直接用（签名约 0.002 ms，基准约 0.6~1.5 ms）。
# 买 / 卖后商店在同一帧里刷新卡片，所以不能按帧缓存，要看数据本身
static func baseline(p: int) -> Dictionary:
	var m = Engine.get_main_loop().root.get_node_or_null("ModLoader/Mojimoon-BetterCodex")
	if m == null:
		return simulate(p)
	var sig = _signature(p)
	var c = m.dps_baseline_cache.get(p)
	if c != null and c[0] == sig:
		return c[1]
	var r = simulate(p)
	m.dps_baseline_cache[p] = [sig, r]
	return r


# simulate 会读到的玩家数据与全局状态（联动属性用到材料、生命、场上敌人 / 树等）
static func _signature(p: int) -> int:
	var pd = RunData.players_data[p]
	var ws = []
	for w in pd.weapons:
		ws.push_back([w.get_instance_id(), w.stats.get_instance_id() if w.stats != null else 0, w.effects.hash(), w.tier])
	return [pd.effects.hash(), ws, pd.items.hash(), pd.active_sets.hash(), pd.gold, pd.current_health, pd.current_level,
		TempStats.player_stats[p].hash(), RunData.current_wave, RunData.wave_in_progress,
		RunData.current_living_enemies, RunData.current_burning_enemies, RunData.current_living_trees].hash()


static func dps_of(t: Dictionary, w) -> float:
	for e in t.weapons:
		if e[0] == w:
			return e[1]
	return 0.0


# 假设获得 add_items（道具 / 升级，可重复）、失去 remove_items、获得 add_weapons、失去 remove_weapons 之后的 totals。
# 玩家数据与缓存在返回前全部恢复。
static func simulate(p: int, add_items: Array = [], remove_items: Array = [], add_weapons: Array = [], remove_weapons: Array = []) -> Dictionary:
	var pd = RunData.players_data[p]
	var saved = {}
	for k in FIELDS:
		saved[k] = pd.get(k)
	var caches = _swap_caches(p)
	var restores = []	# [效果, 原 base_value]：REPLACE 型效果 apply 时会改效果资源本身（商品与已有道具可能是同一个资源）
	pd.effects = _copy_effects(saved.effects)
	for k in FIELDS:
		if k != "effects":
			pd.set(k, saved[k].duplicate())
	var weapons_changed = not add_weapons.empty() or not remove_weapons.empty()

	for w in remove_weapons:
		var i = pd.weapons.find(w)
		if i == -1:
			for j in pd.weapons.size():
				if ItemService.is_same_weapon(pd.weapons[j], w):
					i = j
					break
		if i == -1:
			continue
		pd.weapons.remove(i)
		for e in w.effects:
			_unapply(e, p)
	for it in remove_items:
		var i = pd.items.find(it)
		if i == -1:
			continue
		pd.items.remove(i)
		for e in it.effects:
			_unapply(e, p)
	for it in add_items:
		if not it is UpgradeData:
			pd.items.push_back(it)
		for e in it.effects:
			_apply(e, p, restores)
	for w in add_weapons:
		pd.weapons.push_back(w)
		for e in w.effects:
			_apply(e, p, restores)
	if weapons_changed:
		_update_sets(p, restores)
	RunData.update_item_related_effects(p)
	Utils.reset_stat_cache(p)
	LinkedStats.reset_player(p)

	var result = totals(p)

	for k in FIELDS:
		pd.set(k, saved[k])
	for r in restores:
		r[0].base_value = r[1]
	_restore_caches(p, caches)
	return result


# 效果字典的副本：数组 / 字典深拷贝；会被 apply 原地修改的资源（燃烧数据、投射物效果里的武器属性）也复制一份
static func _copy_effects(effects: Dictionary) -> Dictionary:
	var copy = effects.duplicate(true)
	for k in copy:
		var v = copy[k]
		if v is BurningData:
			copy[k] = v.duplicate()
		elif v is Array:
			for i in v.size():
				if v[i] is WeaponStats:
					v[i] = v[i].duplicate()
	return copy


static func _apply(e, p: int, restores: Array) -> void:
	if e == null or e is EffectOption:	# 机械化商品还没选的两个属性：买下时才变成其中一个（ModularEffect）
		return
	if e is GainMecaPartsEffect or e is SwapMaxMinStatEffect:	# 会改玩家数据以外的东西 / 改效果资源本身；与武器 DPS 无关
		return
	if e is MultiplyValueEffect:	# 原版 apply 会记录统计数值
		var effects = RunData.get_player_effects(p)
		if effects.has(e.key_hash):
			effects[e.key_hash] *= e.value
		return
	restores.push_back([e, e.base_value])
	e.apply(p)


static func _unapply(e, p: int) -> void:
	if e == null or e is EffectOption or e is GainMecaPartsEffect or e is SwapMaxMinStatEffect:
		return
	e.unapply(p)


# 同 RunData.update_sets，效果经由 _apply（记录要恢复的 base_value）
static func _update_sets(p: int, restores: Array) -> void:
	var pd = RunData.players_data[p]
	for effect in pd.active_set_effects:
		_unapply(effect[1], p)
	pd.active_sets.clear()
	pd.active_set_effects.clear()
	var weapons = pd.weapons
	var all_count = RunData.get_player_effect_bool(Keys.all_weapons_count_for_sets_hash, p)
	for w in weapons:
		for set in w.sets:
			if all_count:
				pd.active_sets[set.my_id_hash] = weapons.size()
			else:
				pd.active_sets[set.my_id_hash] = pd.active_sets.get(set.my_id_hash, 0) + 1
	var bonus = RunData.get_player_effect(Keys.weapon_set_bonus_hash, p)
	for key in pd.active_sets:
		if bonus > 0:
			pd.active_sets[key] += bonus
		if pd.active_sets[key] >= 2:
			var set = ItemService.get_set(key)
			var effects = set.set_bonuses[min(pd.active_sets[key] - 2, set.set_bonuses.size() - 1)]
			for effect in effects:
				_apply(effect, p, restores)
				pd.active_set_effects.push_back([key, effect])


# 属性缓存、物品数量缓存、联动属性：换成空的，结束后换回原对象（沙盒里的 reset / clear 都作用在空表上）
static func _swap_caches(p: int) -> Dictionary:
	var c = {
		"stat": Utils._stat_caches[p],
		"nb": RunData.items_nb_cache[p], "diff": RunData.different_items_nb_cache[p], "dup": RunData.duplicate_items_cache[p],
		"linked": LinkedStats.player_stats[p], "linked_dirty": LinkedStats.are_player_stats_dirty[p],
		"linked_half": LinkedStats.update_for_player_every_half_sec[p],
		"dirty": RunData._are_player_stats_dirty[p],
	}
	Utils._stat_caches[p] = {}
	RunData.items_nb_cache[p] = {}
	RunData.different_items_nb_cache[p] = {}
	RunData.duplicate_items_cache[p] = null
	return c


static func _restore_caches(p: int, c: Dictionary) -> void:
	Utils._stat_caches[p] = c.stat
	RunData.items_nb_cache[p] = c.nb
	RunData.different_items_nb_cache[p] = c.diff
	RunData.duplicate_items_cache[p] = c.dup
	LinkedStats.player_stats[p] = c.linked
	LinkedStats.are_player_stats_dirty[p] = c.linked_dirty
	LinkedStats.update_for_player_every_half_sec[p] = c.linked_half
	RunData._are_player_stats_dirty[p] = c.dirty


# 商店买武器会发生什么（同 base_shop.buy_weapon）：有空位 → 加入；没空位但能合成 → 与同名武器合成为下一级；否则买不了（null）
# 合成结果见 combined_weapon
static func weapon_buy_plan(w, p: int):
	if RunData.has_weapon_slot_available(w, p):
		return {"add": [w], "remove": [], "combine": false}
	if w.upgrades_into == null:
		return null
	var partner = RunData.get_combine_partner(w, p)
	if partner == null:
		return null
	return {"add": [combined_weapon(w, partner, p)], "remove": [partner], "combine": true}


# 没空位也不能合成时：回收一把已有武器再买（只考虑回收后真有空位的：近战 / 远程数量上限）。
# 只试 DPS 最低的两把（不同的武器各算一次；最好的替换几乎总在其中，套装变化也算在模拟里），每把一次模拟约 1.5 ms；
# 返回总 DPS 最高的方案；锁定武器时 null（穴居人除外）
const REPLACE_CANDIDATES = 2


static func weapon_replace_plan(w, p: int, base = null):
	# 锁定武器（结）时不能回收；穴居人例外：1.2.0.8 起仍可烧毁武器
	if RunData.get_player_effect_bool(Keys.lock_current_weapons_hash, p) and not RunData.get_player_effect_bool(Keys.fog_of_war_permanent_hash, p):
		return null
	var effects = RunData.get_player_effects(p)
	var weapons = RunData.get_player_weapons_ref(p)
	if weapons.size() - 1 >= effects[Keys.weapon_slot_hash]:
		return null
	if base == null:
		base = totals(p)
	var max_type = effects[Keys.max_melee_weapons_hash] if w.type == WeaponData.Type.MELEE else effects[Keys.max_ranged_weapons_hash]
	var same_type = 0
	for o in weapons:
		if o.type == w.type:
			same_type += 1
	var no_dup = RunData.get_player_effect_bool(Keys.no_duplicate_weapons_hash, p) and RunData.get_unique_weapon_ids(p).has(w.weapon_id)
	var ranked = base.weapons.duplicate()
	ranked.sort_custom(DpsSorter, "ascending")
	var tried = {}
	var best = null
	for e in ranked:
		if tried.size() >= REPLACE_CANDIDATES:
			break
		var o = e[0]
		var key = str(o.my_id_hash) + "/" + str(o.is_cursed)
		if tried.has(key):	# 同名武器结果一样
			continue
		if same_type - (1 if o.type == w.type else 0) >= min(effects[Keys.weapon_slot_hash], max_type):
			continue
		if no_dup and o.weapon_id != w.weapon_id:
			continue
		tried[key] = true
		var t = simulate(p, [], [], [w], [o])
		if best == null or t.total > best.result.total:
			best = {"add": [w], "remove": [o], "replaced": o, "result": t}
	return best


class DpsSorter:
	static func ascending(a, b) -> bool:
		return a[1] < b[1]

	static func descending(a, b) -> bool:
		return a[0] > b[0]


# 已有武器与同名武器合成（弹窗的合成按钮）
static func weapon_combine_plan(w, p: int):
	if w.upgrades_into == null or not RunData.can_combine(w, p):
		return null
	var partner = RunData.get_combine_partner(w, p)
	if partner == null:
		return null
	return {"add": [combined_weapon(w, partner, p)], "remove": [w, partner], "combine": true}


# 合成结果：机械化武器用游戏自己的 get_combined_weapon（只复制、不随机：合并机械化属性与强度）；诅咒武器见 cursed_upgrade
static func combined_weapon(w, partner, p: int):
	if (w.is_meca or partner != null and partner.is_meca) and not w.is_cursed and not (partner != null and partner.is_cursed):
		return ItemService.get_combined_weapon(w, partner, p)
	if w.is_cursed or partner != null and partner.is_cursed:
		var cursed = cursed_upgrade(w, partner, p)
		if cursed != null:
			return cursed
	return w.upgrades_into


# 诅咒武器合成（ItemService._curse_upgrade）：下一级重新诅咒，强度随机但不低于两把中较高的强度。
# 这里取“不低于两把的较高者、也不低于本波诅咒强度的中位数”，不随机；诅咒关闭或没有 DLC1 时 null（按普通下一级）
static func cursed_upgrade(w, partner, p: int):
	var active = ProgressData.is_curse_active() if ProgressData.has_method("is_curse_active") else "abyssal_terrors" in ProgressData.active_update_data
	if not active or not ItemService.has_method("_get_curse_factor"):
		return null
	var d = ItemService.get_dlc_data_by_id("abyssal_terrors")
	if d == null or w.upgrades_into == null:
		return null
	var factor = ItemService._get_curse_factor(w)
	if partner != null:
		factor = max(factor, ItemService._get_curse_factor(partner))
	var mid = d.cursed_item_base_percent_modifier + d.cursed_item_percent_modifier_increase_each_wave * min(20, RunData.current_wave - 1)
	return d.curse_item(w.upgrades_into, p, true, max(factor, mid / 100.0))
