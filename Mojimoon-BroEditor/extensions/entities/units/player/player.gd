extends "res://entities/units/player/player.gd"

# 自定义武器导入的战斗贴图：武器实例加入场景（_ready 已记下原贴图）后替换，并锁定——
# 原版在攻击后会用多种方式换回原版贴图（碳弓的箭、燃烧瓶 / 吹箭等投掷时的贴图、连枷 / 鞭子动画里的贴图轨道、
# 冷却贴图等），这里监听 Sprite 的 texture_changed，一变就换回导入的贴图。
# 幽灵武器的描边精灵是原版形状，清空其贴图。


func add_weapon(weapon: WeaponData, pos: int) -> void:
	.add_weapon(weapon, pos)
	var m = get_node_or_null("/root/ModLoader/Mojimoon-BroEditor")
	var tex = m.weapon_sprite(weapon) if m != null else null
	if tex == null or current_weapons.empty():
		return
	var inst = current_weapons.back()
	if not is_instance_valid(inst) or not "_original_sprite" in inst or not inst.sprite is Sprite:
		return
	inst._original_sprite = tex
	inst.update_sprite(tex)
	inst.sprite.texture = tex
	if not inst.sprite.is_connected("texture_changed", self, "_be_keep_weapon_sprite"):
		var _c = inst.sprite.connect("texture_changed", self, "_be_keep_weapon_sprite", [inst.sprite, tex])
	if "outline_sprite" in inst and is_instance_valid(inst.outline_sprite):
		inst.outline_sprite.texture = null


func _be_keep_weapon_sprite(spr: Sprite, tex: Texture) -> void:
	if is_instance_valid(spr) and spr.texture != tex:
		spr.texture = tex
