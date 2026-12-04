extends "res://mods/tests/BroEditor/test_base.gd"

# ui：编辑器界面与选择界面入口


func test_50_ui_all_tabs_native_and_custom() -> void:
	var id = m.create_custom(CH)
	for target in [CH, id]:
		var ui = yield(_open_ui(target), "completed")
		_eq(ui._id, target, "opened on " + target)
		for t in ui.TABS:
			ui._on_tab_pressed(t[0])
			yield(tree, "idle_frame")
			_check(ui._page.get_child_count() > 0, "tab %s built for %s" % [t[0], target])
		ui.queue_free()
		yield(tree, "idle_frame")


func test_51_ui_edits() -> void:
	var ui = yield(_open_ui(CH), "completed")
	# 初始属性
	ui._on_tab_pressed("stats")
	ui._on_stat_changed(4.0, "stat_armor", Label.new())
	_eq(m.profiles[CH].stats, {"stat_armor": 4}, "stat edit")
	# 效果：升级时 +3 幸运（原版扳机模板）
	ui._on_tab_pressed("effects")
	var n = _real(m.effect_specs(CH, m.profiles[CH])).size()
	var t = m.trigger_template("stats_on_level_up")
	ui._add_spec({"from": t.from, "i": t.i, "set": {"key": "stat_luck", "value": 3}})
	var specs = m.profiles[CH].effects
	_eq(_real(specs).size(), n + 1, "effect added")
	var e = m.make_effect(specs[-1])
	_eq([e.key, e.value, e.custom_key], ["stat_luck", 3, "stats_on_level_up"], "trigger effect")
	_eq(ui._expanded, specs.size() - 1, "new effect expanded")
	# 编辑字段
	ui._on_field_option(6.0, specs.size() - 1, "value")
	_eq(m.make_effect(specs[-1]).value, 6, "field edit")
	# 换扳机：保留属性和数值
	ui._on_effect_trigger("", specs.size() - 1)
	e = m.make_effect(m.profiles[CH].effects[-1])
	_eq([e.key, e.value, e.custom_key], ["stat_luck", 6, ""], "trigger switched to permanent")
	# 效果库
	ui._on_lib_search("")
	_check(ui._lib_list.get_child_count() > 0, "library rows")
	var entry = m.library()[0]
	ui._add_spec({"from": entry.from, "i": entry.i})
	_eq(_real(m.profiles[CH].effects).size(), n + 2, "library add")
	ui._on_effect_move(m.profiles[CH].effects.size() - 1, -1)
	ui._on_effect_delete(0)
	_eq(_real(m.profiles[CH].effects).size(), n + 1, "delete")
	# 禁用
	ui._on_tab_pressed("bans")
	ui._on_ban_toggle("items", isvc.items[0].my_id)
	ui._on_ban_toggle("weapons", isvc.weapons[0].weapon_id)
	_eq(m.profiles[CH].ban_items, [isvc.items[0].my_id], "ban item")
	_eq(m.profiles[CH].ban_weapons, [isvc.weapons[0].weapon_id], "ban weapon family")
	# 初始装备：选择器
	ui._on_tab_pressed("gear")
	ui._open_picker("start_items")
	ui._picker.toggle(isvc.items[1].my_id)
	ui._picker.confirm()
	_eq(m.profiles[CH].start_items.size(), 1, "start item added via picker")
	ui._open_picker("start_weapons")
	ui._picker.clear()
	ui._picker.toggle(isvc.weapons[0].my_id)
	ui._picker.confirm()
	_eq(m.profiles[CH].weapons, [isvc.weapons[0].my_id], "starting weapons via picker")
	# 概览
	ui._on_tab_pressed("overview")
	ui._on_name_changed("  Renamed  ")
	_eq(m.profiles[CH].name, "Renamed", "name trimmed")
	_check(ui._preview_text.get_child_count() > 2, "preview filled")
	# 导出 / 导入
	ui.test_clipboard = ""
	ui._on_export_selected(m.SHARE_PREFIX)
	_check(ui.test_clipboard.begins_with(m.SHARE_PREFIX), "export to clipboard")
	# 关闭：保存
	ui._on_close_pressed()
	yield(tree, "idle_frame")
	m.load_profiles()
	_eq(m.profiles[CH].name, "Renamed", "saved on close")


func test_52_ui_custom_create_delete() -> void:
	var ui = yield(_open_ui(CH), "completed")
	var n = isvc.characters.size()
	ui._on_new_custom()
	_eq(isvc.characters.size(), n + 1, "created from UI")
	var id = ui._id
	_check(m.is_custom(id), "selected the new custom")
	ui._open_picker("icon")
	ui._picker.toggle(isvc.items[2].my_id)
	_eq(m.profiles[id].icon, isvc.items[2].my_id, "single picker applies immediately")
	_eq(ui._picker, null, "single picker closed")
	ui._on_delete_custom()
	_check(m.is_custom(id) and ui._modals.size() == 1, "delete asks first")
	ui._modals[-1].ok_button.emit_signal("pressed")
	_check(not m.is_custom(id) and ui._modals.empty(), "deleted after confirming")
	ui.queue_free()
	yield(tree, "idle_frame")


func test_60_entry_button() -> void:
	var screen = Control.new()
	var back = Button.new()
	back.name = "BackButton"
	back.unique_name_in_owner = true
	screen.add_child(back)
	back.owner = screen
	tree.root.add_child(screen)
	m.add_editor_button(screen)
	m.add_editor_button(screen)
	var n = 0
	for c in back.get_children():
		if c.name.begins_with("BroEditorBtn"):
			n += 1
	_eq(n, 1, "button added exactly once")
	screen.queue_free()


func test_90_menu_buttons() -> void:
	for path in [MenuData.character_selection_scene, MenuData.weapon_selection_scene, MenuData.difficulty_selection_scene]:
		_setup_player(CH)
		var _e = tree.change_scene(path)
		yield(_frames(6), "completed")
		var sc = tree.current_scene
		var back = sc.get_node_or_null("%BackButton") if sc != null else null
		_check(back != null and back.has_node("BroEditorBtn"), "button on " + path)
		if back == null or not back.has_node("BroEditorBtn"):
			continue
		back.get_node("BroEditorBtn").emit_signal("pressed")
		yield(tree, "idle_frame")
		var opened = false
		for c in sc.get_children():
			if c is CanvasLayer and c.get_child_count() > 0 and c.get_child(0).name == "BroEditor":
				opened = true
				c.get_child(0)._on_close_pressed()
		_check(opened, "editor opens on " + path)
	_setup_player(CH)


func test_103_search_select() -> void:
	var ui = yield(_open_ui(CH), "completed")
	var sel = ui._stat_option("stat_luck")
	ui.add_child(sel)
	_eq(sel.key, "stat_luck", "current key")
	_check(sel.text != "stat_luck", "shows localized name")
	var got = []
	sel.connect("selected", self, "_on_sel", [got])
	sel.open()
	_eq(ui.active_popup, sel, "popup open")
	sel._on_search("stat_armor")
	_eq(sel._list.get_child_count(), 2, "search by key (stat + its gain modifier)")
	sel._on_enter("")
	_eq(got, ["stat_armor"], "enter picks first match")
	_eq(sel.key, "stat_armor", "key updated")
	_eq(ui.active_popup, null, "popup closed")
	ui.queue_free()
	yield(tree, "idle_frame")


func test_104_tier_weapons_and_reset_button() -> void:
	var ui = yield(_open_ui(CH), "completed")
	_check(ui._reset_btn.visible and ui._reset_btn.disabled, "reset visible, disabled without changes")
	ui._on_tab_pressed("gear")
	# 武器弹窗：筛选 T1 后"选中当前全部"，再"取消当前全部"
	var t1 = []
	for w in isvc.weapons:
		if w.tier == 0:
			t1.push_back(w.my_id)
	ui._open_picker("start_weapons")
	ui._picker.on_chip(0, "tier")
	ui._picker.on_shown(true)
	ui._picker.confirm()
	for id in t1:
		_check(id in m.profiles[CH].weapons, "T1 added " + id)
	_check(not ui._reset_btn.disabled, "reset enabled after change")
	ui._open_picker("start_weapons")
	ui._picker.on_chip(0, "tier")
	ui._picker.on_shown(false)
	ui._picker.confirm()
	for id in t1:
		_check(not id in m.profiles[CH].weapons, "T1 removed " + id)
	ui.queue_free()
	yield(tree, "idle_frame")


func test_105_input_blocked_while_open() -> void:
	_setup_player(CH)
	var _e = tree.change_scene(MenuData.character_selection_scene)
	yield(_frames(6), "completed")
	var sc = tree.current_scene
	_check(sc.is_processing_input(), "screen handles input normally")
	sc.get_node("%BackButton").get_node("BroEditorBtn").emit_signal("pressed")
	yield(tree, "idle_frame")
	_check(not sc.is_processing_input(), "screen input off while editor open")
	var fe_blocked = true
	for n in m._input_blocked:
		if n is FocusEmulator:
			fe_blocked = fe_blocked and not n.is_processing_input()
	_check(fe_blocked, "focus emulators off")
	_check(not _action_has_key("ui_up", KEY_W) and not _action_has_key("ui_down", KEY_S), "W/S removed from ui_up/ui_down while open")
	_check(_action_has_key("ui_up", KEY_UP), "arrow keys kept")
	for c in sc.get_children():
		if c is CanvasLayer and c.get_child_count() > 0 and c.get_child(0).name == "BroEditor":
			c.get_child(0)._on_close_pressed()
	yield(_frames(3), "completed")
	_check(sc.is_processing_input(), "input restored after close")
	_check(_action_has_key("ui_up", KEY_W) and _action_has_key("ui_down", KEY_S), "W/S restored after close")


func test_122_entry_rows_and_drag() -> void:
	var p = m.new_profile()
	p.stats = {"stat_armor": 3, "stat_luck": 5}
	p.start_items = [{"id": isvc.items[3].my_id, "n": 1}, {"id": isvc.items[3].my_id, "n": 1}]
	p.effects = [{"set": {"key": "stat_dodge", "value": 7}}, {"group": "stats"}]
	m.profiles[CH] = m.normalize_profile(p)
	var c = m.find_character(CH)
	m.apply_all()
	var keys = []
	for e in c.effects:
		keys.push_back(e.key)
	_eq(keys.slice(0, 1), ["stat_dodge", "stat_armor"], "legacy group marker expands in place")
	var ui = yield(_open_ui(CH), "completed")
	ui._on_tab_pressed("effects")
	var specs = ui._specs()
	_eq(specs.size(), 5, "own effect + 2 stats + 2 start items, one row each")
	var rows = ui._effect_list.get_children()
	_eq(rows.size(), 5, "five rows")
	# 把幸运拖到最前面
	var li = -1
	for i in specs.size():
		if specs[i].get("key") == "stat_luck":
			li = i
	rows[0].drop_data(Vector2(0, 0), rows[li].get_drag_data(Vector2.ZERO))
	m.apply_all()
	_eq(c.effects[0].key, "stat_luck", "dragged stat entry to the top")
	_eq(c.effects[1].key, "stat_dodge", "own effect follows")
	# 拖到某行的下半部分 = 插到它后面
	rows = ui._effect_list.get_children()
	rows[1].drop_data(Vector2(0, rows[1].rect_size.y), rows[0].get_drag_data(Vector2.ZERO))
	m.apply_all()
	_eq([c.effects[0].key, c.effects[1].key], ["stat_dodge", "stat_luck"], "drop on lower half inserts after")
	# 删除一项属性后，它的占位被丢弃
	ui._p().stats.erase("stat_armor")
	_eq(ui._specs().size(), 4, "stale marker dropped")
	# 调试模式：键名显示
	m.debug = true
	ui._build_page()
	_check(_tree_has_text(ui._effect_list, "stat_dodge"), "debug shows keys in effect rows")
	ui._on_tab_pressed("stats")
	_check(_tree_has_text(ui._page, "stat_max_hp"), "debug shows keys on stats page")
	m.debug = false
	ui.queue_free()
	yield(tree, "idle_frame")


func test_133_ui_items_and_weapons() -> void:
	var ui = yield(_open_ui(CH), "completed")
	ui.test_clipboard = ""
	for kind in ["item", "weapon"]:
		ui.set_kind(kind)
		yield(tree, "idle_frame")
		_eq(ui._kind, kind, "switched to " + kind)
		_check(ui._char_grid.get_child_count() > 0, kind + " list filled")
		_check(m.find_target(kind, ui._id) != null, kind + " selected")
		for t in ui.OBJECT_TABS:
			ui._on_tab_pressed(t[0])
			yield(tree, "idle_frame")
			_check(ui._page.get_child_count() > 0, "%s tab %s built" % [kind, t[0]])
		# 筛选：稀有度
		ui._on_filter(3, "tier")
		var ok = true
		for b in ui._char_grid.get_children():
			var r = m.find_target(kind, b.get_meta("id"))
			var has3 = false
			for x in (m.family_members(r.weapon_id) if kind == "weapon" else [r]):
				has3 = has3 or x.tier == 3
			ok = ok and has3
		_check(ok, kind + " tier filter")
		ui._on_filter("vanilla", "src")
		for b in ui._char_grid.get_children():
			ok = ok and ui._source(m.find_target(kind, b.get_meta("id"))) == "vanilla"
		_check(ok, kind + " source filter")
		ui._on_filter(-1, "tier")
		ui._on_filter("all", "src")
		ui._on_filter("price", "sort")
		_check(ui._char_grid.get_child_count() > 0, kind + " sorted by price")
	# 武器属性页编辑
	ui._on_tab_pressed("stats")
	var w = m.find_target("weapon", ui._id)
	ui._on_wstat_changed(42.0, ["damage", "int", ""])
	_eq(ui._p().wstats.get("damage"), 42 if w.stats.damage != 42 else null, "weapon damage edit")
	ui._on_wstat_changed(float(w.stats.damage), ["damage", "int", ""])
	_check(not ui._p().wstats.has("damage"), "back to original clears override")
	ui._on_scaling_add()
	_eq(ui._p().scaling.size(), w.stats.scaling_stats.size() + 1, "scaling row added")
	ui._on_attr_changed(9.0, "price", w.value)
	_eq(ui._p().price, 9 if w.value != 9 else -1, "price edit")
	# 道具：稀有度
	ui.set_kind("item")
	ui._on_tab_pressed("stats")
	var it = m.find_target("item", ui._id)
	ui._on_attr_changed((it.tier + 1) % 4, "tier", it.tier)
	_eq(ui._p().tier, (it.tier + 1) % 4, "tier edit")
	# 导出：本栏全部
	ui._on_export_selected(m.BUNDLE_PREFIX.item)
	_check(ui.test_clipboard.begins_with(m.BUNDLE_PREFIX.item), "export item bundle from ui")
	ui._on_export_selected(m.ALL_PREFIX)
	_check(ui.test_clipboard.begins_with(m.ALL_PREFIX), "export all from ui")
	# 键名：非调试 = 只有主键名
	ui.set_kind("character")
	_eq(ui._kind, "character", "back to characters")
	var e = m.make_effect({"set": {"key": "stat_luck", "custom_key": "ck", "text_key": "tk"}})
	_eq(ui._key_info(e), "stat_luck (tk) / ck", "main key (text_key) / other keys")
	ui.queue_free()
	yield(tree, "idle_frame")


func test_145_ui_custom_and_disable() -> void:
	var ui = yield(_open_ui(CH), "completed")
	# 角色：来源筛选与禁用
	ui._on_filter("mod", "src")
	_eq(ui._char_grid.get_child_count(), 0, "no mod characters yet")
	ui._on_filter("all", "src")
	ui._on_disable_toggled(true)
	_check(CH in m.disabled.character, "character disabled from ui")
	var greyed = false
	for b in ui._char_grid.get_children():
		if b.get_meta("id") == CH:
			greyed = b.modulate.a < 1.0
	_check(greyed, "disabled character greyed in list")
	ui._on_disable_toggled(false)
	# 道具：新建、改名、属性、删除
	ui.set_kind("item")
	var base = ui._id
	ui._on_new_custom()
	var iid = ui._id
	_check(iid.begins_with(m.ITEM_PREFIX) and iid != base, "custom item created from ui")
	for t in ui.OBJECT_TABS:
		ui._on_tab_pressed(t[0])
		yield(tree, "idle_frame")
		_check(ui._page.get_child_count() > 0, "custom item tab " + t[0])
	ui._on_name_changed("My Item")
	_eq(m.find_target("item", iid).name, "My Item", "custom item renamed live")
	ui._on_tab_pressed("stats")
	ui._on_attr_changed(2, "tier", -999)
	_eq(m.find_target("item", iid).tier, 2, "custom item tier live")
	ui._on_delete_custom()
	ui._modals[-1].ok_button.emit_signal("pressed")
	_check(m.find_target("item", iid) == null, "custom item deleted from ui")
	# 武器：每个家族一格
	ui.set_kind("weapon")
	var fams = {}
	for b in ui._char_grid.get_children():
		fams[b.get_meta("key")] = fams.get(b.get_meta("key"), 0) + 1
	var one_each = true
	for k in fams:
		one_each = one_each and fams[k] == 1
	_check(one_each and fams.size() > 10, "one entry per weapon family")
	# 给最低 T2 的原版武器补 T1
	var fam = _family_from(1, 0)
	ui._select(fam[0].my_id)
	_check(ui._tier_box.get_child_count() >= 4, "tier buttons shown")
	ui._on_add_tier(0)
	_eq(m.find_target("weapon", ui._id).tier, 0, "lower tier added from ui")
	_eq(m.find_target("weapon", ui._id).weapon_id, fam[0].weapon_id, "same family")
	ui._on_delete_tier()
	_eq(m.family_members(fam[0].weapon_id).size(), fam.size(), "lower tier deleted from ui")
	# 自定义武器：新建（未完成 -> 禁用）、补等级、改远程、类别
	ui._on_new_custom()
	var w = m.find_target("weapon", ui._id)
	var wid = w.weapon_id
	_check(m.is_custom_family(wid), "custom weapon created from ui")
	_check(m.family_complete(wid), "custom weapon copies the whole family")
	var top = m.family_members(wid)[-1]
	ui._select(top.my_id)
	ui._on_delete_tier()
	_check(ui._disable_switch.pressed and ui._disable_switch.disabled, "incomplete weapon: disable switch locked on")
	for t in ui.OBJECT_TABS:
		ui._on_tab_pressed(t[0])
		yield(tree, "idle_frame")
		_check(ui._page.get_child_count() > 0, "custom weapon tab " + t[0])
	while not m.family_complete(wid):
		var add = m.addable_tiers(wid)
		ui._on_add_tier(add[-1])
	_check(not m.is_disabled("weapon", wid), "complete after adding tiers")
	ui._refresh_header()
	_check(not ui._disable_switch.disabled, "switch unlocked when complete")
	ui._on_set_pressed(isvc.sets[0].my_id)
	_check(m.weapon_families[wid].sets is Array, "sets recorded on family")
	ui._on_tab_pressed("stats")
	_check(ui._aspd_label != null and ui._aspd_label.text != "", "attack speed shown")
	ui._on_delete_custom()
	ui._modals[-1].ok_button.emit_signal("pressed")
	_check(not m.weapon_families.has(wid), "custom weapon deleted from ui")
	ui.queue_free()
	yield(tree, "idle_frame")


func test_153_weapon_attack_type() -> void:
	var ui = yield(_open_ui(CH), "completed")
	ui.set_kind("weapon")
	var fam = _family_from(0, 0)
	ui._select(fam[0].my_id)
	ui._on_tab_pressed("stats")
	var sweep = 1 - int(fam[0].stats.attack_type)
	ui._on_wstat_changed(sweep, ["attack_type", "int", ""])
	_eq(ui._p().wstats.get("attack_type"), sweep, "attack type toggled")
	ui._on_wstat_changed(-30.0, ["speed_percent_modifier", "int", ""])
	_eq(ui._p().wstats.get("speed_percent_modifier"), -30, "enemy speed on hit keeps the vanilla sign")
	m.apply_all()
	_eq(fam[0].stats.attack_type, sweep, "applied")
	ui._on_attack_mode(2)
	_eq(ui._p().wstats.get("alternate_attack_type", fam[0].stats.alternate_attack_type), true, "alternate set")
	m.apply_all()
	_check(fam[0].stats.alternate_attack_type and fam[0].stats.attack_type == 0, "alternate applied")
	ui._on_attack_mode(0)
	m.apply_all()
	_check(not fam[0].stats.alternate_attack_type and fam[0].stats.attack_type == 0, "back to thrust")
	_check("stat_levels" in m.Catalog.scaling_keys() and ui._is_valid_stat("stat_levels"), "level is a scaling stat")
	_eq(ui.stat_name("stat_levels"), tr("STAT_LEVELS"), "level name")
	_check(tr("STAT_LEVELS") != "STAT_LEVELS", "level translated")
	ui.queue_free()
	yield(tree, "idle_frame")


# 字段专用控件：好坏 / 文本 / 套装 / 按此属性为选择框，实际修改属性为多选，其余字段用通用控件
func test_154_field_controls() -> void:
	var ui = yield(_open_ui(CH), "completed")
	for f in ["effect_sign", "text_key", "set_id", "stat_scaled", "weapon_stacked_id"]:
		var c = ui.field_control(f, 0 if f == "effect_sign" else "", ui, "_on_field_option", [0, f])
		_check(c != null and c.get_class() == "Button", "select for " + f)
		if c != null:
			c.free()
	_check(ui.field_control("value", 1, ui, "_on_field_option", [0, "value"]) == null, "value uses the generic control")
	var signs = []
	for it in ui.field_control("effect_sign", 0, ui, "_on_field_option", [0, "effect_sign"]).items:
		signs.push_back(it[1])
	_eq(signs, [0, 1, 2, 3, 5, 6, 7], "sign options: 4 hidden, curse + evolution shown")
	# 文本：可直接输入，双行显示；列表文字不经过翻译
	var tk = ui.field_control("text_key", "", ui, "_on_field_option", [0, "text_key"])
	_check(tk.allow_custom and tk.two_line, "text_key allows input, two lines")
	ui.add_child(tk)
	var got = []
	tk.connect("selected", self, "_on_sel", [got])
	tk.open()
	tk._on_search("MY_OWN_TEXT")
	var first = tk._list.get_child(0)
	_check(first.get_child(0) is VBoxContainer and not first.get_child(0).get_child(1).can_translate_messages(), "two-line row, key not translated")
	_check(first.rect_min_size.y < 34 * 1.5, "two-line row stays compact")
	tk._on_enter("")
	_eq(got, ["MY_OWN_TEXT"], "typed text picked")
	tk.queue_free()
	var st = ui.field_control("stats_modified", ["stat_armor"], ui, "_on_field_option", [0, "stats_modified"])
	_check(st != null and st.text.find(ui.stat_name("stat_armor")) >= 0, "stat list shows the stats")
	var lbl = ui.field_control("storage_method", 1, ui, "_on_field_option", [0, "storage_method"])
	_check(lbl is Label, "key-value storage is read-only")
	for c in [st, lbl]:
		if c != null:
			c.free()
	# 新词条
	ui.set_kind("item")
	ui._select(m.find_target("item", "item_coupon").my_id if m.find_target("item", "item_coupon") != null else ui._id)
	ui._on_tab_pressed("overview")
	ui._on_tag_new("be_test_tag", "")
	_check("be_test_tag" in ui._p().tags, "custom tag added")
	_eq(ui._tag_name("be_test_tag"), "be_test_tag", "name defaults to the key")
	ui._on_tag_new("be_named_tag", "Named")
	_eq(ui._tag_name("be_named_tag"), "Named", "custom tag name")
	ui._on_tag_pressed("be_test_tag")
	_check("be_test_tag" in ui._all_tags(), "unselected custom tag still listed")
	ui.open_tag_manager()
	var tm = ui._modals[-1]
	_eq(tm.get_meta("list").get_child_count(), 2, "manager lists custom tags")
	ui._on_tag_rename("Renamed", "be_named_tag")
	_eq(ui._tag_name("be_named_tag"), "Renamed", "renamed")
	ui._on_tag_delete("be_named_tag", tm.get_meta("list"))
	_check(not "be_named_tag" in ui._all_tags() and not "be_named_tag" in ui._p().tags, "deleted everywhere")
	_eq(tm.get_meta("list").get_child_count(), 1, "manager refreshed")
	tm.close()
	m.delete_custom_tag("be_test_tag")
	# 移除后变成
	ui._on_tab_pressed("stats")
	ui._on_replaced_by("item_coupon", "")
	_eq(ui._p().replaced_by, "item_coupon", "replaced_by set")
	ui._build_page()
	# 蓝图"道具变为"：添加 / 替换 / 删除道具
	ui.set_kind("character")
	ui._select(CH)
	var GE = load("res://mods-unpacked/Mojimoon-BroEditor/graph/graph_effect.gd")
	var g = GE.new_graph()
	var tn = GE.add_node(g, "transform", Vector2.ZERO)
	if not m.profiles.has(CH):
		m.profiles[CH] = m.new_profile()
	m.profiles[CH].graph = g
	ui._on_tab_pressed("blueprint")
	yield(tree, "idle_frame")
	var bp = ui.blueprint
	bp._on_items_param("item_coupon", tn, "items", -1)
	bp._on_items_param("item_alien_eyes", tn, "items", -1)
	bp._on_items_param("item_bandana", tn, "items", 0)
	bp._on_items_param(null, tn, "items", 1)
	yield(tree, "idle_frame")
	_eq(GE.nodes_by_id(m.profiles[CH].graph)[tn].params.items, ["item_bandana"], "items list edited")
	_eq(m.Catalog.default_params("transform").items, [], "default list not shared")
	ui.queue_free()
	yield(tree, "idle_frame")


func _find_scroll(n: Node):
	if n is ScrollContainer:
		return n
	for c in n.get_children():
		var r = _find_scroll(c)
		if r != null:
			return r
	return null


func _find_label(n: Node, t: String):
	if (n is Label or n is RichTextLabel) and n.text == t:
		return n
	for c in n.get_children():
		var f = _find_label(c, t)
		if f != null:
			return f
	return null


# 设置弹窗：字体大小只缩放编辑器正文，标题行与设置弹窗不变；更详细键名依赖显示键名
func test_155_settings_and_font_scale() -> void:
	var ui = yield(_open_ui(CH), "completed")
	ui.open_settings()
	yield(tree, "idle_frame")
	var md = ui._modals[-1]
	_check(md.fixed, "settings modal uses fixed fonts")
	_check(ui._detail_switch != null and ui._detail_switch.disabled == (not m.debug), "detailed keys needs show keys")
	ui._on_debug_toggled(true)
	_check(not ui._detail_switch.disabled, "detailed keys enabled with show keys")
	ui._on_debug_toggled(false)
	var size0 = md.get_child(1).get_child(0).rect_size
	ui._on_font_scale(125)
	yield(tree, "idle_frame")
	_eq(ui.FONT_SMALL.size, int(round(ui.BASE_SMALL.size * 1.25)), "editor fonts scaled")
	_eq(ui.BASE_SMALL.size, 22, "base fonts untouched")
	_eq(m.font_scale, 125, "font scale stored")
	_eq(md.get_child(1).get_child(0).rect_size, size0, "settings panel keeps its size")
	ui._on_font_scale(80)
	_eq(ui.FONT_DESC.size, int(round(ui.BASE_DESC.size * 0.8)), "smaller fonts")
	ui._on_font_scale(100)
	md.close()
	# 帮助：三栏各自的指南，占位符都已替换，各页按本栏页签
	for kind in ["character", "item", "weapon"]:
		ui.set_kind(kind)
		yield(tree, "idle_frame")
		var text = ui.help_text()
		_check(text.find("{") < 0 and text.find("BE_HELP") < 0, kind + " help has no raw keys / placeholders")
		_check(text.find(ui.tr("BE_NEW_CUSTOM" if kind == "character" else "BE_NEW_CUSTOM_" + kind.to_upper())) >= 0, kind + " help names its new button")
		_eq(text.find(ui.tr("BE_TAB_BANS")) >= 0, kind == "character", kind + " help lists only its own pages")
		_eq(text.find("+Tn") >= 0, kind == "weapon", kind + " help mentions tiers only for weapons")
		_eq(text.find(ui.tr("BE_HELP_REPLACE").split("\n")[0]) >= 0, kind == "item", kind + " help has the replace section only for items")
		var n0 = ui._modals.size()
		ui.open_help()
		_eq(ui._modals.size(), n0 + 1, kind + " help opens")
		ui._modals[-1].close()
	_check(ui.help_bbcode("### A\n- **b:** `c`").find("[color=") >= 0, "help markdown rendered")
	ui.queue_free()
	yield(tree, "idle_frame")


func test_154_key_names() -> void:
	m.debug = true
	var ui = yield(_open_ui("character_brawler"), "completed")
	ui._on_tab_pressed("effects")
	var l = null
	for e in m.find_character("character_brawler").effects:
		if e.key == "EFFECT_WEAPON_CLASS_BONUS":
			l = _find_label(ui._effect_list, ui._key_parts(e)[0])
	_check(l != null and l is Label and not l.can_translate_messages(), "only the main key, grey and not auto-translated")
	ui._on_effect_edit(0)
	var e0 = m.make_effect(ui._specs()[0])
	_check(_find_label(ui._effect_list, ui._key_parts(e0)[0]) != null, "main key shown on the expanded row in key mode")
	var ef = m.Catalog.editable_fields(e0)
	_check(not ef.empty() and _find_label(ui._effect_list, ef[0].name) == null, "no field names without detailed keys")
	# 更详细键名：全部键名与字段名
	m.debug_detail = true
	ui._build_page()
	_check(_find_label(ui._effect_list, ui._key_info(e0)) != null, "all keys with detailed keys")
	_check(_find_label(ui._effect_list, ef[0].name) != null, "field names shown when editing with detailed keys")
	m.debug_detail = false
	ui._on_tab_pressed("overview")
	_check(_tree_has_text(ui._page, "stat_max_hp") or _tree_has_text(ui._page, m.find_character("character_brawler").wanted_tags[0] if not m.find_character("character_brawler").wanted_tags.empty() else "stat_"), "tag keys shown in key mode")
	ui._on_tab_pressed("stats")
	_check(_tree_has_text(ui._page, "materials"), "start state keys shown in key mode")
	m.debug = false
	ui._on_tab_pressed("effects")
	ui._on_effect_edit(0)
	_check(not _tree_has_text(ui._effect_list, "stat_"), "no keys when key mode is off, even expanded")
	ui.queue_free()
	yield(tree, "idle_frame")


func test_155_short_dropdown_fits() -> void:
	var ui = yield(_open_ui(CH), "completed")
	var sel = ui._search_select([["A", "a"], ["B", "b"], ["C", "c"], ["D", "d"], ["E", "e"]], "a")
	ui.add_child(sel)
	sel.open()
	yield(tree, "idle_frame")
	yield(tree, "idle_frame")
	_check(sel._scroll.rect_size.y + 1 >= sel._list.get_combined_minimum_size().y, "short menu shows every row without scrolling")
	_check(not sel._scroll.get_v_scrollbar().visible, "no scrollbar for a short menu")
	sel.close()
	ui.queue_free()
	yield(tree, "idle_frame")


func test_156_name_colors_and_shared_layout() -> void:
	var ui = yield(_open_ui(CH), "completed")
	ui._on_tab_pressed("stats")
	var lbl = ui._name_labels.get("stat_armor")
	_check(lbl != null, "stat name label registered")
	_eq(lbl.get_color("font_color"), ui.C_TEXT, "unchanged stat is white")
	ui._on_stat_changed(4.0, "stat_armor")
	_eq(lbl.get_color("font_color"), ui.C_ACCENT_3, "raised stat is green")
	ui._on_stat_changed(-2.0, "stat_armor")
	_eq(lbl.get_color("font_color"), ui.C_DANGER, "lowered stat is red")
	ui._on_stat_changed(0.0, "stat_armor")
	_eq(lbl.get_color("font_color"), ui.C_TEXT, "back to white")
	# 概览：三栏用同一套组件，预览栏宽度一致
	# 比较排版后的实际宽度（内容可能把最小宽度撑大）；角色选初始武器最多的全能者
	var widths = []
	for kind in ["character", "item", "weapon"]:
		ui.set_kind(kind)
		if kind == "character":
			ui._select("character_well_rounded")
		ui._on_tab_pressed("overview")
		yield(_frames(3), "completed")
		var card = ui._preview_text.get_parent().get_parent().get_parent()
		widths.push_back(card.rect_size.x)
	_check(widths[0] == widths[1] and widths[1] == widths[2], "same preview column width on every tab: " + str(widths))
	_eq(widths[0], float(ui.PREVIEW_WIDTH), "preview column keeps its fixed width")
	ui.set_kind("weapon")
	ui._on_tab_pressed("stats")
	ui._on_wstat_changed(999.0, ["damage", "int", ""])
	_eq(ui._name_labels["damage"].get_color("font_color"), ui.C_ACCENT_3, "weapon stat raised is green")
	ui.queue_free()
	yield(tree, "idle_frame")


# 每栏按自己的页签列表打开属性页 / 效果页：三栏各用各的属性页，效果库只有武器栏多出武器效果
func test_157_stats_and_effects_per_kind() -> void:
	var ui = yield(_open_ui(CH), "completed")
	var lib_sizes = {}
	for kind in m.KINDS:
		ui.set_kind(kind)
		yield(tree, "idle_frame")
		var ids = []
		for t in ui._tab_defs():
			ids.push_back(t[0])
		_check("stats" in ids and "effects" in ids, kind + " has stats and effects tabs")
		ui._on_tab_pressed("stats")
		yield(tree, "idle_frame")
		var names = ui._name_labels
		match kind:
			"character":
				_check(names.has("materials") and names.has("stat_max_hp") and not names.has("value"), "character stats: start state + stat tables")
			"item":
				_check(names.has("value") and names.has("max_nb") and names.has("stat_max_hp") and not names.has("materials"), "item stats: numbers + stat tables, no start state")
			"weapon":
				_check(names.has("value") and names.has("damage") and not names.has("stat_max_hp") and not names.has("materials"), "weapon stats: numbers + weapon stats only")
		ui._on_tab_pressed("effects")
		ui._on_lib_search("")
		yield(tree, "idle_frame")
		lib_sizes[kind] = ui._lib_list.get_child_count()
	_eq(m.library(false).size() < m.library(true).size(), true, "weapon library has weapon effects")
	_check(lib_sizes.character == lib_sizes.item, "characters and items share one library (%d / %d)" % [lib_sizes.character, lib_sizes.item])
	ui.queue_free()
	yield(tree, "idle_frame")


# 弹窗类、确认、全部重置、蓝图分享码、从角色导入初始武器、武器弹窗筛选、预览中的蓝图效果
const NL = "\n"


func test_158_modals_reset_and_blueprint_codes() -> void:
	var ui = yield(_open_ui(CH), "completed")
	ui.test_clipboard = ""
	# 重置单个：确认后才重置；Esc 关闭弹窗
	m.profiles[CH] = m.new_profile()
	m.profiles[CH].stats = {"stat_luck": 4}
	ui._select(CH)
	ui._on_reset_pressed()
	_check(m.profiles.has(CH), "reset asks first")
	var ev = InputEventAction.new()
	ev.action = "ui_cancel"
	ev.pressed = true
	ui._unhandled_input(ev)
	_check(ui._modals.empty() and m.profiles.has(CH) and ui.is_inside_tree(), "Esc closes only the dialog")
	ui._on_reset_pressed()
	ui._modals[-1].ok_button.emit_signal("pressed")
	_check(not m.profiles.has(CH), "reset after confirming")
	# 蓝图：导出 / 导入 / 清空（确认）
	var GE = load(GraphEffectScript)
	var g = GE.new_graph()
	GE.add_link(g, GE.add_node(g, "wave_start", Vector2.ZERO), GE.add_node(g, "perm_stat", Vector2.ZERO, {"stat": "stat_engineering", "value": 3}))
	GE.add_link(g, GE.add_node(g, "interval", Vector2.ZERO, {"secs": 1}), GE.add_node(g, "add_gold", Vector2.ZERO, {"value": 1}))
	ui._p().graph = g
	ui._on_tab_pressed("blueprint")
	yield(tree, "idle_frame")
	ui.blueprint._on_export()
	_check(ui.test_clipboard.begins_with(m.GRAPH_PREFIX), "blueprint exported as BEB:")
	var code = ui.test_clipboard
	ui.blueprint._on_clear()
	_check(m.profiles[CH].graph != null, "clear asks first")
	ui._modals[-1].ok_button.emit_signal("pressed")
	_eq(m.profiles[CH].graph, null, "cleared after confirming")
	ui.test_clipboard = m.SHARE_PREFIX + "x"
	ui.blueprint._on_import()
	_eq(m.profiles[CH].graph, null, "other codes are not blueprints")
	ui.test_clipboard = code
	ui.blueprint._on_import()
	_eq(GE.paths(m.profiles[CH].graph).size(), 2, "blueprint imported")
	# 预览：蓝图每条路径一行，和其他效果一样（带属性图标）
	ui._on_tab_pressed("overview")
	yield(tree, "idle_frame")
	var lines = []
	for c in ui._preview_text.get_children():
		if c.get("text_descr") != null:
			lines.push_back(c)
	var eng = null
	for l in lines:
		if l.text_descr.bbcode_text.find(NL) < 0 and l.text_descr.bbcode_text.find("3") >= 0 and l.effect_icon.texture != null:
			eng = l
	_check(eng != null, "blueprint path rendered as its own effect line with an icon")
	var multi = false
	for l in lines:
		multi = multi or l.text_descr.bbcode_text.find(NL) >= 0
	_check(not multi, "no multi-line effect block")
	# 从角色导入初始武器
	var other = null
	for c in isvc.characters:
		if c.my_id != CH and c.starting_weapons.size() >= 2:
			other = c
			break
	ui._on_tab_pressed("gear")
	ui._open_char_weapons()
	_eq(ui._modals.size(), 1, "character table opened")
	ui._on_char_weapons_picked(other.my_id, ui._modals[-1])
	var want = []
	for w in other.starting_weapons:
		if not w.my_id in want:
			want.push_back(w.my_id)
	_eq(m.profiles[CH].weapons, want, "starting weapons copied from " + other.my_id)
	_check(ui._modals.empty(), "table closed")
	# 武器弹窗：近 / 远战与来源筛选、重置全部
	ui._open_picker("start_weapons")
	ui._picker.on_chip(1, "type")
	ui._picker.on_chip("vanilla", "src")
	var ok = ui._picker.grid.get_child_count() > 0
	for r in ui._picker.res:
		if ui._picker.shown(r):
			ok = ok and r.type == 1 and ui._source(r) == "vanilla"
	_check(ok, "ranged + vanilla filter")
	ui._picker.reset()
	var orig = []
	for w in m.backup_value(m.find_character(CH), "starting_weapons"):
		if not w.my_id in orig:
			orig.push_back(w.my_id)
	_eq(ui._picker.sel, orig, "reset all = original starting weapons")
	ui._close_picker()
	# 全部重置：先勾选内容，再最终确认；只重置自定义内容时保留修改与禁用，编号重新开始
	ui.set_kind("item")
	var it = _plain_item()
	m.item_profiles[it.my_id] = m.new_profile()
	m.item_profiles[it.my_id].price = 99
	m.set_disabled("item", it.my_id, true)
	var iid = m.create_custom_item(it.my_id)
	_check(m.next_id > 1, "numbering advanced")
	ui._fill_left()
	ui._on_reset_kind()
	_check(not ui._reset_parts.disabled.pressed and not ui._reset_parts.edits.pressed and not ui._reset_parts.custom.pressed, "nothing ticked by default")
	ui._modals[-1].ok_button.emit_signal("pressed")
	_eq(ui._modals.size(), 1, "nothing ticked: stays on the first dialog")
	ui._reset_parts.custom.pressed = true
	ui._modals[-1].ok_button.emit_signal("pressed")
	_check(m.find_target("item", iid) != null and ui._modals.size() == 1, "second dialog before anything is reset")
	ui._modals[-1].ok_button.emit_signal("pressed")
	_check(m.find_target("item", iid) == null, "custom items removed")
	_eq(m.next_id, 1, "numbering reset")
	_check(m.item_profiles.has(it.my_id) and m.is_disabled("item", it.my_id), "edits and disabled kept")
	ui._on_reset_kind()
	for k in ui._reset_parts:
		ui._reset_parts[k].pressed = true
	ui._modals[-1].ok_button.emit_signal("pressed")
	ui._modals[-1].ok_button.emit_signal("pressed")
	_check(not m.item_profiles.has(it.my_id) and not m.is_disabled("item", it.my_id), "edits and disabled reset")
	ui.queue_free()
	yield(tree, "idle_frame")


# 修改过的原版武器（有备份但不备份 tier）列表正常；点标签不回到顶部；勾选框各状态同一样式；道具预览的独特 / 限制
func test_159_regressions_090() -> void:
	var fam = _family_from(0, 0)
	m.weapon_families[fam[0].weapon_id] = m.new_family()
	m.weapon_families[fam[0].weapon_id].name = "Renamed family"
	m.apply_all()
	_eq(m.backup_value(fam[1], "tier"), fam[1].tier, "weapon tier read from the resource")
	var ui = yield(_open_ui(CH), "completed")
	ui.set_kind("weapon")
	yield(tree, "idle_frame")
	var ok = ui._char_grid.get_child_count() > 0
	for b in ui._char_grid.get_children():
		ok = ok and b.has_meta("tier") and typeof(b.get_meta("tier")) == TYPE_INT
	_check(ok, "weapon list built with a modified vanilla family")
	# 页面重建（点标签 / 改稀有度等）后滚动位置保持：道具属性页足够长
	ui.set_kind("item")
	var it = _plain_item()
	ui._select(it.my_id)
	ui._on_tab_pressed("stats")
	yield(_frames(3), "completed")
	var sc = null
	var scrolls = []
	_collect_scrolls(ui._page, scrolls)
	for s in scrolls:
		if sc == null and s.get_v_scrollbar().max_value > s.rect_size.y + 300:
			sc = s
	_check(sc != null, "stats page scrolls")
	if sc != null:
		sc.scroll_vertical = 250
		yield(tree, "idle_frame")
		var before = sc.scroll_vertical
		ui._on_attr_changed(2, "tier", it.tier)
		yield(_frames(3), "completed")
		var after = []
		_collect_scrolls(ui._page, after)
		var kept = false
		for s in after:
			kept = kept or (s.scroll_vertical == before and s != sc)
		_check(before > 0 and kept, "scroll position kept after the page is rebuilt (%d)" % before)
	# 换到别的页 / 对象时从顶部开始
	ui._on_tab_pressed("overview")
	ui._on_tab_pressed("stats")
	yield(_frames(3), "completed")
	var fresh = []
	_collect_scrolls(ui._page, fresh)
	var top = true
	for s in fresh:
		top = top and s.scroll_vertical == 0
	_check(top, "another page starts at the top")
	# 独特 / 限制
	_eq(ui._limit_text(1), tr("UNIQUE"), "unique")
	_check(ui._limit_text(3).find("3") >= 0 and ui._limit_text(3).find("{") < 0, "limited (3): " + ui._limit_text(3))
	_eq(ui._limit_text(-1), "", "no limit")
	# 勾选框
	var cb = ui._checkbox("x", ui.FONT_SMALL)
	_check(cb.get_stylebox("hover") == cb.get_stylebox("normal"), "checkbox hover keeps the same margins")
	_eq(cb.get_color("font_color"), ui.C_TEXT, "checkbox text white")
	var red = ui._checkbox("x", ui.FONT_SMALL, ui.C_DANGER)
	_eq([red.get_color("font_color_hover"), red.get_color("font_color_hover_pressed")], [ui.C_DANGER, ui.C_DANGER], "reset options turn red on hover")
	red.free()
	cb.free()
	ui.queue_free()
	yield(tree, "idle_frame")


func _collect_scrolls(n: Node, out: Array) -> void:
	for c in n.get_children():
		if c is ScrollContainer:
			out.push_back(c)
		_collect_scrolls(c, out)


# 列表排序：本模组新增的在最前；道具按稀有度再按英文名，不随语言变化；从角色导入的弹窗不超宽、有返回
func test_160_sort_and_char_weapons_popup() -> void:
	var iid = m.create_custom_item(_plain_item().my_id, "sorttest")
	var ui = yield(_open_ui(CH), "completed")
	ui.set_kind("item")
	var orders = []
	for loc in ["en", "zh"]:
		TranslationServer.set_locale(loc)
		ui._refresh_char_list()
		var ids = []
		for b in ui._char_grid.get_children():
			ids.push_back(b.get_meta("id"))
		orders.push_back(ids)
	TranslationServer.set_locale("en")
	_eq(orders[0][0], iid, "custom item first")
	_check(orders[0] == orders[1], "order does not depend on the language")
	var ok = true
	for i in range(2, orders[0].size()):
		var a = m.find_target("item", orders[0][i - 1])
		var b = m.find_target("item", orders[0][i])
		ok = ok and (a.tier < b.tier or (a.tier == b.tier and ui._en_name(a) <= ui._en_name(b)))
	_check(ok, "tier, then English name")
	# 角色列表：原版顺序
	ui.set_kind("character")
	var cids = []
	for b in ui._char_grid.get_children():
		cids.push_back(b.get_meta("id"))
	var natives = []
	for c in isvc.characters:
		if not m.is_custom(c.my_id):
			natives.push_back(c.my_id)
	_eq(cids, natives, "characters in vanilla order")
	# 从角色导入：不超宽，右上角返回
	ui._on_tab_pressed("gear")
	ui._open_char_weapons()
	yield(_frames(3), "completed")
	var md = ui._modals[-1]
	var panel = md.get_child(1).get_child(0)
	_check(panel.rect_size.x <= 1240 + 1, "popup keeps its width (%d)" % panel.rect_size.x)
	var back = md.head.get_child(md.head.get_child_count() - 1)
	back.emit_signal("pressed")
	_check(ui._modals.empty(), "back closes the popup")
	ui.queue_free()
	yield(tree, "idle_frame")


# 详细信息弹窗（效果页 / 蓝图的获得效果节点）；ID 失去焦点即保存；从角色导入的头像不随行高变大
func test_161_effect_details_and_popup_buttons() -> void:
	var burn = null
	for entry in m.library():
		if "burning_data" in m.Catalog.sub_fields(entry.effect):
			burn = entry
			break
	var p = m.new_profile()
	p.effects = [{"from": burn.from, "i": burn.i}]
	m.profiles[CH] = p
	var ui = yield(_open_ui(CH), "completed")
	ui._on_tab_pressed("effects")
	ui._on_effect_edit(0)
	yield(tree, "idle_frame")
	ui._on_effect_details(0)
	_eq(ui._modals.size(), 1, "details popup opened")
	var d = ui._modals[-1].get_meta("detail")
	d._on_value(55, "sub", "burning_data", "damage", TYPE_INT)
	d._on_scaling_add("burning_data")
	_eq(m.profiles[CH].effects[0].sub.burning_data.damage, 55, "detail written to the spec")
	_eq(m.make_effect(m.profiles[CH].effects[0]).burning_data.damage, 55, "effect uses it")
	_check(m.profiles[CH].effects[0].sub.burning_data.scaling_stats.size() >= 2, "scaling row added")
	ui._modals[-1].close()
	# 蓝图：获得效果节点
	var GE = load(GraphEffectScript)
	var g = GE.new_graph()
	var t = GE.add_node(g, "wave_start", Vector2.ZERO)
	var gn = GE.add_node(g, "grant", Vector2.ZERO, {"ref": {"from": burn.from, "i": burn.i}})
	GE.add_link(g, t, gn)
	m.profiles[CH].graph = g
	ui._on_tab_pressed("blueprint")
	yield(tree, "idle_frame")
	ui.blueprint._on_ref_details(gn)
	_eq(ui._modals.size(), 1, "blueprint details popup opened")
	var bd = ui._modals[-1].get_meta("detail")
	bd._on_value(66, "sub", "burning_data", "damage", TYPE_INT)
	bd._on_value(25.0, "set", "", "chance", TYPE_REAL) if "chance" in burn.effect else null
	var ref = GE.nodes_by_id(m.profiles[CH].graph)[gn].params.ref
	_eq(m.make_effect(ref).burning_data.damage, 66, "blueprint grant uses the detail")
	ui._modals[-1].close()
	# 选择获得的效果：12 类筛选、当前效果在最前、回车选第一条（当前效果只关闭，不丢失详细信息）
	var bp = ui.blueprint
	bp._open_effect_picker(gn)
	yield(tree, "idle_frame")
	_eq(bp._picker_chips.size(), m.Catalog.CATEGORIES.size(), "picker has the library categories")
	var first_btn = bp._picker_list.get_child(0).get_child(0)
	_eq(first_btn.text, ui.tr("BE_PICK_CURRENT"), "current effect listed first")
	var all_n = bp._picker_list.get_child_count()
	bp._on_picker_cat("economy")
	_check(bp._picker_list.get_child_count() > 0 and bp._picker_list.get_child_count() < all_n, "category narrows the list")
	bp._on_picker_enter("")
	ref = GE.nodes_by_id(m.profiles[CH].graph)[gn].params.ref
	_check(str(ref.get("from")) != str(burn.from) or int(ref.get("i")) != int(burn.i), "enter picks the first economy effect")
	bp._open_effect_picker(gn)
	yield(tree, "idle_frame")
	_eq(bp._picker_cat, "economy", "category remembered")
	bp._on_picker_enter("")
	_eq(JSON.print(GE.nodes_by_id(m.profiles[CH].graph)[gn].params.ref), JSON.print(ref), "enter on the current effect keeps it")
	_check(bp._picker == null, "picker closed")
	# 显示键名：选择窗口与详细信息里都显示键名（字段名需要更详细键名）
	m.debug = true
	m.debug_detail = true
	bp._picker_cat = "all"
	bp._picker_filter = "burn"
	bp._open_effect_picker(gn)
	yield(tree, "idle_frame")
	var texts = []
	for n in _all_nodes(bp._picker_list):
		if n is Label or n is RichTextLabel:
			texts.push_back(n.text)
	_check(PoolStringArray(texts).join("|").find("burn") >= 0, "picker shows key names")
	bp.close_picker()
	bp._picker_filter = ""
	GE.nodes_by_id(m.profiles[CH].graph)[gn].params.ref = {"from": burn.from, "i": burn.i}
	bp._on_ref_details(gn)
	texts = []
	for n in _all_nodes(ui._modals[-1]):
		if n is Label or n is RichTextLabel:
			texts.push_back(n.text)
	var joined = PoolStringArray(texts).join("|")
	_check(joined.find("burning_data") >= 0 and joined.find("|damage|") >= 0, "details show key names")
	ui._modals[-1].close()
	m.debug = false
	m.debug_detail = false
	# 从角色导入：头像按钮不拉伸
	ui._on_tab_pressed("gear")
	ui._open_char_weapons()
	yield(_frames(3), "completed")
	var ok = true
	for n in _all_nodes(ui._modals[-1]):
		if n is Button and n.icon != null:
			ok = ok and n.size_flags_vertical == 0
	_check(ok, "character buttons do not stretch with tall rows")
	ui._modals[-1].close()
	ui.queue_free()
	yield(tree, "idle_frame")
	m.delete_custom("character_focus_saved")


func _all_nodes(n: Node) -> Array:
	var out = []
	for c in n.get_children():
		out.push_back(c)
		out += _all_nodes(c)
	return out


# 数值框里输入了但没按回车：切换编辑行、武器等级、页面、关闭弹窗时都不丢
func test_162_typed_values_kept_without_enter() -> void:
	var fam = _family_from(0, 0)
	var ui = yield(_open_ui(CH), "completed")
	ui.set_kind("weapon")
	ui._select(fam[0].my_id)
	ui._on_tab_pressed("stats")
	yield(tree, "idle_frame")
	var sb = _spin_for(ui, "damage")
	_check(sb != null, "damage box found")
	sb.get_line_edit().grab_focus()
	sb.get_line_edit().text = "77"
	ui._select(fam[1].my_id)
	_eq(m.weapon_profiles.get(fam[0].my_id, {}).get("wstats", {}).get("damage"), 77, "typed damage kept when switching tier")
	# 效果页：数值字段输入后点开另一条
	ui.set_kind("character")
	var p = m.new_profile()
	p.effects = m.effect_specs(CH, p).duplicate()
	m.profiles[CH] = p
	ui._select(CH)
	ui._on_tab_pressed("effects")
	ui._on_effect_edit(0)
	yield(tree, "idle_frame")
	var vb = null
	for n in _all_nodes(ui._effect_list):
		if n is SpinBox:
			vb = n
			break
	_check(vb != null, "effect value box found")
	if vb != null:
		vb.get_line_edit().grab_focus()
		vb.get_line_edit().text = "123"
		ui._on_effect_edit(1)
		_eq(int(m.profiles[CH].effects[0].get("set", {}).get("value", -1)), 123, "typed effect value kept when opening another row")
		# 失去焦点
		ui._on_effect_edit(0)
		yield(tree, "idle_frame")
		for n in _all_nodes(ui._effect_list):
			if n is SpinBox:
				vb = n
				break
		vb.get_line_edit().text = "45"
		vb.get_line_edit().emit_signal("focus_exited")
		_eq(int(m.profiles[CH].effects[0].set.value), 45, "committed on focus loss")
	ui.queue_free()
	yield(tree, "idle_frame")


func _spin_for(ui, key: String):
	var lbl = ui._name_labels.get(key)
	if lbl == null:
		return null
	var n = lbl
	while n != null and not n.get_parent() is GridContainer:
		n = n.get_parent()
	if n == null:
		return null
	var grid = n.get_parent()
	var idx = n.get_index() + 1
	return grid.get_child(idx) if idx < grid.get_child_count() and grid.get_child(idx) is SpinBox else null


# 反馈 2：道具也有介绍、蓝图新节点的参数控件、隐藏蓝图描述、图标悬停提示
func test_163_feedback2_ui() -> void:
	var iid = m.create_custom_item(_plain_item().my_id, "fb2")
	var ui = yield(_open_ui(CH), "completed")
	ui.set_kind("item")
	ui._select(iid)
	ui._on_tab_pressed("overview")
	yield(tree, "idle_frame")
	var te = null
	for nd in _all_nodes(ui._page):
		if nd is TextEdit:
			te = nd
	_check(te != null, "item description box")
	if te != null:
		te.text = "hand written"
		ui._on_desc_changed(te)
		m.apply_all()
		_check(m.effect_text(m.find_target("item", iid).effects[0], false).find("hand written") >= 0, "item description applied")
	ui._on_tab_pressed("blueprint")
	yield(tree, "idle_frame")
	var bp = ui.blueprint
	for k in ["spawn", "gain_item", "lose_item", "shop_add", "shop_remove", "charm", "break", "steps"]:
		bp.add_node_kind(k)
	yield(tree, "idle_frame")
	var g = m.item_profiles[iid].graph
	_eq(g.nodes.size(), 8, "new nodes added")
	var hide = null
	for nd in _all_nodes(ui._page):
		if nd is CheckBox and nd.text == tr("BE_GRAPH_HIDE_TEXT"):
			hide = nd
	_check(hide != null, "hide text checkbox")
	if hide != null:
		hide.pressed = true
		_check(g.get("hide_text", false), "hide text saved in the graph")
		hide.pressed = false
		_check(not g.has("hide_text"), "hide text cleared")
	var rb = ui._res_button(m.find_target("item", iid))
	ui._page.add_child(rb)
	rb.emit_signal("mouse_entered")
	_check(ui._item_popup != null and ui._item_popup.visible, "hover shows the item popup")
	rb.emit_signal("mouse_exited")
	_check(not ui._item_popup.visible, "leaving hides it")
	ui.queue_free()
	yield(tree, "idle_frame")
	m.delete_custom_item(iid)


func test_164_weapon_set_manager() -> void:
	var ui = yield(_open_ui(CH), "completed")
	ui.set_kind("weapon")
	ui._select("weapon_knife_1")
	ui._on_tab_pressed("overview")
	ui.open_set_manager()
	var sm = ui._modals[-1]
	ui._on_set_select("set_blade")
	var blade = m.find_set("set_blade")
	var orig = blade.set_bonuses[0][0].value
	_eq(m.set_specs("set_blade").size(), blade.set_bonuses.size(), "specs per level")
	ui._on_set_effect_edit("0:0")
	ui._on_set_field(orig + 7, 0, 0, "value")
	_eq(blade.set_bonuses[0][0].value, orig + 7, "vanilla set effect edited")
	_check(m.is_set_modified("set_blade"), "marked modified")
	ui._on_set_copy_prev(1)
	_eq(JSON.print(m.weapon_sets.set_blade.bonuses[1]), JSON.print(m.weapon_sets.set_blade.bonuses[0]), "copy previous level")
	ui._on_set_reset()
	_eq(blade.set_bonuses[0][0].value, orig, "reset restores vanilla")
	_check(not m.weapon_sets.has("set_blade"), "reset drops the profile")
	ui._on_set_new()
	var cid = ui._set_sel
	_check(cid.begins_with("set_custom_") and m.find_set(cid) != null, "custom set registered")
	_eq(m.find_set(cid).set_bonuses.size(), blade.set_bonuses.size(), "custom set copies the base levels")
	ui._on_set_rename("set_be_test")
	_check(m.find_set("set_be_test") != null and m.find_set(cid) == null, "renamed")
	ui._on_set_name("BE Test Set")
	_eq(m.find_set("set_be_test").name, "BE Test Set", "name applied")
	_eq(ui._set_chips["set_be_test"].text, "BE Test Set", "left list shows the new name right away")
	ui._open_set_library(0)
	var lm = ui._modals[-1]
	var n0 = m.weapon_sets.set_be_test.bonuses[0].size()
	_check(lm.get_meta("list").get_child_count() > 0, "library listed")
	lm.get_meta("list").get_child(0).get_child(0).emit_signal("pressed")
	_eq(m.weapon_sets.set_be_test.bonuses[0].size(), n0 + 1, "library adds to the level")
	_eq(m.find_set("set_be_test").set_bonuses[0].size(), n0 + 1, "added effect applied")
	ui._on_set_pressed("set_be_test")
	m.apply_all()
	var has = false
	for s in m.find_target("weapon", "weapon_knife_1").sets:
		has = has or s.my_id == "set_be_test"
	_check(has, "weapon uses the custom set")
	m.save_profiles()
	m.load_profiles()
	m.apply_all()
	_eq(m.weapon_sets.set_be_test.name, "BE Test Set", "custom set saved")
	ui._set_sel = "set_be_test"
	ui._on_set_delete()
	_check(m.find_set("set_be_test") == null, "deleted")
	_check(not "set_be_test" in m.weapon_families[m.find_target("weapon", "weapon_knife_1").weapon_id].sets, "references removed")
	ui._on_set_select("set_gun")
	ui._on_set_field(99, 0, 0, "value")
	ui._on_set_reset_all()
	_check(m.weapon_sets.empty() and not m.is_set_modified("set_gun"), "reset all")
	sm.close()
	m.reset_kind("weapon", ["edits"])
	m.apply_all()
	ui.queue_free()
	yield(tree, "idle_frame")


func test_165_group_ui_and_new_nodes() -> void:
	var ui = yield(_open_ui(CH), "completed")
	ui._on_tab_pressed("overview")
	ui.open_group_manager()
	var gm = ui._modals[-1]
	var le = LineEdit.new()
	le.text = "My Group"
	ui._on_group_new(le, gm)
	var gid = m.groups.keys()[0]
	_eq(m.group_name(gid), "My Group", "group created")
	_check(m.group_has(m.groups[gid], "character", CH), "current object added")
	_eq(gm.get_meta("list").get_child_count(), 1, "manager lists the group")
	ui._on_group_rename("Renamed", gid)
	gm.close()
	yield(tree, "idle_frame")
	ui._on_group_toggle(gid)
	_check(m.groups[gid].members.empty(), "chip toggles membership")
	ui._on_tab_pressed("blueprint")
	yield(tree, "idle_frame")
	for k in ["own_tag", "own_set", "own_item", "shop_force", "group_unlock", "group_lock"]:
		ui.blueprint.add_node_kind(k)
	yield(tree, "idle_frame")
	_eq(m.profiles[CH].graph.nodes.size(), 6, "new nodes added")
	m.delete_group(gid)
	ui.queue_free()
	yield(tree, "idle_frame")
	m.reset_profile(CH)


# 改名后自定义道具保留效果、自定义武器保留档案里的属性 / 效果；标签在管理弹窗里新增
func test_166_rename_keeps_custom_and_tag_manager() -> void:
	var iid = m.create_custom_item(_plain_item().my_id, "rn")
	m.item_profiles[iid].effects = [{"set": {"key": "stat_armor", "value": 3, "text_key": m.stat_text_key("stat_armor")}}]
	var base = m.family_members("weapon_knife")
	var wid = m.create_custom_weapon(base[0].weapon_id)
	m.weapon_profiles[wid].wstats = {"damage": 77}
	m.apply_all()
	var ui = yield(_open_ui(CH), "completed")
	ui.set_kind("item")
	ui._select(iid)
	ui._on_tab_pressed("overview")
	ui._on_name_changed("Renamed Item")
	var it = m.find_target("item", iid)
	_eq(it.name, "Renamed Item", "item renamed")
	_eq(it.effects.size(), 1, "item keeps its effects after rename")
	ui.set_kind("weapon")
	ui._select(wid)
	ui._on_tab_pressed("overview")
	ui._on_name_changed("Renamed Weapon")
	var w = m.find_target("weapon", wid)
	_eq(tr(w.name), "Renamed Weapon", "weapon renamed")
	_eq(int(w.stats.damage), 77, "weapon keeps its edited stats after rename")
	ui.set_kind("character")
	ui._select(CH)
	ui._on_tab_pressed("overview")
	ui.open_tag_manager()
	var tm = ui._modals[-1]
	var les = []
	for nd in _all_nodes(tm.body):
		if nd is LineEdit:
			les.push_back(nd)
	les[0].text = "be_mgr_tag"
	les[1].text = "Mgr"
	ui._on_tag_new_pressed(les[0], les[1], tm)
	_check(m.custom_tags.has("be_mgr_tag") and "be_mgr_tag" in ui._p().wanted_tags, "tag added from the manager")
	_eq(les[0].text, "", "inputs cleared")
	tm.close()
	m.delete_custom_tag("be_mgr_tag")
	ui.queue_free()
	yield(tree, "idle_frame")
	m.delete_custom_item(iid)
	m.delete_custom_weapon(m.find_target("weapon", wid).weapon_id)
	m.reset_profile(CH)


# 导入不完全 / mod 未启用：档案提及未知的道具、武器、效果、标签、类别、分组、节点、图标时
# 不生效、不篡改、不报错；补上相应内容后正常生效
const LATE_ITEM = "item_be_late"
const LATE_TAG = "tag_be_late"
const LATE_SET = "set_be_late"


func _unknown_profile() -> Dictionary:
	var p = m.new_profile()
	p.effects = [{"from": LATE_ITEM, "i": 0}, {"from": "character_be_missing", "i": 3}, {"set": {"key": "stat_armor", "value": 2, "text_key": m.stat_text_key("stat_armor")}}]
	p.weapons = ["weapon_be_missing_1", "weapon_knife_1"]
	p.start_items = [{"id": LATE_ITEM, "n": 2, "cursed": false}, {"id": "weapon_be_missing_1", "n": 1, "cursed": false}]
	p.ban_items = [LATE_ITEM]
	p.ban_weapons = ["weapon_be_missing"]
	p.fuse = ["character_be_missing"]
	p.wanted_tags = [LATE_TAG, "stat_armor"]
	p.graph = {"next": 20, "links": [[1, 2], [2, 3], [1, 4], [4, 3], [1, 5], [1, 6], [1, 7], [1, 8], [1, 9], [1, 10], [1, 11], [1, 12], [1, 13], [13, 3], [1, 14], [14, 3], [15, 3]], "nodes": [
		{"id": 1, "kind": "wave_start", "params": {}, "pos": [0, 0]},
		{"id": 2, "kind": "be_future_cond", "params": {"x": 1}, "pos": [300, 0]},
		{"id": 3, "kind": "temp_stat", "params": {"stat": "stat_be_missing", "value": 5}, "pos": [600, 0]},
		{"id": 4, "kind": "own_item", "params": {"id": LATE_ITEM, "cmp": "at_least", "n": 1}, "pos": [300, 100]},
		{"id": 5, "kind": "be_future_effect", "params": {}, "pos": [600, 100]},
		{"id": 6, "kind": "gain_item", "params": {"items": [LATE_ITEM]}, "pos": [600, 200]},
		{"id": 7, "kind": "shop_force", "params": {"items": [LATE_ITEM, "weapon_be_missing_1"]}, "pos": [600, 300]},
		{"id": 8, "kind": "spawn", "params": {"enemy": "be_missing_enemy", "n": 1}, "pos": [600, 400]},
		{"id": 9, "kind": "grant", "params": {"ref": {"from": LATE_ITEM, "i": 0}, "n": 1, "mode": "temp"}, "pos": [600, 500]},
		{"id": 10, "kind": "group_unlock", "params": {"group": "group_be_missing"}, "pos": [600, 600]},
		{"id": 11, "kind": "transform", "params": {"items": [LATE_ITEM]}, "pos": [600, 700]},
		{"id": 12, "kind": "shop_add", "params": {"items": [LATE_ITEM]}, "pos": [600, 800]},
		{"id": 13, "kind": "own_set", "params": {"set": LATE_SET, "cmp": "at_least", "n": 1}, "pos": [300, 200]},
		{"id": 14, "kind": "own_tag", "params": {"tag": LATE_TAG, "cmp": "at_least", "n": 1}, "pos": [300, 300]},
		{"id": 15, "kind": "be_future_trigger", "params": {}, "pos": [0, 300]},
	]}
	return p


func test_167_unknown_references() -> void:
	var cid = isvc.characters[1].my_id
	var c = m.find_character(cid)
	var orig_effects = m.backup_value(c, "effects").size()
	m.profiles[cid] = _unknown_profile()
	var coupon = m.find_target("item", "item_hourglass")
	var orig_replaced = coupon.replaced_by
	_check(orig_replaced != null, "hourglass has a vanilla replaced_by")
	var ip = m.new_profile()
	ip.tags = [LATE_TAG]
	ip.replaced_by = LATE_ITEM
	ip.effects = [{"from": LATE_ITEM, "i": 0}]
	m.item_profiles["item_hourglass"] = ip
	var knife = m.find_target("weapon", "weapon_knife_1")
	var f = m.new_family()
	f.sets = [LATE_SET, "set_precise"]
	m.weapon_families[knife.weapon_id] = f
	m.weapon_sets["set_be_missing"] = m.normalize_set({"bonuses": [[{"from": "set_be_missing#0", "i": 0}]]})
	m.groups["group_be_test"] = {"name": "late", "members": [["item", LATE_ITEM], ["weapon", "weapon_be_missing"]], "locked": true}
	var pd = tree.root.get_node("ProgressData")
	var unlocked = pd.items_unlocked.size()
	var cp = m.new_profile()
	cp.custom = true
	cp.base = "character_be_missing"
	cp.icon = "file:be_missing_icon.png"
	m.profiles["character_broeditor_be_orphan"] = cp
	var cp2 = m.new_profile()
	cp2.custom = true
	cp2.base = isvc.characters[2].my_id
	cp2.icon = "file:be_missing_icon.png"
	m.profiles["character_broeditor_be_noicon"] = cp2
	m.weapon_sets["set_be_orphan"] = {"custom": true, "base": "set_be_missing", "name": "Orphan", "bonuses": null}
	var saved = JSON.print([m.profiles[cid], ip, f, m.groups])
	m.apply_all()
	# 不生效
	_eq(c.effects.size(), 2, "only the known effect (and the blueprint) applies")
	_eq(c.starting_weapons.size(), 1, "unknown starting weapon skipped")
	_check(coupon.replaced_by == orig_replaced, "unknown replaced_by leaves the vanilla value")
	_eq(coupon.effects.size(), 0, "unknown effect skipped on the item")
	_eq(knife.sets.size(), 1, "unknown class skipped")
	_eq(pd.items_unlocked.size(), unlocked, "unknown group members leave the unlock records alone")
	_check(m.find_character("character_broeditor_be_orphan") == null, "custom character with a missing base not registered")
	var noicon = m.find_character("character_broeditor_be_noicon")
	_check(noicon != null and noicon.icon != null, "missing icon file falls back to the base icon")
	_check(m.find_set("set_be_orphan") == null, "custom class with a missing base not registered")
	_eq(m.GraphEffect.paths(m.profiles[cid].graph).size(), 10, "paths through unknown nodes dropped")
	var text = m.GraphEffect.graph_text(m.profiles[cid].graph)
	_check(text.find("be_future") < 0, "unknown nodes not in the text")
	var gctx = {"pos": null, "target": null, "hold": null, "info": {}}
	for n in m.profiles[cid].graph.nodes:
		var t = m.Catalog.node_type(n.kind)
		if t == "effect":
			m.runtime._execute({"st": {}, "g": m.profiles[cid].graph, "granted": [], "src": null, "sp": {}}, n, 0, gctx)
		elif t == "cond" or t == "":
			var ok = m.runtime._pass({"st": {}}, n, 0, gctx)
			_check(not ok or n.kind == "own_tag" or n.kind == "own_set", "unknown references do not pass: " + n.kind)
	var shop = [[coupon, 1], [coupon, 1]]
	m.inject_shop_force(shop, 0, 1)
	_check(shop[0][0] == coupon and shop[1][0] == coupon, "unknown forced ids skipped")
	# 编辑器各页不报错，编辑其他字段不丢掉未知的引用
	var ui = yield(_open_ui(cid), "completed")
	for tab in ["overview", "effects", "stats", "blueprint", "gear", "bans"]:
		ui._on_tab_pressed(tab)
		yield(tree, "idle_frame")
	ui._on_stat_changed(3.0, "stat_armor")
	ui._on_tag_pressed("stat_armor")
	ui.set_kind("item")
	ui._select("item_hourglass")
	for tab in ["overview", "effects", "stats", "blueprint"]:
		ui._on_tab_pressed(tab)
		yield(tree, "idle_frame")
	ui.set_kind("weapon")
	ui._select("weapon_knife_1")
	ui._on_tab_pressed("overview")
	yield(tree, "idle_frame")
	ui.open_group_manager()
	yield(tree, "idle_frame")
	ui._modals[-1].close()
	ui.queue_free()
	yield(tree, "idle_frame")
	var p = m.profiles[cid]
	_check("weapon_be_missing_1" in p.weapons and p.start_items.size() == 2 and LATE_TAG in p.wanted_tags and p.fuse == ["character_be_missing"], "unknown references kept in the profile")
	_eq(p.graph.nodes.size(), 15, "unknown nodes kept")
	_check(JSON.print([ip, f, m.groups]) == JSON.print([saved_part(saved, 1), saved_part(saved, 2), saved_part(saved, 3)]), "item / family / groups untouched")
	# 补上内容（导入自定义道具、标签、类别）后生效
	var data = {"kind": "item", "id": LATE_ITEM, "profile": {"custom": true, "base": "item_coupon", "effects": [{"set": {"key": "stat_armor", "value": 1, "text_key": m.stat_text_key("stat_armor")}}]}}
	_eq(m.load_custom_data(data), LATE_ITEM, "late item imported")
	m.custom_tags[LATE_TAG] = "Late"
	m.weapon_sets[LATE_SET] = {"custom": true, "base": "set_precise", "name": "Late", "bonuses": null}
	m.apply_all()
	var late = m.find_target("item", LATE_ITEM)
	_check(late != null, "late item registered")
	_eq(c.effects.size(), 4, "effects from the late item now apply")
	_check(coupon.replaced_by == late, "replaced_by resolves")
	_eq(knife.sets.size(), 2, "late class now used")
	_check(not pd.items_unlocked.has(Keys.generate_hash(LATE_ITEM)), "locked group now locks the late item")
	# 清理
	m.groups.clear()
	m.weapon_sets.clear()
	m.custom_tags.erase(LATE_TAG)
	m.delete_custom_item(LATE_ITEM)
	m.profiles.erase(cid)
	m.profiles.erase("character_broeditor_be_orphan")
	m.delete_custom("character_broeditor_be_noicon")
	m.item_profiles.erase("item_hourglass")
	m.weapon_families.erase(knife.weapon_id)
	m.reset_kind("weapon", ["edits"])
	m.apply_all()


func saved_part(saved: String, i: int):
	return JSON.parse(saved).result[i]


# 武器概览页"初始武器"：选择使用者写入角色档案，按角色的最低武器等级取等级
func test_168_weapon_users() -> void:
	var knight = m.find_character("character_knight")
	# 骑士和本角色都不用的武器家族（有 T1）
	var knife = null
	for w in isvc.weapons:
		if w.tier == 0 and not m._in_family(m.char_weapon_ids("character_knight") + m.char_weapon_ids(CH), w.weapon_id) and m.family_members(w.weapon_id).size() == 4:
			knife = w
			break
	var wid = knife.weapon_id
	var before = m.weapon_users(wid)
	var lo = 0
	for e in knight.effects:
		if e.key == "min_weapon_tier":
			lo = int(e.value)
	m.set_weapon_users(wid, before + ["character_knight", CH])
	var kw = null
	for id in m.profiles.character_knight.weapons:
		var w = m.find_target("weapon", id)
		if w.weapon_id == wid:
			kw = w
	_check(kw != null and kw.tier == lo, "knight gets the knife at its minimum tier")
	_check(knife.my_id in m.char_weapon_ids(CH), "plain character gets tier 1")
	_check("character_knight" in m.weapon_users(wid), "listed as a user")
	var ui = yield(_open_ui(CH), "completed")
	ui.set_kind("weapon")
	ui._select(knife.my_id)
	ui._on_tab_pressed("overview")
	yield(tree, "idle_frame")
	ui._open_picker("weapon_chars")
	_check("character_knight" in ui._picker.sel, "picker preselects the users")
	ui._picker.sel.erase("character_knight")
	ui._picker.confirm()
	_check(not "character_knight" in m.weapon_users(wid), "removed from the knight")
	_check(not m.weapon_profiles.has(knife.my_id), "no weapon profile created")
	ui._open_weapon_users_copy()
	var cm = ui._modals[-1]
	_check(cm.get_meta("grid").get_child_count() > 0, "copy list shows other weapons")
	ui._on_copy_search("zzzz_no_match", cm)
	_eq(_shown_rows(cm), 0, "search hides every weapon")
	ui._on_copy_search("", cm)
	var all_rows = _shown_rows(cm)
	ui._on_copy_filter(cm, "type", 1)
	var ranged = _shown_rows(cm)
	_check(ranged > 0 and ranged < all_rows, "type filter")
	cm.close()
	ui.set_kind("character")
	ui._select(CH)
	ui._open_char_weapons()
	var chm = ui._modals[-1]
	var n_chars = _shown_rows(chm)
	ui._on_copy_filter(chm, "src", "dlc1")
	_check(_shown_rows(chm) < n_chars, "source filter on the character list")
	ui._on_copy_search(tr(isvc.characters[2].name).to_lower(), chm)
	ui._on_copy_filter(chm, "src", "all")
	_check(_shown_rows(chm) >= 1 and _shown_rows(chm) < n_chars, "search on the character list")
	chm.close()
	ui.set_kind("weapon")
	ui._select(knife.my_id)
	# 国王：原本只有 T2 以上的初始武器 -> 直接选择也至少 T2
	m.set_weapon_users(wid, m.weapon_users(wid) + ["character_king"])
	_check(m.char_weapon_tier("character_king", wid) >= 1, "king gets at least tier 2 when picked")
	m.set_weapon_users(wid, [])
	# 套用已有武器：沿用各角色在原武器上的等级
	var king_w = m.find_target("weapon", m.char_weapon_ids("character_king")[0])
	ui._on_weapon_users_copied(king_w.weapon_id, m.weapon_users(king_w.weapon_id), ui.Modal.open(ui, "", Color.white, Vector2(10, 10)))
	_eq(m.char_weapon_tier("character_king", wid), king_w.tier, "copy keeps the king's tier")
	for cid in m.weapon_users(wid):
		var t = m.char_weapon_tier(cid, king_w.weapon_id)
		_eq(m.char_weapon_tier(cid, wid), t, "copied tier for " + cid)
	ui.queue_free()
	yield(tree, "idle_frame")
	for cid in m.profiles.keys():
		if not m.profiles[cid].custom:
			m.profiles.erase(cid)
	m.apply_all()



func _shown_rows(m) -> int:
	var n = 0
	for row in m.get_meta("rows"):
		if row[1][0].visible:
			n += 1
	return n


# 工坊（第四栏）：列表、查看、下载并启用、管理（停用 / 切换来源 / 覆盖自修改版）、上传只列自修改、我的上传（修改 / 删除）、卸载（网络用 test_cloud 模拟）
func test_195_share_tab() -> void:
	var iid = m.create_custom_item(_plain_item().my_id, "cloud")
	m.apply_all()
	var it = isvc.items[3].my_id
	var ui = yield(_open_ui(CH), "completed")
	ui.test_clipboard = ""
	var pack = {"id": "abcdefghij", "title": "T Pack", "author": "me", "kinds": "item", "contents": "X", "n": 1, "thumb": 0, "created": 0, "downloads": 3, "desc": "pack intro"}
	var code = m.ALL_PREFIX + m.pack({"items": {it: {"price": 7}}})
	ui.test_cloud = {
		"GET /packs?kind=&q=&sort=new&offset=0": [200, JSON.print({"packs": [pack], "more": false})],
		"GET /packs/abcdefghij?peek": [200, code],
		"GET /packs/abcdefghij": [200, code],
		"POST /packs": [200, JSON.print({"id": "newpack222", "token": "tok"})],
		"DELETE /packs/newpack222": [200, "{}"],
	}
	ui.set_kind("share")
	var c = ui.share_view
	_check(c.visible and not ui._left_card.visible, "share tab replaces the editor")
	_check(_tree_has_text(c, "T Pack"), "list shows the pack")
	var vm = c.open_view(pack)
	_check(_tree_has_text(vm, "abcdefghij"), "view shows the id")
	var vsc = _find_scroll(vm)
	_check(vsc != null and _tree_has_text(vsc, "pack intro"), "long description scrolls with the contents")
	_check(_tree_has_text(vm, tr(m.find_target("item", it).name)), "view lists the pack contents")
	c._on_copy_id("abcdefghij")
	_eq(ui.test_clipboard, "abcdefghij", "id copied")
	vm.close()
	c.download(pack)
	_check(m.packs.has("abcdefghij") and m.item_profiles[it].price == 7, "downloaded pack enabled")
	c.open_manage("abcdefghij")
	_eq(c._unit, ["item", it], "manage selects the pack entry")
	c._on_left_kind("character")
	_check(c._left.kind == "character" and c._unit.empty(), "kind chip switches the left list")
	c._on_left_kind("item")
	_eq(c._left.kind, "item", "switch back to items")
	_eq(c._unit, ["item", it], "first entry of the kind selected")
	_eq(c._left_grid.get_child_count(), 1, "left grid lists the pack entry")
	c._on_left_hover(c._left_grid.get_child(0), ["item", it])
	_check(ui._item_popup != null and ui._item_popup.visible, "hover shows the vanilla item popup")
	ui._hide_preview()
	c.set_kind_enabled(false)
	_check(not m.item_profiles.has(it), "disable the current kind")
	c.set_kind_enabled(true)
	_eq(m.item_profiles[it].price, 7, "enable the current kind")
	c._on_unit_toggled(false)
	_check(not m.item_profiles.has(it), "disabled entry falls back to vanilla")
	c.use_source("abcdefghij")
	_eq(m.item_profiles[it].price, 7, "version switched back to the pack")
	c.set_page("upload")
	_eq(c._left_units, [["item", iid]], "upload lists own edits only")
	c._on_left_pressed(["item", iid])
	_check(c._sel_list.get_child_count() > 0, "right side previews the upload contents")
	c._left.kind = "character"
	c.pick("none")
	_eq(c._sel, [["item", iid]], "clear only affects the current kind")
	c._left.kind = "item"
	_eq(c.upload_body(), "BE_CLOUD_NEED_TITLE", "title required")
	c._on_title("My Pack")
	var body = c.upload_body()
	_check(body is Dictionary and body.kinds == ["item"] and body.n == 1 and body.has("thumb"), "upload body with default thumbnail")
	_check(body is Dictionary and m.unpack(body.code.substr(m.ALL_PREFIX.length())).items.keys() == [iid], "code has only own edits")
	# 导入的贴图：有贴图时显示"附带贴图"开关；关闭后分享码里没有贴图字段和图片
	_check(not c._sprites_cb.visible, "no sprite option without sprites")
	var src = Image.new()
	src.create(20, 20, false, Image.FORMAT_RGBA8)
	src.fill(Color(1, 0, 1, 1))
	var spath = OS.get_user_data_dir() + "/be_test_cloud_sprite.png"
	src.save_png(spath)
	var sv = m.import_sprite(spath, iid, m.sprite_canvas("item", iid), false)
	m.item_profiles[iid].sprite = sv
	m.capture()
	c._refresh_deps()
	_check(c._sprites_cb.visible and c._sprites_cb.pressed and c._sprites_cb.text.find("1") >= 0, "sprite option shown: " + c._sprites_cb.text)
	var sb = c.upload_body()
	var sd = m.unpack(sb.code.substr(m.ALL_PREFIX.length()))
	_check(sd.items[iid].get("sprite") == sv and sd.files.has(sv.substr(5)) and not sd.has("icons"), "sprite uploaded by default, as a separate file")
	_check(sv.substr(5) in sb.files, "file list sent with the upload")
	# 贴图单独上传：服务端返回 missing 后逐张 PUT
	var fname = sv.substr(5)
	ui.test_cloud["POST /packs"] = [200, JSON.print({"id": "sprpack333", "token": "tok3", "missing": [fname]})]
	ui.test_cloud["PUT /packs/sprpack333/files/" + fname] = [200, JSON.print({"ok": true})]
	c.upload()
	_eq(c._status.text, tr("BE_CLOUD_UPLOADED").replace("{0}", "My Pack"), "textures uploaded after the pack")
	c._uploads.packs.pop_front()
	ui.test_cloud["POST /packs"] = [200, JSON.print({"id": "newpack222", "token": "tok"})]
	c._sprites_cb.pressed = false
	sd = m.unpack(c.upload_body().code.substr(m.ALL_PREFIX.length()))
	_check(not sd.items[iid].has("sprite") and not fname in sd.get("files", []), "sprite left out when unchecked")
	_check(not c._uploads.sprites, "choice remembered")
	c._sprites_cb.pressed = true
	m.item_profiles[iid].sprite = ""
	m.capture()
	c._refresh_deps()
	c.upload()
	_eq(c._uploads.packs[0].id, "newpack222", "upload recorded")
	c.set_page("mine")
	_check(_tree_has_text(c, "My Pack"), "my uploads listed")
	ui.test_cloud["GET /packs?q=newpack222"] = [200, JSON.print({"packs": [{"id": "newpack222", "title": "My Pack", "desc": "old d", "author": "au"}]})]
	ui.test_cloud["GET /packs/newpack222?peek"] = [200, body.code]
	ui.test_cloud["PUT /packs/newpack222"] = [200, JSON.print({"ok": true})]
	c.open_edit(c._uploads.packs[0])
	_check(c._page == "upload" and c._desc == "old d" and c._author() == "au", "edit loads the server info")
	_eq(c._sel, [["item", iid]], "edit preselects the pack entries")
	var eb = c.upload_body()
	_check(eb is Dictionary and not eb.has("code") and not eb.has("thumb") and eb.desc == "old d", "unchanged contents / image not sent")
	c.pick("none")
	c.set_thumb(null)
	eb = c.upload_body()
	_check(eb is Dictionary and not eb.has("code") and eb.has("thumb"), "nothing picked keeps contents, image reset")
	c._on_title("Renamed")
	c.upload()
	_check(c._page == "mine" and c._edit.empty() and c._uploads.packs[0].title == "Renamed", "edit saved")
	_eq(c._title, "My Pack", "upload draft restored after editing")
	c.delete_pack(c._uploads.packs[0])
	_eq(c._uploads.packs.size(), 0, "deleted from my uploads")
	ui.set_kind("item")
	ui._select(it)
	ui._on_tab_pressed("overview")
	_check(_tree_has_text(ui._page, tr("BE_CLOUD_VERSIONS")), "overview shows the source row")
	ui._on_source_pick("vanilla")
	_check(not m.item_profiles.has(it), "overview switches the source")
	ui._on_source_hover(ui._page, "item", it, "abcdefghij")
	_check(ui._item_popup != null and ui._item_popup.visible, "source hover shows the vanilla popup")
	ui._hide_preview()
	ui._on_source_pick("abcdefghij")
	_eq(m.item_profiles[it].price, 7, "overview switches back to the pack")
	ui._select(iid)
	_check(not _tree_has_text(ui._page, tr("BE_CLOUD_VERSIONS")), "no source row without packs")
	var it2 = isvc.items[4].my_id
	var pack2 = pack.duplicate()
	pack2.updated = 99
	m.set_pack_enabled("abcdefghij", false)
	ui.test_cloud["GET /packs?ids=abcdefghij"] = [200, JSON.print({"packs": [pack2]})]
	# 包里的贴图单独下载：本机没有的才请求
	var dl = "be_test_dl_%d.png" % OS.get_unix_time()
	ui.test_cloud["GET /packs/abcdefghij"] = [200, m.ALL_PREFIX + m.pack({"items": {it: {"price": 9}, it2: {"price": 5}}, "files": [dl]})]
	ui.test_cloud["GET /packs/abcdefghij/files/" + dl] = [200, "PNGDATA0123456789"]
	ui.set_kind("share")
	c._on_tab("installed")
	_check(c.outdated("abcdefghij"), "author's edit detected")
	c.update_pack("abcdefghij")
	_check(not c.outdated("abcdefghij"), "pack updated")
	var fdl = File.new()
	_check(fdl.open(m.ICON_DIR + dl, File.READ) == OK and fdl.get_buffer(fdl.get_len()).get_string_from_utf8() == "PNGDATA0123456789", "pack texture downloaded")
	fdl.close()
	Directory.new().remove(m.ICON_DIR + dl)
	_check(not m.item_profiles.has(it) and m.item_profiles[it2].price == 5, "update keeps disabled entries, enables new ones")
	m.set_pack_enabled("abcdefghij", true)
	_eq(m.item_profiles[it].price, 9, "updated content used")
	c._left.kind = "item"
	c.open_manage("abcdefghij")
	c.select_unit(["item", it])
	var row = c._right.get_child(1)
	_check(row.get_child(row.get_child_count() - 1).text == tr("BE_CLOUD_ADOPT"), "source row offers copying to own edits")
	c._on_adopt_ask()
	_check(m.unit_source("item", it) == "self" and m.own.items[it].price == 9, "pack version copied to own edits")
	c.uninstall("abcdefghij")
	_check(not m.packs.has("abcdefghij") and m.item_profiles[it].price == 9 and not m.item_profiles.has(it2), "uninstalled, copied version kept")
	ui.set_kind("item")
	_check(ui._left_card.visible and not c.visible, "back to the editor")
	ui.queue_free()


# 变量节点：名称输入框写入参数、"..."列出全部蓝图里用过的名称；效果节点也有输出口；拖动刷新顺序
func test_169_variable_nodes_ui() -> void:
	var ui = yield(_open_ui(CH), "completed")
	ui._on_tab_pressed("blueprint")
	yield(tree, "idle_frame")
	var bp = ui.blueprint
	bp.add_node_kind("var_set")
	bp.add_node_kind("var_cmp")
	yield(tree, "idle_frame")
	var g = m.profiles[CH].graph
	_eq(g.nodes.size(), 2, "variable nodes added")
	var gn = bp.ge.get_node("n" + str(g.nodes[0].id))
	_check(gn.is_slot_enabled_right(0), "effect node has an output port")
	var le = null
	for nd in _all_nodes(gn):
		if nd is LineEdit and nd.placeholder_text == tr("BE_P_VAR"):
			le = nd
	_check(le != null and le.text == "x", "name box shows the default")
	if le != null:
		le.text = " hits "
		le.emit_signal("text_changed", le.text)
		_eq(g.nodes[0].params["var"], "hits", "typed name saved (trimmed)")
	_check("hits" in bp._known_vars() and "x" in bp._known_vars(), "known names: %s" % [bp._known_vars()])
	bp._on_var_picked("hits", int(g.nodes[1].id), "var")
	_eq(g.nodes[1].params["var"], "hits", "picked name saved")
	bp._on_dragged(Vector2.ZERO, Vector2(5, 7), int(g.nodes[0].id))
	_eq(g.nodes[0].pos, [5.0, 7.0], "drag saves the position")
	ui.queue_free()
	yield(tree, "idle_frame")
	m.reset_profile(CH)


# 爆炸 / 造成伤害 / 点燃的详细信息弹窗；"显示蓝图详细说明"开关（默认开，保存）
func test_198_node_details_and_notes_setting() -> void:
	var ui = yield(_open_ui(CH), "completed")
	ui._on_tab_pressed("blueprint")
	yield(tree, "idle_frame")
	var bp = ui.blueprint
	for k in ["explode", "damage", "ignite", "heal_hp"]:
		bp.add_node_kind(k)
	yield(tree, "idle_frame")
	var g = m.profiles[CH].graph
	var det_text = tr("BE_EFFECT_DETAILS")
	for i in 4:
		var has_btn = false
		for nd in _all_nodes(bp.ge.get_node("n" + str(g.nodes[i].id))):
			if nd is Button and nd.text == det_text:
				has_btn = true
		_eq(has_btn, i < 3, "details button on " + g.nodes[i].kind)
	var n = g.nodes[0]
	bp._on_node_details(int(n.id))
	yield(tree, "idle_frame")
	var md = ui._modals[-1]
	var d = md.get_meta("detail")
	var spins = 0
	for nd in _all_nodes(md):
		if nd is SpinBox:
			spins += 1
	_eq(spins, m.Catalog.NODE_DETAILS.explode.size(), "one field per detail")
	d._on_value(2.5, "param", "", "scale", TYPE_REAL)
	d._on_value(12.0, "param", "", "damage", TYPE_INT)
	_eq(n.params.scale, 2.5, "real field stored on the node")
	_check(typeof(n.params.damage) == TYPE_INT and n.params.damage == 12, "int field stored on the node")
	d._on_scaling_add("")
	_eq(n.params.scaling_stats.size(), 1, "extra scaling stored on the node")
	d._on_scaling_stat("stat_luck", "", 0)
	_check(d._preview.bbcode_text.find(" + 12") >= 0, "preview follows the edit: " + d._preview.bbcode_text)
	_check(not n.params.has("sub") and not n.params.has("set"), "no effect spec fields on the node")
	md.close()
	yield(tree, "idle_frame")
	var round_trip = m.import_graph(m.export_graph(g))
	_eq(round_trip.nodes[0].params.scale, 2.5, "details survive the share code")
	# 说明文本开关
	_check(m.blueprint_notes, "notes on by default")
	var note = tr("BE_NN_EXPLODE")
	ui.open_settings()
	yield(tree, "idle_frame")
	var settings = ui._modals[-1]
	var found_switch = false
	var found_desc = false
	for nd in _all_nodes(settings):
		if nd is Button and nd.text == tr("BE_BLUEPRINT_NOTES"):
			found_switch = true
		if nd is Label and nd.text.find("BE_BLUEPRINT_NOTES") >= 0:
			found_desc = true
	_check(found_switch, "switch in settings")
	_check(not found_desc, "no description row")
	settings.close()
	yield(tree, "idle_frame")
	bp = ui.blueprint
	_check(_node_note_count(bp, n, note) == 1, "note shown when on")
	ui._on_blueprint_notes_toggled(false)
	yield(tree, "idle_frame")
	bp = ui.blueprint
	_check(_node_note_count(bp, n, note) == 0, "note hidden when off")
	m.save_profiles()
	m.blueprint_notes = true
	m.load_profiles()
	_check(not m.blueprint_notes, "setting saved")
	m.blueprint_notes = true
	m.save_profiles()
	ui.queue_free()
	yield(tree, "idle_frame")
	m.reset_profile(CH)


func _node_note_count(bp, n: Dictionary, note: String) -> int:
	var c = 0
	for nd in _all_nodes(bp.ge.get_node("n" + str(n.id))):
		if nd is Label and nd.text == note:
			c += 1
		elif nd is RichTextLabel and nd.text == note:
			c += 1
	return c


# 反馈 1：锁定开关 / 说明 / 解锁条件、诅咒与进化开关、效果的异变选项、蓝图开关与"解锁对象"参数
func test_199_lock_and_evolve_ui() -> void:
	var it = _plain_item()
	var ui = yield(_open_ui(CH), "completed")
	ui.set_kind("item")
	ui._select(it.my_id)
	yield(tree, "idle_frame")
	ui._on_lock_toggled(true)
	_check(m.item_profiles[it.my_id].lock and not m.is_unlocked("item", it.my_id), "lock switch locks")
	_check(ui._lock_switch.pressed and ui._head_info.text.find(tr("BE_OBJ_LOCKED_TAG")) >= 0, "header shows locked")
	ui._on_lock_note("note")
	ui._on_unlock_changed("stat", "type")
	ui._on_unlock_changed("stat_armor", "stat")
	ui._on_unlock_changed(12.0, "n")
	yield(tree, "idle_frame")
	_eq(m.item_profiles[it.my_id].unlock, {"type": "stat", "stat": "stat_armor", "n": 12}, "unlock condition edited")
	_check(m.lock_text("item", it.my_id).find("12") >= 0, "condition text")
	ui._on_unlock_changed("", "type")
	_eq(m.item_profiles[it.my_id].unlock, {}, "condition cleared")
	ui._on_evolve_flag("no_curse")
	_check(m.item_profiles[it.my_id].no_curse, "no_curse chip")
	ui._on_lock_toggled(false)
	_check(m.is_unlocked("item", it.my_id), "lock switch unlocks")
	# 效果的异变选项
	ui._on_tab_pressed("effects")
	ui._on_effect_edit(0)
	yield(tree, "idle_frame")
	ui._on_spec_flag(2, 0, "mut_copy")
	ui._on_spec_flag(1, 0, "mut_keep")
	var spec = m.item_profiles[it.my_id].effects[0]
	_check(spec.get("mut_copy") == 2 and spec.get("mut_keep") == true, "effect mutation options stored: " + str(spec))
	ui._on_spec_flag(0, 0, "mut_copy")
	_check(not m.item_profiles[it.my_id].effects[0].has("mut_copy"), "default not stored")
	# 蓝图
	ui._on_tab_pressed("blueprint")
	yield(tree, "idle_frame")
	ui.blueprint._on_graph_flag(true, "no_curse")
	ui.blueprint._on_graph_flag(true, "no_copy")
	_check(m.item_profiles[it.my_id].graph.no_curse and m.item_profiles[it.my_id].graph.no_copy, "graph flags")
	ui.blueprint.add_node_kind("gain")
	ui.blueprint.add_node_kind("obj_unlock")
	yield(tree, "idle_frame")
	_check(not ui.lockable_select_items().empty(), "lockable list")
	# 武器：家族档案
	ui.set_kind("weapon")
	yield(tree, "idle_frame")
	ui._on_evolve_flag("no_evolve")
	_check(m.weapon_families[ui._obj_key()].no_evolve and ui._is_modified(ui._id), "weapon family flag marks it modified")
	ui._do_reset()
	_check(not m.weapon_families[ui._obj_key()].no_evolve, "reset clears family flags")
	ui.queue_free()
	yield(tree, "idle_frame")


# 禁用页：道具禁用不区分来源（角色自带的直接算进列表与总数，可在选择器里改）；档案只存差异（ban_items / unban_items），
# 解除时含该道具的禁用组展开成单个道具；"重置"恢复角色自带的（道具与两组属性）；停用档案后还原。character_bans 供 BetterCodex 读取
func test_331_unified_bans_and_reset() -> void:
	var c = null
	for x in isvc.characters:
		if not x.banned_item_groups.empty() and not x.banned_upgrades.empty() and m.vanilla_banned_items(x).size() > 2:
			c = x
			break
	if c == null:
		for x in isvc.characters:
			if not x.banned_item_groups.empty() and m.vanilla_banned_items(x).size() > 2:
				c = x
				break
	_check(c != null, "a vanilla character with banned item groups")
	if c == null:
		return
	var groups0 = c.banned_item_groups.duplicate()
	var items0 = c.banned_items.duplicate()
	var vanilla = []
	for it in m.vanilla_banned_items(c):
		vanilla.push_back(it.my_id)
	var ui = yield(_open_ui(c.my_id), "completed")
	ui._on_tab_pressed("bans")
	yield(tree, "idle_frame")
	var grid = ui._ban_grids.items[0]
	_eq(grid.get_child_count(), vanilla.size(), "built-in bans listed")
	_check(ui._ban_grids.items[1].text.find(str(vanilla.size())) >= 0, "title counts built-in bans")
	_eq(str(ui._item_ban_ids()), str(vanilla), "effective list = built-in")
	# 点击图标解除一个原版禁用（属于某个禁用组）
	var target = ""
	for id in vanilla:
		for g in groups0:
			if id in isvc.item_groups.get(g, []):
				target = id
		if target != "":
			break
	ui._on_ban_toggle("items", target)
	_eq(m.profiles[c.my_id].unban_items, [target], "unban stored as a diff")
	_eq(grid.get_child_count(), vanilla.size() - 1, "unbanned item removed from the list")
	m.apply_all()
	_check(not _is_banned(c, target), "unbanned item allowed in shop")
	var still = 0
	for id in vanilla:
		if id != target and _is_banned(c, id):
			still += 1
	_eq(still, vanilla.size() - 1, "other built-in bans kept")
	# 选择器：预选生效列表；确认后存差异
	ui._open_picker("ban_items")
	_eq(ui._picker.sel.size(), vanilla.size() - 1, "picker preselects effective list")
	ui._picker.reset()
	_eq(ui._picker.sel.size(), vanilla.size(), "picker reset = built-in list")
	var extra = ""
	for it in isvc.items:
		if not it.my_id in vanilla:
			extra = it.my_id
			break
	ui._picker.toggle(extra)
	ui._picker.toggle(vanilla[0])
	ui._picker.confirm()
	_eq([m.profiles[c.my_id].ban_items, m.profiles[c.my_id].unban_items], [[extra], [vanilla[0]]], "picker result stored as diff")
	_eq(ui._item_ban_ids().size(), vanilla.size(), "total count includes built-in")
	# 清空 / 重置
	ui._on_bans_clear("items")
	_eq(ui._item_ban_ids().size(), 0, "clear removes built-in bans too")
	ui._set_item_bans(ui._vanilla_ban_ids())
	_eq([m.profiles[c.my_id].ban_items, m.profiles[c.my_id].unban_items], [[], []], "reset: no diff")
	if not c.banned_upgrades.empty():
		ui._on_stat_ban_set("ban_upgrades", "banned_upgrades", [])
		_eq(m.profiles[c.my_id].ban_upgrades, [], "upgrade bans cleared")
		ui._on_stat_ban_set("ban_upgrades", "banned_upgrades", null)
		_eq(m.profiles[c.my_id].ban_upgrades, null, "upgrade bans reset")
	ui._on_tab_pressed("bans")
	yield(tree, "idle_frame")
	var resets = 0
	for b in _all_nodes(ui._page):
		if b is Button and b.text == ui.tr("BE_RESET"):
			resets += 1
	_eq(resets, 1 + (1 if not c.banned_upgrades.empty() else 0) + (1 if not c.banned_meca_stats.empty() else 0), "reset buttons only where built-in bans exist")
	ui._on_ban_toggle("weapons", isvc.weapons[0].weapon_id)
	_eq(str(m.character_bans(c).weapons), str([isvc.weapons[0].weapon_id]), "character_bans API")
	# 停用档案：原版禁用还原
	ui._on_ban_toggle("items", target)
	ui._on_ban_toggle("items", target)
	m.profiles[c.my_id].enabled = false
	m.apply_all()
	_eq(str(m.character_bans(c)), str({"items": [], "weapons": []}), "disabled profile: no bans")
	_eq([c.banned_item_groups, c.banned_items], [groups0, items0], "built-in bans restored")
	m.profiles.erase(c.my_id)
	m.apply_all()
	ui.queue_free()
	yield(tree, "idle_frame")


func _is_banned(c, id: String) -> bool:
	if id in c.banned_items:
		return true
	for g in c.banned_item_groups:
		if id in isvc.item_groups.get(g, []):
			return true
	return false
