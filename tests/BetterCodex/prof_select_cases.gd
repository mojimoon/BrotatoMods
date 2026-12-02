extends Reference

var tree: SceneTree


func _ms(t0) -> String:
	return "%.1f ms" % ((OS.get_ticks_usec() - t0) / 1000.0)


func _frames(n: int, label: String):
	var times = []
	var last = OS.get_ticks_usec()
	for i in n:
		yield(tree, "idle_frame")
		var now = OS.get_ticks_usec()
		times.push_back((now - last) / 1000.0)
		last = now
	var sorted = times.duplicate()
	sorted.sort()
	var spikes = []
	for i in times.size():
		if times[i] > 30:
			spikes.push_back("#%d=%.0f" % [i, times[i]])
	print("%s: median %.1f ms, max %.1f, spikes>30ms %s" % [label, sorted[n / 2], sorted[n - 1], str(spikes)])


func run(t):
	tree = t
	var cases = load("res://mods/tests/BetterCodex/test_cases.gd").new()
	cases.tree = tree
	cases._unlock_everything()
	var m = tree.root.get_node_or_null("ModLoader/Mojimoon-BetterCodex")
	var ids = OS.get_environment("BC_CHARS").split(",", false) if OS.get_environment("BC_CHARS") != "" else PoolStringArray(["character_ghost", "character_well_rounded", "character_mutant"])
	for round_i in 2:
		for id in ids:
			cases._setup_player(id)
			RunData.current_zone = 0
			for path in ["res://ui/menus/run/weapon_selection.tscn", "res://ui/menus/run/difficulty_selection/difficulty_selection.tscn"]:
				var t0 = OS.get_ticks_usec()
				var scene = load(path).instance()
				var t1 = OS.get_ticks_usec()
				tree.root.add_child(scene)
				tree.current_scene = scene
				var t2 = OS.get_ticks_usec()
				var info = scene.find_node("BCCharacterInfo", true, false)
				print("[%d] %s %s: instance %s, add_child+_ready %s, info=%s" % [round_i, id, path.get_file(), "%.1f ms" % ((t1 - t0) / 1000.0), _ms(t1), str(info != null)])
				yield(_frames(150, "   150 frames"), "completed")
				if info != null and OS.get_environment("BC_CLICK") != "":
					var t3 = OS.get_ticks_usec()
					var c = info.extras.item
					if c.wanted_tags.size() > 0:
						info._on_tag(c.wanted_tags[0])
					else:
						info._on_banned(c, null)
					print("   click (tag / banned filter): " + _ms(t3))
					yield(_frames(10, "   after click"), "completed")
					if info.codex != null:
						info.codex._on_BackButton_pressed()
					yield(_frames(5, "   after close"), "completed")
				tree.current_scene = null
				tree.root.remove_child(scene)
				scene.free()
	if m != null and m.has_method("shop_codex_detach"):
		m.shop_codex_detach()
