extends "res://entities/units/player/player.gd"

# 自定义武器导入的战斗贴图：武器实例加入场景（_ready 已记下原贴图）后替换


func add_weapon(weapon: WeaponData, pos: int) -> void:
	.add_weapon(weapon, pos)
	var m = get_node_or_null("/root/ModLoader/Mojimoon-BroEditor")
	var tex = m.weapon_sprite(weapon) if m != null else null
	if tex == null or current_weapons.empty():
		return
	var inst = current_weapons.back()
	if is_instance_valid(inst) and "_original_sprite" in inst:
		inst._original_sprite = tex
		inst.update_sprite(tex)
