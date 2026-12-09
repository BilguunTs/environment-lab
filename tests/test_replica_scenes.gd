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


## The base scene builds nothing: with Sumber as its default, opening it beside sumber.tscn gave
## two paint layers of one file (each save reverting the other's strokes). Every site scene
## sets its own site_dir.
func test_base_has_no_site_and_sites_set_theirs(_pg) -> void:
	var expected := {"res://scenes/replica/replica_base.tscn": "",
			"res://scenes/replica/sumber.tscn": "res://data/sites/sumber",
			"res://scenes/replica/smoke.tscn": "res://data/sites/smoke"}
	for path: String in expected:
		var site := (load(path) as PackedScene).instantiate(PackedScene.GEN_EDIT_STATE_DISABLED) as ReplicaSite
		check(site != null, "%s is a ReplicaSite" % path)
		if site:
			check_eq(site.site_dir, expected[path], "%s site_dir" % path)
			site.free()


func test_empty_site_dir_builds_nothing_and_says_so(_pg) -> void:
	var site := ReplicaSite.new()
	site.site_dir = ""
	expect_error("site_dir is empty")
	site.build()
	check(site.terrain == null and site.grass_paint == null, "nothing built")
	check_eq(site.built_level(), ReplicaSite.PreviewLevel.OFF, "level OFF")
	check(not site.save_grass_paint(), "nothing to save")
	site.free()
