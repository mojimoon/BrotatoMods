extends "res://ui/menus/run/difficulty_selection/difficulty_selection.gd"

# 角色面板右侧加角色信息（BetterCodex/ui/char_info.gd，见 mod_main.add_char_info）


func _ready() -> void:
	var m = get_node_or_null("/root/ModLoader/Mojimoon-BetterCodex")
	if m != null:
		m.add_char_info(_character_panel)
