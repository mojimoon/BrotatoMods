extends "res://main.gd"

# 战斗场景：把原版事件转发给蓝图运行时（graph/runtime.gd），并处理开局状态（结算升级、开局箱子、波次时长）。

const BEMain = preload("res://mods-unpacked/Mojimoon-BroEditor/mod_main.gd")
const BEBehavior = preload("res://mods-unpacked/Mojimoon-BroEditor/graph/enemy_behavior.gd")


# 波次时长在 main._ready 里读取：在进入场景树时（_ready 之前）设置。
# 注意：Godot 3 会自动调用每一层脚本的 _ready / _enter_tree，扩展里不能再调用 ._ready()（否则原版 _ready 执行两次）
func _enter_tree() -> void:
	var m = BEMain.get_mod()
	if m != null:
		m.apply_wave_duration()


# 偷猎者"狩猎区域内敌人掉落材料 X%"：原版把系数封顶在 1（正数无效）。区域内没有负数、有正数时补上加成
func get_gold_value(entity_type: int, args: Entity.DieArgs, base_value: float, unit: Unit = null) -> float:
	var value = .get_gold_value(entity_type, args, base_value, unit)
	if unit == null or not is_instance_valid(unit) or not "_poacher_zone_counts" in unit:
		return value
	var best = 0.0
	for zi in unit._poacher_zone_counts:
		if unit._poacher_zone_counts[zi] <= 0 or zi < 0 or zi >= RunData.get_player_count():
			continue
		var modifier = float(RunData.get_player_effect(Keys.poacher_zone_materials_hash, zi))
		if modifier < 0:
			return value
		best = max(best, modifier)
	return value * (1.0 + best / 100.0)


# 敌袭结束后的清场阶段（自动拾取消耗品、结算升级）也返回运行时：这期间的拾取、治疗、升级仍触发蓝图
func _be_rt():
	var m = BEMain.get_mod()
	return m.runtime if m != null and m.runtime != null and not m.runtime.wave_over else null


# 离开战斗场景（进商店、结束一局、中途退出）时才结束本波
func _exit_tree() -> void:
	var rt = _be_rt()
	if rt != null and rt.main == self:
		rt.end_wave(rt.cleaning and not _is_wave_failed and not _is_run_lost)


# 清场（打完一波、死亡、失败）开始：撤销状态扳机，之后不再执行作用于战场的效果
func clean_up_room() -> void:
	var rt = _be_rt()
	if rt != null:
		rt.begin_cleanup()
	.clean_up_room()


func _on_EntitySpawner_players_spawned(players: Array) -> void:
	._on_EntitySpawner_players_spawned(players)
	var m = BEMain.get_mod()
	if m == null:
		return
	m.apply_pending_start(self)
	m.runtime.start_wave(self)
	for player in players:
		if player != null:
			var _e = player.connect("took_damage", self, "_be_on_player_took_damage")
	for p in RunData.get_player_count():
		m.runtime.fire("wave_start", p)


func _be_on_player_took_damage(unit, value: int, _knockback, _is_crit: bool, is_dodge: bool, _is_protected: bool, _armor_did_something: bool, _args, _hit_type: int, _is_one_shot: bool) -> void:
	var rt = _be_rt()
	if rt == null or unit == null or not is_instance_valid(unit):
		return
	if is_dodge:
		rt.fire("dodge", unit.player_index, unit.global_position)
	elif value > 0:
		rt.fire("hit", unit.player_index, unit.global_position)


func on_levelled_up(player_index: int) -> void:
	.on_levelled_up(player_index)
	var rt = _be_rt()
	if rt != null:
		rt.fire("level_up", player_index)


func _on_enemy_died(enemy: Enemy, args: Entity.DieArgs) -> void:
	var counts = not _cleaning_up and args.enemy_killed_by_player
	var pos = enemy.global_position
	var burning = args.is_burning or (is_instance_valid(enemy) and enemy._is_burning)
	var cursed = _be_is_cursed(enemy)
	var evolved = _be_camp(enemy)
	# 致命一击的伤害类型（条件"伤害类型"）：燃烧致死取燃烧的缩放属性，否则取最后一次命中的缩放属性
	var info = {"stats": []}
	if args.is_burning:
		info.stats = BEBehavior.stat_names(enemy._burning.scaling_stats) if is_instance_valid(enemy) and enemy._burning != null else ["stat_elemental_damage"]
	var b = BEBehavior.find_on(enemy)
	if b != null and not args.is_burning:
		info.stats = b.last_stats
	._on_enemy_died(enemy, args)
	var rt = _be_rt()
	if rt == null or not counts:
		return
	var killers = [args.killed_by_player_index] if args.killed_by_player_index >= 0 else []
	if killers.empty():
		for player in _get_live_players():
			killers.push_back(player.player_index)
	for p in killers:
		rt.fire("kill", p, pos, null, info)
		if burning:
			rt.fire("burning_kill", p, pos, null, info)
		if cursed:
			rt.fire("cursed_kill", p, pos, null, info)
		# 史前惧兽：进化（机械 / 异变）敌人
		if evolved != "":
			rt.fire("evolved_kill", p, pos, null, info)
			rt.fire(evolved + "_kill", p, pos, null, info)


# 进化敌人的阵营："meca" / "mutant" / ""
static func _be_camp(enemy) -> String:
	if not is_instance_valid(enemy) or not "_is_meca" in enemy:
		return ""
	return "meca" if enemy._is_meca else ("mutant" if enemy._is_mutant else "")


static func _be_is_cursed(enemy) -> bool:
	if not is_instance_valid(enemy) or not "effect_behaviors" in enemy or enemy.effect_behaviors == null:
		return false
	for b in enemy.effect_behaviors.get_children():
		if b.get_script() != null and b.get_script().resource_path.ends_with("curse_enemy_effect_behavior.gd"):
			return true
	return false


func _on_neutral_died(neutral: Neutral, args: Entity.DieArgs) -> void:
	var counts = not _cleaning_up
	var pos = neutral.global_position
	._on_neutral_died(neutral, args)
	var rt = _be_rt()
	if rt == null or not counts:
		return
	if args.killed_by_player_index >= 0:
		rt.fire("tree_kill", args.killed_by_player_index, pos)
	else:
		for player in _get_live_players():
			rt.fire("tree_kill", player.player_index, pos)


func _on_enemy_took_damage(enemy: Enemy, value: int, knockback_direction: Vector2, is_crit: bool, is_dodge: bool, is_protected: bool, armor_did_something: bool, args: TakeDamageArgs, hit_type: int, is_one_shot: bool) -> void:
	._on_enemy_took_damage(enemy, value, knockback_direction, is_crit, is_dodge, is_protected, armor_did_something, args, hit_type, is_one_shot)
	if not is_crit or _cleaning_up or args.from_player_index < 0:
		return
	var rt = _be_rt()
	if rt == null:
		return
	# 原版的死亡是延迟调用：按"本次伤害后生命为 0"判断暴击击杀
	var killed = enemy.dead or enemy.current_stats.health <= 0
	var b = BEBehavior.find_on(enemy)
	var info = {"stats": b.last_stats if b != null else []}
	rt.fire("crit", args.from_player_index, enemy.global_position, enemy if not killed else null, info)
	if killed:
		rt.fire("crit_kill", args.from_player_index, enemy.global_position, null, info)


func _on_HalfWaveTimer_timeout() -> void:
	._on_HalfWaveTimer_timeout()
	var rt = _be_rt()
	if rt != null:
		for p in RunData.get_player_count():
			rt.fire("half_wave", p)


func on_consumable_picked_up(consumable: Node, player_index: int) -> void:
	var was_picked = consumable.already_picked_up
	var pos = consumable.global_position
	var data = consumable.consumable_data
	.on_consumable_picked_up(consumable, player_index)
	var rt = _be_rt()
	if rt != null and not was_picked:
		rt.fire("consumable", player_index, pos)
		if data != null and (data.my_id_hash == Keys.consumable_item_box_hash or data.my_id_hash == Keys.consumable_legendary_item_box_hash):
			rt.fire("crate", player_index, pos)


func on_gold_picked_up(gold: Node, player_index: int) -> void:
	var was_picked = gold.already_picked_up
	.on_gold_picked_up(gold, player_index)
	var rt = _be_rt()
	if rt != null and not was_picked and player_index >= 0 and not _cleaning_up:
		rt.fire("gold", player_index)


func on_player_healed(value: int, player_index: int) -> void:
	.on_player_healed(value, player_index)
	var rt = _be_rt()
	if rt != null and value > 0:
		rt.fire("heal", player_index)


func _on_WaveTimer_timeout() -> void:
	var rt = _be_rt()
	if rt != null:
		for p in RunData.get_player_count():
			rt.fire("wave_end", p)
		rt.begin_cleanup()
	._on_WaveTimer_timeout()
