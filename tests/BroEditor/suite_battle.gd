extends "res://mods/tests/BroEditor/test_base.gd"

# battle：真实场景（战斗中的蓝图、读档继续）


func test_85_battle_graph() -> void:
	var GE = load(GraphEffectScript)
	var g = GE.new_graph()
	var pairs = [
		["interval", {"secs": 1}, "add_gold", {"value": 1}],
		["still", {}, "temp_stat", {"stat": "stat_luck", "value": 50}],
		["hit", {}, "add_gold", {"value": 100}],
		["level_up", {}, "perm_stat", {"stat": "stat_armor", "value": 7}],
		["kill", {}, "add_gold", {"value": 1000}],
		["wave_start", {}, "perm_stat", {"stat": "stat_engineering", "value": 3}],
		["enemy_hit", {}, "vuln", {"pct": 25, "secs": 30}],
		["on_explode", {}, "add_gold", {"value": 500}],
		["consumable", {}, "perm_stat", {"stat": "stat_harvesting", "value": 4}],
	]
	for pr in pairs:
		GE.add_link(g, GE.add_node(g, pr[0], Vector2.ZERO, pr[1]), GE.add_node(g, pr[2], Vector2.ZERO, pr[3]))
	var p = m.new_profile()
	p.graph = g
	m.profiles[CH] = p
	m.apply_all()
	_setup_player(CH)
	rd.players_data[0].items = []
	rd.add_character(m.find_character(CH), 0)
	rd.add_weapon(isvc.get_element_safe(isvc.weapons, "weapon_fist_1"), 0)
	rd.current_wave = 1
	TempStats.reset()
	var eng0 = rd.get_player_effect(Keys.generate_hash("stat_engineering"), 0)
	var _e = tree.change_scene("res://main.tscn")
	yield(_frames(10), "completed")
	var main = tree.current_scene
	_check(not m.runtime.wave_over, "runtime started")
	_eq(rd.get_player_effect(Keys.generate_hash("stat_engineering"), 0), eng0 + 3, "wave_start fired")
	var player = main._players[0]
	player.disable_hurtbox()
	main._wave_timer.start(600)
	var gold0 = rd.players_data[0].gold
	yield(tree.create_timer(1.5), "timeout")
	_check(rd.players_data[0].gold - gold0 >= 1, "interval fired")
	_eq(TempStats.get_stat(Keys.generate_hash("stat_luck"), 0), 50, "still state holds temp stat")
	player._move_locked = true
	player._current_movement = Vector2(1, 0)
	yield(tree.create_timer(0.6), "timeout")
	_eq(TempStats.get_stat(Keys.generate_hash("stat_luck"), 0), 0, "leaving state reverts")
	player._current_movement = Vector2.ZERO
	player._move_locked = false
	gold0 = rd.players_data[0].gold
	var hit_args = TakeDamageArgs.new(-1)
	hit_args.bypass_invincibility = true
	hit_args.dodgeable = false
	var _r = player.take_damage(1, hit_args)
	yield(tree, "physics_frame")
	yield(tree, "idle_frame")
	_check(rd.players_data[0].gold - gold0 >= 100, "hit fired")
	player._invincibility_timer.stop()
	player.disable_hurtbox()
	var armor0 = _armor()
	rd.add_xp(int(rd.get_next_level_xp_needed(0)) + 1, 0)
	yield(_frames(2), "completed")
	_eq(_armor(), armor0 + 7, "level_up fired")
	var enemy = null
	for i in 300:
		var es = main._entity_spawner.get_all_enemies(false)
		if not es.empty():
			enemy = es[0]
			break
		yield(tree, "idle_frame")
	_check(enemy != null, "enemy spawned")
	if enemy != null:
		var beb = load("res://mods-unpacked/Mojimoon-BroEditor/graph/enemy_behavior.gd").find_on(enemy)
		_check(beb != null, "enemy behavior attached")
		if beb != null:
			m.runtime.fire("enemy_hit", 0, enemy.global_position, enemy, {"hp_pct": 100.0, "stats": []})
			_eq(beb.get_bonus_damage(null, 0), 25, "vuln on the hit enemy")
		var ex = load("res://items/all/00_base_game/rip_and_tear/rip_and_tear_effect_1.tres")
		var args = WeaponServiceExplodeArgs.new()
		args.pos = player.global_position
		args.damage = 1
		args.from_player_index = 0
		args.ignored_objects = [enemy]
		gold0 = rd.players_data[0].gold
		WeaponService.explode(ex, args)
		_eq(rd.players_data[0].gold - gold0, 500, "explosion trigger")
		args.set_meta("be_bp", true)
		gold0 = rd.players_data[0].gold
		WeaponService.explode(ex, args)
		_eq(rd.players_data[0].gold - gold0, 0, "blueprint explosions do not re-trigger")
		yield(_frames(2), "completed")
		gold0 = rd.players_data[0].gold
		var _k = enemy.take_damage(999999, TakeDamageArgs.new(0))
		yield(_frames(3), "completed")
		_check(rd.players_data[0].gold - gold0 >= 1000, "kill fired")
		# 爆炸节点的详细信息：范围、暴击、基础伤害真实生效，不改共用的原版爆炸
		var fx_scale = ex.scale
		var en_x = {"params": {"stat": "stat_armor", "pct": 0, "damage": 40, "scale": 2.0, "crit_chance": 30, "crit_damage": 3.0, "accuracy": 50}}
		m.runtime._explode(en_x, 0, player.global_position)
		yield(_frames(2), "completed")
		var want = max(0.1, 2.0 * (1.0 + Utils.get_stat(Keys.explosion_size_hash, 0) / 100.0))
		var inst = null
		for c in main._explosions.get_children():
			if c.player_index == 0 and abs(c.scale.x - want) < 0.001:
				inst = c
		_check(inst != null, "explosion with the scale from details")
		if inst != null:
			_eq(inst._hitbox.crit_damage, 3.0, "crit damage from details")
			_check(abs(inst._hitbox.accuracy - 0.5) < 0.001, "accuracy from details")
			_check(inst._hitbox.damage >= 40, "base damage from details: %s" % inst._hitbox.damage)
		_eq(ex.scale, fx_scale, "shared vanilla explosion untouched")
	main._on_WaveTimer_timeout()
	yield(_frames(2), "completed")
	_check(m.runtime.cleaning and not m.runtime.wave_over, "wave end enters the clean-up phase")
	# 清场阶段自动拾取的消耗品仍触发蓝图（暴食 / 农夫拆解后的"拾取消耗品"）；作用于战场的效果不执行
	var harv0 = rd.get_player_effect(Keys.stat_harvesting_hash, 0)
	var cons = main.get_node_from_pool(main._consumable_pool_id, main._consumables_container)
	if cons == null:
		cons = main.consumable_scene.instance()
		main._consumables_container.add_child(cons)
	cons.consumable_data = isvc.get_consumable_for_tier(Tier.COMMON)
	cons.already_picked_up = false
	main._consumables.push_back(cons)
	main.on_consumable_picked_up(cons, 0)
	_eq(rd.get_player_effect(Keys.stat_harvesting_hash, 0), harv0 + 4, "consumable picked up while cleaning up fires")
	var n_ex = main._explosions.get_child_count()
	m.runtime._execute({"params": {}}, {"kind": "explode", "params": {"damage": 10}}, 0, {"pos": player.global_position, "target": null, "hold": null, "info": {}})
	yield(_frames(2), "completed")
	_eq(main._explosions.get_child_count(), n_ex, "no explosions while cleaning up")
	var _b = tree.change_scene(MenuData.character_selection_scene)
	yield(_frames(4), "completed")
	_check(m.runtime.wave_over and not m.runtime.cleaning, "leaving the battle ends the wave")


# 魅惑、生成敌人、武器损坏（战斗中）
func test_86_battle_new_effects() -> void:
	_setup_player(CH)
	rd.players_data[0].items = []
	rd.add_character(m.find_character(CH), 0)
	rd.add_weapon(isvc.get_element_safe(isvc.weapons, "weapon_fist_1"), 0)
	rd.add_weapon(isvc.get_element_safe(isvc.weapons, "weapon_fist_1"), 0)
	rd.current_wave = 1
	var _e = tree.change_scene("res://main.tscn")
	yield(_frames(10), "completed")
	var main = tree.current_scene
	var player = main._players[0]
	player.disable_hurtbox()
	main._wave_timer.start(600)
	var sp = main._entity_spawner
	var births = sp.active_births
	m.runtime._spawn({"params": {"enemy": "baby_alien", "n": 2}}, 0)
	_eq(sp.active_births - births, 2, "two enemies spawning")
	var enemy = null
	for i in 300:
		var es = sp.get_all_enemies(false)
		if not es.empty():
			enemy = es[0]
			break
		yield(tree, "idle_frame")
	_check(enemy != null, "enemy spawned")
	if enemy != null and ResourceLoader.exists(m.runtime.CHARM_SCENE):
		m.runtime._charm(0, enemy)
		_check(enemy.get_charmed_by_player_index() == 0, "charmed")
	var ws = rd.get_player_weapons_ref(0)
	var n = ws.size()
	var gold0 = rd.players_data[0].gold
	m.runtime._break({"src": ws[1]}, 3, 0)
	yield(_frames(3), "completed")
	_eq(rd.get_player_weapons_ref(0).size(), n - 1, "weapon broke")
	_eq(player.current_weapons.size(), n - 1, "weapon node removed")
	# 生成敌人：超过上限截断；"秒" > 0 时分批生成，敌袭结束时清空
	var rt = m.runtime
	var count0 = sp.active_births + sp.get_all_enemies(false).size()
	rt._spawn({"params": {"enemy": "baby_alien", "n": 3, "secs": 0.3}}, 0)
	_eq(rt._spawn_queue.size(), 1, "spread spawn queued")
	yield(_frames(45), "completed")
	_check(rt._spawn_queue.empty(), "spread spawn finished")
	_check(sp.active_births + sp.get_all_enemies(false).size() - count0 >= 3, "spread spawn spawned 3")
	rt._spawn({"params": {"enemy": "baby_alien", "n": 100000, "secs": 1000}}, 0)
	_eq(rt._spawn_queue[0].left if not rt._spawn_queue.empty() else -1, rt.SPAWN_MAX, "spawn count capped")
	main._on_WaveTimer_timeout()
	yield(_frames(2), "completed")
	_check(rt._spawn_queue.empty(), "wave end clears pending spawns")
	yield(_frames(2), "completed")
	var _b = tree.change_scene(MenuData.character_selection_scene)
	yield(_frames(4), "completed")


# 一局进行中删除自定义道具 / 武器后读档继续：不应报错（找不到的对象被原版读档逻辑跳过）
func test_150_resume_after_delete() -> void:
	var pd = tree.root.get_node("ProgressData")
	var cid = m.create_custom(CH)
	var iid = m.create_custom_item(_plain_item().my_id)
	var base = _family_from(0, 0)
	var wtier = m.create_custom_weapon(base[0].weapon_id)
	var wid = m.find_target("weapon", wtier).weapon_id
	while not m.family_complete(wid):
		var add = m.addable_tiers(wid)
		m.add_weapon_tier(wid, add[-1])
	m.apply_all()
	_setup_player(cid)
	rd.players_data[0].items = []
	rd.add_character(m.find_character(cid), 0)
	rd.add_weapon(m.find_target("weapon", wtier), 0)
	rd.add_item(m.find_target("item", iid), 0)
	rd.current_wave = 3
	pd.save_run_state()
	_check(pd.saved_run_state.has_run_state, "run state saved")
	_check(not m.delete_custom(cid), "character in a saved run cannot be deleted")
	_eq(m.rename_custom("character", cid, "renamed_mid_run"), "", "nor renamed")
	_check(m.delete_custom_item(iid), "item deleted mid-run")
	_check(m.delete_custom_weapon(wid), "weapon deleted mid-run")
	m.apply_all()
	pd.load_game_file()
	rd.resume_from_state(pd.saved_run_state)
	_check(rd.players_data[0].current_character != null, "character kept")
	_eq(rd.players_data[0].weapons.size(), 0, "deleted weapon dropped from the run")
	var _e = tree.change_scene("res://main.tscn")
	yield(_frames(60), "completed")
	_check(tree.current_scene != null, "battle scene running after resume")
	var _s = tree.change_scene(MenuData.shop_scene if "shop_scene" in MenuData else "res://ui/menus/shop/shop.tscn")
	yield(_frames(30), "completed")
	_check(tree.current_scene != null, "shop scene running after resume")
	var _b = tree.change_scene(MenuData.character_selection_scene)
	yield(_frames(4), "completed")
	pd.reset_and_save_new_run_state()


# 导入贴图：战斗中角色 / 道具外观与武器贴图替换；存档读档后外观仍是导入的贴图
func test_151_sprites_in_battle() -> void:
	var pd = tree.root.get_node("ProgressData")
	var src = Image.new()
	src.create(30, 30, false, Image.FORMAT_RGBA8)
	src.fill(Color(0, 0, 1, 1))
	var path = OS.get_user_data_dir() + "/be_test_sprite_b.png"
	src.save_png(path)
	var cid = m.create_custom(CH)
	var iid = m.create_custom_item(_plain_item().my_id)
	var wtier = m.create_custom_weapon(_family_from(0, 0)[0].weapon_id)
	var wid = m.find_target("weapon", wtier).weapon_id
	m.profiles[cid].sprite = m.import_sprite(path, cid, m.sprite_canvas("character", cid), false)
	m.item_profiles[iid].sprite = m.import_sprite(path, iid, m.sprite_canvas("item", iid), false)
	m.weapon_families[wid].sprite = m.import_sprite(path, wid, m.sprite_canvas("weapon", wid), true)
	m.apply_all()
	m.reregister_weapons()
	var ctex = m.find_character(cid).item_appearances[0].sprite
	var itex = m.find_target("item", iid).item_appearances[0].sprite
	var wtex = m.weapon_sprite(m.find_target("weapon", wtier))
	_setup_player(cid)
	rd.players_data[0].items = []
	rd.players_data[0].appearances = []
	rd.add_character(m.find_character(cid), 0)
	rd.add_item(m.find_target("item", iid), 0)
	rd.add_weapon(m.find_target("weapon", wtier), 0)
	rd.current_wave = 2
	var _e = tree.change_scene("res://main.tscn")
	yield(_frames(10), "completed")
	var player = tree.current_scene._players[0]
	player.disable_hurtbox()
	var texs = []
	for s in player._item_appearances:
		texs.push_back(s.texture)
	_check(ctex in texs, "character sprite shown")
	_check(itex in texs, "item sprite shown")
	_check(not player.current_weapons.empty() and player.current_weapons[0].sprite.texture == wtex, "weapon sprite shown")
	# 攻击后原版换贴图的各种途径（冷却贴图、投掷贴图、动画轨道、碳弓的箭）都换回导入的贴图
	var winst = player.current_weapons[0]
	var other = load("res://items/characters/well_rounded/well_rounded_icon.png")
	winst.update_sprite(other)
	_eq(winst.sprite.texture, wtex, "update_sprite reverted to the imported sprite")
	winst.sprite.texture = other
	_eq(winst.sprite.texture, wtex, "direct texture change reverted")
	var bow_base = isvc.get_element_safe(isvc.weapons, "weapon_carbon_bow_1")
	if bow_base != null:
		var bt = m.create_custom_weapon(bow_base.weapon_id)
		var bwid = m.find_target("weapon", bt).weapon_id
		m.weapon_families[bwid].sprite = m.import_sprite(path, bwid, m.sprite_canvas("weapon", bwid), true)
		m.reregister_weapons()
		var btex = m.weapon_sprite(m.find_target("weapon", bt))
		player.add_weapon(m.find_target("weapon", bt), player.current_weapons.size())
		var bow = player.current_weapons.back()
		yield(_frames(2), "completed")
		bow._show_next_arrow()
		var _h = bow.take_next_projectile_stat()
		_eq(bow.sprite.texture, btex, "carbon bow keeps the imported sprite after shooting")
	# 射弹：自定义远程武器的射弹换贴图，同一基底场景的原版射弹不受影响
	var rbase = _family_from(0, 1)[0]
	var rt = m.create_custom_weapon(rbase.weapon_id)
	var rwid = m.find_target("weapon", rt).weapon_id
	m.weapon_families[rwid].proj = m.import_sprite(path, rwid + "_proj", m.sprite_canvas("proj", rwid), true)
	m.reregister_weapons()
	var rst = m.find_target("weapon", rt).stats
	var sargs = WeaponServiceSpawnProjectileArgs.new()
	sargs.from_player_index = 0
	var pr = WeaponService.spawn_projectile(player.global_position, rst, 0.0, player, sargs)
	var vr = WeaponService.spawn_projectile(player.global_position, rbase.stats, 0.0, player, sargs)
	yield(_frames(2), "completed")
	_check(is_instance_valid(pr) and pr.get_node("Sprite").texture == m._sprite_texture(m.weapon_families[rwid], "proj"), "custom projectile sprite")
	_check(is_instance_valid(vr) and vr != pr and vr.get_node("Sprite").texture != pr.get_node("Sprite").texture, "vanilla projectile keeps its sprite")
	pd.save_run_state()
	pd.load_game_file()
	rd.resume_from_state(pd.saved_run_state)
	var after = []
	for a in rd.players_data[0].appearances:
		after.push_back(a.sprite)
	_check(ctex in after and itex in after, "imported sprites restored after resume")
	var _b = tree.change_scene(MenuData.character_selection_scene)
	yield(_frames(4), "completed")
	pd.reset_and_save_new_run_state()


# "每帧检查"：对每个敌人持续检查（敌人生命低于 X% → 按属性几率 → 魅惑 N 秒）；燃烧的持续时间 / 扩散 / 伤害类型
func test_87_tick_trigger_charm_ignite() -> void:
	var GE = load(GraphEffectScript)
	var g = GE.new_graph()
	var t = GE.add_node(g, "tick", Vector2.ZERO)
	var hp = GE.add_node(g, "enemy_hp_below", Vector2.ZERO, {"pct": 101})
	var ch = GE.add_node(g, "stat_chance", Vector2.ZERO, {"base": 100, "stat": "stat_max_hp", "pct": 0})
	GE.add_link(g, t, hp)
	GE.add_link(g, hp, ch)
	GE.add_link(g, ch, GE.add_node(g, "charm", Vector2.ZERO, {"secs": 2}))
	GE.add_link(g, hp, GE.add_node(g, "ignite", Vector2.ZERO, {"value": 3, "secs": 5, "spread": 1, "stat": "stat_max_hp", "pct": 50}))
	var p = m.new_profile()
	p.graph = g
	m.profiles[CH] = p
	m.apply_all()
	var text = GE.graph_text(g, false)
	_check(text.find("2") >= 0 and text.find("5") >= 0, "charm / ignite text shows the new fields")
	_setup_player(CH)
	rd.players_data[0].items = []
	rd.add_character(m.find_character(CH), 0)
	rd.add_weapon(isvc.get_element_safe(isvc.weapons, "weapon_fist_1"), 0)
	rd.current_wave = 1
	TempStats.reset()
	var _e = tree.change_scene("res://main.tscn")
	yield(_frames(10), "completed")
	var main = tree.current_scene
	main._players[0].disable_hurtbox()
	main._wave_timer.start(600)
	var enemy = null
	for i in 300:
		var es = main._entity_spawner.get_all_enemies(false)
		if not es.empty():
			enemy = es[0]
			break
		yield(tree, "idle_frame")
	_check(enemy != null, "enemy spawned")
	if enemy != null:
		yield(_frames(3), "completed")
		_check(enemy.get_charmed_by_player_index() == 0, "tick trigger charmed the enemy without a hit")
		var timer = null
		for c in enemy.effect_behaviors.get_children():
			if "charmed" in c:
				timer = c.get_node("CharmTimer")
		_check(timer != null and timer.time_left <= 2.0 and timer.wait_time == 8, "charm lasts the node's duration; vanilla duration restored")
		_check(enemy._burning != null and enemy._burning.duration == 5 and enemy._burning.spread >= 1, "ignite duration and spread")
		var want = WeaponService.apply_damage_bonus(3 + int(Utils.get_stat(Keys.stat_max_hp_hash, 0) * 0.5), 0)
		_check(enemy._burning != null and enemy._burning.damage == want and want > 3, "ignite scales with the chosen stat (50% max HP)")
		var sp = enemy.current_stats.speed
		m.runtime._slow({"id": 99, "kind": "slow", "params": {"pct": -10, "secs": 1}}, enemy)
		_check(enemy.current_stats.speed > sp, "negative slow speeds the enemy up")
		yield(tree.create_timer(1.3), "timeout")
		_check(is_instance_valid(enemy) and abs(enemy.current_stats.speed - sp) < 0.5, "slow with a duration is restored")
	main._on_WaveTimer_timeout()
	yield(_frames(2), "completed")
	var _b = tree.change_scene(MenuData.character_selection_scene)
	yield(_frames(4), "completed")
	m.profiles.erase(CH)
	m.apply_all()


# 碳纤维弓：随机四属性加成与各属性特效（效果是弓的脚本读的；改动后仍按属性找到、数值生效）
func test_310_carbon_bow() -> void:
	var Catalog = load(MOD_DIR + "catalog.gd")
	var wid = "weapon_carbon_bow_1"
	var effects = m.orig_effects(wid)
	if effects.empty():
		return
	var idx = {}
	for i in effects.size():
		_check(effects[i] is CarbonBowStatEffect, "carbon effect %d keeps its script" % i)
		idx[effects[i].stat_name] = i
	for e in m.build_effects(wid, m.new_profile()):
		var t = m.effect_text(e)
		_check(t != "" and t.find("{") < 0, "text: " + t)
	var specs = []
	for i in effects.size():
		specs.push_back({"from": wid, "i": i})
	specs[idx.stat_ranged_damage].set = {"value": 3}
	specs[idx.stat_melee_damage].set = {"value": 80, "duration": 1.5}
	specs[idx.stat_elemental_damage].sub = {"burning_data": {"duration": 9}}
	specs[idx.stat_engineering].set = {"value": 100}
	specs[idx.stat_engineering].sub = {"structure_effect.stats": {"damage": 77}}
	_check("burning_data" in Catalog.sub_fields(effects[idx.stat_elemental_damage]), "burning details listed")
	_check("structure_effect.stats" in Catalog.sub_fields(effects[idx.stat_engineering]), "landmine details listed")
	var p = m.new_profile()
	p.effects = specs
	m.weapon_profiles[wid] = p
	m.apply_all()
	_eq(effects[idx.stat_ranged_damage].value, 1, "template untouched")
	_setup_player(CH)
	rd.players_data[0].items = []
	rd.add_character(m.find_character(CH), 0)
	rd.add_weapon(isvc.get_element_safe(isvc.weapons, wid), 0)
	rd.current_wave = 1
	var _e = tree.change_scene("res://main.tscn")
	yield(_frames(10), "completed")
	var main = tree.current_scene
	var player = main._players[0]
	player.disable_hurtbox()
	main._wave_timer.start(600)
	var bow = null
	for w in player.current_weapons:
		if w is CarbonBowWeapon:
			bow = w
	_check(bow != null, "carbon bow in battle")
	if bow != null:
		_eq(bow._stat_effects.size(), 4, "four stat effects found")
		_eq(bow._variants.size(), 4, "four variants")
		var base_pierce = bow.stats.piercing
		_eq(bow._variants[Keys.stat_ranged_damage_hash].piercing - base_pierce, 3, "ranged piercing edited")
		_eq(bow._variants[Keys.stat_elemental_damage_hash].burning_data.duration >= 9, true, "burning duration edited")
		_eq(bow._stat_effects[Keys.stat_melee_damage_hash].duration, 1.5, "slow duration edited")
		_eq(bow._stat_effects[Keys.stat_engineering_hash].structure_effect.stats.damage, 77, "landmine damage edited")
		for h in bow._variants:
			_eq(bow._variants[h].scaling_stats.size(), 1, "variant scales with one stat")
			_eq(bow._variants[h].scaling_stats[0][0], h, "variant scales with its stat")
	main._on_WaveTimer_timeout()
	yield(_frames(2), "completed")
	var _b = tree.change_scene(MenuData.character_selection_scene)
	yield(_frames(4), "completed")
