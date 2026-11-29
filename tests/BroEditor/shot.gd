extends SceneTree

# 截图检查界面布局（非测试；需要窗口）：godot --path . -s res://mods/tests/BroEditor/shot.gd
# 输出到环境变量 BE_SHOT_DIR

func _initialize() -> void:
	yield(self, "idle_frame")
	yield(self, "idle_frame")
	var out = OS.get_environment("BE_SHOT_DIR")
	var m = root.get_node("ModLoader/Mojimoon-BroEditor")
	var isvc = root.get_node("ItemService")
	if OS.get_environment("BE_SHOT_HOVER") != "":
		yield(_hover(m, out), "completed")
		quit()
		return
	if OS.get_environment("BE_SHOT_GROUPS") != "":
		yield(_groups(m, out), "completed")
		quit()
		return
	if OS.get_environment("BE_SHOT_SETS") != "":
		yield(_sets(m, out), "completed")
		quit()
		return
	if OS.get_environment("BE_SHOT_CLOUD") == "manage":
		yield(_cloud_manage(out), "completed")
		quit()
		return
	if OS.get_environment("BE_SHOT_CLOUD") != "":
		yield(_cloud(out), "completed")
		quit()
		return
	if OS.get_environment("BE_SHOT_FORMULA") != "":
		yield(_formula(m, isvc, out), "completed")
		quit()
		return
	if OS.get_environment("BE_SHOT_SPRITE") != "":
		yield(_sprite(m, out), "completed")
		quit()
		return
	if OS.get_environment("BE_SHOT_KINDS") != "":
		yield(_kinds(m, out), "completed")
		quit()
		return
	var ch = isvc.characters[2].my_id
	var custom = m.create_custom(ch)
	var p = m.new_profile()
	p.stats = {"stat_armor": 5, "items_price": -10}
	p.ban_items = [isvc.items[0].my_id, isvc.items[3].my_id]
	p.desc = "测试介绍：一个会编辑的土豆"
	p.start = {"materials": 30, "levels": 2}
	var GE = load("res://mods-unpacked/Mojimoon-BroEditor/graph/graph_effect.gd")
	var g = GE.new_graph()
	var tk = GE.add_node(g, "kill", Vector2(20, 40))
	var c1 = GE.add_node(g, "chance", Vector2(320, 40), {"pct": 20})
	var e1 = GE.add_node(g, "explode", Vector2(620, 40))
	var t2 = GE.add_node(g, "still", Vector2(20, 300))
	var e2 = GE.add_node(g, "temp_stat", Vector2(620, 300))
	GE.add_link(g, tk, c1)
	GE.add_link(g, c1, e1)
	GE.add_link(g, t2, e2)
	p.graph = g
	m.profiles[ch] = p
	m.apply_all()
	for target in [ch, custom]:
		m.debug = target == custom
		if target == custom:
			m.profiles[custom].stats = {"stat_armor": 2}
			m.profiles[custom].graph = p.graph.duplicate(true)
		var ui = load("res://mods-unpacked/Mojimoon-BroEditor/ui/editor_ui.tscn").instance()
		ui.initial_id = target
		root.add_child(ui)
		for t in ["overview", "stats", "effects", "blueprint", "gear", "bans"]:
			ui._on_tab_pressed(t)
			if t == "effects":
				ui._on_effect_edit(1)
			for i in 6:
				yield(self, "idle_frame")
			var img = root.get_texture().get_data()
			img.flip_y()
			img.save_png(out + "/" + target + "_" + t + ".png")
			if t == "stats" and target != "":
				var sc = ui._page.get_child(1)
				for off in [560, 1100]:
					sc.scroll_vertical = off
					for i in 4:
						yield(self, "idle_frame")
					var im = root.get_texture().get_data()
					im.flip_y()
					im.save_png(out + "/" + target + "_stats_" + str(off) + ".png")
			if t == "blueprint":
				var gn = null
				for c in ui.blueprint.ge.get_children():
					if c is GraphNode and c.title.find("属性") >= 0:
						gn = c
				var sel = ui.blueprint.ge.get_parent().get_parent().get_child(0).get_child(2)
				for c in ui.find_node("*", true, false).get_children() if false else []:
					pass
				sel.open()
				sel._on_search("")
				for i in 4:
					yield(self, "idle_frame")
				var img3 = root.get_texture().get_data()
				img3.flip_y()
				img3.save_png(out + "/" + target + "_select.png")
				sel.close()
		if target == ch:
			ui._open_picker("start_weapons")
			for i in 6:
				yield(self, "idle_frame")
			var img2 = root.get_texture().get_data()
			img2.flip_y()
			img2.save_png(out + "/picker.png")
			ui._close_picker()
		ui.queue_free()
		yield(self, "idle_frame")
	quit()



# 道具 / 武器栏的截图
func _kinds(m, out: String):
	var ui = load("res://mods-unpacked/Mojimoon-BroEditor/ui/editor_ui.tscn").instance()
	root.add_child(ui)
	yield(self, "idle_frame")
	ui._on_filter("dlc1", "src")
	yield(_shot(ui, out + "/char_dlc1.png"), "completed")
	ui._on_filter("all", "src")
	for kind in ["item", "weapon"]:
		ui.set_kind(kind)
		ui._on_filter(2, "tier")
		ui._select(ui._first_listed())
		if kind == "weapon":
			ui._on_wstat_changed(99.0, ["damage", "int", ""])
		ui._on_disable_toggled(true)
		for t in ["overview", "stats", "effects"]:
			ui._on_tab_pressed(t)
			yield(_shot(ui, out + "/" + kind + "_" + t + ".png"), "completed")
		ui._on_filter(-1, "tier")
		ui._on_new_custom()
		ui._on_tab_pressed("overview")
		yield(_shot(ui, out + "/" + kind + "_custom.png"), "completed")
	ui.queue_free()
	yield(self, "idle_frame")


func _shot(ui, path: String):
	for i in 6:
		yield(self, "idle_frame")
	var img = root.get_texture().get_data()
	img.flip_y()
	img.save_png(path)


# 悬停预览：左侧列表、初始装备页（含融合角色）
func _hover(m, out: String):
	var isvc = root.get_node("ItemService")
	var ch = isvc.characters[0].my_id
	var p = m.new_profile()
	p.fuse = [isvc.characters[3].my_id]
	p.start_items = [{"id": isvc.items[5].my_id, "n": 1}]
	m.profiles[ch] = p
	m.apply_all()
	var ui = load("res://mods-unpacked/Mojimoon-BroEditor/ui/editor_ui.tscn").instance()
	ui.initial_id = ch
	root.add_child(ui)
	yield(self, "idle_frame")
	var b = ui._char_grid.get_child(4)
	ui._show_preview(b, isvc.characters[4])
	yield(_shot(ui, out + "/hover_list.png"), "completed")
	ui._on_tab_pressed("gear")
	yield(self, "idle_frame")
	var btns = []
	for n in _nodes(ui._page):
		if n is Button and n.icon != null:
			btns.push_back(n)
	ui._show_preview(btns[-1], isvc.characters[3])
	yield(_shot(ui, out + "/hover_fuse.png"), "completed")
	ui.set_kind("weapon")
	yield(self, "idle_frame")
	ui._show_preview(ui._char_grid.get_child(2), m.find_target("weapon", ui._char_grid.get_child(2).get_meta("id")))
	yield(_shot(ui, out + "/hover_weapon.png"), "completed")
	ui.queue_free()
	yield(self, "idle_frame")


# 武器类别管理弹窗：原版类别（展开一条效果）、自定义类别、效果库
func _sets(m, out: String):
	var ui = load("res://mods-unpacked/Mojimoon-BroEditor/ui/editor_ui.tscn").instance()
	root.add_child(ui)
	yield(self, "idle_frame")
	ui.set_kind("weapon")
	ui._select("weapon_knife_1")
	ui.open_set_manager()
	ui._on_set_select("set_blade")
	ui._on_set_effect_edit("0:0")
	yield(_shot(ui, out + "/sets_vanilla.png"), "completed")
	ui._on_set_new()
	yield(_shot(ui, out + "/sets_custom.png"), "completed")
	ui._open_set_library(1)
	yield(_shot(ui, out + "/sets_library.png"), "completed")
	m.weapon_sets.clear()
	ui.queue_free()
	yield(self, "idle_frame")


# 内容分组：概览页的分组、管理弹窗；蓝图新节点
func _groups(m, out: String):
	var isvc = root.get_node("ItemService")
	var ch = isvc.characters[0].my_id
	var gid = m.create_group("Test Series")
	m.toggle_group_member(gid, "character", ch)
	m.toggle_group_member(gid, "item", isvc.items[3].my_id)
	m.create_group("Other")
	var ui = load("res://mods-unpacked/Mojimoon-BroEditor/ui/editor_ui.tscn").instance()
	ui.initial_id = ch
	root.add_child(ui)
	yield(self, "idle_frame")
	ui._on_tab_pressed("overview")
	yield(_shot(ui, out + "/groups_overview.png"), "completed")
	ui.open_group_manager()
	yield(_shot(ui, out + "/groups_manager.png"), "completed")
	ui._modals[-1].close()
	ui.set_kind("weapon")
	ui._select("weapon_knife_1")
	ui._on_tab_pressed("overview")
	yield(self, "idle_frame")
	ui._page.get_child(0).get_child(0).scroll_vertical = 600
	yield(_shot(ui, out + "/weapon_users.png"), "completed")
	ui._open_picker("weapon_chars")
	yield(_shot(ui, out + "/weapon_users_picker.png"), "completed")
	ui._close_picker()
	ui._open_weapon_users_copy()
	ui._on_copy_filter(ui._modals[-1], "type", 1)
	yield(_shot(ui, out + "/copy_from_weapon.png"), "completed")
	ui._modals[-1].close()
	ui.set_kind("character")
	ui._open_char_weapons()
	ui._on_copy_filter(ui._modals[-1], "src", "dlc1")
	yield(_shot(ui, out + "/copy_from_character.png"), "completed")
	ui._modals[-1].close()
	ui._on_tab_pressed("blueprint")
	yield(self, "idle_frame")
	for k in ["own_tag", "own_set", "shop_force", "group_unlock"]:
		ui.blueprint.add_node_kind(k)
	yield(_shot(ui, out + "/groups_blueprint.png"), "completed")
	for g in m.groups.keys():
		m.delete_group(g)
	m.profiles.erase(ch)
	ui.queue_free()
	yield(self, "idle_frame")


func _nodes(n: Node) -> Array:
	var out = []
	for c in n.get_children():
		out.push_back(c)
		out += _nodes(c)
	return out


# 分享站：浏览（真实网络）、查看、安装第一个包（peek，不计下载数）、管理、上传页
func _cloud(out: String):
	var ui = load("res://mods-unpacked/Mojimoon-BroEditor/ui/editor_ui.tscn").instance()
	root.add_child(ui)
	yield(self, "idle_frame")
	ui.set_kind("share")
	var c = ui.share_view
	for i in 600:
		if not c._busy:
			break
		yield(self, "idle_frame")
	for i in 120:
		yield(self, "idle_frame")
	print("browse packs: ", c._packs.size(), " status: ", c._status.text)
	yield(_shot(ui, out + "/cloud_browse.png"), "completed")
	if c._packs.empty():
		return
	var p = c._packs[0]
	var vm = c.open_view(p)
	for i in 180:
		yield(self, "idle_frame")
	yield(_shot(ui, out + "/cloud_view.png"), "completed")
	vm.close()
	c._request("/packs/" + str(p.id) + "?peek", HTTPClient.METHOD_GET, "", [], "_on_code", [p])
	for i in 600:
		if c._mod.packs.has(str(p.id)):
			break
		yield(self, "idle_frame")
	print("installed: ", c._mod.packs.has(str(p.id)), " status: ", c._status.text)
	yield(_shot(ui, out + "/cloud_browse_installed.png"), "completed")
	c.open_manage(str(p.id))
	yield(_shot(ui, out + "/cloud_manage.png"), "completed")
	c.use_source("self")
	yield(_shot(ui, out + "/cloud_manage_self.png"), "completed")
	c._left.kind = "weapon"
	c.open_manage(str(p.id))
	yield(_shot(ui, out + "/cloud_manage_weapon.png"), "completed")
	c._left.kind = "character"
	c.set_page("upload")
	c.pick("all")
	c._on_title("Sample")
	yield(_shot(ui, out + "/cloud_upload.png"), "completed")
	ui.queue_free()
	yield(self, "idle_frame")


# 已下载的包：管理页逐个切换种类（打印左栏数量）、悬停预览；上传页悬停预览
func _cloud_manage(out: String):
	var ui = load("res://mods-unpacked/Mojimoon-BroEditor/ui/editor_ui.tscn").instance()
	root.add_child(ui)
	yield(self, "idle_frame")
	ui.set_kind("share")
	var c = ui.share_view
	c.set_page("installed")
	for i in 120:
		yield(self, "idle_frame")
	yield(_shot(ui, out + "/installed.png"), "completed")
	var pid = c._mod.pack_ids()[0]
	c.open_manage(pid)
	for k in ["character", "item", "weapon"]:
		c._on_left_kind(k)
		var n = 0
		for u in c._left_units:
			n += int(u[0] == k)
		print("manage ", k, ": units ", n, " grid ", c._left_grid.get_child_count(), " selected ", c._unit)
		var b = c._left_grid.get_child(min(3, c._left_grid.get_child_count() - 1))
		c._on_left_hover(b, c._left_shown()[min(3, c._left_grid.get_child_count() - 1)])
		yield(_shot(ui, out + "/manage_" + k + ".png"), "completed")
		ui._hide_preview()
	c._left.kind = "character"
	c.open_manage(pid)
	var chips = []
	for n in _nodes(c._right):
		if n is Button and n.text.find(c._mod.packs[pid].meta.title) >= 0:
			chips.push_back(n)
	ui._on_source_hover(chips[0], "character", c._unit[1], pid)
	yield(_shot(ui, out + "/manage_source_hover.png"), "completed")
	ui._hide_preview()
	ui.set_kind("character")
	ui._select(c._unit[1])
	ui._on_tab_pressed("overview")
	yield(_shot(ui, out + "/overview_source.png"), "completed")
	ui.set_kind("share")
	c.set_page("upload")
	for u in c._left_shown().slice(0, 1):
		c._on_left_pressed(u)
	var b2 = c._left_grid.get_child(0)
	c._on_left_hover(b2, c._left_shown()[0])
	yield(_shot(ui, out + "/upload_hover.png"), "completed")
	ui._hide_preview()
	if not c._uploads.packs.empty():
		c.open_edit(c._uploads.packs[0])
		for i in 180:
			yield(self, "idle_frame")
		yield(_shot(ui, out + "/upload_edit.png"), "completed")
	ui.queue_free()
	yield(self, "idle_frame")


# 蓝图：公式参数、取反、或门、新节点
func _formula(m, isvc, out: String):
	var ch = isvc.characters[2].my_id
	var GE = load("res://mods-unpacked/Mojimoon-BroEditor/graph/graph_effect.gd")
	var g = GE.new_graph()
	var k = GE.add_node(g, "kill", Vector2(20, 20))
	var c1 = GE.add_node(g, "chance", Vector2(300, 20), {"pct": "10 + 2 * x"})
	var c2 = GE.add_node(g, "wave_min", Vector2(300, 250), {"n": 5, "not": true})
	var gate = GE.add_node(g, "or", Vector2(640, 20))
	var e1 = GE.add_node(g, "perm_stat", Vector2(900, 20), {"stat": "stat_armor", "value": "1 + @stat_luck / 10"})
	var e2 = GE.add_node(g, "var_set", Vector2(900, 260), {"var": "_n", "op": "add", "value": 1, "mode": "timed"})
	var e3 = GE.add_node(g, "weapon_dmg", Vector2(900, 520), {"value": "x", "scope": "melee"})
	for l in [[k, c1], [k, c2], [c1, gate], [c2, gate], [gate, e1], [gate, e2], [gate, e3]]:
		GE.add_link(g, l[0], l[1])
	var ll = GE.add_node(g, "lock_leave", Vector2(20, 520))
	var os = GE.add_node(g, "obj_state", Vector2(300, 520))
	GE.add_link(g, ll, os)
	GE.add_link(g, os, GE.add_node(g, "curse_locked", Vector2(600, 620)))
	var p = m.new_profile()
	p.graph = g
	m.profiles[ch] = p
	m.apply_all()
	var ui = load("res://mods-unpacked/Mojimoon-BroEditor/ui/editor_ui.tscn").instance()
	ui.initial_id = ch
	root.add_child(ui)
	ui._on_tab_pressed("blueprint")
	yield(_shot(ui, out + "/formula.png"), "completed")
	ui.queue_free()


# 外观区块：导入贴图后的按钮行与预览
func _sprite(m, out: String):
	var src = Image.new()
	src.create(60, 60, false, Image.FORMAT_RGBA8)
	src.fill(Color(0.2, 0.6, 1, 1))
	var path = OS.get_user_data_dir() + "/be_shot_sprite.png"
	src.save_png(path)
	var isvc = root.get_node("ItemService")
	var id = m.create_custom(isvc.characters[0].my_id)
	m.profiles[id].sprite = m.import_sprite(path, id, m.sprite_canvas("character", id), false)
	var ranged = null
	for w in isvc.weapons:
		if w.type == 1 and w.tier == 0:
			ranged = w
			break
	var wt = m.create_custom_weapon(ranged.weapon_id)
	var wid = m.find_target("weapon", wt).weapon_id
	m.weapon_families[wid].proj = m.import_sprite(path, wid + "_proj", m.sprite_canvas("proj", wid), true)
	m.apply_all()
	m.reregister_weapons()
	if OS.get_environment("BE_SHOT_SPRITE") == "weapon":
		yield(_sprite_page(m, out, wt, "weapon"), "completed")
		return
	yield(_sprite_page(m, out, id, "character"), "completed")


func _sprite_page(m, out: String, id: String, kind: String):
	var ui = load("res://mods-unpacked/Mojimoon-BroEditor/ui/editor_ui.tscn").instance()
	ui.initial_id = id
	root.add_child(ui)
	if kind != "character":
		ui.set_kind(kind)
		ui._select(id)
	ui._on_tab_pressed("overview")
	for i in 6:
		yield(self, "idle_frame")
	var img = root.get_texture().get_data()
	img.flip_y()
	img.save_png(out + "/sprite_look_" + kind + ".png")
	if kind == "character":
		m.capture()
		ui.set_kind("share")
		var c = ui.share_view
		c.set_page("upload")
		c.pick("all")
		c._on_title("Sprites")
		for i in 6:
			yield(self, "idle_frame")
		var img2 = root.get_texture().get_data()
		img2.flip_y()
		img2.save_png(out + "/sprite_upload.png")
