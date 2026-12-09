extends "res://tests/case.gd"
## Editor preview levels of ReplicaSite (scenes/replica/sumber.tscn): what each level builds, that
## generated nodes are never saved, and that user nodes under Props survive every rebuild.

const SCENE := "res://scenes/replica/sumber.tscn"
const SITE := "res://data/sites/sumber"

var _has_build := false


## The build outputs are gitignored: a fresh clone has none and these tests skip.
## The paint tests must not depend on the user's edits/grass_paint.png (erased grass at the spawn
## would fail them): the in-memory layer starts blank. Nothing here saves, so the file is
## untouched, and after_each's build() reloads it.
func before_each(site) -> void:
	_has_build = FileAccess.file_exists(ProjectSettings.globalize_path(SITE).path_join("build/manifest.json"))
	if _has_build and site.grass_paint != null:
		var n: int = site.grass_paint.n
		site.grass_paint.valid = true  # also over a refused (wrong-size) user file
		site.set_grass_paint_data(Image.create(n, n, false, Image.FORMAT_RGBA8))
		_drain(site)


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
	for k in 4:  # the time budget rebuilds at least one tile a frame
		if site.grass.dirty_count() == 0:
			break
		await frames(1)
	check_eq(site.grass.dirty_count(), 0, "queue drained within 4 frames")
	check_eq(site.grass.tile_count(), before, "no tiles lost")
	# The painted sample's tile now has density 0 there (an i / j swap would read another tile).
	var s := _sample(site, p)
	var tile: GrassField = site.grass.get_node_or_null("Grass_%d_%d" % [s.x / ReplicaGrass.TILE_M, s.y / ReplicaGrass.TILE_M])
	check(tile != null, "the painted sample's tile is made")
	if tile:
		check_eq(tile.mask.get_pixel(s.x % ReplicaGrass.TILE_M, s.y % ReplicaGrass.TILE_M).r8, 0, "erased sample has density 0")
	# Back to blank in memory (nothing was saved; after_each reloads the file from disk).
	site.set_grass_paint_data(Image.create(site.grass_paint.n, site.grass_paint.n, false, Image.FORMAT_RGBA8))
	_drain(site)


func test_site_stroke_returns_undo_pair(site) -> void:
	if not needs_build():
		return
	var b := GrassBrush.new()
	b.mode = GrassField.PaintMode.ERASE
	b.strength = 1.0
	b.begin(site)
	b.dab(site.spawn_point())
	var pair := b.end()
	check_eq(pair.size(), 3, "before / after regions and their rect")
	if pair.size() != 3:
		_drain(site)
		return
	var n: int = site.grass_paint.n
	var rect: Rect2i = pair[2]
	# Only the stroke's rect is kept for undo, not two copies of the whole n x n layer.
	check(rect.has_area() and rect.size.x < n and rect.size.y < n, "rect is the stroke's, not the core (%s)" % rect)
	check_eq(pair[0].get_size(), rect.size, "before is the rect's size")
	check_eq(pair[1].get_size(), rect.size, "after is the rect's size")
	check(pair[0].get_data() != pair[1].get_data(), "stroke changed the paint")
	check_eq(site.grass_paint.image.get_region(rect).get_data(), pair[1].get_data(), "after = the painted rect")
	check(site.set_grass_paint_region(rect, pair[0]), "undo applied")
	check_eq(site.grass_paint.image.get_data().count(0), n * n * 4, "undo restores the (blank) image")
	check(site.set_grass_paint_region(rect, pair[1]), "redo applied")
	check_eq(site.grass_paint.image.get_region(rect).get_data(), pair[1].get_data(), "redo repaints the rect")
	_drain(site)


func test_site_undo_pair_restores_tiles(site) -> void:
	if not needs_build():
		return
	# Paint, move the grass target 300 m away until the spawn tiles are dropped, undo, come back:
	# the remade tiles' mask equals combined_tile of the restored (unpainted) image.
	var p: Vector3 = site.spawn_point()
	var b := GrassBrush.new()
	b.mode = GrassField.PaintMode.ERASE
	b.strength = 1.0
	b.begin(site)
	b.dab(p)
	var pair := b.end()
	check_eq(pair.size(), 3, "before / after regions and their rect")
	if pair.size() != 3:
		_drain(site)
		return
	check_eq(pair[0].get_size(), (pair[2] as Rect2i).size, "undo image is the rect's size")
	var s := _sample(site, p)
	var key := Vector2i(s.x / ReplicaGrass.TILE_M, s.y / ReplicaGrass.TILE_M)
	var tile_name := "Grass_%d_%d" % [key.x, key.y]
	# Not vacuous: there is generated grass at the sample, and the painted tile shows it erased.
	check(site.grass._density[s.y * site.grass_paint.n + s.x] > 0, "generated density at the painted sample")
	_drain(site)
	var painted_tile: GrassField = site.grass.get_node_or_null(tile_name)
	check(painted_tile != null and painted_tile.mask.get_pixel(s.x % ReplicaGrass.TILE_M, s.y % ReplicaGrass.TILE_M).r8 == 0,
			"painted tile erased at the sample")
	var away := Node3D.new()
	site.add_child(away)
	away.global_position = p + Vector3(300, 0, 0)
	site.grass.target = away
	site.grass.fill_now()
	await frames(1)  # dropped tiles are queue_free'd
	check(site.grass.get_node_or_null(tile_name) == null, "spawn tile dropped while away")
	check(site.set_grass_paint_region(pair[2], pair[0]), "undo applied")
	away.global_position = p
	site.grass.fill_now()
	var tile: GrassField = site.grass.get_node_or_null(tile_name)
	check(tile != null, "spawn tile remade")
	if tile:
		var n: int = site.grass_paint.n
		var expected: PackedByteArray = site.grass_paint.combined_tile(key.y * ReplicaGrass.TILE_M,
				key.x * ReplicaGrass.TILE_M, ReplicaGrass.TILE_M, site.grass._density, ReplicaGrass.HEIGHT)
		check_eq(tile.mask.get_data(), expected, "remade tile = combined_tile of the restored image")
		var generated := true
		for y in ReplicaGrass.TILE_M:
			for x in ReplicaGrass.TILE_M:
				var i := key.y * ReplicaGrass.TILE_M + y
				var j := key.x * ReplicaGrass.TILE_M + x
				if i < n and j < n and expected[(y * ReplicaGrass.TILE_M + x) * 2] != site.grass._density[i * n + j]:
					generated = false
		check(generated, "and that is the generated density")
	site.grass.target = site.player
	away.queue_free()
	_drain(site)


func test_undo_of_small_stroke_dirties_only_its_tiles(site) -> void:
	if not needs_build():
		return
	var b := GrassBrush.new()
	b.mode = GrassField.PaintMode.ERASE
	b.strength = 1.0
	b.radius = 3.0
	b.begin(site)
	b.dab(site.spawn_point())
	var pair := b.end()
	_drain(site)
	check(site.grass.tile_count() > 20, "many tiles made (so 'all of them' would be visible)")
	check(site.set_grass_paint_region(pair[2], pair[0]), "undo applied")
	var dirty: int = site.grass.dirty_count()
	check(dirty > 0 and dirty <= 4, "undo dirties only the stroke's tiles (got %d)" % dirty)
	check(site.set_grass_paint_region(pair[2], pair[0]), "same image again")
	check_eq(site.grass.dirty_count(), dirty, "an unchanged image dirties nothing more")
	_drain(site)


## The core sample (j, i) nearest world `p`.
func _sample(site, p: Vector3) -> Vector2i:
	var o: float = site.grass_paint.origin
	return Vector2i(roundi(p.x - o), roundi(p.z - o))


## Rebuilds every dirty grass tile now, so no queued rebuild spills into the next test.
func _drain(site) -> void:
	if site.grass == null:
		return
	while site.grass.dirty_count() > 0:
		site.grass._rebuild_dirty()
