extends Reference

# 异变预览的显示（商店描述末尾与图鉴的异变开关下共用）：分割线 + “异变可复制 x0.26” + 效果行 + “异变可清除” + 效果行
# with_later：另外列出异变不足阈值、到阈值才能复制的效果（“异变不足 (X/阈值)”）
# 商店描述按设置“显示风格”：旧版 = build（区块，效果行不动）；标准 / 简洁 = annotate：
#   标准：分割线后的“异变可复制”区块保留；“可清除”改为标在原效果行末尾的括号里
#   简洁：不加区块，原效果行末尾标“(可复制)”“(可清除)”“(异变不足)”（到阈值才能复制）
#   设置“异变显示不可复制 / 清除”：另外标“(异变不可复制 / 不可复制)”“(不可清除)”（不可清除只标负面效果：只有负面效果会被清除）
#   可复制、可清除为异变绿（MUTANT_COLOR），其余灰色

const Preview = preload("res://mods-unpacked/Mojimoon-BetterCodex/preview.gd")
const EFFECT_LINE = preload("res://items/global/effect_line.tscn")
const FONT = preload("res://resources/fonts/actual/base/font_smallest_text.tres")
const MUTANT_COLOR = Color("#d2ff5e")
const DIM_COLOR = Color(0.65, 0.65, 0.65)


# box 必须已经在场景树里（EffectLine 的 onready 变量在 _ready 后才有）
static func build(box: Control, item, evolution: int, player_index: int, with_later: bool = true, with_remove: bool = true, info = null) -> void:
	var sep = HSeparator.new()
	var line = StyleBoxLine.new()
	line.color = MUTANT_COLOR
	line.thickness = 1
	sep.add_stylebox_override("separator", line)
	sep.add_constant_override("separation", 14)
	box.add_child(sep)

	if info == null:
		info = Preview.mutation(item, evolution, with_later, player_index)
	var scale = " x" + str(stepify(Preview.mut_scale(evolution, player_index), 0.01))
	if info.copy.empty() and info.later.empty():
		box.add_child(_label(TranslationServer.translate("BC_NO_MUT_COPY"), DIM_COLOR))
	elif not info.copy.empty():
		box.add_child(_label(TranslationServer.translate("BC_MUT_COPY") + scale, MUTANT_COLOR))
		for e in info.copy:
			_add_effect(box, e, player_index)
	# 异变不足阈值：这些效果到阈值才能被复制
	if not info.later.empty():
		box.add_child(_label(TranslationServer.translate("BC_MUT_LOW").format([evolution, Preview.mut_threshold()]), DIM_COLOR))
		for e in info.later:
			_add_effect(box, e, player_index)
	# 诅咒（不能被异变）的道具与角色：效果仍可被复制，但不会被清除
	if with_remove and not info.remove.empty():
		box.add_child(_label(TranslationServer.translate("BC_MUT_REMOVE"), MUTANT_COLOR))
		for e in info.remove:
			_add_effect(box, e, player_index, true)


static func _label(text: String, color: Color) -> Label:
	var l = Label.new()
	l.text = text
	l.autowrap = true
	l.add_font_override("font", FONT)
	l.add_color_override("font_color", color)
	return l


static func _add_effect(box: Control, effect, player_index: int, removed: bool = false) -> void:
	var line = EFFECT_LINE.instance()
	box.add_child(line)
	line._display_effect(player_index, effect, true, true, removed)


# 商店描述（ItemDescription，已生成原版效果行）：按模式加区块与行末标记
static func annotate(desc, item, evolution: int, player_index: int, mode: String, show_no: bool) -> void:
	var box = desc.get_effects()
	var info = Preview.mutation(item, evolution, true, player_index)
	var pairs = _effect_lines(desc, box, item, info, player_index)	# 先记下原效果行（区块里的复制效果行不标）
	var pos = "#" + MUTANT_COLOR.to_html(false)	# 与“异变可复制”区块同一种异变绿
	var dim = "#" + DIM_COLOR.to_html(false)
	var tr = TranslationServer
	for pair in pairs:
		var line = pair[0]
		var st = info.status.get(pair[1])
		if st == null:
			continue
		var tags = []
		if mode == "brief":
			if st.copy == "yes":
				tags.push_back([tr.translate("BC_MUT_TAG_COPY"), pos])
			elif st.copy == "later":
				tags.push_back([tr.translate("BC_MUT_TAG_LOW"), dim])	# 到阈值才能复制
			elif show_no:
				tags.push_back([tr.translate("BC_MUT_TAG_NO_COPY"), dim])
		elif show_no and st.copy == "no":
			tags.push_back([tr.translate("BC_MUT_TAG_NO_COPY_LONG"), dim])
		if st.remove == "yes":
			tags.push_back([tr.translate("BC_MUT_TAG_REMOVE"), pos])
		elif st.remove == "no" and show_no:
			tags.push_back([tr.translate("BC_MUT_TAG_NO_REMOVE"), dim])
		var text = ""
		for t in tags:
			text += " [color=" + t[1] + "](" + t[0] + ")[/color]"
		if text != "":
			line.text_descr.bbcode_text += text
	if mode == "detail":
		build(box, item, evolution, player_index, true, false, info)


# 原效果行与效果的对应：[[EffectLine, 效果], ...]
# 原版的行记着 effect；ImprovedTooltips 改写后的行只有文字，按它自己生成每条效果的文字去匹配（找不到的效果不标）
static func _effect_lines(desc, box: Control, item, info: Dictionary, player_index: int) -> Array:
	var lines = []
	for line in box.get_children():
		if line.is_queued_for_deletion() or not "text_descr" in line:
			continue
		lines.push_back(line)
	var out = []
	var by_effect = false
	for line in lines:
		if "effect" in line and line.effect != null:
			by_effect = true
			out.push_back([line, line.effect])
	if by_effect:
		return out
	var text_node = Engine.get_main_loop().root.get_node_or_null("Text")
	if text_node == null or not text_node.has_method("_wl_get_effect_line") or not desc.has_method("_wl_get_origin"):
		return out
	var origin = desc._wl_get_origin(item)
	var used = {}
	for e in item.effects:
		if not info.status.has(e):
			continue
		var t = text_node._wl_get_effect_line(player_index, e, origin)
		var want = str(t.get("text", "")) if t is Dictionary else ""
		if want == "":
			continue
		for line in lines:
			if not used.has(line) and line.text_descr.bbcode_text == want:
				used[line] = true
				out.push_back([line, e])
				break
	return out
