extends PanelContainer

# 武器 / 难度选择界面：当前角色的偏好标签、禁用道具、异变预览；点击标签 / 禁用道具打开图鉴并筛选
# 图鉴用 mod_main 持有的那个（与商店跳转共用、跨场景保留）：点开时才构建，之后内容不变就直接重开。
# 以前每个选择界面各建一个图鉴并在进入 1~2 秒后后台预构建，进界面时与之后都会卡一下（约 100 ms + 200~500 ms）

const MOD = "/root/ModLoader/Mojimoon-BetterCodex"
const EXTRAS = "res://mods-unpacked/Mojimoon-BetterCodex/ui/extras.gd"

var extras
var codex


func setup(character) -> void:
	name = "BCCharacterInfo"
	rect_min_size.x = 300
	size_flags_vertical = SIZE_EXPAND_FILL
	var sb = StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0.55)
	sb.set_corner_radius_all(8)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 12
	sb.content_margin_bottom = 12
	add_stylebox_override("panel", sb)
	var scroll = ScrollContainer.new()
	scroll.scroll_horizontal_enabled = false
	add_child(scroll)
	extras = _script(EXTRAS).new()
	scroll.add_child(extras)
	extras.reset_defaults()
	extras.mut_on = true
	extras.icon_size = 50	# 300 宽的面板一行放 5 个
	extras.show_item(character)
	extras.connect("tag_pressed", self, "_on_tag")
	extras.connect("banned_pressed", self, "_on_banned")


func _script(path: String) -> Resource:
	var m = get_node_or_null(MOD)
	return m.keep(path) if m != null else load(path)


func _codex():
	var m = get_node_or_null(MOD)
	if m != null:
		codex = m.shop_codex()
	elif codex == null or not is_instance_valid(codex):
		codex = load("res://ui/menus/pages/menu_codex.tscn").instance()
		codex.name = "MenuCodex"
		get_tree().current_scene.add_child(codex)
	codex.bc_player = 0
	codex.player_index = 0
	codex._pop()
	return codex


# 离开界面时图鉴还开着（一般不会）：关掉，不留在下一个场景上
func _exit_tree() -> void:
	if codex != null and is_instance_valid(codex) and codex.get("bc_persistent") and codex.visible:
		codex._on_BackButton_pressed()


# 偏好标签：一个临时筛选，包含带任一偏好标签的道具
func _on_tag(_tag: String) -> void:
	var c = extras.item
	var items = []
	for it in ItemService.items:
		for t in it.tags:
			if c.wanted_tags.has(t):
				items.push_back(it)
				break
	_codex().bc_temp_filter("%s · %s" % [tr(c.name), tr("BC_PREFERRED_TAGS")], items)


# 禁用道具：临时筛选（道具页）；BroEditor 按系列禁用的武器在武器页定位
func _on_banned(character, item) -> void:
	var Extras = _script(EXTRAS)
	var items = Extras.banned_items(character)
	if item is WeaponData or (item == null and items.empty()):
		var ws = Extras.banned_weapons(character)
		var w = item if item != null else (ws[0] if ws.size() > 0 else null)
		if w != null:
			_codex().bc_focus_item(w, "weapons")
		return
	_codex().bc_temp_filter("%s · %s" % [tr(character.name), tr("BC_BANNED_ITEMS")], items, item)
