extends Reference

var tree


func _wait(n):
	for i in n:
		yield(tree, "idle_frame")


func _shot(out: String, name: String) -> void:
	var img = tree.root.get_texture().get_data()
	img.flip_y()	# 视口纹理是倒的
	img.save_png(out + "/" + name + ".png")


func run(p_tree, out: String):
	tree = p_tree
	var cases = load("res://mods/tests/BetterCodex/test_cases.gd").new()
	cases.tree = tree
	cases._unlock_everything()
	cases._setup_player()
	for id in ["weapon_pistol_1", "weapon_pistol_1", "weapon_knife_1", "weapon_smg_1"]:
		RunData.add_weapon(cases._weapon(id), 0)
	RunData.add_item(cases._item("item_alien_eyes"), 0)
	RunData.current_wave = 5
	ItemService.init_unlocked_pool()
	var shop = load("res://ui/menus/shop/shop.tscn").instance()
	tree.root.add_child(shop)
	tree.current_scene = shop
	yield(_wait(20), "completed")
	var cards = []
	for n in cases._all(shop):
		if n is ShopItem and n.is_visible_in_tree():
			cards.push_back(n)
	cards[0].set_shop_item(cases._item("item_coffee"), 5)
	cards[1].set_shop_item(cases._weapon("weapon_smg_1"), 5)
	cards[2].set_shop_item(cases._item("item_scope"), 5)
	cards[3].set_shop_item(cases._weapon("weapon_pistol_1"), 5)
	yield(_wait(5), "completed")
	_shot(out, "dps_shop")
	var el = null
	for n in cases._all(shop):
		if n is InventoryElement and n.item is WeaponData and n.is_visible_in_tree():
			el = n
			break
	shop._get_item_popup(0).display_item_data(el.item, el, true)
	yield(_wait(5), "completed")
	_shot(out, "dps_popup")
	shop._get_item_popup(0).hide()
	RunData.players_data[0].effects[Keys.weapon_slot_hash] = 4
	Utils.reset_stat_caches()
	cards[1].set_shop_item(cases._weapon("weapon_shredder_1") if cases._weapon("weapon_shredder_1") else cases._weapon("weapon_minigun_2"), 5)
	cards[3].set_shop_item(cases._weapon("weapon_pistol_1"), 5)
	yield(_wait(5), "completed")
	_shot(out, "dps_full")
