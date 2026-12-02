extends SceneTree

# 武器选择界面性能（非测试）：godot --no-window --path 1.2.0.5 -s res://mods/tests/BetterCodex/prof_select.gd
# 逻辑在 prof_select_cases.gd（本文件不能引用游戏的 class_name / autoload）

func _initialize() -> void:
	yield(self, "idle_frame")
	yield(self, "idle_frame")
	var p = load("res://mods/tests/BetterCodex/prof_select_cases.gd").new()
	var r = p.run(self)
	if r is GDScriptFunctionState:
		yield(r, "completed")
	quit()
