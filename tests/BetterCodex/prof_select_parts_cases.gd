extends Reference
func run(tree):
	var cases = load("res://mods/tests/BetterCodex/test_cases.gd").new()
	cases.tree = tree
	cases._unlock_everything()
	for id in ["character_ghost", "character_mutant", "character_ghost"]:
		cases._setup_player(id)
		var holder = Control.new()
		tree.root.add_child(holder)
		var c = RunData.players_data[0].current_character
		var t0 = OS.get_ticks_usec()
		var x = load("res://mods-unpacked/Mojimoon-BetterCodex/ui/extras.gd").new()
		var t1 = OS.get_ticks_usec()
		holder.add_child(x)
		x.reset_defaults()
		x.mut_on = true
		var t2 = OS.get_ticks_usec()
		x.show_item(c)
		var t3 = OS.get_ticks_usec()
		print("%s: load+new %.1f, add+reset %.1f, show_item %.1f, curse=%s" % [id, (t1 - t0) / 1000.0, (t2 - t1) / 1000.0, (t3 - t2) / 1000.0, str(x.Preview.can_curse(c))])
		yield(tree, "idle_frame")
		holder.free()
