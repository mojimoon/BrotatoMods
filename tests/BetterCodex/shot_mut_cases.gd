extends Reference

# 截图：异变预览 详细 / 简洁（含“异变显示不可复制 / 清除”），中文

var tree


func _wait(n):
	for i in n:
		yield(tree, "idle_frame")


func _shot(out: String, name: String) -> void:
	var img = tree.root.get_texture().get_data()
	img.flip_y()
	img.save_png(out + "/" + name + ".png")


func run(p_tree, out: String):
	tree = p_tree
	TranslationServer.set_locale("zh")
	var cases = load("res://mods/tests/BetterCodex/test_cases.gd").new()
	cases.tree = tree
	cases._unlock_everything()
	cases._setup_player()
	RunData.add_weapon(cases._weapon("weapon_pistol_1"), 0)
	for id in ["item_alien_eyes", "item_baby_elephant", "item_coffee"]:
		RunData.add_item(cases._item(id), 0)
	RunData.players_data[0].effects[Keys.stat_evolution_hash] = -60
	Utils.reset_stat_caches()
	RunData.bc_reset_mutable_counts()
	RunData.current_wave = 5
	ItemService.init_unlocked_pool()
	var m = tree.root.get_node("ModLoader/Mojimoon-BetterCodex")
	var shop = load("res://ui/menus/shop/shop.tscn").instance()
	tree.root.add_child(shop)
	tree.current_scene = shop
	yield(_wait(20), "completed")
	var cards = []
	for n in cases._all(shop):
		if n is ShopItem and n.is_visible_in_tree():
			cards.push_back(n)
	var ids = ["item_coffee", "item_baby_elephant", "item_alien_eyes", "item_scared_sausage"]
	for mode in [["legacy", false], ["standard", false], ["standard", true], ["brief", false], ["brief", true]]:
		m.settings.mut_style = mode[0]
		m.settings.mut_show_no = mode[1]
		for i in min(cards.size(), ids.size()):
			cards[i].set_shop_item(cases._item(ids[i]), 5)
		yield(_wait(5), "completed")
		_shot(out, "mut_%s_%s" % [mode[0], "no" if mode[1] else "plain"])
	m.settings.mut_style = "standard"
	m.settings.mut_show_no = false
