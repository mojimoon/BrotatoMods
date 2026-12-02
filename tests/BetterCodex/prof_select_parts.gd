extends SceneTree
func _initialize() -> void:
	yield(self, "idle_frame")
	yield(self, "idle_frame")
	var p = load("res://mods/tests/BetterCodex/prof_select_parts_cases.gd").new()
	var r = p.run(self)
	if r is GDScriptFunctionState:
		yield(r, "completed")
	quit()
