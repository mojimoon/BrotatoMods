extends SceneTree

# 截图检查 DPS 行的布局（需要窗口）：godot --path <游戏目录> -s res://mods/tests/BetterCodex/shot_dps.gd，输出到 BC_SHOT_DIR

func _initialize() -> void:
	yield(self, "idle_frame")
	yield(self, "idle_frame")
	var r = load("res://mods/tests/BetterCodex/shot_dps_cases.gd").new().run(self, OS.get_environment("BC_SHOT_DIR"))
	if r is GDScriptFunctionState:
		yield(r, "completed")
	quit()
