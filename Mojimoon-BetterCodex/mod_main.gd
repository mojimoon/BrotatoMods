extends Node

# Mojimoon-BetterCodex：把网页图鉴（brotato.mojimoon.top）的功能搬进游戏内图鉴
#   图鉴列表：角标（价格 / 数量上限 / 来源）、搜索与筛选、临时筛选
#   详情：标签与关联道具跳转、诅咒 / 机械化 / 异变预览、攻速计算器（实际冷却）、价格计算
#   商店：右键 / C / R3 打开图鉴定位到商品或已有物品
#   武器 / 难度选择界面：当前角色的偏好标签、禁用道具、异变预览，点击打开图鉴并筛选
#   局内理论 DPS：各武器 DPS 与占比，商品 / 升级 / 回收的 DPS 变化（dps.gd、ui/dps_view.gd）

const MOD_ID = "Mojimoon-BetterCodex"
const MOD_DIR = "res://mods-unpacked/Mojimoon-BetterCodex/"
const SETTINGS_PATH = "user://Mojimoon-BetterCodex.json"

var font_cache := {}	# ui/fonts.gd：按字号缓存的字体
var settings := {"badge_price": true, "badge_limit": true, "badge_source": true, "unlock_all": false, "shop_hint": true, "right_click": true, "mut_on": true, "mut_style": "standard", "mut_when": "fruit", "mut_show_no": false, "coop_jump": false, "coop_dps": false, "coop_mut": false, "hotkey": KEY_C, "char_info": true, "dps": true}
var dps_baseline_cache := {}	# dps.gd：玩家 → [签名, 基准]
var _kept := {}	# 反复 load 的脚本：没人引用时会被卸载，下次 load 要重新编译（extras.gd 连同 preload 约 20 ms）


func _init() -> void:
	var dir = MOD_DIR + "extensions/"
	ModLoaderMod.install_script_extension(dir + "ui/menus/pages/menu_codex.gd")
	ModLoaderMod.install_script_extension(dir + "singletons/run_data.gd")
	ModLoaderMod.install_script_extension(dir + "ui/menus/shop/item_description.gd")
	ModLoaderMod.install_script_extension(dir + "ui/menus/run/weapon_selection.gd")
	ModLoaderMod.install_script_extension(dir + "ui/menus/run/difficulty_selection/difficulty_selection.gd")
	ModLoaderLog.info("extensions installed", MOD_ID)
	_load_translations()
	_load_settings()
	ModLoaderLog.info("init done", MOD_ID)


# 商店：挂一个只监听输入的节点（ui/shop_hook.gd），不扩展商店脚本
func _ready() -> void:
	get_tree().connect("node_added", self, "_on_node_added")
	call_deferred("repair_stale_scenes")	# 扩展脚本都装好之后


# 其他 mod 在扩展安装之前就加载了某些场景（如 DebugMenu 的 preload 带进 item_popup → item_description.tscn）时，
# 缓存里的场景仍引用原版脚本：之后实例化出来的描述都不走扩展（本 mod 与 ImprovedTooltips 等对描述的改动都失效）。
# 把缓存场景里引用的旧脚本换成路径上当前的脚本（扩展链的末端），效果等同于扩展安装后才加载。
const STALE_SCENES = {"res://ui/menus/shop/item_description.tscn": "res://ui/menus/shop/item_description.gd"}


func repair_stale_scenes() -> int:
	var fixed = 0
	for scene_path in STALE_SCENES:
		if not ResourceLoader.has_cached(scene_path):
			continue
		var current = load(STALE_SCENES[scene_path])
		var ps = load(scene_path)
		var bundled = ps.get("_bundled") if ps != null else null
		if not bundled is Dictionary or not bundled.has("variants"):
			continue
		var variants = bundled.variants
		for i in variants.size():
			if variants[i] is Script and variants[i] != current and _is_base_of(variants[i], current):
				variants[i] = current
				fixed += 1
		if fixed > 0:
			bundled.variants = variants
			ps.set("_bundled", bundled)
			ModLoaderLog.info("repaired stale script in " + scene_path, MOD_ID)
	return fixed


static func _is_base_of(base: Script, s: Script) -> bool:
	s = s.get_base_script() if s != null else null
	while s != null:
		if s == base:
			return true
		s = s.get_base_script()
	return false


func _on_node_added(node: Node) -> void:
	if node.filename in ["res://ui/menus/shop/shop.tscn", "res://ui/menus/shop/coop_shop.tscn"]:
		call_deferred("_attach_shop", node)


# 商店跳转与武器 / 难度选择界面共用的图鉴：由本节点持有、跨波次 / 跨场景保留，内容没变就不重建；用时放进 CanvasLayer（画在场景之上）。
# 不用时移出场景树：建好的图鉴有 1 万多个节点，留在树里时某些全树操作会按节点数变慢（实测进商店约 0.2 秒时的一次卡顿多出几百 ms）
# CanvasLayer 放在 root 的最后：_input 按树的倒序分发，图鉴要先于当前场景收到 ui_cancel（否则选择界面会同时返回上一页）
var _shop_codex = null
var _codex_layer: CanvasLayer


func shop_codex():
	var root = get_tree().root
	if _codex_layer == null or not is_instance_valid(_codex_layer):
		_codex_layer = CanvasLayer.new()
		_codex_layer.name = "BCCodexLayer"
		_codex_layer.pause_mode = Node.PAUSE_MODE_PROCESS
	if _codex_layer.get_parent() == null:
		root.add_child(_codex_layer)
	elif _codex_layer.get_index() != root.get_child_count() - 1:
		root.move_child(_codex_layer, root.get_child_count() - 1)
	if _shop_codex == null or not is_instance_valid(_shop_codex):
		_shop_codex = load("res://ui/menus/pages/menu_codex.tscn").instance()
		_shop_codex.name = "MenuCodex"
		_shop_codex.bc_persistent = true
	if _shop_codex.get_parent() == null:
		_codex_layer.add_child(_shop_codex)
	return _shop_codex


func shop_codex_detach() -> void:
	if is_instance_valid(_shop_codex) and _shop_codex.get_parent() == _codex_layer and not _shop_codex.visible:
		_codex_layer.remove_child(_shop_codex)


func _exit_tree() -> void:
	if is_instance_valid(_shop_codex) and _shop_codex.get_parent() == null:
		_shop_codex.free()


# 武器 / 难度选择界面：角色面板右侧加角色信息（ui/char_info.gd）；设置可关；联机时原版也隐藏角色面板，不加
func add_char_info(character_panel: Control) -> void:
	var rd = get_node("/root/RunData")	# 本脚本不直接写 autoload 名：mod_main 编译时游戏的 autoload 未必已经存在
	if rd.is_coop_run or not settings.get("char_info", true):
		return
	for path in ["ui/extras.gd", "ui/mutation_view.gd", "ui/shop_hook.gd"]:	# 角色信息每次都要用到
		keep(MOD_DIR + path)
	var info = keep(MOD_DIR + "ui/char_info.gd").new()
	character_panel.get_parent().add_child_below_node(character_panel, info)
	info.setup(rd.players_data[0].current_character)


# 功能开关：多人局里还要打开“合作模式”分组里对应的开关（默认都关：多人改了键位，屏幕空间也小）
func _coop() -> bool:
	var rd = get_node_or_null("/root/RunData")
	return rd != null and rd.is_coop_run


func jump_on() -> bool:
	return not _coop() or settings.get("coop_jump", false)


func dps_on() -> bool:
	return settings.get("dps", true) and (not _coop() or settings.get("coop_dps", false))


func mut_on() -> bool:
	return settings.get("mut_on", true) and (not _coop() or settings.get("coop_mut", false))


func keep(path: String) -> Resource:
	if not _kept.has(path):
		_kept[path] = load(path)
	return _kept[path]


func _attach_shop(shop: Node) -> void:
	if not is_instance_valid(shop) or shop.has_node("BCShopHook"):
		return
	var hook = load(MOD_DIR + "ui/shop_hook.gd").new()
	hook.name = "BCShopHook"
	hook.shop = shop
	shop.add_child(hook)


func _load_settings() -> void:
	var f = File.new()
	if f.open(SETTINGS_PATH, File.READ) != OK:
		return
	var data = parse_json(f.get_as_text())
	f.close()
	if data is Dictionary:
		for k in data:
			settings[k] = data[k]
	# 旧的单个设置 mut_preview（≤ 1.3.2：默认 / 进化 <= 0 / 关；1.3.3：详细 / 简洁 / 关）拆成开关、显示风格、显示条件
	if data is Dictionary and data.has("mut_preview") and not data.has("mut_style"):
		var old = str(data.mut_preview)
		settings.mut_on = old != "off"
		settings.mut_when = "evo" if old == "evo" else "fruit"
		settings.mut_style = "brief" if old == "brief" else "standard"
	settings.erase("mut_preview")


func save_settings() -> void:
	var f = File.new()
	if f.open(SETTINGS_PATH, File.WRITE) == OK:
		f.store_string(to_json(settings))
		f.close()


# CSV：key,zh,en,...；空格子回退：中文系 → zh，其他 → en
# 整个读成文本再拆行：从 zip 读取时逐行读 File（eof_reached / get_position）会让游戏启动卡死
func _load_translations() -> void:
	var f = File.new()
	if f.open(MOD_DIR + "translations/bettercodex.csv", File.READ) != OK:
		ModLoaderLog.error("translations not found", MOD_ID)
		return
	var lines = f.get_as_text().split("\n", false)
	f.close()
	var header = parse_csv_line(lines[0].strip_edges())
	var tables = []
	for i in range(1, header.size()):
		var t = Translation.new()
		t.locale = header[i]
		tables.push_back(t)
	var en = Array(header).find("en")
	for li in range(1, lines.size()):
		var row = parse_csv_line(lines[li].strip_edges())
		if row.size() < header.size() or row[0] == "":
			continue
		for i in range(1, header.size()):
			var v = row[i]
			if v == "":
				v = row[1] if header[i].begins_with("zh") else row[en]
			tables[i - 1].add_message(row[0], v)
	for t in tables:
		TranslationServer.add_translation(t)


# 一行 CSV（支持引号与 "" 转义；不支持字段内换行）
static func parse_csv_line(line: String) -> Array:
	var out = []
	var cur = ""
	var quoted = false
	var i = 0
	while i < line.length():
		var ch = line[i]
		if quoted:
			if ch == "\"" and i + 1 < line.length() and line[i + 1] == "\"":
				cur += "\""
				i += 1
			elif ch == "\"":
				quoted = false
			else:
				cur += ch
		elif ch == "\"":
			quoted = true
		elif ch == ",":
			out.push_back(cur)
			cur = ""
		else:
			cur += ch
		i += 1
	out.push_back(cur)
	return out
