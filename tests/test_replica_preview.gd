extends "res://tests/case.gd"
## Editor preview levels of ReplicaSite (scenes/replica/sumber.tscn): what each level builds, that
## generated nodes are never saved, and that user nodes under Props survive every rebuild.

const SCENE := "res://scenes/replica/sumber.tscn"
const SITE := "res://data/sites/sumber"

var _has_build := false


## The build outputs are gitignored: a fresh clone has none and these tests skip.
func before_each(_site) -> void:
	_has_build = FileAccess.file_exists(ProjectSettings.globalize_path(SITE).path_join("build/manifest.json"))


## Later tests (and files) see the full site again.
func after_each(site) -> void:
	if _has_build:
		site.build()


## Usage: `if not needs_build(): return` (like needs_window()).
func needs_build() -> bool:
	if not _has_build:
		skipped = "no %s/build/manifest.json: run `python -I -m replica fetch` + `build` (docs/TERRAIN_REPLICA.md)" % SITE.trim_prefix("res://")
		return false
	return true


func test_ground_level_builds_terrain_only(site) -> void:
	if not needs_build():
		return
	site.build(ReplicaSite.PreviewLevel.GROUND)
	check(site.terrain != null, "terrain built")
	check_eq(site.rock_count(), 0, "no rocks at GROUND")
	check_eq(site.built_level(), ReplicaSite.PreviewLevel.GROUND, "level recorded")


func test_ground_rocks_has_no_fill_collision(site) -> void:
	if not needs_build():
		return
	site.build(ReplicaSite.PreviewLevel.GROUND_ROCKS)
	check(site.scatter_count("fill_round") > 0, "fill drawn")
	check_eq(site.fill_shape_count(), 0, "no fill hulls at GROUND_ROCKS")


func test_generated_nodes_are_unowned(site) -> void:
	if not needs_build():
		return
	for child in site.get_children():
		if child.has_meta("replica_built"):
			check(child.owner == null, "%s unowned" % child.name)


func test_pack_saves_no_generated_nodes(site) -> void:
	if not needs_build():
		return
	# Mirror what the editor saves: pack the site with its owned children only.
	var packed := PackedScene.new()
	check_eq(packed.pack(site), OK, "packs")
	var state := packed.get_state()
	for i in state.get_node_count():
		var node_name := str(state.get_node_name(i))
		check(not node_name in ["Terrain", "Grass", "Rocks"], "no generated node %s saved" % node_name)


func test_build_keeps_props(site) -> void:
	if not needs_build():
		return
	var props: Node3D = site.get_node("Props")
	var marker := Node3D.new()
	props.add_child(marker)
	marker.position = Vector3(12.5, 3.0, -40.0)
	site.build(ReplicaSite.PreviewLevel.GROUND_ROCKS)
	site.build()
	check(is_instance_valid(marker) and marker.get_parent() == props, "prop survives two rebuilds")
	check_eq(marker.position, Vector3(12.5, 3.0, -40.0), "prop transform unchanged")
	marker.free()


func test_build_without_site_keeps_props(site) -> void:
	if not needs_build():
		return
	expect_error("manifest.json")
	var keep: String = site.site_dir
	site.site_dir = "res://data/sites/does_not_exist"
	site.build()
	check(site.terrain == null, "nothing built without a build/")
	check(site.has_node("Props"), "Props untouched")
	site.site_dir = keep


func test_paint_refreshes_touched_tiles_only(site) -> void:
	if not needs_build():
		return
	var before: int = site.grass.tile_count()
	var p: Vector3 = site.spawn_point()
	var r: Rect2i = site.paint_grass(p, 3.0, GrassField.PaintMode.ERASE, 0.0, 1.0, 0.0)
	check(r.has_area(), "painted")
	check(site.grass.dirty_count() > 0 and site.grass.dirty_count() <= 4, "only the touched tiles are dirty")
	await frames(4)
	check_eq(site.grass.dirty_count(), 0, "queue drained")
	check_eq(site.grass.tile_count(), before, "no tiles lost")
	site.set_grass_paint_data(Image.create(site.grass_paint.n, site.grass_paint.n, false, Image.FORMAT_RGBA8))  # no paint left on disk or in memory
