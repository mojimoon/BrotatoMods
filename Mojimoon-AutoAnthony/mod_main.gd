extends Node

# Mojimoon-AutoAnthony：东尼算法（Brotato 版）
# 每局开始时把原版道具（可选：角色、武器）拆成组件，再按价值预算重新组装；
# 触发型效果由通用的 (扳机 × 载荷 × 门控) 条款表达，任意扳机都能驱动任意合法载荷。
#
# 生成结果直接写回原版 ItemData / CharacterData / WeaponData 资源（保留 ID、图标、稀有度和价格），
# 商店、箱子、存档都自动沿用；回到主菜单时还原。本局种子与设置写入存档，读档时按种子重建。

const MOD_ID = "Mojimoon-AutoAnthony"
const MOD_DIR = "res://mods-unpacked/Mojimoon-AutoAnthony/"
const VERSION = "1.0.0"
const SETTINGS_PATH = "user://Mojimoon-AutoAnthony/settings.json"
const CSV_PATH = MOD_DIR + "translations/autoanthony.csv"

const Generator = preload("res://mods-unpacked/Mojimoon-AutoAnthony/aa/generator.gd")
const TriggerEffect = preload("res://mods-unpacked/Mojimoon-AutoAnthony/aa/trigger_effect.gd")
const Catalog = preload("res://mods-unpacked/Mojimoon-AutoAnthony/aa/catalog.gd")
const OnlineSync = preload("res://mods-unpacked/Mojimoon-AutoAnthony/aa/online_sync.gd")

# ------------------------------------------------------------
# 设置（弹窗配置，持久化到 JSON）
# ------------------------------------------------------------
var enabled: bool = true
var cfg_items: bool = true
var cfg_characters: bool = false
var cfg_weapons: bool = false
var cfg_char_effects: bool = false	# 更多角色效果
var cfg_starting_items: bool = false	# 重组初始道具（本局角色的初始道具也参与重组）
var cfg_all_char_effects: bool = false	# 全部角色效果（BETA）
var cfg_more_double: bool = false	# 更多双面效果
var cfg_rename: bool = true			# 重组名称（界面上显示为相反的"保留原名"）
var cfg_force_items: bool = false	# 强制重组 (BETA)：锚定道具（商店里买得到的）也参与重组
var cfg_chaos: bool = false			# 究极混沌：重组道具的稀有度与图标随机
var cfg_tier_chaos: bool = false	# 混沌：重组道具的稀有度随机（与究极混沌互斥）
# 重组武器
var cfg_weapon_mode: String = "deep"	# effects = 仅重组效果；deep = 深度重组
var cfg_w_item_effects: bool = true	# 引入道具效果
var cfg_w_low_tiers: bool = false	# 允许低级武器
var cfg_w_any_start: bool = true	# 任意初始武器
var cfg_w_rename: bool = true		# 武器重组名称（界面上显示为相反的"保留原名"）
var cfg_w_avg: int = 100			# 武器平均数值 50–250%
var cfg_w_variance: int = 100		# 武器浮动范围 50–250%
var cfg_w_effects: int = 125		# 武器额外效果 50–250%（100% ≈ 原版有效果的武器比例与条数）
var cfg_avg: int = 100				# 平均数值 50–250%
var cfg_variance: int = 100			# 浮动范围 50–250%（100% = 原版离散度）
var cfg_triggers: int = 125			# 触发效果 50–250%（100% = 原版特殊行比例）
var cfg_native_ratio: int = 0		# 保留原版道具 0–100%
var cfg_fixed_seed: bool = false
var cfg_seed: int = 0
var cfg_font_scale: int = 100		# 设置界面字体大小 80–125%（界面偏好：不进分享码）

# ------------------------------------------------------------
# 运行时状态
# ------------------------------------------------------------
# 本局生成状态（写入存档）：{ "version", "seed", "cfg" }；null = 本局未启用
var active_state = null
var plan: Dictionary = {}
# 资源 instance_id -> 原始字段
var _backups: Dictionary = {}
# 运行时触发索引需要重建
var triggers_dirty: bool = true
# 原版"道具组"备份（按道具 ID 写死，重组后按语义重建）
var _groups_backup = null
var _gen = null
var _effect_registered := false
# 本局的生成环境（各玩家角色、启用的套组、诅咒 / 进化开关、地图）：联机时随状态发给客户端，见 aa/online_sync.gd
var active_env = null
# 联机 mod BrotatoOnline 适配（未安装时不做任何事）
var online = null
# 客户端：已按房主内容重建时的签名
var _host_sig = null


func _init() -> void:
	var dir: String = ModLoaderMod.get_unpacked_dir() + MOD_ID + "/extensions/"
	ModLoaderMod.install_script_extension(dir + "singletons/run_data.gd")
	ModLoaderMod.install_script_extension(dir + "singletons/item_service.gd")
	ModLoaderMod.install_script_extension(dir + "main.gd")
	ModLoaderMod.install_script_extension(dir + "singletons/weapon_service.gd")
	ModLoaderMod.install_script_extension(dir + "ui/menus/run/character_selection.gd")
	ModLoaderMod.install_script_extension(dir + "ui/menus/run/weapon_selection.gd")
	ModLoaderMod.install_script_extension(dir + "ui/menus/run/difficulty_selection/difficulty_selection.gd")


func _ready() -> void:
	# 1.2 base_shop 用 := 从 RunData（.tscn 自动加载）推断类型；_init 时 RunData 尚未实例化，
	# 在那时加载会解析失败，并被 CrashReporter 当成 mod 崩溃（下次启动禁用全部 mod）
	var dir: String = ModLoaderMod.get_unpacked_dir() + MOD_ID + "/extensions/"
	ModLoaderMod.install_script_extension(dir + "ui/menus/shop/shop.gd")
	ModLoaderMod.install_script_extension(dir + "ui/menus/shop/coop_shop.gd")
	_register_translations()
	_load_settings()
	call_deferred("register_effect_script")
	online = OnlineSync.new()
	online.name = "OnlineSync"
	online.setup(self)
	add_child(online)


# 存档反序列化按 get_id() 在 ItemService.effects 中查找效果脚本
func register_effect_script() -> void:
	_register_enemy_behavior()
	if _effect_registered:
		return
	var isvc = _autoload("ItemService")
	if isvc == null:
		return
	if not TriggerEffect in isvc.effects:
		isvc.effects.push_back(TriggerEffect)
	_effect_registered = true


# 挂在敌人身上的效果行为（命中 / 点燃扳机、受伤加成载荷）：注册到原版 EffectBehaviorService，
# 与 DLC 的魅惑 / 诅咒行为相同；本 mod 未启用时 should_add_on_spawn 返回 false，不会挂到敌人上
var _behavior_data = null


func _register_enemy_behavior() -> void:
	var svc = _autoload("EffectBehaviorService")
	if svc == null:
		return
	if _behavior_data == null:
		_behavior_data = load("res://items/global/effect_behavior_data.gd").new()
		_behavior_data.scene = load(MOD_DIR + "aa/enemy_behavior.tscn")
	if not _behavior_data in svc.enemy_effect_behaviors:
		svc.enemy_effect_behaviors.push_back(_behavior_data)


# 效果原文 + 说明（例如"……（生效后此道具消失）"）：按当前语言生成组合描述并注册
var _note_translations: Dictionary = {}


func register_note(new_key: String, native_key: String, note_key: String) -> void:
	var locale = TranslationServer.get_locale()
	var t = _note_translations.get(locale)
	if t == null:
		t = Translation.new()
		t.locale = locale
		TranslationServer.add_translation(t)
		_note_translations[locale] = t
	if t.get_message(new_key) == "":
		t.add_message(new_key, tr(native_key) + tr(note_key))


static func _autoload(name_: String) -> Node:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return null
	return tree.root.get_node_or_null("/root/" + name_)


static func get_mod() -> Node:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return null
	return tree.root.get_node_or_null("/root/ModLoader/" + MOD_ID)


# ============================================================
# 设置持久化
# ============================================================
func get_cfg() -> Dictionary:
	return {
		"items": cfg_items,
		"starting_items": cfg_starting_items,
		"characters": cfg_characters,
		"weapons": cfg_weapons,
		"char_effects": cfg_char_effects,
		"all_char_effects": cfg_all_char_effects,
		"more_double": cfg_more_double,
		"rename": cfg_rename,
		"force_items": cfg_force_items,
		"chaos": cfg_chaos and not cfg_tier_chaos,
		"tier_chaos": cfg_tier_chaos,
		"w_rename": cfg_w_rename,
		"weapon_mode": cfg_weapon_mode,
		"w_item_effects": cfg_w_item_effects,
		"w_low_tiers": cfg_w_low_tiers,
		"w_any_start": cfg_w_any_start,
		"w_avg": cfg_w_avg,
		"w_variance": cfg_w_variance,
		"w_effects": cfg_w_effects,
		"avg": cfg_avg,
		"variance": cfg_variance,
		"triggers": cfg_triggers,
		"native_ratio": cfg_native_ratio,
	}


func save_settings() -> void:
	var data = get_cfg()
	data["version"] = VERSION
	data["enabled"] = enabled
	data["fixed_seed"] = cfg_fixed_seed
	data["seed"] = cfg_seed
	data["font_scale"] = cfg_font_scale
	var dir = Directory.new()
	var dir_path = SETTINGS_PATH.get_base_dir()
	if not dir.dir_exists(dir_path):
		dir.make_dir_recursive(dir_path)
	var file = File.new()
	if file.open(SETTINGS_PATH, File.WRITE) != OK:
		ModLoaderLog.error("Failed to save settings", MOD_ID)
		return
	file.store_string(JSON.print(data, "\t"))
	file.close()


func _load_settings() -> void:
	var file = File.new()
	if not file.file_exists(SETTINGS_PATH):
		return
	if file.open(SETTINGS_PATH, File.READ) != OK:
		return
	var parsed = JSON.parse(file.get_as_text())
	file.close()
	if parsed.error != OK or not parsed.result is Dictionary:
		return
	apply_settings(parsed.result)
	cfg_font_scale = int(clamp(int(parsed.result.get("font_scale", 100)), 80, 125))


# 设置字典 -> 字段（读取本地设置与"导入设置"共用；缺少的字段取默认值）
func apply_settings(d: Dictionary) -> void:
	enabled = bool(d.get("enabled", true))
	cfg_items = bool(d.get("items", true))
	cfg_starting_items = bool(d.get("starting_items", false))
	cfg_characters = bool(d.get("characters", false))
	cfg_weapons = bool(d.get("weapons", false))
	cfg_char_effects = bool(d.get("char_effects", false))
	cfg_all_char_effects = bool(d.get("all_char_effects", false))
	cfg_more_double = bool(d.get("more_double", false))
	cfg_rename = bool(d.get("rename", true))
	cfg_force_items = bool(d.get("force_items", false))
	cfg_tier_chaos = bool(d.get("tier_chaos", false))
	cfg_chaos = bool(d.get("chaos", false)) and not cfg_tier_chaos
	cfg_w_rename = bool(d.get("w_rename", true))
	cfg_weapon_mode = "effects" if str(d.get("weapon_mode", "deep")) == "effects" else "deep"
	cfg_w_item_effects = bool(d.get("w_item_effects", true))
	cfg_w_low_tiers = bool(d.get("w_low_tiers", false))
	cfg_w_any_start = bool(d.get("w_any_start", true))
	cfg_w_avg = int(clamp(int(d.get("w_avg", 100)), 50, 250))
	cfg_w_variance = int(clamp(int(d.get("w_variance", 100)), 50, 250))
	cfg_w_effects = int(clamp(int(d.get("w_effects", 125)), 50, 250))
	cfg_avg = int(clamp(int(d.get("avg", 100)), 50, 250))
	cfg_variance = int(clamp(int(d.get("variance", 100)), 50, 250))
	cfg_triggers = int(clamp(int(d.get("triggers", 125)), 50, 250))
	cfg_native_ratio = int(clamp(int(d.get("native_ratio", 0)), 0, 100))
	cfg_fixed_seed = bool(d.get("fixed_seed", false))
	cfg_seed = int(d.get("seed", 0))


# 导出 / 导入设置：分享码 = "AA2:" + 种子 + ":" + Base64(deflate(JSON))，种子为空 = 不固定种子；
# JSON 与本地设置文件的字段相同（不含种子）
const SHARE_PREFIX = "AA2:"


func export_settings_code() -> String:
	var data = get_cfg()
	data["enabled"] = enabled
	var body = Marshalls.raw_to_base64(JSON.print(data).to_utf8().compress(File.COMPRESSION_DEFLATE))
	return SHARE_PREFIX + (str(cfg_seed) if cfg_fixed_seed else "") + ":" + body


# 成功返回 true；无法识别的文本不改动任何设置
func import_settings_code(code: String) -> bool:
	code = code.strip_edges()
	if not code.begins_with(SHARE_PREFIX):
		return false
	var parts = code.substr(SHARE_PREFIX.length()).split(":")
	if parts.size() != 2 or (parts[0] != "" and not parts[0].is_valid_integer()):
		return false
	var raw = Marshalls.base64_to_raw(parts[1])
	if raw.empty():
		return false
	var parsed = JSON.parse(raw.decompress_dynamic(1024 * 1024, File.COMPRESSION_DEFLATE).get_string_from_utf8())
	if parsed.error != OK or not parsed.result is Dictionary or not parsed.result.has("items"):
		return false
	var d = parsed.result
	d["fixed_seed"] = parts[0] != ""
	d["seed"] = int(parts[0]) if parts[0] != "" else cfg_seed
	apply_settings(d)
	save_settings()
	return true


# ============================================================
# 本地化（运行时解析 CSV）
# ============================================================
func _register_translations() -> void:
	var file = File.new()
	if not file.file_exists(CSV_PATH) or file.open(CSV_PATH, File.READ) != OK:
		ModLoaderLog.error("i18n csv not found: " + CSV_PATH, MOD_ID)
		return
	var lines: PoolStringArray = file.get_as_text().split("\n", false)
	file.close()
	if lines.size() < 2:
		return
	var header = _parse_csv_line(lines[0].strip_edges())
	var locales = []
	var translations = {}
	for i in range(1, header.size()):
		var locale = header[i].strip_edges()
		locales.push_back(locale)
		var t = Translation.new()
		t.locale = locale
		translations[locale] = t
	for li in range(1, lines.size()):
		var row = _parse_csv_line(lines[li].strip_edges())
		if row.size() < 2 or row[0].strip_edges() == "":
			continue
		for i in range(1, min(row.size(), header.size())):
			var value = row[i].c_unescape()
			if value == "":
				value = row[1].c_unescape()
			translations[locales[i - 1]].add_message(row[0].strip_edges(), value)
	for locale in locales:
		TranslationServer.add_translation(translations[locale])


static func _parse_csv_line(line: String) -> PoolStringArray:
	var result = PoolStringArray()
	var current = ""
	var in_quotes = false
	var i = 0
	while i < line.length():
		var ch = line[i]
		if in_quotes:
			if ch == "\"":
				if i + 1 < line.length() and line[i + 1] == "\"":
					current += "\""
					i += 1
				else:
					in_quotes = false
			else:
				current += ch
		else:
			if ch == "\"":
				in_quotes = true
			elif ch == ",":
				result.append(current)
				current = ""
			else:
				current += ch
		i += 1
	result.append(current)
	return result


# ============================================================
# 本局生命周期
# ============================================================

# 选择武器界面：提前生成本局内容，界面上直接显示重组后的武器（与角色）；难度确认时沿用（设置未变时）
var _prepared_sig = null


func _run_sig() -> String:
	return JSON.print([enabled, get_cfg(), cfg_fixed_seed, cfg_seed])


func prepare_selection() -> void:
	if _online_client():
		online.request_state()
		apply_host_payload()
		return
	if _prepared_sig == _run_sig():
		return
	_prepared_sig = null
	start_new_run()
	_prepared_sig = _run_sig()


# 回到角色选择（换角色）：撤销提前生成的内容
func cancel_selection() -> void:
	if _online_client():
		return
	if _prepared_sig != null:
		_prepared_sig = null
		on_menu_reset()


# 设置弹窗关闭：选择武器界面已提前生成时按新设置重新生成；重新生成了返回 true
func on_settings_closed() -> bool:
	if _prepared_sig != null and _prepared_sig != _run_sig():
		_prepared_sig = null
		prepare_selection()
		return true
	return false


# 重组道具的统计行：原版本身统计这个道具 ID 的（警戒戒指……）不显示（原版仍会按 ID 往里加别的数），
# 其余取第一条正面的可统计条款（材料 / 回复 / 伤害 / 属性），由 runtime 记录
func aa_tracking_text(id_hash: int, effects: Array) -> String:
	var rd = _autoload("RunData")
	if rd != null and rd.init_tracked_items.has(id_hash):
		return "[EMPTY]"
	for e in effects:
		if e is TriggerEffect and e.value > 0 and Catalog.TRACK_TEXTS.has(e.payload):
			return Catalog.TRACK_TEXTS[e.payload]
	return "[EMPTY]"


# 任意初始武器：本局角色初始武器最常见的稀有度中的全部已解锁武器
func any_start_weapons(character) -> Array:
	if active_state == null or not bool(active_state.cfg.get("weapons", false)) or not bool(active_state.cfg.get("w_any_start", false)):
		return []
	# 稀有度取原角色初始武器中最常见的那个（并列时取较低的）
	var counts = {}
	for w in character.starting_weapons:
		counts[w.tier] = counts.get(w.tier, 0) + 1
	var best = 0
	var best_n = -1
	for t in [0, 1, 2, 3]:
		if counts.get(t, 0) > best_n:
			best = t
			best_n = counts.get(t, 0)
	var tiers = [best]
	var isvc = _autoload("ItemService")
	var pd = _autoload("ProgressData")
	# 角色的武器类型限制（无法使用近战 / 远程武器）：开局同样不能选
	var banned_types = {}
	for e in character.effects:
		if e.value > 0 and e.custom_key == "":
			if e.key == "no_melee_weapons":
				banned_types[WeaponType.MELEE] = true
			elif e.key == "no_ranged_weapons":
				banned_types[WeaponType.RANGED] = true
	var out = []
	var inactive = inactive_set_members()
	for w in isvc.weapons:
		if banned_types.has(w.type):
			continue
		if w.tier in tiers and w.can_be_looted and (pd == null or pd.weapons_unlocked.has(w.weapon_id_hash)) and (is_native_resource(w) or w in _low_weapons) and not inactive.has(w):
			out.push_back(w)
	out.sort_custom(self, "_sort_by_name")
	return isvc.get_ordered_starting_weapons(out)


func _sort_by_name(a, b) -> bool:
	return tr(a.name) < tr(b.name)


# 难度确认、进入战斗前调用：生成并把已持有的角色 / 初始道具 / 初始武器换成生成版本
func start_new_run() -> void:
	register_effect_script()
	if _online_client():
		apply_host_payload()
		return
	# 选择武器界面已按相同设置提前生成：只把已持有的对象换成生成版本
	if _prepared_sig != null and _prepared_sig == _run_sig() and active_state != null:
		_prepared_sig = null
		_materialize_owned(_collect_owned())
		return
	_prepared_sig = null
	if not enabled or not (cfg_items or cfg_characters or cfg_weapons):
		restore()
		active_state = null
		return
	var s = cfg_seed if cfg_fixed_seed else (randi() % 999999999)
	var state = {"version": VERSION, "seed": s, "cfg": get_cfg()}
	var owned = _collect_owned()
	_activate(state)
	_materialize_owned(owned)


# 回到主菜单 / 新开一局前
func on_menu_reset() -> void:
	# 联机客户端：本局内容只跟随房主（房主撤销时会广播），本地的 RunData.reset 不撤销
	if _online_client():
		return
	_prepared_sig = null
	restore()
	active_state = null
	active_env = null
	if online != null:
		online.publish()


# 读档：按存档中的种子重建，并修复读档时丢失的触发条款
func on_resume(state: Dictionary) -> void:
	register_effect_script()
	if _online_client():
		apply_host_payload()
		return
	var aa = state.get("aa_state", null)
	if aa == null or not aa is Dictionary:
		restore()
		active_state = null
		return
	_activate(aa)
	_repair_loaded(state)


# kind：items = 只生成道具池；weapons = 只生成武器（预览当前页，不必两者都生成）
func preview_plan(p_seed: int, kind: String = "") -> Dictionary:
	var cfg = get_cfg()
	if kind == "items":
		cfg.weapons = false
		cfg.characters = false
	elif kind == "weapons":
		cfg.items = false
		cfg.characters = false
		cfg.weapons = true
	var gen = Generator.new(cfg, p_seed)
	var isvc = _autoload("ItemService")
	var low = _low_tier_weapons(cfg, isvc)
	var p = gen.generate(run_native(isvc.items), run_native(isvc.characters), [], run_native(isvc.weapons) + low)
	p["low_weapons"] = low
	return p


# 允许低级武器：补出的低级武器（未注册）
func _low_tier_weapons(cfg: Dictionary, isvc) -> Array:
	if not bool(cfg.get("weapons", false)) or not bool(cfg.get("w_low_tiers", false)):
		return []
	return Generator.WeaponGen.make_low_tiers(run_native(isvc.weapons))


# 注册补出的低级武器（商店、合成、存档按 ID 查找）；restore() 时移除
var _low_weapons: Array = []


func register_low_weapons(cfg: Dictionary) -> void:
	var isvc = _autoload("ItemService")
	if isvc == null or not _low_weapons.empty():
		return
	_low_weapons = _low_tier_weapons(cfg, isvc)
	for w in _low_weapons:
		isvc.weapons.push_back(w)


func _unregister_low_weapons() -> void:
	var isvc = _autoload("ItemService")
	if isvc != null:
		for w in _low_weapons:
			isvc.weapons.erase(w)
	_low_weapons = []


# 读档前：存档里的补出低级武器要能按 ID 找到
func pre_resume(state: Dictionary) -> void:
	if _online_client():
		return
	var aa = state.get("aa_state", null)
	if aa is Dictionary and aa.get("cfg") is Dictionary:
		register_low_weapons(aa.cfg)


# env：联机客户端传入房主的生成环境（角色按房主的列表，不读本地 RunData）；其余情况为 null，按本地记录
func _activate(state: Dictionary, env = null) -> void:
	restore()
	active_state = state.duplicate(true)
	var isvc = _autoload("ItemService")
	var rd = _autoload("RunData")
	var chars = []
	if env is Dictionary and env.get("chars") is Array:
		for id in env.chars:
			var native = _find(isvc.characters, str(id))
			if native != null and not native in chars:
				chars.push_back(native)
	else:
		for pd in rd.players_data:
			if pd.current_character != null:
				var native = _find(isvc.characters, pd.current_character.my_id)
				if native != null and not native in chars:
					chars.push_back(native)
	active_env = env.duplicate(true) if env is Dictionary else _capture_env(chars)
	var gen = Generator.new(state.cfg, int(state.seed))
	# 本局玩家角色的初始道具（角色效果里的初始 / 诅咒初始道具，开局可选的道具，以及驯兽师的所有宠物）
	# 本局不重组：初始道具与商店里的同 ID 道具一致，背包合并显示、存档（原版按 ID 缓存序列化）、独特限制都保持正确
	#（"重组初始道具"选项开启时照常重组：开局已持有的初始道具由 _materialize_owned 换成生成版本，同 ID 仍一致）
	if not bool(state.cfg.get("starting_items", false)):
		gen.run_excluded_ids = starting_item_ids(chars, run_native(isvc.items))
	# 本局所有玩家角色的偏好词条：重组后 T1–T3 每个稀有度都保证有带这些词条的道具
	for ch in chars:
		for t in ch.wanted_tags:
			if not t in gen.player_wanted_tags:
				gen.player_wanted_tags.push_back(t)
		gen.player_banned_ids += ch.banned_items
		# 禁用的道具组（吸血鬼禁用生命再生组）：单属性组同样作为禁用语义，偏好词条保底道具不会落在被禁的组里
		#（否则"想要的词条"抽取时该档全被禁，原版会退回不检查禁用的备用池）
		for g in ch.banned_item_groups:
			var need = Catalog.GROUP_STATS.get(g, [])
			if need.size() == 1 and not need[0] in ch.wanted_tags and not need[0] in gen.player_ban_sems:
				gen.player_ban_sems.push_back(need[0])
		for id in ch.banned_items:
			var it = _find(isvc.items, id)
			if it != null:
				for sem in gen.ban_reasons(it.effects):
					if not sem in ch.wanted_tags and not sem in gen.player_ban_sems:
						gen.player_ban_sems.push_back(sem)
	# 本局角色锁定的进化路线：只对一边有意义的效果可以出现在普通道具上
	for ch in chars:
		for e in ch.effects:
			if e.key in ["meca_only", "dual_evolution"] and not 1 in gen.run_sides:
				gen.run_sides.push_back(1)
			if e.key in ["mutant_only", "dual_evolution"] and not -1 in gen.run_sides:
				gen.run_sides.push_back(-1)
	register_low_weapons(state.cfg)
	plan = gen.generate(run_native(isvc.items), run_native(isvc.characters), native_only(chars), run_native(isvc.weapons) + _low_weapons)
	_gen = gen
	var rename = bool(state.cfg.get("rename", true))
	for id in plan.items:
		var res = _find(isvc.items, id)
		if res != null:
			var p = plan.items[id]
			_backup(res)
			res.effects = p.effects
			res.tags = p.tags
			res.tracking_text = aa_tracking_text(res.my_id_hash, p.effects)
			# 原版的"限制 (N)"/"独特"属于原道具，不继承到重组后的道具上；带设定值型角色效果的道具为独特
			# 成长型道具带限制 (X)
			res.max_nb = 1 if p.get("unique", false) else int(p.get("limit", -1))
			# 价格不再继承原道具：用本次生成的价格（同稀有度原版价格分布）
			if int(p.get("price", 0)) > 0:
				res.value = int(p.price)
			# 金鱼 / 沙漏 / 镜子在原版"用后 / 移除时变成另一件道具"：重组后不再继承
			res.replaced_by = null
			if p.get("fossil", false):
				# 化石：名称固定为"化石：<原名>"（与原版化石一致，不论是否开启重命名）
				res.name = tr("AA_FOSSIL_NAME_FMT").replace("{0}", tr(_backups[res.get_instance_id()].name))
			elif rename:
				res.name = _compose_name(p.adj, _backups[res.get_instance_id()].name)
			# 究极混沌：新稀有度与随机图标
			if p.has("tier"):
				res.tier = int(p.tier)
			if p.has("icon"):
				res.icon = p.icon
	for id in plan.characters:
		var res = _find(isvc.characters, id)
		if res != null:
			var p = plan.characters[id]
			_backup(res)
			res.effects = p.effects
			if rename:
				res.name = _compose_name(p.adj, _backups[res.get_instance_id()].name)
	var w_rename = bool(state.cfg.get("w_rename", true))
	for id in plan.weapons:
		var res = _find(isvc.weapons, id)
		if res != null:
			_backup(res)
			var pw = plan.weapons[id]
			res.effects = pw.effects
			if w_rename and pw.has("adj"):
				res.name = _compose_name(pw.adj, _backups[res.get_instance_id()].name)
			if pw.has("stats"):
				res.stats = pw.stats
			if pw.has("sets"):
				res.sets = pw.sets
			# 深度重组：价格重新抽样
			if int(pw.get("price", 0)) > 0:
				res.value = int(pw.price)
	_rebuild_groups_and_bans(isvc)
	# 商店的分档池在本局开始时（RunData.reset）已按原稀有度建好：稀有度改变后重建
	# 生成了新化石：原版化石移出商店池（见 extensions/singletons/item_service.gd）
	if (bool(state.cfg.get("chaos", false)) or bool(state.cfg.get("tier_chaos", false)) or not _low_weapons.empty() or has_fossils()) and isvc.has_method("init_unlocked_pool"):
		isvc.init_unlocked_pool()
	triggers_dirty = true
	if online != null:
		online.publish()
	ModLoaderLog.info("Activated seed %d: %d items, %d characters, %d weapons" % [int(state.seed), plan.items.size(), plan.characters.size(), plan.weapons.size()], MOD_ID)


# ============================================================
# 联机（BrotatoOnline）：客户端按房主的状态与环境重建本局内容，见 aa/online_sync.gd
# ============================================================
func _online_client() -> bool:
	return online != null and online.is_client()


# 生成依赖的本地环境：角色、启用的套组、诅咒 / 进化开关（1.2.0.5）、地图（水坑相关条件）
func _capture_env(chars: Array) -> Dictionary:
	var pd = _autoload("ProgressData")
	var rd = _autoload("RunData")
	var ids = []
	for ch in chars:
		ids.push_back(ch.my_id)
	var env = {"chars": ids}
	if pd != null:
		env["updates"] = pd.active_update_data.duplicate()
		if "active_dlc_stats" in pd:
			env["dlc_stats"] = pd.active_dlc_stats.duplicate()
	if rd != null:
		env["zone"] = int(rd.current_zone)
	return env


func _push_env(env: Dictionary) -> Array:
	var pd = _autoload("ProgressData")
	var rd = _autoload("RunData")
	var has_stats = "active_dlc_stats" in pd
	var saved = [pd.active_update_data, pd.active_dlc_stats if has_stats else null, rd.current_zone]
	if env.get("updates") is Array:
		pd.active_update_data = env.updates.duplicate()
	if has_stats and env.get("dlc_stats") is Array:
		pd.active_dlc_stats = env.dlc_stats.duplicate()
	if env.has("zone"):
		rd.current_zone = int(env.zone)
	return saved


func _pop_env(saved: Array) -> void:
	var pd = _autoload("ProgressData")
	var rd = _autoload("RunData")
	pd.active_update_data = saved[0]
	if saved[1] != null:
		pd.active_dlc_stats = saved[1]
	rd.current_zone = saved[2]


# 客户端：收到房主内容时、以及本地本该生成的时机（进入选择武器界面、开局、读档）调用；内容未变时不重复重建
func apply_host_payload() -> void:
	if online == null or not online.has_host_payload:
		return
	_prepared_sig = null
	var p = online.host_payload
	var state = p.get("state") if p is Dictionary else null
	if not state is Dictionary or not state.get("cfg") is Dictionary:
		_host_sig = null
		if active_state != null:
			restore()
			active_state = null
			active_env = null
		return
	var env = p.get("env") if p.get("env") is Dictionary else {}
	var sig = JSON.print([state.get("seed"), state.cfg, env])
	if sig == _host_sig and active_state != null:
		return
	register_effect_script()
	var owned = _collect_owned()
	var saved = _push_env(env)
	_activate(state, env)
	_pop_env(saved)
	_materialize_owned(owned)
	_host_sig = sig


# 客户端离开联机：撤销按房主内容重建的资源（之后回到主菜单 / 单人游戏按本地设置）
func leave_host_content() -> void:
	_host_sig = null
	_prepared_sig = null
	if active_state != null:
		restore()
		active_state = null
		active_env = null


# 原版的"道具组"（角色整组禁用）与角色的禁用道具都按道具 ID 写死。重组后：
#   道具组 = 未重组的原成员 + 主属性满足该组属性的生成道具
#   角色禁用 = 未重组的原禁用道具 + 与"被禁用原版道具的语义主属性"相同的生成道具
#   （例如魔像禁用了触手、圣杯等回血道具 -> 禁用主效果为回血的生成道具）
func _rebuild_groups_and_bans(isvc) -> void:
	if plan.items.empty() or _gen == null:
		return
	_groups_backup = isvc.item_groups
	var groups = {}
	for g in _groups_backup:
		var members = []
		for id in _groups_backup[g]:
			if not plan.items.has(id):
				members.push_back(id)
		var need = Catalog.GROUP_STATS.get(g, [])
		if not need.empty():
			for id in plan.items:
				var ok = true
				for st in need:
					if not st in plan.items[id].main_stats:
						ok = false
				if ok:
					members.push_back(id)
		groups[g] = members
	isvc.item_groups = groups
	for ch in isvc.characters:
		var orig_banned: Array = ch.banned_items
		# 武器栏被规则限定的角色（独臂、野兽大师、公牛、多面手、宝宝……）：不出现"+武器栏"道具
		var slot_rule = false
		for e in ch.effects:
			if e.key == "weapon_slot" or e.key == "weapon_slot_upgrades":
				slot_rule = true
		var extra = []
		if slot_rule:
			for id in plan.items:
				if "weapon_slot" in plan.items[id].main_stats:
					extra.push_back(id)
		if orig_banned.empty() and extra.empty():
			continue
		var semantics = []
		var kept = []
		for id in orig_banned:
			if plan.items.has(id):
				var orig = _find(isvc.items, id)
				var b = _backups.get(orig.get_instance_id()) if orig != null else null
				if b != null:
					for sem in _gen.ban_reasons(b.effects):
						# 角色想要的词条优先：不会因为某件被禁道具恰好以它为主属性而禁掉整类（例如幽灵想要闪避）
						if not sem in semantics and not sem in ch.wanted_tags:
							semantics.push_back(sem)
			else:
				kept.push_back(id)
		for id in plan.items:
			for sem in semantics:
				if sem in plan.items[id].main_stats and not id in kept:
					kept.push_back(id)
		for id in extra:
			if not id in kept:
				kept.push_back(id)
		_backup(ch)
		if not _backups[ch.get_instance_id()].has("banned_items"):
			_backups[ch.get_instance_id()]["banned_items"] = orig_banned
		ch.banned_items = kept


# 只重组原版（含 DLC）的道具 / 角色 / 武器：其他 mod 加入的内容不重组、不参与先验统计、也不作为机制来源，
# 照常留在道具池里。判断依据是资源来源目录（mod 的资源来自 mods-unpacked 或由脚本创建，没有原版路径）。
const NATIVE_RESOURCE_DIRS = ["res://items/", "res://dlcs/", "res://weapons/"]


static func is_native_resource(res) -> bool:
	if res == null:
		return false
	var path: String = res.resource_path
	for d in NATIVE_RESOURCE_DIRS:
		if path.begins_with(d):
			return true
	return false


static func native_only(arr: Array) -> Array:
	var out = []
	for r in arr:
		if is_native_resource(r):
			out.push_back(r)
	return out


# 1.2：ItemService.items / weapons / characters 包含所有已拥有 DLC 与更新的内容，不管本局是否启用了对应的物品套组。
# 本局的先验、机制来源与重组对象只取已启用的套组（未启用套组的内容不在商店池里，也不参与重组）；
# 不在任何更新套组里的原版内容（基础游戏、不可获得的"用后形态"等）照常保留
static func inactive_set_members() -> Dictionary:
	var out = {}
	var isvc = _autoload("ItemService")
	var pd = _autoload("ProgressData")
	if isvc == null or pd == null or not "update_data_list" in isvc:
		return out
	# 1.2.0.5：套组启用但关闭了诅咒 / 进化开关时，标了 required_dlc_stat 的内容同样不进池（ItemService.init_unlocked_pool）
	var dlc_stats = pd.active_dlc_stats if "active_dlc_stats" in pd else null
	for u in isvc.update_data_list:
		if u == null or u.item_set == null:
			continue
		var active = u.id in pd.active_update_data
		for field in ["items", "weapons", "characters", "meca_items", "mutant_items", "evolution_items"]:
			if field in u.item_set:
				for r in u.item_set.get(field):
					if not active or (dlc_stats != null and "required_dlc_stat" in r and r.required_dlc_stat != "" and not dlc_stats.has(r.required_dlc_stat)):
						out[r] = true
	return out


# 原版内容中属于本局已启用套组的部分
static func run_native(arr: Array) -> Array:
	var inactive = inactive_set_members()
	var out = []
	for r in native_only(arr):
		if not inactive.has(r):
			out.push_back(r)
	return out


func _compose_name(adj_key: String, native_name_key: String) -> String:
	return tr("AA_NAME_FMT").replace("{0}", tr(adj_key)).replace("{1}", tr(native_name_key))


static func _find(arr: Array, id: String):
	for r in arr:
		if r.my_id == id:
			return r
	return null


func _backup(res) -> void:
	var id = res.get_instance_id()
	if _backups.has(id):
		return
	var b = {"res": res, "effects": res.effects, "name": res.name}
	if res is ItemData:
		b.tags = res.tags
		b.value = res.value
		b.tracking_text = res.tracking_text
		b.max_nb = res.max_nb
		b.replaced_by = res.replaced_by
		b.tier = res.tier
		b.icon = res.icon
	if res is WeaponData:
		b.stats = res.stats
		b.sets = res.sets
		b.w_tier = res.tier
		b.w_value = res.value
	_backups[id] = b


func restore() -> void:
	# 商店分档池按稀有度建好后不会自己更新：稀有度被改过（混沌）或补过低级武器时，还原后要重建，
	# 否则之后不混沌的生成（关闭重组道具、返回角色选择、重新开始）会沿用混沌时的分档池（第 1 波刷出 T4 道具）
	var repool = not _low_weapons.empty() or has_fossils()
	for id in _backups:
		var b = _backups[id]
		var res = b.res
		if res == null or not is_instance_valid(res):
			continue
		res.effects = b.effects
		res.name = b.name
		if b.has("banned_items"):
			res.banned_items = b.banned_items
		if b.has("stats"):
			res.stats = b.stats
			res.sets = b.sets
			repool = repool or res.tier != b.w_tier
			res.tier = b.w_tier
			res.value = b.w_value
		if b.has("tags"):
			res.tags = b.tags
			res.value = b.value
			res.tracking_text = b.tracking_text
			res.max_nb = b.max_nb
			res.replaced_by = b.replaced_by
			repool = repool or res.tier != b.tier
			res.tier = b.tier
			res.icon = b.icon
	_backups.clear()
	_unregister_low_weapons()
	var isvc = _autoload("ItemService")
	if repool and isvc != null and isvc.has_method("init_unlocked_pool"):
		isvc.init_unlocked_pool()
	if _groups_backup != null:
		if isvc != null:
			isvc.item_groups = _groups_backup
		_groups_backup = null
	_gen = null
	plan = {}
	triggers_dirty = true


# 本局有被新化石替换的原版化石（被替换的原版化石不进商店池）
func has_fossils() -> bool:
	return not plan.get("replaced_fossils", []).empty()


func is_generated(res) -> bool:
	if plan.empty() or res == null:
		return false
	if res is WeaponData:
		return plan.weapons.has(res.my_id)
	if res is CharacterData:
		return plan.characters.has(res.my_id)
	return plan.items.has(res.my_id)


# 记录生成前已持有的对象和它们当前生效的效果数组
func _collect_owned() -> Array:
	var rd = _autoload("RunData")
	var owned = []
	for p in rd.get_player_count():
		var pd = rd.players_data[p]
		for it in pd.items:
			owned.push_back([p, it, it.effects])
		for w in pd.weapons:
			owned.push_back([p, w, w.effects])
	return owned


func _template_for(res):
	var isvc = _autoload("ItemService")
	if res is WeaponData:
		return _find(isvc.weapons, res.my_id) if plan.weapons.has(res.my_id) else null
	if res is CharacterData:
		return _find(isvc.characters, res.my_id) if plan.characters.has(res.my_id) else null
	return _find(isvc.items, res.my_id) if plan.items.has(res.my_id) else null


func _materialize_owned(owned: Array) -> void:
	var rd = _autoload("RunData")
	var touched = {}
	for o in owned:
		var p: int = o[0]
		var res = o[1]
		var old: Array = o[2]
		if res.is_cursed:
			continue
		var tmpl = _template_for(res)
		if tmpl == null:
			continue
		rd.unapply_effects_array(old, p)
		if res != tmpl:
			res.effects = tmpl.effects if res is WeaponData else _dup_effects(tmpl.effects)
			res.name = tmpl.name
			if res is WeaponData:
				res.stats = tmpl.stats
				res.sets = tmpl.sets
				res.tier = tmpl.tier
				res.value = tmpl.value
			if res is ItemData and not res is CharacterData:
				res.tags = tmpl.tags
				res.value = tmpl.value
				res.tracking_text = tmpl.tracking_text
				res.max_nb = tmpl.max_nb
				res.replaced_by = tmpl.replaced_by
				res.tier = tmpl.tier
				res.icon = tmpl.icon
		rd.apply_item_effects(res, p)
		touched[p] = true
	for p in touched:
		rd.update_sets(p)
		rd.update_item_related_effects(p)
		LinkedStats.reset_player(p)
	triggers_dirty = true


# 驯兽师（角色效果 beast_master_effect）：所有宠物道具都不重组
static func starting_item_ids(chars: Array, items: Array = []) -> Array:
	var ids = []
	for ch in chars:
		for e in ch.effects:
			if e.key == "beast_master_effect":
				for it in items:
					if "pet" in it.tags and not it.my_id in ids:
						ids.push_back(it.my_id)
		for e in ch.effects:
			if e.custom_key in ["starting_item", "cursed_starting_item"] and not e.key in ids:
				ids.push_back(e.key)
		for it in ch.starting_items:
			if it != null and not it.my_id in ids:
				ids.push_back(it.my_id)
	return ids


static func _dup_effects(effects: Array) -> Array:
	var out = []
	for e in effects:
		out.push_back(e.duplicate())
	return out


# 读档后的修复：启动时存档可能在本 mod 注册效果脚本之前就被反序列化，触发条款会丢失。
# 只补回缺失的触发条款（诅咒物品按诅咒系数增强），其余效果保持存档原样（例如已消失的一次性效果不会被补回）。
func _repair_loaded(state: Dictionary) -> void:
	var rd = _autoload("RunData")
	_restore_mutated(rd)
	for pd in rd.players_data:
		for it in pd.items:
			_repair_item(it)
		# 武器上的触发条款（引入道具效果）同样会在读档时丢失
		for w in pd.weapons:
			_repair_item(w)
	for list in rd.locked_shop_items:
		for entry in list:
			if entry[0] is ItemParentData:
				_repair_item(entry[0])
	if state.has("shop_items") and state.shop_items is Array:
		for list in state.shop_items:
			for entry in list:
				if entry is Array and entry.size() > 0 and entry[0] is ItemParentData:
					_repair_item(entry[0])
	triggers_dirty = true


func _repair_item(it) -> void:
	var tmpl = _template_for(it)
	if tmpl == null or tmpl == it:
		return
	# 异变过的道具：触发条款已按异变记录还原（异变可能删掉了某条负面条款），不再按模板补回
	if it.has_meta("aa_mutation_record"):
		return
	it.name = tmpl.name
	if it is ItemData and not it is CharacterData:
		it.tags = tmpl.tags
		it.value = tmpl.value
		it.tracking_text = tmpl.tracking_text
		it.max_nb = tmpl.max_nb
		it.replaced_by = tmpl.replaced_by
		it.tier = tmpl.tier
		it.icon = tmpl.icon
	var has_trigger = false
	for e in it.effects:
		if e is TriggerEffect:
			has_trigger = true
	if has_trigger:
		return
	var dlc = null
	var pd = _autoload("ProgressData")
	var isvc = _autoload("ItemService")
	if it.is_cursed and pd != null and isvc != null and "abyssal_terrors" in pd.active_update_data:
		dlc = isvc.get_dlc_data_by_id("abyssal_terrors")
	var new_effects = it.effects.duplicate()
	for e in tmpl.effects:
		if e is TriggerEffect:
			var ne = e.duplicate()
			if it.is_cursed and dlc != null and dlc.has_method("_boost_effect_value_positively"):
				ne.value = dlc._boost_effect_value_positively(ne, it.curse_factor)
			new_effects.push_back(ne)
	it.effects = new_effects
	it.name = tmpl.name


# ============================================================
# 异变（史前惧兽）：原版把道具（含重组道具）上的一条正面效果复制到肿瘤上，触发条款同样会被复制、按异变系数缩放并参与合并；
# 异变也可能删掉重组道具上的一条负面条款。肿瘤不是重组道具、没有模板，异变过的道具与模板也不再一致，
# 读档时丢失的触发条款无法按模板修复：每次异变后把这些道具上的触发条款记入 aa_state（随存档保存），读档时按记录补回
# ============================================================
const TUMOR_ID = "item_tumor"


func record_mutations(player_index: int) -> void:
	if active_state == null:
		return
	var rd = _autoload("RunData")
	var entries = []
	for it in rd.players_data[player_index].items:
		if it.my_id == TUMOR_ID or it.is_mutant:
			var clauses = []
			for e in it.effects:
				if e is TriggerEffect:
					clauses.push_back(e.serialize())
			entries.push_back([it.my_id, clauses])
	if not active_state.get("mutated") is Dictionary:
		active_state["mutated"] = {}
	active_state.mutated[str(player_index)] = entries


# 读档：按记录补回肿瘤与异变道具上丢失的触发条款（同 ID 的多件按持有顺序对应）
func _restore_mutated(rd) -> void:
	var rec = active_state.get("mutated", {}) if active_state != null else {}
	if not rec is Dictionary:
		return
	for p in rd.get_player_count():
		var entries: Array = rec.get(str(p), []).duplicate()
		for it in rd.players_data[p].items:
			if not (it.my_id == TUMOR_ID or it.is_mutant):
				continue
			var idx = -1
			for i in entries.size():
				if entries[i][0] == it.my_id:
					idx = i
					break
			if idx < 0:
				continue
			var clauses: Array = entries[idx][1]
			entries.remove(idx)
			it.set_meta("aa_mutation_record", true)
			var has_trigger = false
			for e in it.effects:
				if e is TriggerEffect:
					has_trigger = true
			if has_trigger or clauses.empty():
				continue
			var effects = it.effects.duplicate()
			for d in clauses:
				var e = TriggerEffect.new()
				e.deserialize_and_merge(d)
				effects.push_back(e)
			it.effects = effects


# ============================================================
# 商店阶段扳机（刷新 / 购买）：只允许永久属性与材料
# ============================================================
# item：本次获得的道具（"获得提升 [属性] 的道具时"按道具上的正面属性行匹配，同原版雪球）
func fire_shop(event: String, player_index: int, item = null) -> void:
	if active_state == null:
		return
	var rd = _autoload("RunData")
	var sources = []
	sources += rd.get_player_items_ref(player_index)
	sources += rd.get_player_weapons_ref(player_index)
	for src in sources:
		for e in src.effects:
			if not e is TriggerEffect or e.trigger != event:
				continue
			if event == "buy_stat" and not _item_raises(item, e.stat):
				continue
			# 每 N 次刷新 / 购买（ponytail: 计数不存档，读档后从 0 开始）
			if e.param > 1:
				e.shop_count += 1
				if e.shop_count < e.param:
					continue
				e.shop_count = 0
			if e.chance < 100 and randf() * 100.0 >= e.chance:
				continue
			match e.payload:
				"perm_stat":
					rd.add_stat(Keys.generate_hash(e.stat), e.value, player_index)
					LinkedStats.reset_player(player_index)
				"grant":
					if e.grant != null:
						e.scaled_grant().apply(player_index)
						Utils.reset_stat_cache(player_index)
						rd._are_player_stats_dirty[player_index] = true
						LinkedStats.reset_player(player_index)
				"gold":
					rd.add_gold(e.value, player_index)
				"rand_stats":
					for _i in max(0, e.value):
						rd.add_stat(rd.get_random_primary_stats(), 1, player_index)
					LinkedStats.reset_player(player_index)


static func _item_raises(item, stat: String) -> bool:
	if item == null or stat == "":
		return false
	for e in item.effects:
		if e.key == stat and e.custom_key == "" and e.value > 0 and not e is TriggerEffect:
			return true
	return false


# ============================================================
# 设置按钮：挂在角色 / 武器 / 难度选择界面的返回按钮旁
# ============================================================
const UI_SCENE = MOD_DIR + "ui/settings_ui.tscn"
const FONT_26_PATH = "res://resources/fonts/actual/base/font_26.tres"


static func add_config_button(screen: Node) -> void:
	if screen == null or not screen.is_inside_tree():
		return
	var back_button = screen.get_node_or_null("%BackButton")
	if back_button == null or back_button.has_node("AutoAnthonyBtn"):
		return
	var btn = Button.new()
	btn.name = "AutoAnthonyBtn"
	btn.text = TranslationServer.translate("AA_BTN_OPEN")
	btn.rect_min_size = Vector2(200, 50)
	btn.focus_mode = Control.FOCUS_ALL
	btn.add_font_override("font", load(FONT_26_PATH))
	place_config_button(back_button, btn)
	btn.connect("pressed", get_mod(), "open_settings", [screen])


func open_settings(screen: Node) -> void:
	var scene = load(UI_SCENE)
	if scene == null or screen == null:
		return
	var ui = scene.instance()
	var layer = CanvasLayer.new()
	layer.layer = 100
	screen.get_tree().current_scene.add_child(layer)
	layer.add_child(ui)
	ui.connect("tree_exited", layer, "queue_free")


# ============================================================
# 按钮定位（兼容 cave-modtools、OneItemToRuleThemAll 等挂在返回按钮旁的 mod 按钮）
# ============================================================
static func place_config_button(back_button: Node, btn: Button) -> void:
	if back_button == null or btn == null:
		return
	back_button.add_child(btn)
	var left_neighbour: Button = null
	var max_right: float = -1.0
	for child in back_button.get_children():
		if child is Button and child != btn and child.is_inside_tree():
			var right: float = child.rect_position.x + child.rect_size.x
			if right > max_right:
				max_right = right
				left_neighbour = child
	var base_x: float = back_button.rect_size.x
	if left_neighbour != null:
		base_x = left_neighbour.rect_position.x + left_neighbour.rect_size.x
	btn.rect_position = Vector2(base_x + 18.0, 0.0)
	if left_neighbour != null:
		btn.focus_neighbour_left = btn.get_path_to(left_neighbour)
	else:
		btn.focus_neighbour_left = btn.get_path_to(back_button)
