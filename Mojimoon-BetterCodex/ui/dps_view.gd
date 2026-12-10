extends Reference

# DPS 变化的显示（设置“DPS 变化”，默认开）。计算在 dps.gd（理论值：武器自己的 DPS 只作比较用，变化都按百分比显示）。
#   商店商品 / 升级 / 箱子里的道具（获得）：道具、升级 → “DPS：+x%”；武器 → 武器属性末尾（见 weapon_gain_text）
#   背包里已有的（弹窗）：武器 → “DPS：58.2（占 x%）”“合成 DPS：+x%”；道具 → “回收 DPS：-x%”（回收 / 合成用游戏自己的词）
# 只在局内（商店 / 战斗场景）显示；图鉴、选择界面不显示；DPS 不变的道具不加行。
# 机械化的物品照常显示（未选的两个机械化属性不计入）；机械化升级时的属性选择 / 升级预览不显示（预览是未拥有的副本，空间也不够）。

const DPS = preload("res://mods-unpacked/Mojimoon-BetterCodex/dps.gd")
const LINE_NAME = "BCDpsLine"
const LABEL_COLOR = "#eae2b0"	# WeaponStats.get_col_a
const DIM_COLOR = "#999999"
const MIN_PCT = 0.05	# 变化小于 0.05% 视为不变
const RUN_SCENES = ["res://ui/menus/shop/shop.tscn", "res://ui/menus/shop/coop_shop.tscn", "res://main.tscn"]


static func enabled() -> bool:
	var m = Engine.get_main_loop().root.get_node_or_null("ModLoader/Mojimoon-BetterCodex")
	return m == null or m.settings.get("dps", true)


static func in_run(p: int) -> bool:
	var scene = Engine.get_main_loop().current_scene
	if scene == null or not scene.filename in RUN_SCENES:
		return false
	return p >= 0 and p < RunData.players_data.size() and RunData.players_data[p].current_character != null


# 描述所在的位置："gain"（商品卡片、多人商店的商品弹窗、升级 / 箱子）、"owned"（背包元素的弹窗）、""（其他：图鉴等）
static func context(desc: Node) -> String:
	var n = desc.get_parent()
	while n != null:
		if n.name == "MenuCodex":
			return ""
		if "_is_inventory_element" in n:	# ItemPopup
			return "owned" if n._is_inventory_element else "gain"
		if n.has_method("set_shop_item") or n.has_method("set_upgrade") or n.has_method("show_upgrades_for_level"):
			return "gain"
		n = n.get_parent()
	return ""


# ItemDescription.set_item 之后调用
static func decorate(desc, item, p: int, item_count: int = 1) -> void:
	if item == null or item is CharacterData or not enabled() or not in_run(p):
		return
	if not item is WeaponData and not item is ItemData:	# UpgradeData 是 ItemData 的子类
		return
	var ctx = context(desc)
	if ctx == "":
		return
	if item is WeaponData:
		var stats = desc.get_weapon_stats()
		if not stats.visible or stats.bbcode_text == "":
			return
		var text = weapon_gain_text(item, p) if ctx == "gain" else weapon_owned_text(item, p)
		if text != "":
			stats.bbcode_text += "\n" + text
	else:
		var text = item_gain_text(item, p, item_count) if ctx == "gain" else item_owned_text(item, p)
		if text != "":
			_add_line(desc, text)


static func _add_line(desc, text: String) -> void:
	var box = desc.get_effects()
	var line = load("res://items/global/effect_line.tscn").instance()
	line.name = LINE_NAME
	box.add_child(line)
	line._display_special_text(text, null)
	box.visible = true


# 买武器：有空位 → “DPS：18.1 (+34.7%)”（这把武器加入后的 DPS、总 DPS 变化）；没空位能合成 → “合成 DPS：+x%”；
# 都不行 → “替换 某武器 DPS：+x%”（回收 DPS 最低的两把之一再买，取总 DPS 更高的）
static func weapon_gain_text(w, p: int) -> String:
	var base = DPS.totals(p)
	if base.total <= 0:	# 还没有武器：只显示这把的 DPS
		return _stat(_t("BC_DPS"), fmt(DPS.dps_of(DPS.simulate(p, [], [], [w]), w)))
	var plan = DPS.weapon_buy_plan(w, p)
	if plan != null and not plan.combine:
		var after = DPS.simulate(p, [], [], plan.add)
		return _stat(_t("BC_DPS"), fmt(DPS.dps_of(after, w)) + _paren(change(base.total, after.total)))
	if plan != null:
		return _stat(_t("MENU_COMBINE") + " " + _t("BC_DPS"), change(base.total, DPS.simulate(p, [], [], plan.add, plan.remove).total))
	var rep = DPS.weapon_replace_plan(w, p, base)
	if rep == null:
		return ""
	return _stat(_t("BC_DPS_REPLACE").format([rep.replaced.get_name_text()]) + " " + _t("BC_DPS"), change(base.total, rep.result.total))


# 已有武器：DPS 与占总 DPS 的比例（回收就是失去这部分，不另列），能合成时合成后的变化
static func weapon_owned_text(w, p: int) -> String:
	if not RunData.get_player_weapons_ref(p).has(w):
		return ""
	var base = DPS.totals(p)
	if base.total <= 0:
		return ""
	var own = DPS.dps_of(base, w)
	var text = _stat(_t("BC_DPS"), fmt(own) + _paren(_t("BC_DPS_SHARE").format([pct_text(own / base.total * 100.0)])))
	var plan = DPS.weapon_combine_plan(w, p)
	if plan != null:
		var combined = DPS.simulate(p, [], [], plan.add, plan.remove)
		text += "\n" + _stat(_t("MENU_COMBINE") + " " + _t("BC_DPS"), change(base.total, combined.total))
	return text


# 获得道具 / 升级（商店可能一次给多个：item_count）；不变时不显示
static func item_gain_text(it, p: int, item_count: int = 1) -> String:
	var base = DPS.totals(p)
	if base.total <= 0:
		return ""
	var items = []
	for i in max(1, item_count):
		items.push_back(it)
	var after = DPS.simulate(p, items)
	if _unchanged(base.total, after.total):
		return ""
	return _stat(_t("BC_DPS"), change(base.total, after.total))


# 已有道具：失去它之后（回收 / 退款类 mod）；不变时不显示
static func item_owned_text(it, p: int) -> String:
	if not RunData.get_player_items_ref(p).has(it):
		return ""
	var base = DPS.totals(p)
	if base.total <= 0:
		return ""
	var after = DPS.simulate(p, [], [it])
	if _unchanged(base.total, after.total):
		return ""
	return _stat(_t("MENU_RECYCLE") + " " + _t("BC_DPS"), change(base.total, after.total))


static func _unchanged(before: float, after: float) -> bool:
	return abs(after / before - 1.0) * 100.0 < MIN_PCT


# “DPS：值”，冒号用游戏各语言自己的（STAT_FORMATTED：中文 / 日文全角，法语前有空格）；名称用武器属性的颜色
static func _stat(label: String, value: String) -> String:
	return _t("STAT_FORMATTED").format(["[color=" + LABEL_COLOR + "]" + label + "[/color]", value])


# 括号：中文 / 日文用全角
static func _paren(text: String) -> String:
	var loc = TranslationServer.get_locale()
	if loc.begins_with("zh") or loc.begins_with("ja"):
		return "（" + text + "）"
	return " (" + text + ")"


static func _t(key: String) -> String:
	return TranslationServer.translate(key)


# “+12.3%”，按正负着色；不变时灰色“±0%”
static func change(before: float, after: float) -> String:
	var d = (after / before - 1.0) * 100.0 if before > 0 else 0.0
	if abs(d) < MIN_PCT:
		return "[color=" + DIM_COLOR + "]±0%[/color]"
	var col = ProgressData.settings.color_positive if d > 0 else ProgressData.settings.color_negative
	return "[color=#" + col + "]" + ("+" if d > 0 else "") + pct_text(d) + "[/color]"


static func pct_text(v: float) -> String:
	return (str(stepify(v, 1.0)) if abs(v) >= 100 else str(stepify(v, 0.1))) + "%"


static func fmt(v: float) -> String:
	if v >= 100:
		return str(int(round(v)))
	return str(stepify(v, 0.1))
