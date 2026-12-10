extends "res://ui/menus/shop/item_description.gd"

# BetterCodex：商店里可掉落异变果时（多人按描述所属的玩家），在道具 / 角色描述的最后加一段异变预览（ui/mutation_view.gd，与图鉴相同的显示）。
# 行都加在效果列表里，下次 set_item 时随原版清空效果列表一起删掉。图鉴里（含暂停菜单里的图鉴）由图鉴自己的异变开关显示，这里不加。
# 局内（商店、升级、背包弹窗）再加理论 DPS 的行（ui/dps_view.gd）：武器写在武器属性末尾，道具加一行效果。
# ImprovedTooltips 也扩展本脚本（改写效果行的生成）；这里只在 set_item 之后追加，先后顺序都不影响。

const BC_DIR = "res://mods-unpacked/Mojimoon-BetterCodex/"


func set_item(item_data: ItemParentData, player_index: int, item_count: = 1) -> void:
	.set_item(item_data, player_index, item_count)
	var m = get_node_or_null("/root/ModLoader/Mojimoon-BetterCodex")
	if m != null and m.dps_on():	# 关掉时（多人局另看“合作模式”的开关）不加载、不计算
		m.keep(BC_DIR + "ui/dps_view.gd").decorate(self, item_data, player_index, item_count)	# 理论 DPS（商店 / 升级 / 背包弹窗）；在异变区块之前
	_bc_add_mutation_preview(item_data, player_index)


# 脚本由 mod_main 持有：没人引用的脚本每次 load 都会重新编译（dps_view 连同 dps.gd 约 4 ms）
func _bc_script(path: String):
	var m = get_node_or_null("/root/ModLoader/Mojimoon-BetterCodex")
	return m.keep(BC_DIR + path) if m != null else load(BC_DIR + path)


func _bc_add_mutation_preview(item_data, player_index: int) -> void:
	if not item_data is ItemData or player_index < 0 or player_index >= RunData.players_data.size():
		return
	if (find_parent("Shop") == null and find_parent("CoopShop") == null) or find_parent("MenuCodex") != null:	# 多人商店的根节点叫 CoopShop
		return
	if not _bc_script("ui/shop_hook.gd").mutation_preview_on(player_index):
		return
	var evolution = int(abs(RunData.get_player_effect(Keys.stat_evolution_hash, player_index)))
	var m = get_node_or_null("/root/ModLoader/Mojimoon-BetterCodex")
	var style = str(m.settings.get("mut_style", "standard")) if m != null else "standard"
	var show_no = m != null and m.settings.get("mut_show_no", false)
	var View = _bc_script("ui/mutation_view.gd")
	if style == "legacy":	# 旧版：效果行不动，区块里列出可复制 / 可清除（不依赖效果行怎么渲染，其他改 tooltip 的 mod 下也能用）
		View.build(get_effects(), item_data, evolution, player_index)
	else:
		View.annotate(self, item_data, evolution, player_index, "brief" if style == "brief" else "detail", show_no)
