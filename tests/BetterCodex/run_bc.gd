extends SceneTree

# -s 入口：autoload 与 ModLoader 就绪后再加载 test_cases.gd（本文件不能引用游戏的 class_name / autoload）

func _initialize() -> void:
	yield(self, "idle_frame")
	yield(self, "idle_frame")
	var script = load("res://mods/tests/BetterCodex/test_cases.gd")
	if script == null or not script.can_instance():	# 解析错误：直接退出，不要让 Godot 空转到超时
		printerr("test_cases.gd failed to compile")
		quit(2)
		return
	var cases = script.new()
	var result = cases.run(self)
	if result is GDScriptFunctionState:
		result = yield(result, "completed")
	quit(int(result))
