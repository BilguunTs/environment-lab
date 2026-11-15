extends "res://tests/case.gd"
## Every replica scene (one per site) is its own saved scene with its own Props node, so dressing
## one site in the editor never leaks into another.


func test_each_site_scene_has_its_own_props(_pg) -> void:
	for path in ["res://scenes/replica/sumber.tscn", "res://scenes/replica/smoke.tscn"]:
		var state := (load(path) as PackedScene).get_state()
		var found := false
		for i in state.get_node_count():
			if state.get_node_name(i) == "Props" and str(state.get_node_path(i, true)) == ".":
				found = true
		check(found, "%s declares its own Props node" % path)


func test_smoke_does_not_inherit_sumber(_pg) -> void:
	var text := FileAccess.get_file_as_string("res://scenes/replica/smoke.tscn")
	check(not text.contains("sumber.tscn"), "smoke inherits the base, not sumber")
	check(text.contains("replica_base.tscn"), "smoke inherits replica_base")
