extends Reference

# BetterCodex 无头测试（run_tests.sh 调用；BC_MODE = normal / compat，compat 同时加载 ImprovedTooltips）

const MOD_ID = "Mojimoon-BetterCodex"
const DIR = "res://mods-unpacked/Mojimoon-BetterCodex/"

var tree: SceneTree
var m
var Calc
var Preview
var Extras
var _current = ""
var _failures = []
var _checks = 0


func run(p_tree: SceneTree):
	tree = p_tree
	if OS.get_environment("BC_TEST") != "1":
		printerr("Refusing to run: use run_tests.sh")
		return 2
	m = tree.root.get_node_or_null("ModLoader/" + MOD_ID)
	if m == null:
		printerr("Mod node not found")
		return 2
	if OS.get_environment("BC_MODE") == "compat":
		print("IT loaded: ", tree.root.get_node_or_null("ModLoader/_wl-ImprovedTooltips") != null)
	Calc = load(DIR + "calc.gd")
	Preview = load(DIR + "preview.gd")
	Extras = load(DIR + "ui/extras.gd")
	_unlock_everything()
	var only = OS.get_environment("BC_ONLY")
	var tests = []
	for method in get_method_list():
		if method.name.begins_with("test_") and (only == "" or method.name.find(only) >= 0):
			tests.push_back(method.name)
	tests.sort()
	for t in tests:
		_current = t
		_setup_player()
		var c0 = _checks
		var state = call(t)
		if state is GDScriptFunctionState:
			yield(state, "completed")
		print("  ran %s (%d checks)" % [t, _checks - c0])
	print("%d checks, %d failures" % [_checks, _failures.size()])
	for f in _failures:
		printerr("FAIL ", f)
	if _failures.empty():
		print("ALL TESTS PASSED")
	return 0 if _failures.empty() else 1


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_failures.push_back(_current + ": " + msg)


func _eq(a, b, msg: String) -> void:
	_check(a == b, "%s (expected %s, got %s)" % [msg, str(b), str(a)])


func _unlock_everything() -> void:
	ProgressData.items_unlocked = []
	for it in ItemService.items:
		ProgressData.items_unlocked.push_back(it.my_id_hash)
	ProgressData.items_bought = {}
	for x in ItemService.items + ItemService.weapons:
		ProgressData.items_bought[x.my_id_hash] = 10
	ProgressData.weapons_unlocked = []
	for w in ItemService.weapons:
		if not ProgressData.weapons_unlocked.has(w.weapon_id_hash):
			ProgressData.weapons_unlocked.push_back(w.weapon_id_hash)


func _setup_player(char_id: String = "") -> void:
	RunData.set_player_count(1, true)
	var c = ItemService.characters[0]
	for x in ItemService.characters:
		if x.my_id == char_id:
			c = x
	RunData.players_data[0].current_character = c
	RunData.players_data[0].items = [c]
	RunData.current_wave = 1
	RunData.current_difficulty = 0
	Utils.reset_stat_caches()
	RunData.bc_reset_mutable_counts()


func _set_stat(key: int, v) -> void:
	RunData.players_data[0].effects[key] = v
	Utils.reset_stat_caches()


func _item(id: String):
	for it in ItemService.items:
		if it.my_id == id:
			return it
	return null


func _weapon(id: String):
	for w in ItemService.weapons:
		if w.my_id == id:
			return w
	return null


func _wait(n: int = 3):
	for i in n:
		yield(tree, "idle_frame")


# ---- 计算 ----

# 移植的 tooltip 冷却与游戏 get_cooldown_value 完全一致（全部武器，攻速 -50 / 0 / 50 / 200）
func test_calc_tooltip_matches_game() -> void:
	for atk in [-50, 0, 50, 200]:
		_set_stat(Keys.stat_attack_speed_hash, atk)
		var rng = Utils.get_stat(Keys.stat_range_hash, 0)
		var bad = []
		for w in ItemService.weapons:
			var args = WeaponServiceInitStatsArgs.new()
			args.sets = w.sets
			args.effects = w.effects
			var cur = WeaponService.init_melee_stats(w.stats, 0, args) if w.type == WeaponData.Type.MELEE else WeaponService.init_ranged_stats(w.stats, 0, false, args)
			var t = Calc.timing(w.stats, (Utils.get_stat(Keys.stat_attack_speed_hash, 0) + cur.attack_speed_mod) / 100.0, rng, 6)
			if abs(t.tooltip - cur.get_cooldown_value(0, 1.0)) > 0.0005:
				bad.push_back("%s %s vs %s" % [w.my_id, t.tooltip, cur.get_cooldown_value(0, 1.0)])
			if t.shots > 0 and abs(t.reload_tooltip - cur.get_cooldown_value(0, cur.additional_cooldown_multiplier)) > 0.02:
				bad.push_back("%s reload %s" % [w.my_id, t.reload_tooltip])
		_check(bad.empty(), "atk %d: %s" % [atk, str(bad.slice(0, 4))])
	_set_stat(Keys.stat_attack_speed_hash, 0)


func test_calc_frames() -> void:
	_eq(Calc.cd_frames(60, 0.5), 40, "60f +50%")
	_eq(Calc.cd_frames(60, -0.5), 90, "60f -50%")
	_eq(Calc.cd_frames(3, 5.0), 2, "min cooldown")
	_eq(Calc.tween(0.05), 4, "0.05s tween")
	_eq(Calc.tween(0.1), 8, "0.1s tween")
	_check(abs(Calc.avg_duration(10, 10) - 10) < 1e-6, "degenerate avg")
	var pistol = _weapon("weapon_pistol_1")
	if pistol != null:
		var t = Calc.timing(pistol.stats, 0, 0, 6)
		_check(t.min <= t.avg and t.avg <= t.max, "avg within range")
		_check(Calc.dps_change(pistol.stats, 0.5, 0, 6) > 0, "attack speed raises dps")
		_eq(Calc.dps_change(pistol.stats, 0, 0, 6), 0.0, "zero change at 0")


# 价格：去掉玩家价格效果后与原始公式一致（噩梦通胀取自难度数据），且不改动玩家效果
func test_price_preview() -> void:
	var effects = RunData.players_data[0].effects
	effects[Keys.items_price_hash] = -30
	_eq(Preview.nightmare_inflation(), 10, "nightmare inflation from difficulty data")
	for nm in [false, true]:
		var infl = 0.11 if nm else 0.1
		for base in [10, 37, 90]:
			for wave in [0, 1, 7, 19]:
				_eq(Preview.price(base, wave, nm, false), int(max(1.0, base + wave + base * wave * infl)), "price %d w%d nm%s" % [base, wave, nm])
	_check(Preview.price(30, 25, false, false) > int(30 + 25 + 30 * 25 * 0.1), "endless factor applied")
	_eq(effects[Keys.items_price_hash], -30, "player effect restored")
	effects[Keys.items_price_hash] = 0
	_check(abs(Preview.price_increment(20, false, false) - 3.0) < 0.06, "increment ~ base*0.1+1")


func test_curse_range() -> void:
	var d = Preview.dlc(Preview.DLC1)
	if d == null:
		return
	_eq(Calc.curse_range(d, 1), [10, 40, 70], "wave 1")
	_eq(Calc.curse_range(d, 21), [50, 80, 110], "wave 21")
	_eq(Calc.curse_range(d, 40), [50, 80, 110], "capped at wave 21")


func test_curse_preview() -> void:
	var it = _item("item_alien_eyes")
	if Preview.dlc(Preview.DLC1) == null or it == null:
		return
	var c = Preview.cursed(it, 80)
	_check(c.is_cursed, "cursed")
	_check(abs(c.curse_factor - 0.8) < 1e-6, "factor 0.8, got %s" % c.curse_factor)
	_eq(Preview.dlc(Preview.DLC1).cursed_item_base_percent_modifier, 40, "modifier restored")
	var w = _weapon("weapon_pistol_1")
	_eq(Preview.cursed(w, 100).stats.damage, int(ceil(w.stats.damage * 2.0)), "weapon damage x2")


func test_meca_preview() -> void:
	var w = _weapon("weapon_pistol_1")
	if not Preview.can_meca(w):
		return
	var mw = Preview.meca(w, 10)
	_check(mw.is_meca, "is meca")
	var per = Preview.dlc(Preview.DLC2).DAMAGE_PER_EVOLUTION_COUNT
	_eq(mw.stats.damage, int(ceil(w.stats.damage * (1.0 + per * 10))), "damage +10 x DAMAGE_PER_EVOLUTION_COUNT")
	_check(not w.is_meca, "original untouched")


func test_mutation_preview() -> void:
	if not Preview.can_mutate():
		return
	var it = _item("item_alien_eyes")
	var key = Keys.stat_evolution_hash
	RunData.players_data[0].effects[key] = 7
	var hi = Preview.mutation(it, 150)
	var lo = Preview.mutation(it, 1)
	_eq(RunData.players_data[0].effects[key], 7, "evolution restored")
	_check(hi.copy.size() + hi.later.size() + hi.remove.size() > 0, "something to show")
	_check(lo.copy.size() <= hi.copy.size(), "less copyable at low evolution")
	for e in hi.copy:
		_check(e.added_by_mutation, "copy marked as mutation")
	# 化石等带 mut_min 的效果：低异变时出现在 later
	var any_later = false
	for x in ItemService.items:
		if Preview.mutation(x, 1).later.size() > 0:
			any_later = true
			break
	_check(any_later, "some effect needs higher mutation")


func test_banned_and_related() -> void:
	var with_ban = null
	for c in ItemService.characters:
		if c.banned_item_groups.size() > 0 or c.banned_items.size() > 0:
			with_ban = c
			break
	_check(with_ban != null, "a character bans items")
	if with_ban != null:
		_check(Extras.banned_items(with_ban).size() > 0, "banned list resolved")
	var chained = 0
	for it in ItemService.items:
		if it.replaced_by != null:
			chained += 1
			var chain = Extras.related_chain(it)
			_check(chain.size() >= 2 and chain.has(it), "chain contains " + it.my_id)
	_check(chained > 0, "replaced_by items exist")


# ---- 图鉴界面 ----

func _open_codex():
	var codex = load("res://ui/menus/pages/menu_codex.tscn").instance()
	codex.name = "MenuCodex"
	tree.root.add_child(codex)
	yield(_wait(), "completed")
	codex._pop()
	yield(_wait(), "completed")
	return codex


func _close(codex) -> void:
	codex.hide()
	tree.root.remove_child(codex)
	codex.free()


func test_codex_filters_and_badges():
	var codex = yield(_open_codex(), "completed")
	var t = codex._bc_tabs.items
	var total = t.inv.get_child_count()
	_check(total > 100, "items listed: %d" % total)
	_check(codex.find_node("BCFilterBar", true, false) != null, "filter bar")
	var badged = 0
	for e in t.all:
		if e.has_node("BCBadges"):
			badged += 1
	_check(badged > 100, "badges added: %d" % badged)
	codex.bc_filter_tag("stat_luck")
	yield(_wait(), "completed")
	var shown = t.inv.get_children()
	_check(shown.size() > 0 and shown.size() < total, "tag filter narrows: %d" % shown.size())
	for e in shown:
		_check(e.item.tags.has("stat_luck"), "tag kept " + e.item.my_id)
	_check(t.ui.tag.get_selected_metadata() == "stat_luck", "tag option selected")
	# 标签多：网格弹窗不超出屏幕，点选即筛选
	t.ui.tag._open()
	yield(_wait(2), "completed")
	var view = t.ui.tag.get_viewport_rect()
	_check(view.encloses(t.ui.tag._popup.get_global_rect()), "tag grid fits on screen: %s" % t.ui.tag._popup.get_global_rect())
	_eq(t.ui.tag._grid.columns, 3, "long list uses 3 columns")
	var pick = 2
	t.ui.tag._grid.get_child(pick).emit_signal("pressed")
	yield(_wait(), "completed")
	_eq(t.f.tag, t.ui.tag.get_item_metadata(pick), "picked tag filters")
	_check(not t.ui.tag._popup.visible, "grid closed after pick")
	codex._bc_on_clear("items")
	_eq(t.inv.get_child_count(), total, "clear restores")
	t.ui.search.text = "item_fossil"
	codex._bc_on_search("item_fossil", "items")
	for e in t.inv.get_children():
		_check(e.item.my_id.find("item_fossil") >= 0, "search " + e.item.my_id)
	codex._bc_on_clear("items")
	var picks = [ItemService.items[0], ItemService.items[3]]
	codex.bc_temp_filter("test", picks, picks[1])
	yield(_wait(), "completed")
	_eq(t.inv.get_child_count(), 2, "temp filter")
	_check(t.ui.temp_row.visible, "temp row visible")
	_check(t.current != null and t.current.my_id_hash == picks[1].my_id_hash, "temp select")
	codex._bc_clear_temp()
	_eq(t.inv.get_child_count(), total, "temp cleared")
	# 重新打开：旧元素释放，不重复加角标
	codex._pop()
	yield(_wait(), "completed")
	_eq(codex._bc_tabs.items.inv.get_child_count(), total, "reopen")
	var w = codex._bc_tabs.weapons
	var wt = w.inv.get_child_count()
	w.f.type = WeaponData.Type.MELEE
	codex._bc_apply("weapons")
	for e in w.inv.get_children():
		_eq(e.item.type, WeaponData.Type.MELEE, "melee filter " + e.item.my_id)
	_check(w.inv.get_child_count() < wt, "melee subset")
	_close(codex)


func _select_weapon(codex, id: String):
	var w = codex._bc_tabs.weapons
	for e in w.all:
		if e.item.my_id == id:
			codex._on_InventoryWeapons_element_pressed(e)
	yield(_wait(), "completed")


func test_codex_weapon_detail():
	var codex = yield(_open_codex(), "completed")
	codex.bc_show_tab("weapons")
	yield(_select_weapon(codex, "weapon_pistol_1"), "completed")
	var w = codex._bc_tabs.weapons
	_check(w.current != null and w.current.my_id == "weapon_pistol_1", "pistol selected")
	var text = w.desc.get_weapon_stats().bbcode_text
	var pistol = w.current
	var t = Calc.timing(pistol.stats, Utils.get_stat(Keys.stat_attack_speed_hash, 0) / 100.0, Utils.get_stat(Keys.stat_range_hash, 0), 6)
	var cur = WeaponService.init_ranged_stats(pistol.stats, 0, false)
	var vanilla = Calc.cooldown_str(cur.get_cooldown_value(0, 1.0))
	if Calc.actual_str(t.avg) != vanilla:
		_check(text.find(vanilla) < 0, "tooltip cooldown %s replaced: %s" % [vanilla, text])
	if OS.get_environment("BC_MODE") != "compat":
		_check(text.find(Calc.actual_str(t.avg)) >= 0, "actual cooldown %s shown: %s (vanilla %s)" % [Calc.actual_str(t.avg), text, vanilla])
	_check(w.extras._calc_text != null and w.extras._calc_text.bbcode_text.find("DPS") >= 0, "calculator")
	_check(w.extras._price_text != null, "price section")
	var header = w.desc._category.get_parent().get_node_or_null("BCCategory")
	_check(header != null and header.visible and not w.desc._category.visible, "type / class header")
	if header != null:
		_eq(header.bbcode_text.count("[url="), w.current.sets.size(), "header links (classes only)")
		_check(header.bbcode_text.find(tr("BC_RANGED")) < 0, "no melee / ranged in header")
		header.emit_signal("meta_clicked", "type:%d" % WeaponData.Type.RANGED)
		yield(_wait(), "completed")
		for e in w.inv.get_children():
			_eq(e.item.type, WeaponData.Type.RANGED, "type filter from header")
		yield(_select_weapon(codex, "weapon_pistol_1"), "completed")
	# 诅咒：描述显示被诅咒的武器
	if w.extras._curse_btn != null:
		w.extras._curse_btn.pressed = true
		yield(_wait(), "completed")
		_check(w.desc.item.is_cursed, "description cursed")
		_check(w.desc.get_weapon_stats().bbcode_text.find(vanilla) < 0 or Calc.actual_str(t.avg) == vanilla, "cursed still actual cd")
		if w.extras._meca_btn != null:
			w.extras._meca_btn.pressed = true
			yield(_wait(), "completed")
			_check(w.desc.item.is_meca and not w.desc.item.is_cursed, "meca replaces curse")
			_check(not w.extras._curse_btn.pressed, "curse toggle off")
	# 等级按钮仍然可用（改连到扩展）
	codex.but_tier1.emit_signal("pressed")
	yield(_wait(), "completed")
	_eq(w.current.tier, 1, "tier 2 via button")
	# 带换弹的武器
	for id in ["weapon_minigun_1", "weapon_shotgun_1", "weapon_smg_1"]:
		yield(_select_weapon(codex, id), "completed")
	codex._bc_filter_set(w.current.sets[0].my_id if w.current.sets.size() > 0 else "")
	_close(codex)


func test_codex_item_detail():
	var codex = yield(_open_codex(), "completed")
	codex.bc_show_tab("items")
	var it = null
	for x in ItemService.items:
		if x.replaced_by != null and x.tags.size() > 0:
			it = x
			break
	codex.bc_focus_item(it, "items")
	yield(_wait(), "completed")
	var t = codex._bc_tabs.items
	_check(t.current == it, "focused related root")
	var header = t.desc._category.get_parent().get_node_or_null("BCCategory")
	_check(header != null and header.visible and not t.desc._category.visible, "item header")
	if header != null and it.tags.size() > 0:
		_eq(header.bbcode_text.count("[url="), it.tags.size(), "tag links in header")
		if it.max_nb == 1:
			_check(header.bbcode_text.find(tr("UNIQUE")) >= 0, "unique shown: " + header.bbcode_text)
		_check(header.bbcode_text.find(t.desc._category.text) < 0 or t.desc._category.text == "", "original category replaced")
		header.emit_signal("meta_clicked", "tag:" + it.tags[0])
		yield(_wait(), "completed")
		_eq(t.f.tag, it.tags[0], "header tag filter")
		codex.bc_focus_item(it, "items")
		yield(_wait(), "completed")
	var icons = 0
	var evo_icons = 0
	for e in t.all:
		if e.has_node("BCBadges"):
			for c in e.get_node("BCBadges").get_children():
				if c is HBoxContainer and c.anchor_left == 1.0:
					icons += 1
					if c.get_child(0).texture.resource_path.find("consumables") >= 0:
						evo_icons += 1
	_check(icons > 50, "source icons bottom-right: %d" % icons)
	_check(evo_icons > 5, "meca / mutant icons bottom-right: %d" % evo_icons)
	# 关联里当前道具（disabled）的图标与其他一样大
	for b in _all(t.extras):
		if b is Button and b.disabled and b.icon != null:
			_check(b.get_stylebox("disabled") == b.get_stylebox("normal"), "disabled style same as normal")
	# 边框涂鸦：内容区内的边框贴图像素被清掉
	var img = codex.get_node("root/shelf").texture.get_data()
	img.lock()
	_eq(img.get_pixel(260, 500).a, 0.0, "frame cleared inside content")
	img.unlock()
	t.extras._on_mut_toggled(true)
	t.extras._on_mut_slid(30)
	_check(t.extras._mut_box.get_child_count() > 0, "mutation lines")
	var nxt = Extras.related_chain(it)[1]
	t.extras._on_related(nxt)
	yield(_wait(), "completed")
	_eq(t.current.my_id, nxt.my_id, "related jump")
	if nxt.tags.size() > 0:
		t.extras._on_tag(nxt.tags[0])
		yield(_wait(), "completed")
		_eq(t.f.tag, nxt.tags[0], "tag jump")
	_close(codex)


# 局内：默认值取当前值
func test_codex_in_run_defaults():
	var e = Extras.new()
	tree.root.add_child(e)
	var main = Node.new()
	main.name = "Main"
	tree.root.add_child(main)
	var prev = tree.current_scene
	tree.current_scene = main
	RunData.current_wave = 11
	RunData.current_difficulty = 5
	_set_stat(Keys.stat_attack_speed_hash, 35)
	RunData.players_data[0].effects[Keys.inflation_modifier_hash] = 10
	e.reset_defaults()
	_check(e.in_run, "in run")
	_eq(e.wave, 11, "wave")
	_check(e.nightmare, "nightmare")
	_eq(e.atk, 35, "attack speed")
	if Preview.dlc(Preview.DLC1) != null:
		_eq(e.curse_pct, 60, "curse median at wave 11")
	tree.current_scene = prev
	main.free()
	e.free()
	RunData.players_data[0].effects[Keys.inflation_modifier_hash] = 0
	_set_stat(Keys.stat_attack_speed_hash, 0)


func test_selection_panel():
	var c = null
	for x in ItemService.characters:
		if x.wanted_tags.size() > 0 and (x.banned_item_groups.size() > 0 or x.banned_items.size() > 0):
			c = x
			break
	if c == null:
		c = ItemService.characters[0]
	_setup_player(c.my_id)
	RunData.current_zone = 0
	var scene = load("res://ui/menus/run/weapon_selection.tscn").instance()
	tree.root.add_child(scene)
	var prev = tree.current_scene
	tree.current_scene = scene
	yield(_wait(5), "completed")
	var info = scene.find_node("BCCharacterInfo", true, false)
	_check(info != null, "character info panel")
	if info != null:
		_check(info.extras.item == c, "shows character")
		if c.wanted_tags.size() > 0:
			info._on_tag(c.wanted_tags[0])
			yield(_wait(), "completed")
			_check(info.codex != null and info.codex.visible, "codex opened")
			var want = 0
			for it in ItemService.items:
				for t in it.tags:
					if c.wanted_tags.has(t):
						want += 1
						break
			_eq(info.codex._bc_tabs.items.inv.get_child_count(), want, "wanted tags temp filter (all tags)")
		info._on_banned(c, null)
		yield(_wait(), "completed")
		_check(info.codex._bc_temp != null, "banned temp filter")
		_eq(info.codex._bc_tabs.items.inv.get_child_count(), Extras.banned_items(c).size(), "banned count")
	tree.current_scene = prev
	tree.root.remove_child(scene)
	scene.free()


# 商店：右键 / C 定位到商品与已有物品；ItemRefund（compat）同时加载时也正常
func test_shop_open_codex():
	var w = _weapon("weapon_pistol_2")
	var owned = Preview.cursed(w, 70) if Preview.dlc(Preview.DLC1) != null else w
	RunData.players_data[0].weapons = [owned]
	RunData.players_data[0].items.push_back(_item("item_alien_eyes"))
	RunData.current_wave = 3
	ItemService.init_unlocked_pool()
	var shop = load("res://ui/menus/shop/shop.tscn").instance()
	var prev = tree.current_scene
	tree.root.add_child(shop)
	tree.current_scene = shop
	yield(_wait(10), "completed")
	var hook = shop.get_node_or_null("BCShopHook")
	_check(hook != null, "hook attached")
	if OS.get_environment("BC_MODE") == "compat" and OS.get_environment("BC_RF") == "1":
		_check(shop.get_node_or_null("ItemRefundController") != null, "ItemRefund attached")
	if hook != null:
		# 已有武器元素：命中测试 → 打开图鉴，定位到 T2，诅咒预设为 70%
		var el = null
		for n in _all(shop):
			if n is InventoryElement and n.item == owned and n.is_visible_in_tree():
				el = n
		_check(el != null, "owned weapon element")
		if el != null:
			_eq(hook._item_of(hook._node_at(shop, el.get_global_rect().get_center())), owned, "hit test")
			hook.open(owned)
			yield(_wait(5), "completed")
			var t = hook.codex._bc_tabs.weapons
			_check(hook.codex.visible, "codex visible")
			_check(t.current != null and t.current.my_id == "weapon_pistol_2", "tier 2 selected: %s" % (t.current.my_id if t.current else "null"))
			if owned.is_cursed:
				_check(t.extras.curse_on and t.extras.curse_pct == 70, "curse preset")
				_check(t.desc.item.is_cursed, "cursed description")
			_check(t.extras.in_run, "in-run defaults in shop")
			hook.codex.hide()
		var card = null
		for n in _all(shop):
			if n is ShopItem and n.item_data != null and n.is_visible_in_tree():
				card = n
				break
		_check(card != null, "shop item card")
		if card != null:
			_eq(hook._item_of(card), card.item_data, "card item")
			hook.open(card.item_data)
			yield(_wait(5), "completed")
			var tab = "weapons" if card.item_data is WeaponData else "items"
			var cur = hook.codex._bc_tabs[tab].current
			_check(cur != null and cur.my_id_hash == card.item_data.my_id_hash, "shop item selected: %s -> %s" % [card.item_data.my_id, cur.my_id if cur else "null"])
			hook.codex.hide()
	tree.current_scene = prev
	tree.root.remove_child(shop)
	shop.queue_free()
	yield(_wait(3), "completed")
	# 跳转用的图鉴跨波次保留：离开商店后移出场景树，列表还在
	var sc = m._shop_codex
	_check(is_instance_valid(sc) and not sc.is_inside_tree(), "shop codex kept out of the tree")
	_check(is_instance_valid(sc) and sc._bc_tabs.weapons.all.size() > 50 and sc._bc_tabs.items.all.size() > 100, "shop codex keeps its lists")
	RunData.players_data[0].weapons = []


func _all(node: Node) -> Array:
	var out = [node]
	for c in node.get_children():
		out += _all(c)
	return out



func test_translations_loaded() -> void:
	_check(tr("BC_SETTINGS") != "BC_SETTINGS", "csv loaded")
	_eq(tr("BC_FRAMES"), "f", "frames unit")


func test_settings_unlock_quick():
	var real_items = ProgressData.items_unlocked
	var real_bought = ProgressData.items_bought
	ProgressData.items_unlocked = []
	ProgressData.items_bought = {}
	m.settings.unlock_all = true
	m.settings.badge_price = false
	var codex = yield(_open_codex(), "completed")
	var t = codex._bc_tabs.items
	_check(not codex.animation_tree.active and codex.get_node("root").rect_position == Vector2.ZERO, "quick open")
	_eq(ProgressData.items_unlocked.size(), 0, "save list untouched")
	codex._bc_unlock_begin()
	var it0 = ItemService.items[0]
	_eq(ProgressData.items_bought[it0.my_id_hash], it0.unlock_codex_descr_after_get_it, "fake purchases = just enough to unlock")
	codex._bc_unlock_end()
	var locked = 0
	var priced = 0
	for e in t.all:
		if e.item.is_locked:
			locked += 1
		if e.has_node("BCBadges"):
			for l in e.get_node("BCBadges").get_children():
				if l is Label and l.align == Label.ALIGN_LEFT and l.valign == Label.VALIGN_TOP:
					priced += 1
	_eq(locked, 0, "everything unlocked in codex")
	_eq(priced, 0, "price badges off")
	codex._on_InventoryItems_element_pressed(t.all[0])
	yield(_wait(), "completed")
	_check(t.current != null, "description unlocked")
	codex._bc_open_settings()
	_check(codex.get_node("root/BCSettings").visible, "settings popup")
	codex._on_BackButton_pressed()
	_check(not codex.visible, "quick close")
	_check(ItemService.items[0].is_locked, "is_locked restored")
	m.settings.unlock_all = false
	m.settings.badge_price = true
	ProgressData.items_unlocked = real_items
	ProgressData.items_bought = real_bought
	_close(codex)


func test_banned_grey_in_run():
	var c = null
	for x in ItemService.characters:
		if x.banned_item_groups.size() > 0 or x.banned_items.size() > 0:
			c = x
			break
	_setup_player(c.my_id)
	RunData.current_wave = 5
	var token = ItemService.items[0]
	RunData.players_data[0].banned_items = [token.my_id_hash]
	var main = Node.new()
	main.name = "Main"
	tree.root.add_child(main)
	var prev = tree.current_scene
	tree.current_scene = main
	var codex = yield(_open_codex(), "completed")
	var grey = {}
	for e in codex._bc_tabs.items.all:
		if e.modulate.r < 0.5:
			grey[e.item.my_id_hash] = true
	_check(grey.has(token.my_id_hash), "ban token greyed")
	for it in Extras.banned_items(c):
		_check(grey.has(it.my_id_hash), "character ban greyed " + it.my_id)
	_eq(grey.size(), Extras.banned_items(c).size() + (0 if Extras.banned_items(c).has(token) else 1), "only banned greyed")
	tree.current_scene = prev
	main.free()
	RunData.players_data[0].banned_items = []
	_close(codex)


func test_fruit_hint() -> void:
	var Hook = load(DIR + "ui/shop_hook.gd")
	if not "primal_dread" in ProgressData.active_update_data:
		_eq(Hook.fruit_text(), "", "no dlc2")
		return
	RunData.players_data[0].items = [RunData.players_data[0].current_character]
	RunData.bc_reset_mutable_counts()
	_check(Hook.fruit_text().find("0/3") >= 0, "not enough items: " + Hook.fruit_text())
	for id in ["item_alien_eyes", "item_baby_elephant", "item_coffee"]:
		RunData.add_item(_item(id), 0)
	_check(Hook.fruit_text() != "" and Hook.fruit_text().find("/3") < 0, "can drop: " + Hook.fruit_text())
	_check(Hook.fruit_text().find("  ") < 0 and Hook.fruit_text().strip_edges() == Hook.fruit_text(), "no stray spaces: [" + Hook.fruit_text() + "]")
	_set_stat(Keys.stat_evolution_hash, 10)
	_eq(Hook.fruit_text(), "", "meca route hides")
	_set_stat(Keys.stat_evolution_hash, 0)


# 真实切换场景进商店（与升级后进入商店相同的路径），检查期间的任何脚本错误（watch begin/end）
func test_shop_scene_change():
	var w = _weapon("weapon_pistol_1")
	RunData.players_data[0].weapons = [w]
	RunData.current_wave = 2
	ItemService.init_unlocked_pool()
	print("watch begin")
	tree.change_scene("res://ui/menus/shop/shop.tscn")
	yield(_wait(30), "completed")
	var shop = tree.current_scene
	_check(shop != null and shop.name == "Shop", "in shop")
	if shop != null:
		_check(shop.get_node_or_null("BCShopHook") != null, "hook")
		_check(shop.get_node_or_null("BCShopHint") != null, "hint")
	yield(_wait(40), "completed")
	print("watch end")
	RunData.players_data[0].weapons = []


# 商店：可掉落异变果时，悬停已有道具 / 角色显示异变预览；道具不足时不显示
func test_shop_mutation_preview():
	if not "primal_dread" in ProgressData.active_update_data:
		return
	var c = RunData.players_data[0].current_character
	RunData.players_data[0].items = [c]
	for id in ["item_alien_eyes", "item_baby_elephant", "item_coffee"]:
		RunData.players_data[0].items.push_back(_item(id))
	RunData.bc_reset_mutable_counts()
	RunData.current_wave = 3
	ItemService.init_unlocked_pool()
	var shop = load("res://ui/menus/shop/shop.tscn").instance()
	var prev = tree.current_scene
	tree.root.add_child(shop)
	tree.current_scene = shop
	yield(_wait(10), "completed")
	var hook = shop.get_node("BCShopHook")
	var popup = shop._get_item_popup(0)
	var el = null
	for n in _all(shop):
		if n is InventoryElement and n.item != null and n.item.my_id == "item_alien_eyes" and n.is_visible_in_tree():
			el = n
	_check(el != null, "item element")
	# 商品卡片（道具）：描述末尾有分割线 + 异变预览
	var card = null
	for n in _all(shop):
		if n is ShopItem and n.item_data is ItemData and n.is_visible_in_tree():
			card = n
			break
	if card != null:
		_check(_has_mut_preview(card._item_description), "shop card description has mutation preview")
	if el != null:
		popup.display_item_data(el.item, el, true)
		yield(_wait(3), "completed")
		var desc = _desc_in(popup)
		_check(desc != null and _has_mut_preview(desc), "popup description has mutation preview")
		popup.hide()
		# 道具不足 3 个：不可掉落 → 没有预览；商品卡片也随之刷新
		RunData.remove_item(_item("item_coffee"), 0)
		RunData.remove_item(_item("item_baby_elephant"), 0)
		RunData.emit_signal("gold_changed", 0, 0)	# 买卖道具时会触发：提示随之刷新
		yield(_wait(2), "completed")
		_check(hook.hint.text.find("/3") >= 0, "hint refreshed on gold change: " + hook.hint.text)
		_check(hook.hint.visible, "hint shown when fruit can't drop")
		if card != null:
			_check(not _has_mut_preview(card._item_description), "card refreshed without preview")
		popup.display_item_data(el.item, el, true)
		yield(_wait(3), "completed")
		_check(not _has_mut_preview(_desc_in(popup)), "no preview when fruit can't drop")
	tree.current_scene = prev
	tree.root.remove_child(shop)
	shop.queue_free()
	yield(_wait(3), "completed")


func _desc_in(node):
	for n in _all(node):
		if n is ItemDescription and n.is_visible_in_tree():
			return n
	return null


func _has_mut_preview(desc) -> bool:
	for n in desc.get_effects().get_children():
		if n is HSeparator and n.get_stylebox("separator") is StyleBoxLine and not n.is_queued_for_deletion():
			return true
	return false


# 可异变道具计数：增量更新与重新数的结果一致（替换品、没找到、诅咒道具、角色）
func test_mutable_count_incremental() -> void:
	var c = RunData.players_data[0].current_character
	RunData.players_data[0].items = [c]
	RunData.bc_reset_mutable_counts()
	_eq(RunData.bc_mutable_count(0), 0, "character not counted")
	var a = _item("item_alien_eyes")
	var b = _item("item_coffee")
	RunData.add_item(a, 0)
	RunData.add_item(b, 0)
	RunData.add_item(a, 0)
	_eq(RunData.bc_mutable_count(0), 3, "after adds")
	if Preview.dlc(Preview.DLC1) != null:
		RunData.add_item(Preview.cursed(b, 50), 0)
		_eq(RunData.bc_mutable_count(0), 3, "cursed item not mutable")
	RunData.remove_item(a, 0)
	_eq(RunData.bc_mutable_count(0), 2, "after remove")
	RunData.remove_item(_item("item_baby_elephant"), 0)
	_eq(RunData.bc_mutable_count(0), 2, "removing a missing item")
	var chained = null
	for x in ItemService.items:
		if x.replaced_by != null and ItemService.can_item_be_mutated(x):
			chained = x
			break
	RunData.add_item(chained, 0)
	RunData.remove_item(chained, 0)	# 加入替换品
	var counted = RunData.bc_mutable_count(0)
	RunData.bc_reset_mutable_counts()
	_eq(counted, RunData.bc_mutable_count(0), "incremental == recount (replacement)")
	RunData.players_data[0].items = [c]
	RunData.bc_reset_mutable_counts()


# 图鉴：开诅咒时异变复制的基础值取诅咒后的；诅咒道具不能被异变，没有可清除
func test_codex_mutation_cursed():
	if not Preview.can_mutate() or Preview.dlc(Preview.DLC1) == null:
		return
	var it = _item("item_alien_eyes")
	var plain = Preview.mutation(it, 100)
	var cursed = Preview.mutation(Preview.cursed(it, 100), 100)
	_check(plain.copy.size() > 0 and cursed.copy.size() > 0, "copyable both ways")
	_check(abs(cursed.copy[0].value) >= abs(plain.copy[0].value), "copied from cursed value: %s vs %s" % [cursed.copy[0].value, plain.copy[0].value])
	var codex = yield(_open_codex(), "completed")
	var t = codex._bc_tabs.items
	codex.bc_focus_item(it, "items")
	yield(_wait(), "completed")
	t.extras._on_mut_toggled(true)
	var before = t.extras._mut_box.get_child_count()
	t.extras._curse_btn.pressed = true
	yield(_wait(), "completed")
	var has_remove = false
	for n in t.extras._mut_box.get_children():
		if n is Label and n.text == tr("BC_MUT_REMOVE"):
			has_remove = true
	_check(not has_remove, "no removable when cursed")
	_check(t.extras._mut_box.get_child_count() > 0 and before > 0, "mutation preview present")
	codex._bc_open_settings()
	var cb = codex.get_node("root/BCSettings").find_node("unlock_all", true, false)
	_check(cb.get_stylebox("hover") == cb.get_stylebox("normal"), "checkbox hover style same as normal")
	_close(codex)


# 预先构建 + 快速重开：内容不变时不重建元素；获得次数变了就重建
func test_codex_prewarm_and_reuse():
	var codex = load("res://ui/menus/pages/menu_codex.tscn").instance()
	codex.name = "MenuCodex"
	tree.root.add_child(codex)
	yield(_wait(3), "completed")
	codex.bc_prewarm()
	_check(not codex.visible, "prewarm leaves the codex hidden")
	_check(codex._bc_tabs.items.all.size() > 100, "prewarm built the lists")
	var first = codex._bc_tabs.items.all[0]
	var t0 = OS.get_ticks_usec()
	codex._pop()
	var reopen_ms = (OS.get_ticks_usec() - t0) / 1000
	_check(codex.visible, "opened")
	_check(is_instance_valid(first) and codex._bc_tabs.items.all[0] == first, "elements reused")
	_check(reopen_ms < 100, "reopen fast: %d ms" % reopen_ms)
	codex._on_BackButton_pressed()
	# 再买一次已解锁描述的道具：列表不变，不重建（每波都买东西，商店里的图鉴不能因此每波重建）
	var it = ItemService.items[5]
	ProgressData.items_bought[it.my_id_hash] = ProgressData.items_bought.get(it.my_id_hash, 0) + 1
	codex._pop()
	yield(_wait(2), "completed")
	_check(is_instance_valid(first) and codex._bc_tabs.items.all[0] == first, "not rebuilt after buying an already unlocked item")
	codex._on_BackButton_pressed()
	# 第一次买到（剪影 → 图标）：重建
	var n = ProgressData.items_bought[it.my_id_hash]
	ProgressData.items_bought.erase(it.my_id_hash)
	codex._pop()
	yield(_wait(2), "completed")
	_check(not is_instance_valid(first) or codex._bc_tabs.items.all[0] != first, "rebuilt when an item becomes bought / unbought")
	ProgressData.items_bought[it.my_id_hash] = n
	_close(codex)


# 商店里（局内）的图鉴：描述末尾不再加异变预览（图鉴有自己的异变区块，局内可掉落时默认打开）；提示在暂停菜单下面
func test_shop_codex_single_mutation_view():
	if not "primal_dread" in ProgressData.active_update_data:
		return
	var c = RunData.players_data[0].current_character
	RunData.players_data[0].items = [c]
	for id in ["item_alien_eyes", "item_baby_elephant", "item_coffee"]:
		RunData.add_item(_item(id), 0)
	RunData.bc_reset_mutable_counts()
	RunData.current_wave = 3
	ItemService.init_unlocked_pool()
	var shop = load("res://ui/menus/shop/shop.tscn").instance()
	var prev = tree.current_scene
	tree.root.add_child(shop)
	tree.current_scene = shop
	yield(_wait(10), "completed")
	var hook = shop.get_node("BCShopHook")
	_check(shop.get_node("BCShopHint").get_index() < shop.get_node("PauseMenu").get_index(), "hint below the pause menu")
	var hint = shop.get_node("BCShopHint")
	_check(hint.text.begins_with(tr("BC_SHOP_HINT").format(["C"])), "hint starts with the codex hotkey: " + hint.text)
	hook._ensure_codex()
	hook.codex._bc_on_setting(false, "shop_hint")
	_check(not hint.visible, "hint hidden by the setting")
	hook.update_hint()
	_check(not hint.visible, "stays hidden after refresh")
	hook.codex._bc_on_setting(true, "shop_hint")
	_check(hint.visible, "shown again")
	hook.open(_item("item_alien_eyes"))
	yield(_wait(5), "completed")
	var t = hook.codex._bc_tabs.items
	_check(t.extras.mut_on, "mutation on by default (fruit can drop)")
	_check(not _has_mut_preview(t.desc), "no second preview in the codex description")
	var seps = 0
	for n in _all(t.extras._mut_box):
		if n is HSeparator:
			seps += 1
	_eq(seps, 1, "one mutation view with its separator")
	var label_ok = false
	for n in _all(t.extras._mut_box):
		if n is Label and (n.text.begins_with(tr("BC_MUT_COPY") + " x") or n.text == tr("BC_NO_MUT_COPY") or n.text.begins_with(tr("BC_MUT_LOW").split("(")[0])):
			label_ok = true
	_check(label_ok, "merged header '%s x…'" % tr("BC_MUT_COPY"))
	hook.codex.hide()
	tree.current_scene = prev
	tree.root.remove_child(shop)
	shop.queue_free()
	yield(_wait(3), "completed")


# 商店：快捷键 C（真实输入事件，图鉴预先构建之后）打开图鉴
func test_shop_hotkey():
	RunData.players_data[0].weapons = [_weapon("weapon_pistol_1")]
	RunData.current_wave = 3
	ItemService.init_unlocked_pool()
	var shop = load("res://ui/menus/shop/shop.tscn").instance()
	var prev = tree.current_scene
	tree.root.add_child(shop)
	tree.current_scene = shop
	yield(_wait(10), "completed")
	var hook = shop.get_node("BCShopHook")
	_check(hook.codex == null, "shop codex not created before the first jump")
	var el = null
	for n in _all(shop):
		if n is InventoryElement and n.item is WeaponData and n.is_visible_in_tree():
			el = n
	el.grab_focus()
	yield(_wait(2), "completed")
	print("focus owner: ", shop.get_focus_owner())
	var ev = InputEventKey.new()
	ev.scancode = KEY_C
	ev.pressed = true
	tree.input_event(ev)
	yield(_wait(3), "completed")
	_check(hook.codex.visible, "C opens the codex (focus %s)" % shop.get_focus_owner())
	hook.codex.hide()
	# 关掉右键：右键事件完全不处理（不打开、不标记已处理），快捷键照常；提示只写快捷键
	m.settings.right_click = false
	hook.update_hint()
	_eq(hook.hint.text.begins_with(tr("BC_SHOP_HINT_KEY").format(["C"])), true, "hint without right-click: " + hook.hint.text)
	var rc = InputEventMouseButton.new()
	rc.button_index = BUTTON_RIGHT
	rc.pressed = true
	rc.position = el.get_global_rect().get_center()
	rc.global_position = rc.position
	var calls = [0]
	hook._input(rc)
	yield(_wait(2), "completed")
	_check(not hook.codex.visible, "right-click ignored when disabled")
	tree.input_event(ev)
	yield(_wait(3), "completed")
	_check(hook.codex.visible, "hotkey still works")
	hook.codex.hide()
	m.settings.right_click = true
	tree.current_scene = prev
	tree.root.remove_child(shop)
	shop.queue_free()
	yield(_wait(3), "completed")
	RunData.players_data[0].weapons = []



# 异变阈值：缩放达到生成实体所需最小缩放的最小异变值（150 → 67，100 → 40，1.2.0.4 起 130 → 58）；不足时显示“异变不足 (X/阈值)”，无法复制时不显示倍率
func test_mutation_threshold_view():
	if not Preview.can_mutate():
		return
	var t = Preview.mut_threshold()
	var d = Preview.dlc(Preview.DLC2)
	var min_scale = d.MUTATION_ENTITY_MIN_SCALE	# 经实例取常量（脚本可能被其他 mod 扩展，扩展脚本的常量表不含父类常量）
	_check(Preview.mut_scale(t) >= min_scale and Preview.mut_scale(t - 1) < min_scale, "threshold %d" % t)
	_eq(t, {150: 67, 100: 40, 130: 58}.get(Preview.mut_max(), t), "known thresholds")
	var pet = null
	for x in ItemService.items:
		if Preview.mutation(x, 1).later.size() > 0:
			pet = x
			break
	var box = VBoxContainer.new()
	tree.root.add_child(box)
	load(DIR + "ui/mutation_view.gd").build(box, pet, 1, 0)
	var texts = []
	for n in box.get_children():
		if n is Label:
			texts.push_back(n.text)
	_check(texts.has(tr("BC_MUT_LOW").format([1, t])), "low line: %s" % str(texts))
	box.free()
	var none = null
	for x in ItemService.items:
		var m = Preview.mutation(x, 1)
		if m.copy.empty() and m.later.empty():
			none = x
			break
	box = VBoxContainer.new()
	tree.root.add_child(box)
	load(DIR + "ui/mutation_view.gd").build(box, none, 1, 0)
	var found = false
	for n in box.get_children():
		if n is Label and n.text == tr("BC_NO_MUT_COPY"):
			found = true
	_check(found, "no scale after 'can't copy'")
	box.free()



# 启用异变预览：默认 = 可掉落异变果；进化 <= 0 = 不看道具数；关 = 不显示
func test_mutation_preview_modes() -> void:
	if not "primal_dread" in ProgressData.active_update_data:
		return
	var Hook = load(DIR + "ui/shop_hook.gd")
	var c = RunData.players_data[0].current_character
	RunData.players_data[0].items = [c]
	RunData.bc_reset_mutable_counts()
	m.settings.mut_when = "fruit"
	_check(not Hook.mutation_preview_on(), "fruit: off when the fruit can't drop")
	m.settings.mut_when = "evo"
	_check(Hook.mutation_preview_on(), "evo <= 0: on without enough items")
	_set_stat(Keys.stat_evolution_hash, 5)
	_check(not Hook.mutation_preview_on(), "evo > 0: off")
	_set_stat(Keys.stat_evolution_hash, 0)
	for id in ["item_alien_eyes", "item_baby_elephant", "item_coffee"]:
		RunData.add_item(_item(id), 0)
	m.settings.mut_when = "fruit"
	_check(Hook.mutation_preview_on(), "fruit: on when the fruit can drop")
	m.settings.mut_on = false
	_check(not Hook.mutation_preview_on(), "switched off")
	m.settings.mut_on = true
	RunData.players_data[0].items = [c]
	RunData.bc_reset_mutable_counts()


# 旧的单个设置 mut_preview 转成开关 / 显示风格 / 显示条件
func test_mutation_settings_migration() -> void:
	var saved = m.settings.duplicate()
	var f = File.new()
	var cases = {"default": [true, "standard", "fruit"], "evo": [true, "standard", "evo"], "off": [false, "standard", "fruit"], "detail": [true, "standard", "fruit"], "brief": [true, "brief", "fruit"]}
	for old in cases:
		f.open(m.SETTINGS_PATH, File.WRITE)
		f.store_string(to_json({"mut_preview": old}))
		f.close()
		m.settings = saved.duplicate()
		m._load_settings()
		_eq([m.settings.mut_on, m.settings.mut_style, m.settings.mut_when], cases[old], "old " + old)
		_check(not m.settings.has("mut_preview"), "old key dropped")
	m.settings = saved
	m.save_settings()


# 旧版：效果行不动，区块里列出可复制与可清除；ImprovedTooltips 的旧版 tooltip（整段文字）下同样显示
func test_mutation_legacy_style():
	if Preview.dlc(Preview.DLC2) == null:
		return
	var text_node = tree.root.get_node_or_null("Text")
	var it_legacy = text_node != null and "_wl_settings" in text_node
	var old_it = text_node._wl_settings.get("use_legacy_tooltips") if it_legacy else null
	for it_mode in ([false, true] if it_legacy else [false]):
		if it_legacy:
			text_node._wl_settings["use_legacy_tooltips"] = it_mode
		var desc = load("res://ui/menus/shop/item_description.tscn").instance()
		tree.root.add_child(desc)
		var pick = _item("item_coffee")
		desc.set_item(pick, 0)
		yield(_wait(1), "completed")
		var View = load(DIR + "ui/mutation_view.gd")
		View.build(desc.get_effects(), pick, 60, 0)
		yield(_wait(1), "completed")
		_check(_has_mut_preview(desc), "legacy (IT legacy=%s): section shown" % it_mode)
		var labels = []
		for n in desc.get_effects().get_children():
			if n is Label:
				labels.push_back(n.text)
		_check(labels.has(TranslationServer.translate("BC_MUT_REMOVE")), "legacy (IT legacy=%s): removable section: %s" % [it_mode, labels])
		desc.queue_free()
		yield(_wait(1), "completed")
	if it_legacy:
		if old_it == null:
			text_node._wl_settings.erase("use_legacy_tooltips")
		else:
			text_node._wl_settings["use_legacy_tooltips"] = old_it


# 详细 / 简洁：可复制 / 可清除标在原效果行末尾（绿色）；“异变显示不可复制 / 清除”另标不可的（灰色）
func test_mutation_annotate():
	if Preview.dlc(Preview.DLC2) == null:
		return
	var View = load(DIR + "ui/mutation_view.gd")
	var evo = 60
	var pick = null
	for it in ItemService.items:
		if it.is_cursed or it.is_meca:
			continue
		var info = Preview.mutation(it, evo, true, 0)
		var has = {"yes": false, "remove": false, "no": false}
		for st in info.status.values():
			if st.copy == "yes":
				has.yes = true
			if st.copy == "no":
				has.no = true
			if st.remove == "yes":
				has.remove = true
		if has.yes and has.remove and has.no:
			pick = it
			break
	_check(pick != null, "an item with copyable, removable and non-copyable effects")
	if pick == null:
		return
	var desc = load("res://ui/menus/shop/item_description.tscn").instance()
	tree.root.add_child(desc)
	var copy = TranslationServer.translate("BC_MUT_TAG_COPY")
	var rem = TranslationServer.translate("BC_MUT_TAG_REMOVE")
	var no_copy = TranslationServer.translate("BC_MUT_TAG_NO_COPY")
	var no_copy_long = TranslationServer.translate("BC_MUT_TAG_NO_COPY_LONG")
	var green = "[color=#" + View.MUTANT_COLOR.to_html(false) + "]("
	for mode in ["detail", "brief"]:
		for show_no in [false, true]:
			desc.set_item(pick, 0)
			yield(_wait(1), "completed")
			View.annotate(desc, pick, evo, 0, mode, show_no)
			yield(_wait(1), "completed")
			var all = ""
			for line in desc.get_effects().get_children():	# 异变区块（分割线）之前的行 = 原效果行（ImprovedTooltips 的行不带 effect）
				if line is HSeparator:
					break
				if "text_descr" in line and not line.is_queued_for_deletion():
					all += line.text_descr.bbcode_text + "\n"
			var tag = "%s/%s" % [mode, show_no]
			_check(all.find(green + rem + ")") >= 0, tag + ": removable marked green")
			_eq(all.find(green + copy + ")") >= 0, mode == "brief", tag + ": copyable marked inline only in brief")
			_eq(_has_mut_preview(desc), mode == "detail", tag + ": copy section only in detail")
			var no_tag = no_copy if mode == "brief" else no_copy_long
			_eq(all.find("(" + no_tag + ")") >= 0, show_no, tag + ": not-copyable marked only with the setting")
			var removed_section = false
			for n in desc.get_effects().get_children():
				if n is Label and n.text == TranslationServer.translate("BC_MUT_REMOVE"):
					removed_section = true
			_check(not removed_section, tag + ": no separate removable section")
	desc.queue_free()
	yield(_wait(1), "completed")


# 多人：图鉴 / 商店按操作的玩家取数值（P2 的攻速、P2 的异变果条件、P2 的商品卡片）
func test_coop():
	var c = RunData.players_data[0].current_character
	RunData.set_player_count(2)
	RunData.set_coop_run(true)
	RunData.players_data[1].current_character = c
	RunData.players_data[1].items = [c]
	RunData.players_data[1].effects[Keys.stat_attack_speed_hash] = 77
	Utils.reset_stat_caches()
	RunData.bc_reset_mutable_counts()
	var Hook = load(DIR + "ui/shop_hook.gd")
	if "primal_dread" in ProgressData.active_update_data:
		_check(not Hook.fruit_can_drop(0), "coop: no items, no fruit")
		for id in ["item_alien_eyes", "item_baby_elephant", "item_coffee"]:
			RunData.add_item(_item(id), 1)
		_eq(Hook.fruit_count(), 3, "coop: count is the max over players")
		_check(Hook.fruit_can_drop(0), "coop: P2's items let the fruit drop for P1 too")
	RunData.current_wave = 3
	ItemService.init_unlocked_pool()
	var shop = load("res://ui/menus/shop/coop_shop.tscn").instance()
	var prev = tree.current_scene
	tree.root.add_child(shop)
	tree.current_scene = shop
	yield(_wait(10), "completed")
	var hook = shop.get_node_or_null("BCShopHook")
	_check(hook != null, "coop: hook attached")
	var card = null
	for n in _all(shop):
		if n is ShopItem and n.player_index == 1 and n.item_data is WeaponData and n.is_visible_in_tree():
			card = n
			break
	_check(card != null, "coop: P2 weapon card")
	if hook != null and card != null:
		_eq(hook._player_of(card), 1, "coop: card player")
		hook.open(card.item_data, hook._player_of(card))
		yield(_wait(5), "completed")
		var t = hook.codex._bc_tabs.weapons
		_eq(hook.codex.bc_player, 1, "coop: codex player")
		_eq(t.extras.player, 1, "coop: extras player")
		_eq(t.extras.atk, int(Utils.get_stat(Keys.stat_attack_speed_hash, 1)), "coop: P2 attack speed")
		_check(t.extras.atk != int(Utils.get_stat(Keys.stat_attack_speed_hash, 0)), "coop: differs from P1")
		hook.codex._on_BackButton_pressed()
	tree.current_scene = prev
	tree.root.remove_child(shop)
	shop.queue_free()
	yield(_wait(3), "completed")
	RunData.set_coop_run(false)
	RunData.set_player_count(1)
	Utils.reset_stat_caches()
	RunData.bc_reset_mutable_counts()


# 设置“角色额外信息”关掉时选择界面不加面板；选择界面共用 mod 持有的图鉴，点击前不建图鉴
func test_selection_char_info_setting():
	_setup_player("character_ghost")
	RunData.current_zone = 0
	var old = m.settings.get("char_info", true)
	for on in [true, false]:
		m.settings.char_info = on
		var codex_before = m._shop_codex
		var scene = load("res://ui/menus/run/difficulty_selection/difficulty_selection.tscn").instance()
		tree.root.add_child(scene)
		var prev = tree.current_scene
		tree.current_scene = scene
		yield(_wait(5), "completed")
		var info = scene.find_node("BCCharacterInfo", true, false)
		_eq(info != null, on, "panel shown = setting (%s)" % str(on))
		_check(m._shop_codex == codex_before, "no codex built on entry (%s)" % str(on))
		if info != null:
			_check(info.codex == null, "panel holds no codex before a click")
		tree.current_scene = prev
		tree.root.remove_child(scene)
		scene.free()
	m.settings.char_info = old


# 同时加载 BroEditor 时：角色档案禁用的道具 / 武器系列并入禁用列表（没装 BroEditor 时跳过）
func test_broeditor_bans():
	var be = tree.root.get_node_or_null("ModLoader/Mojimoon-BroEditor")
	if be == null or not be.has_method("character_bans"):
		print("  (BroEditor not loaded: skipped)")
		return
	var c = null
	for x in ItemService.characters:
		if x.my_id == "character_well_rounded":
			c = x
	var had = be.profiles.has(c.my_id)
	var old = be.profiles.get(c.my_id)
	var p = be.new_profile()
	p.ban_items = ["item_coffee"]
	p.ban_weapons = ["weapon_pistol"]
	be.profiles[c.my_id] = p
	var ids = []
	for it in Extras.banned_items(c):
		ids.push_back(it.my_id)
	_check(ids.has("item_coffee"), "BroEditor item ban listed")
	var ws = Extras.banned_weapons(c)
	_eq(ws.size(), 1, "one banned weapon family")
	if ws.size() == 1:
		_eq([ws[0].weapon_id, ws[0].tier], ["weapon_pistol", 0], "lowest tier of the family")
	var x = Extras.new()
	tree.root.add_child(x)
	x.show_item(c)
	_check(x.get_child_count() > 0, "banned section shown for a character with BroEditor bans only")
	x.free()
	# 局内图鉴（无尽波次也算）：BroEditor 禁用的道具与武器系列变灰
	_setup_player(c.my_id)
	RunData.current_wave = RunData.nb_of_waves + 1
	var main = Node.new()
	main.name = "Main"
	tree.root.add_child(main)
	var prev = tree.current_scene
	tree.current_scene = main
	var codex = yield(_open_codex(), "completed")
	var grey = []
	for tab in ["items", "weapons"]:
		for e in codex._bc_tabs[tab].all:
			if e.modulate.r < 0.5:
				grey.push_back(e.item.my_id)
	_check(grey.has("item_coffee"), "BroEditor item ban greyed in endless")
	_check(grey.has(ws[0].my_id) if ws.size() > 0 else false, "BroEditor weapon family greyed")
	tree.current_scene = prev
	main.free()
	_close(codex)
	RunData.current_wave = 1
	if had:
		be.profiles[c.my_id] = old
	else:
		be.profiles.erase(c.my_id)
	_eq(str(Extras.broeditor_bans(c)), str({"items": [], "weapons": []}), "no profile: no bans")


# ---- DPS 变化（dps.gd、ui/dps_view.gd） ----

func _dps_weapons(ids: Array) -> void:
	for id in ids:
		RunData.add_weapon(_weapon(id), 0)
	Utils.reset_stat_caches()


# 每把武器 = 伤害 × 弹丸 × 暴击期望 / tooltip 冷却；暴击率、攻速会提高 DPS（参考 mod 的暴击率一直显示 0）
func test_dps_formula() -> void:
	var Dps = load(DIR + "dps.gd")
	_dps_weapons(["weapon_pistol_1", "weapon_knife_1"])
	var t = Dps.totals(0)
	_eq(t.weapons.size(), 2, "two weapons")
	var w = RunData.players_data[0].weapons[0]
	var s = w.get_current_stats(0)
	var expect = s.damage * max(1, s.nb_projectiles) * (1.0 + s.crit_chance * (s.crit_damage - 1.0)) / s.get_cooldown_value(0, 1.0)
	_check(abs(t.weapons[0][1] - expect) < 0.0001, "pistol dps %s vs %s" % [t.weapons[0][1], expect])
	_check(t.total > 0 and abs(t.total - t.weapons[0][1] - t.weapons[1][1]) < 0.0001, "total is the sum")
	for k in [Keys.stat_crit_chance_hash, Keys.stat_attack_speed_hash, Keys.stat_percent_damage_hash, Keys.stat_ranged_damage_hash]:
		_set_stat(k, 20)
		_check(Dps.totals(0).total > t.total, "%s raises dps" % Keys.hash_to_string[k])
		_set_stat(k, 0)
	# 武器自带燃烧计入（火炬）；没有武器时 0
	_setup_player()
	_dps_weapons(["weapon_torch_1"])
	var torch = RunData.players_data[0].weapons[0]
	var ts = torch.get_current_stats(0)
	_check(Dps.weapon_parts(torch, 0).burn > 0, "torch burning counted")
	# 燃烧默认不叠加：两把火炬的燃烧部分小于各自燃烧之和；有燃烧可叠加（烈火燎原）时正好是和
	RunData.add_weapon(_weapon("weapon_torch_1"), 0)
	Utils.reset_stat_caches()
	var direct = 0.0
	var sum = 0.0
	for tw in RunData.players_data[0].weapons:
		var wp = Dps.weapon_parts(tw, 0)
		direct += wp.direct
		sum += wp.burn * wp.cover / wp.tick
	var shared = Dps.totals(0).total - direct
	_check(sum > 0 and shared < sum - 0.0001, "shared burn: %s < sum %s" % [shared, sum])
	RunData.players_data[0].effects[Keys.burning_stacks_hash] = 1
	var stacked = Dps.totals(0).total - direct
	_check(abs(stacked - sum) < 0.0001, "stacking burn: %s vs sum %s" % [stacked, sum])
	RunData.players_data[0].effects[Keys.burning_stacks_hash] = 0
	# 范围不影响近战 DPS（实战只挥到目标处）
	_setup_player()
	_dps_weapons(["weapon_knife_1", "weapon_spear_1"])
	var k0 = Dps.totals(0).total
	_set_stat(Keys.stat_range_hash, 60)
	_check(abs(Dps.totals(0).total - k0) < 0.0001, "range is neutral for melee: %s vs %s" % [Dps.totals(0).total, k0])
	_set_stat(Keys.stat_range_hash, 0)
	_setup_player()
	_eq(Dps.totals(0).total, 0.0, "no weapons")


# 沙盒模拟 = 真的获得 / 失去之后的 DPS；模拟前后玩家数据、缓存完全不变，不发信号
func test_dps_simulate_matches_real() -> void:
	var Dps = load(DIR + "dps.gd")
	var counter = {"n": 0}
	var bad = []
	var dirty = []
	var cases = []
	for it in ItemService.items:
		if not it.is_meca:
			cases.push_back(["item", it])
	for u in ItemService.upgrades:
		cases.push_back(["upgrade", u])
	for w in ItemService.weapons:
		if not w.is_meca:
			cases.push_back(["weapon", w])
	cases.push_back(["remove_weapon", null])
	cases.push_back(["remove_item", _item("item_alien_eyes")])
	var t0 = OS.get_ticks_usec()
	var sim_us = 0
	for c in cases:
		_setup_player()
		_dps_weapons(["weapon_pistol_1", "weapon_knife_1", "weapon_smg_1"])
		if c[0] == "remove_item":
			RunData.add_item(c[1], 0)
		RunData.add_item(_item("item_alien_eyes"), 0)	# 有一些已有属性与联动
		Utils.reset_stat_caches()
		var pd = RunData.players_data[0]
		var before = [pd.effects, pd.effects.hash(), pd.weapons.size(), pd.items.size(), Utils._stat_caches[0], LinkedStats.player_stats[0], str(pd.active_sets)]
		var base = Dps.totals(0).total
		for sig in ["stats_updated", "stat_added", "stat_removed"]:
			RunData.connect(sig, self, "_dps_count", [counter])
		var t1 = OS.get_ticks_usec()
		var sim
		match c[0]:
			"item", "upgrade", "remove_item":
				sim = Dps.simulate(0, [c[1]] if c[0] != "remove_item" else [], [c[1]] if c[0] == "remove_item" else [])
			"weapon":
				sim = Dps.simulate(0, [], [], [c[1]])
			"remove_weapon":
				sim = Dps.simulate(0, [], [], [], [pd.weapons[1]])
		sim_us += OS.get_ticks_usec() - t1
		for sig in ["stats_updated", "stat_added", "stat_removed"]:
			RunData.disconnect(sig, self, "_dps_count")
		var after = [pd.effects, pd.effects.hash(), pd.weapons.size(), pd.items.size(), Utils._stat_caches[0], LinkedStats.player_stats[0], str(pd.active_sets)]
		if str(before) != str(after) or abs(Dps.totals(0).total - base) > 0.0001:
			dirty.push_back(c[0] + " " + str(c[1].my_id if c[1] else ""))
		match c[0]:
			"item":
				RunData.add_item(c[1], 0)
			"upgrade":
				RunData.add_upgrade(c[1], 0)
			"weapon":
				RunData.add_weapon(c[1], 0)
			"remove_weapon":
				RunData.remove_weapon(pd.weapons[1], 0)
			"remove_item":
				RunData.remove_item(c[1], 0)
		Utils.reset_stat_caches()
		LinkedStats.reset_player(0)
		var real = Dps.totals(0).total
		var real_w = Dps.totals(0).weapons.size()
		if abs(sim.total - real) > 0.0001 * max(1.0, real) or sim.weapons.size() != real_w:
			bad.push_back("%s %s: %s vs %s" % [c[0], c[1].my_id if c[1] else "", sim.total, real])
	_check(dirty.empty(), "state restored: %s" % str(dirty.slice(0, 5)))
	_eq(counter.n, 0, "no signals during simulation")
	_check(bad.empty(), "%d mismatches: %s" % [bad.size(), str(bad.slice(0, 6))])
	print("    simulate: %d cases, avg %.2f ms (total %d ms incl. real adds)" % [cases.size(), sim_us / 1000.0 / cases.size(), (OS.get_ticks_usec() - t0) / 1000])
	_setup_player()


# 随武器数量 / 品质 / 种类变化的效果（国王 IV / I 级武器加成、多面手每把武器 -5% 伤害、焦点每种武器 -3% 攻速、博学家）：模拟 == 真实加入
func test_dps_weapon_count_effects() -> void:
	var Dps = load(DIR + "dps.gd")
	var bad = []
	var moved = []
	for ch in ["character_king", "character_multitasker", "character_generalist", "character_well_rounded"]:
		for c in ["weapon_pistol_1", "weapon_pistol_4", "weapon_knife_1", "remove", "combine", "item_focus"]:
			_setup_player()
			var cd = null
			for x in ItemService.characters:
				if x.my_id == ch:
					cd = x
			if cd == null:
				continue
			RunData.players_data[0].items = []
			RunData.add_character(cd, 0)
			_dps_weapons(["weapon_pistol_1", "weapon_pistol_1", "weapon_smg_4"])
			LinkedStats.reset_player(0)
			var pd = RunData.players_data[0]
			var base = Dps.totals(0)
			var sim
			if c == "remove":
				sim = Dps.simulate(0, [], [], [], [pd.weapons[2]])
				RunData.remove_weapon(pd.weapons[2], 0)
			elif c == "combine":
				var plan = Dps.weapon_combine_plan(pd.weapons[0], 0)
				sim = Dps.simulate(0, [], [], plan.add, plan.remove)
				for w in plan.remove:
					RunData.remove_weapon(w, 0)
				for w in plan.add:
					RunData.add_weapon(w, 0)
			elif c.begins_with("item_"):
				sim = Dps.simulate(0, [_item(c)])
				RunData.add_item(_item(c), 0)
			else:
				sim = Dps.simulate(0, [], [], [_weapon(c)])
				RunData.add_weapon(_weapon(c), 0)
			Utils.reset_stat_caches()
			LinkedStats.reset_player(0)
			var real = Dps.totals(0)
			# 已有那把 SMG 的 DPS 随武器数量变化（多面手加武器下降等）
			var s_smg = Dps.dps_of(sim, sim.weapons[sim.weapons.size() - 1][0]) if c == "remove" else sim.weapons[min(2, sim.weapons.size() - 1)][1]
			var r_smg = real.weapons[min(2, real.weapons.size() - 1)][1]
			if abs(sim.total - real.total) > 0.0001 * max(1.0, real.total) or abs(s_smg - r_smg) > 0.0001 * max(1.0, r_smg):
				bad.push_back("%s %s: %s vs %s" % [ch, c, sim.total, real.total])
			# 多面手多一把武器：已有手枪伤害 -5%（SMG 伤害太小，取整后看不出）
			if c == "weapon_knife_1" and ch == "character_multitasker" and not real.weapons[0][1] < base.weapons[0][1]:
				moved.push_back("multitasker: extra weapon should lower others")
			# 国王：失去 IV 级武器后，I 级手枪的伤害 / 攻速跟着变
			if c == "remove" and ch == "character_king" and not real.weapons[0][1] < base.weapons[0][1]:
				moved.push_back("king: losing tier IV should lower others")
	_check(bad.empty(), "%d mismatches: %s" % [bad.size(), str(bad)])
	_check(moved.empty(), str(moved))
	_setup_player()


func _dps_count(_a = null, _b = null, _c = null, _d = null, counter = null) -> void:
	if counter is Dictionary:
		counter.n += 1
	elif _b is Dictionary:
		_b.n += 1
	elif _c is Dictionary:
		_c.n += 1
	elif _d is Dictionary:
		_d.n += 1
	elif _a is Dictionary:
		_a.n += 1


# 商店：商品卡片 / 已有武器弹窗里有 DPS 变化，设置关掉后没有
func test_dps_shop_ui():
	var Dps = load(DIR + "dps.gd")
	_dps_weapons(["weapon_pistol_1", "weapon_pistol_1"])
	RunData.current_wave = 3
	ItemService.init_unlocked_pool()
	# 找一个会提高 DPS 的道具
	var good = null
	var base = Dps.totals(0).total
	for id in ["item_coffee", "item_alien_eyes", "item_scope", "item_spyglass"]:
		var it = _item(id)
		if it != null and Dps.simulate(0, [it]).total > base * 1.001:
			good = it
			break
	if good == null:
		for it in ItemService.items:
			if not it.is_meca and Dps.simulate(0, [it]).total > base * 1.001:
				good = it
				break
	_check(good != null, "an item that raises dps")
	var shop = load("res://ui/menus/shop/shop.tscn").instance()
	var prev = tree.current_scene
	tree.root.add_child(shop)
	tree.current_scene = shop
	yield(_wait(10), "completed")
	var cards = []
	for n in _all(shop):
		if n is ShopItem and n.is_visible_in_tree():
			cards.push_back(n)
	_check(cards.size() >= 2, "two shop cards")
	var dps_word = TranslationServer.translate("BC_DPS")
	var View = load(DIR + "ui/dps_view.gd")
	if cards.size() >= 2 and good != null:
		cards[0].set_shop_item(good, 3)
		cards[1].set_shop_item(_weapon("weapon_pistol_1"), 3)
		yield(_wait(2), "completed")
		_check(_dps_line(cards[0]._item_description) != "", "item card has dps line")
		_check(m._kept.has(DIR + "ui/dps_view.gd"), "dps script kept loaded (no recompiling per description)")
		_check(_dps_line(cards[0]._item_description).find("+") >= 0, "positive change: " + _dps_line(cards[0]._item_description))
		var wtext = cards[1]._item_description.get_weapon_stats().bbcode_text
		_check(wtext.find(View._stat(dps_word, "")) >= 0 and wtext.find(" ([color=#") >= 0, "weapon card: own dps (total change): " + wtext.right(max(0, wtext.length() - 80)))
		# 关掉设置：卡片刷新后没有
		m.settings["dps"] = false
		shop.get_node("BCShopHook").refresh_dps()
		yield(_wait(2), "completed")
		_eq(_dps_line(cards[0]._item_description), "", "setting off: no item line")
		_check(cards[1]._item_description.get_weapon_stats().bbcode_text.find(dps_word) == -1, "setting off: no weapon line")
		m.settings["dps"] = true
	# 已有武器的弹窗：占比、回收、合成（两把 1 级手枪可合成）
	var popup = shop._get_item_popup(0)
	var el = null
	for n in _all(shop):
		if n is InventoryElement and n.item is WeaponData and n.is_visible_in_tree():
			el = n
			break
	_check(el != null, "owned weapon element")
	if el != null:
		popup.display_item_data(el.item, el, true)
		yield(_wait(3), "completed")
		var desc = _desc_in(popup)
		var text = desc.get_weapon_stats().bbcode_text if desc != null else ""
		_check(text.find(View._stat(dps_word, "")) >= 0 and text.find(" (50%)") >= 0, "share 50%: " + text.right(max(0, text.length() - 200)))
		_check(text.find(TranslationServer.translate("MENU_RECYCLE")) == -1, "no recycle line for weapons (that is the share)")
		_check(text.find(View._stat(TranslationServer.translate("MENU_COMBINE") + " " + dps_word, "")) >= 0, "combine line")
		popup.hide()
	# 武器栏满了：同名武器 → 合成；其他武器 → 替换总 DPS 最低损失的一把
	RunData.players_data[0].effects[Keys.weapon_slot_hash] = 2
	Utils.reset_stat_caches()
	if cards.size() >= 2:
		cards[0].set_shop_item(_weapon("weapon_pistol_1"), 3)
		cards[1].set_shop_item(_weapon("weapon_smg_1"), 3)
		yield(_wait(2), "completed")
		var t0 = cards[0]._item_description.get_weapon_stats().bbcode_text
		var t1 = cards[1]._item_description.get_weapon_stats().bbcode_text
		_check(t0.find(View._stat(TranslationServer.translate("MENU_COMBINE") + " " + dps_word, "")) >= 0, "full: combine for the same weapon")
		var rep = TranslationServer.translate("BC_DPS_REPLACE").format([_weapon("weapon_pistol_1").get_name_text()])
		_check(t1.find(View._stat(rep + " " + dps_word, "")) >= 0, "full: replace the pistol: " + t1.right(max(0, t1.length() - 80)))
		# 合成 / 替换也列出具体值：“…DPS：25.3 ([color=…]+x%…)”
		var rx = RegEx.new()
		rx.compile("DPS\\[/color\\][:：] ?[0-9.]+ \\(\\[color=")
		_check(rx.search(t0) != null, "full: combine line has a value: " + t0.right(max(0, t0.length() - 80)))
		_check(rx.search(t1) != null, "full: replace line has a value: " + t1.right(max(0, t1.length() - 80)))
	RunData.players_data[0].effects[Keys.weapon_slot_hash] = 6
	Utils.reset_stat_caches()
	tree.current_scene = prev
	tree.root.remove_child(shop)
	shop.queue_free()
	yield(_wait(3), "completed")


func _dps_line(desc) -> String:
	for n in desc.get_effects().get_children():
		if n.name.find("BCDpsLine") >= 0 and not n.is_queued_for_deletion():	# 旧行还在等待释放时新行会被自动改名（@BCDpsLine@123）
			return n.text_descr.bbcode_text
	return ""


# 机械化：商店里的机械化武器（还没选的两个属性不计入）= 买下后不带属性选项的武器；两把机械化武器合成 = 游戏的合成结果
func test_dps_meca() -> void:
	var dlc = Preview.dlc(Preview.DLC2)
	if dlc == null:
		print("  (no DLC2: skipped)")
		return
	var Dps = load(DIR + "dps.gd")
	var View = load(DIR + "ui/dps_view.gd")
	_dps_weapons(["weapon_pistol_1", "weapon_knife_1"])
	var m0 = dlc.meca_item(_weapon("weapon_smg_1"), 0)
	var opts = 0
	var plain = []
	for e in m0.effects:
		if e is EffectOption:
			opts += 1
		else:
			plain.push_back(e)
	_eq(opts, 2, "shop meca weapon has two options")
	_check(View.weapon_gain_text(m0, 0) != "", "shop meca weapon gets a dps line")
	var sim = Dps.simulate(0, [], [], [m0]).total
	var x = m0.duplicate()
	x.effects = plain
	RunData.add_weapon(x, 0)
	Utils.reset_stat_caches()
	var real = Dps.totals(0).total
	_check(abs(sim - real) < 0.0001 * max(1.0, real), "meca buy: sim %s vs real %s" % [sim, real])
	# 两把已有的机械化 SMG 合成
	_setup_player()
	_dps_weapons(["weapon_pistol_1"])
	var a = RunData.add_weapon(x, 0)
	var b = RunData.add_weapon(x, 0)
	Utils.reset_stat_caches()
	var plan = Dps.weapon_combine_plan(a, 0)
	_check(plan != null and plan.add[0].is_meca, "meca combine plan keeps meca")
	if plan != null:
		var csim = Dps.simulate(0, [], [], plan.add, plan.remove).total
		var partner = RunData.get_combine_partner(a, 0)
		RunData.combine_weapon(a, partner, 0)
		Utils.reset_stat_caches()
		LinkedStats.reset_player(0)
		var creal = Dps.totals(0).total
		_check(abs(csim - creal) < 0.0001 * max(1.0, creal), "meca combine: sim %s vs real %s" % [csim, creal])
	_setup_player()


# 真实战斗场景：波次结束升级时，升级选项有 DPS 变化；选择升级后正常进入商店（曾在正式版崩溃）
func test_dps_battle_upgrade():
	_setup_player()
	_dps_weapons(["weapon_pistol_1", "weapon_knife_1"])
	for u in ItemService.upgrades:	# 新存档没有解锁升级：抽到 null
		if u != null and not ProgressData.upgrades_unlocked.has(u.upgrade_id_hash):
			ProgressData.upgrades_unlocked.push_back(u.upgrade_id_hash)
	RunData.current_wave = 1
	ItemService.init_unlocked_pool()
	TempStats.reset()
	# 其他 mod 提前加载了描述场景时（DebugMenu 的 preload），mod_main 会把缓存场景里的旧脚本换掉：描述都走扩展
	var fresh = load("res://ui/menus/ingame/item_panel_ui.tscn").instance()
	_check(fresh.get_node("%ItemDescription").has_method("_bc_add_mutation_preview"), "item descriptions use the extended script")
	fresh.free()
	print("watch begin")
	var _e = tree.change_scene("res://main.tscn")
	yield(_wait(10), "completed")
	var main = tree.current_scene
	var player = main._players[0]
	player.disable_hurtbox()
	RunData.add_xp(int(RunData.get_next_level_xp_needed(0)) + 1, 0)
	yield(_wait(2), "completed")
	main._wave_timer.start(1.5)	# 太短时 ImprovedTooltips 的波次统计会除以 0
	var ui = null
	for i in 600:
		yield(tree, "idle_frame")
		if main._upgrades_ui.visible:
			ui = main._upgrades_ui
			break
	_check(ui != null, "upgrades ui shown")
	if ui != null:
		yield(_wait(10), "completed")
		var cards = []
		for n in _all(ui):
			if n is UpgradeUI and n.is_visible_in_tree():
				cards.push_back(n)
		_check(cards.size() > 0, "upgrade cards")
		var forced = []	# 随机抽到的升级未必影响 DPS：换成会影响的
		for u in ItemService.upgrades:
			if u != null and u.my_id in ["upgrade_attack_speed_1", "upgrade_ranged_damage_1", "upgrade_percent_damage_1", "upgrade_crit_chance_1"]:
				forced.push_back(u)
		for i in min(cards.size(), forced.size()):
			cards[i].set_upgrade(forced[i], 0)
		yield(_wait(2), "completed")
		var lines = 0
		var texts = []
		for c in cards:
			var l = _dps_line(c._upgrade_description)
			texts.push_back(c.upgrade_data.my_id + " -> " + l)
			if l != "":
				lines += 1
		print("    upgrades: ", texts)
		_check(forced.size() > 0 and lines >= min(cards.size(), forced.size()), "dps line on every dps upgrade: %s" % str(texts))
		# 与输出无关的升级：不显示 DPS 行（曾出现 -0.x%）
		var View = load(DIR + "ui/dps_view.gd")
		var Dps = load(DIR + "dps.gd")
		var bad = []
		for u in ItemService.upgrades:
			if u == null:
				continue
			var keys = []
			for e in u.effects:
				keys.push_back(e.key)
			var neutral = true
			for k in keys:
				if not k in ["stat_max_hp", "stat_armor", "stat_harvesting", "stat_hp_regeneration", "stat_dodge", "stat_speed", "stat_luck", "stat_lifesteal"]:
					neutral = false
			if neutral:
				var txt = View.item_gain_text(u, 0)
				if txt != "":
					var b = Dps.totals(0).total
					var a2 = Dps.simulate(0, [u]).total
					bad.push_back("%s %s (%s -> %s)" % [u.my_id, txt, b, a2])
		_check(bad.empty(), "non-damage upgrades show no dps line: %s" % str(bad.slice(0, 4)))
		# 波次结束的箱子道具（还没有这件道具）：显示获得后的变化
		var pc = cards[0].find_parent("UpgradesUIPlayerContainer*")
		if pc == null:
			for n in _all(ui):
				if n.has_method("show_item"):
					pc = n
					break
		_check(pc != null, "upgrades player container")
		if pc != null:
			pc.show_item(_item("item_coffee"))
			yield(_wait(2), "completed")
			_check(_dps_line(pc._item_description) != "", "crate item shows dps change")
			pc.show_upgrades_for_level(2)
			yield(_wait(2), "completed")
			cards = []
			for n in _all(ui):
				if n is UpgradeUI and n.is_visible_in_tree():
					cards.push_back(n)
		cards[0]._on_ChooseButton_pressed()
		for i in 300:
			yield(tree, "idle_frame")
			if tree.current_scene == null or tree.current_scene.filename != "res://main.tscn":
				break
		_check(tree.current_scene != null and tree.current_scene.filename in ["res://ui/menus/shop/shop.tscn", "res://ui/menus/shop/coop_shop.tscn"], "went on to the shop: %s" % (tree.current_scene.filename if tree.current_scene else "null"))
	print("watch end")
	yield(_wait(5), "completed")
	var _b = tree.change_scene(MenuData.character_selection_scene)
	yield(_wait(5), "completed")


# 多人：每个玩家的商品按自己的武器与属性算（P2 的卡片用 P2 的数据）；冒号跟随语言
func test_dps_coop():
	var Dps = load(DIR + "dps.gd")
	var View = load(DIR + "ui/dps_view.gd")
	m.settings.coop_dps = true
	var c = RunData.players_data[0].current_character
	RunData.set_player_count(2)
	RunData.set_coop_run(true)
	RunData.players_data[1].current_character = c
	RunData.players_data[1].items = [c]
	RunData.add_weapon(_weapon("weapon_knife_1"), 0)
	RunData.add_weapon(_weapon("weapon_pistol_1"), 1)
	RunData.add_weapon(_weapon("weapon_smg_1"), 1)
	RunData.players_data[1].effects[Keys.stat_attack_speed_hash] = 40
	Utils.reset_stat_caches()
	RunData.bc_reset_mutable_counts()
	RunData.current_wave = 3
	ItemService.init_unlocked_pool()
	var it = _item("item_coffee") if _item("item_coffee") != null else ItemService.items[0]
	var shop = load("res://ui/menus/shop/coop_shop.tscn").instance()
	var prev = tree.current_scene
	tree.root.add_child(shop)
	tree.current_scene = shop
	yield(_wait(10), "completed")
	var cards = [null, null]
	for n in _all(shop):
		if n is ShopItem and n.is_visible_in_tree() and n.player_index < 2 and cards[n.player_index] == null:
			cards[n.player_index] = n
	_check(cards[0] != null and cards[1] != null, "coop: a card per player")
	if cards[0] != null and cards[1] != null:
		for i in 2:
			cards[i].set_shop_item(it, 3)
		yield(_wait(2), "completed")
		var expect = []
		for i in 2:
			var b = Dps.totals(i).total
			expect.push_back(View._stat(TranslationServer.translate("BC_DPS"), View.change(b, Dps.simulate(i, [it]).total)))
		_check(expect[0] != expect[1], "coop: players differ: " + str(expect))
		for i in 2:
			var got = _dps_line(cards[i]._item_description)
			_check(got == expect[i] or (got == "" and View._unchanged(Dps.totals(i).total, Dps.simulate(i, [it]).total)), "coop: P%d line %s vs %s" % [i + 1, got, expect[i]])
	tree.current_scene = prev
	tree.root.remove_child(shop)
	shop.queue_free()
	yield(_wait(3), "completed")
	RunData.set_coop_run(false)
	RunData.set_player_count(1)
	Utils.reset_stat_caches()
	RunData.bc_reset_mutable_counts()
	m.settings.coop_dps = false


# 诅咒武器合成：结果仍是诅咒武器（强度不低于两把中较高的），合成后 DPS 上升（曾按普通下一级算成负数）
func test_dps_cursed_combine() -> void:
	if Preview.dlc(Preview.DLC1) == null or not ProgressData.is_curse_active():
		print("  (no DLC1: skipped)")
		return
	var Dps = load(DIR + "dps.gd")
	RunData.current_wave = 19
	for id in ["weapon_wand_3", "weapon_thunder_sword_3"]:
		_setup_player()
		RunData.current_wave = 19
		var w = _weapon(id)
		if w == null:
			continue
		var c = Preview.cursed(w, 90)
		var a = RunData.add_weapon(c, 0)
		RunData.add_weapon(c, 0)
		for i in 4:
			RunData.add_weapon(Preview.cursed(_weapon("weapon_wand_1"), 50), 0)
		Utils.reset_stat_caches()
		var plan = Dps.weapon_combine_plan(a, 0)
		_check(plan != null and plan.add[0].is_cursed and plan.add[0].tier == c.tier + 1, id + ": combined weapon is the next tier, still cursed")
		# 商店买同名诅咒武器（武器栏满）→ 与已有的合成：武器数量不变、一把升级，DPS 应上升
		var shop_plan = Dps.weapon_buy_plan(c, 0)
		_check(shop_plan != null and shop_plan.combine and shop_plan.add[0].is_cursed, id + ": buying with full slots combines into a cursed weapon")
		if shop_plan != null:
			var base = Dps.totals(0).total
			var after = Dps.simulate(0, [], [], shop_plan.add, shop_plan.remove).total
			_check(after > base, "%s: buy + combine raises dps %s -> %s" % [id, base, after])
	RunData.current_wave = 1
	_setup_player()


# 合作模式：默认三项都关（快捷键跳转、DPS、异变预览），左下角提示始终不显示；打开后各自生效
func test_coop_settings():
	var c = RunData.players_data[0].current_character
	RunData.set_player_count(2)
	RunData.set_coop_run(true)
	RunData.players_data[1].current_character = c
	for i in 2:
		RunData.players_data[i].items = [c]
		for id in ["item_alien_eyes", "item_baby_elephant", "item_coffee"]:
			RunData.add_item(_item(id), i)
	RunData.add_weapon(_weapon("weapon_pistol_1"), 0)
	RunData.add_weapon(_weapon("weapon_pistol_1"), 1)
	Utils.reset_stat_caches()
	RunData.bc_reset_mutable_counts()
	RunData.current_wave = 3
	ItemService.init_unlocked_pool()
	var Hook = load(DIR + "ui/shop_hook.gd")
	var shop = load("res://ui/menus/shop/coop_shop.tscn").instance()
	var prev = tree.current_scene
	tree.root.add_child(shop)
	tree.current_scene = shop
	yield(_wait(10), "completed")
	var hook = shop.get_node("BCShopHook")
	var card = null
	for n in _all(shop):
		if n is ShopItem and n.is_visible_in_tree():
			card = n
			break
	_check(not hook.hint.visible, "coop: no bottom-left hint")
	_check(not m.jump_on() and not m.dps_on() and not m.mut_on(), "coop: all three off by default")
	if card != null:
		card.set_shop_item(_item("item_coffee"), 3)
		yield(_wait(2), "completed")
		_eq(_dps_line(card._item_description), "", "coop default: no dps line")
		_check(not _has_mut_preview(card._item_description), "coop default: no mutation preview")
		var ev = InputEventKey.new()
		ev.pressed = true
		ev.scancode = hook.hotkey()
		var before = hook.codex
		hook._input(ev)
		_check(hook.codex == before, "coop default: hotkey ignored")
		m.settings.coop_dps = true
		m.settings.coop_mut = true
		m.settings.coop_jump = true
		_check(m.jump_on() and m.dps_on() and m.mut_on(), "coop: switches turn the features on")
		_check(Hook.mutation_preview_on(0), "coop: mutation preview on (fruit can drop)")
		card.set_shop_item(_item("item_coffee"), 3)
		yield(_wait(2), "completed")
		_check(_dps_line(card._item_description) != "", "coop on: dps line")
		_check(_has_mut_preview(card._item_description), "coop on: mutation preview")
		hook.update_hint()
		_check(not hook.hint.visible, "coop: hint still hidden")
	m.settings.coop_dps = false
	m.settings.coop_mut = false
	m.settings.coop_jump = false
	tree.current_scene = prev
	tree.root.remove_child(shop)
	shop.queue_free()
	yield(_wait(3), "completed")
	RunData.set_coop_run(false)
	RunData.set_player_count(1)
	Utils.reset_stat_caches()
	RunData.bc_reset_mutable_counts()


# 与输出无关的升级 / 道具不显示 DPS 行：联动属性（如“每 25 材料 +1% 伤害”）在商店里不随材料实时刷新，
# 比较前后时两边都要按同样的方式重新计算（曾出现 DPS：-0.x%）
func test_dps_neutral_with_stale_links():
	var View = load(DIR + "ui/dps_view.gd")
	for ch in ["character_saver", "character_streamer"]:
		_setup_player(ch)
		if RunData.players_data[0].current_character.my_id != ch:
			continue
		RunData.add_item(RunData.players_data[0].current_character, 0)
		_dps_weapons(["weapon_pistol_1", "weapon_knife_1"])
		RunData.players_data[0].gold = 1000
		LinkedStats.reset_player(0)
		Utils.reset_stat_caches()
		RunData.players_data[0].gold = 437	# 买东西后材料变了，联动属性还没刷新
		var bad = []
		for u in ItemService.upgrades:
			if u == null:
				continue
			var neutral = true
			for e in u.effects:
				if not e.key in ["stat_max_hp", "stat_armor", "stat_harvesting", "stat_hp_regeneration", "stat_dodge", "stat_speed", "stat_luck"]:
					neutral = false
			if neutral and View.item_gain_text(u, 0) != "":
				bad.push_back(u.my_id + " " + View.item_gain_text(u, 0))
		_check(bad.empty(), "%s: neutral upgrades show nothing: %s" % [ch, str(bad.slice(0, 3))])
	_setup_player()


# 基准缓存：数据不变时同一个界面的各描述共用一次计算；获得道具 / 武器、材料变化后重新计算，结果与不缓存时一致
func test_dps_baseline_cache():
	var Dps = load(DIR + "dps.gd")
	_dps_weapons(["weapon_pistol_1", "weapon_knife_1"])
	m.dps_baseline_cache.clear()
	var a = Dps.baseline(0)
	_check(Dps.baseline(0) == a, "same state: cached result reused")
	var changes = [
		["add item", funcref(self, "_cache_add_item")],
		["add weapon", funcref(self, "_cache_add_weapon")],
		["gold", funcref(self, "_cache_gold")],
		["stat", funcref(self, "_cache_stat")],
	]
	for ch in changes:
		var before = Dps.baseline(0)
		ch[1].call_func()
		var after = Dps.baseline(0)
		_check(after != before, ch[0] + ": recomputed")
		_check(abs(after.total - Dps.simulate(0).total) < 0.0001, ch[0] + ": same as uncached")
	_setup_player()


func _cache_add_item():
	RunData.add_item(_item("item_coffee"), 0)


func _cache_add_weapon():
	RunData.add_weapon(_weapon("weapon_smg_1"), 0)


func _cache_gold():
	RunData.players_data[0].gold += 100


func _cache_stat():
	_set_stat(Keys.stat_ranged_damage_hash, 7)


# 锁定武器（结）时没有替换方案；同时是穴居人（1.2.0.8 起可以烧毁武器）时有
func test_dps_replace_locked() -> void:
	var DPS = load(DIR + "dps.gd")
	_setup_player()
	var effects = RunData.players_data[0].effects
	RunData.add_weapon(_weapon("weapon_pistol_1"), 0)
	RunData.add_weapon(_weapon("weapon_pistol_1"), 0)
	effects[Keys.weapon_slot_hash] = 2
	var w = _weapon("weapon_smg_1")
	_check(DPS.weapon_replace_plan(w, 0) != null, "replace plan when not locked")
	effects[Keys.lock_current_weapons_hash] = 1
	_check(DPS.weapon_replace_plan(w, 0) == null, "no replace plan when locked")
	effects[Keys.fog_of_war_permanent_hash] = 1
	_check(DPS.weapon_replace_plan(w, 0) != null, "caveman can still burn locked weapons")
	_setup_player()


# 1.2.0.8 原版图鉴的“机制”标签页：首次打开与快速重开后都能用
func test_codex_mechanics_tab():
	if not "codex_mechanics" in ItemService:
		return
	var codex = yield(_open_codex(), "completed")
	var tabs = codex.get_node("root/BetterTabContainer")
	for i in 2:
		tabs._change_tab(4)
		yield(_wait(2), "completed")
		_check(codex.get_node("root/BetterTabContainer/TabContainer/tab_codex_mechanism").is_visible_in_tree(), "mechanics tab shown")
		var buttons = codex.inventory_codex_mechanism_primary.get_children() + codex.inventory_codex_mechanism_misc.get_children() + codex.inventory_codex_mechanism_endless.get_children()
		_eq(buttons.size(), ItemService.codex_mechanics.size(), "all mechanics listed")
		for b in [buttons[0], buttons[buttons.size() - 1]]:
			b.pressed = true
			_eq(codex.codex_mechanism_description.codex_mechanic, b.get_meta("codex_mechanism"), "description follows the button")
		codex.hide()
		codex._pop()	# 第二次：快速重开（不重建）
		yield(_wait(2), "completed")
	_close(codex)
