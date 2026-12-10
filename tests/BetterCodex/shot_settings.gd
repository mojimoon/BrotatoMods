extends SceneTree

# 截图：图鉴设置弹窗（需要窗口），输出到 BC_SHOT_DIR/settings.png

func _initialize() -> void:
	yield(self, "idle_frame")
	yield(self, "idle_frame")
	TranslationServer.set_locale("zh")
	var codex = load("res://ui/menus/pages/menu_codex.tscn").instance()
	codex.name = "MenuCodex"
	root.add_child(codex)
	for i in 5:
		yield(self, "idle_frame")
	codex._bc_open_settings()
	for i in 5:
		yield(self, "idle_frame")
	var img = root.get_texture().get_data()
	img.flip_y()
	img.save_png(OS.get_environment("BC_SHOT_DIR") + "/settings.png")
	quit()
