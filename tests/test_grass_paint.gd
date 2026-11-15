extends "res://tests/case.gd"
## GrassPaint: the replica's painted-grass layer (RGBA8 per core sample: R density, G its weight,
## B height, A its weight), how it combines with the generated density into a tile's RG8 mask,
## the paint modes, clipping at the core edge, and the file check against the core size.
## Synthetic data only (a 32 x 32 core centred on the origin); no build needed.

const DIR := "user://paint_test_site"


func after_each(_pg) -> void:
	var file := ProjectSettings.globalize_path(DIR).path_join(GrassPaint.FILE)
	if FileAccess.file_exists(file):
		DirAccess.remove_absolute(file)


## A fresh, valid 32 x 32 paint layer (origin -16: sample (16, 16) is world (0, 0)), unpainted.
func _paint() -> GrassPaint:
	var p := GrassPaint.new()
	p.n = 32
	p.origin = -16.0
	p.valid = true
	p.image = Image.create(32, 32, false, Image.FORMAT_RGBA8)
	return p


## n x n generated densities (L8 bytes), all `value`.
func _gen(n: int, value: int) -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize(n * n)
	bytes.fill(value)
	return bytes


func test_unpainted_tile_is_generated(_pg) -> void:
	var gen := _gen(32, 100)
	var m := _paint().combined_tile(0, 0, 8, gen, 0.5)
	check_eq(m.size(), 8 * 8 * 2, "RG8 bytes")
	check_eq(m[0], 100, "density = generated")
	check_eq(m[1], 128, "height = default")


func test_full_weight_density_replaces(_pg) -> void:
	var p := _paint()
	p.image.set_pixel(3, 2, Color8(200, 255, 0, 0))
	var m := p.combined_tile(0, 0, 8, _gen(32, 100), 0.5)
	check_eq(m[(2 * 8 + 3) * 2], 200, "R at full G wins")


func test_half_weight_blends(_pg) -> void:
	var p := _paint()
	p.image.set_pixel(0, 0, Color8(0, 128, 255, 128))
	var m := p.combined_tile(0, 0, 8, _gen(32, 100), 0.5)
	check_near(m[0], 50, 1, "lerp(100, 0, 0.5)")
	check_near(m[1], 191, 1, "lerp(128, 255, 0.5)")


func test_outside_core_is_bare(_pg) -> void:
	var m := _paint().combined_tile(28, 28, 8, _gen(32, 100), 0.5)
	check_eq(m[(3 * 8 + 3) * 2], 100, "inside: generated")
	check_eq(m[(4 * 8 + 4) * 2], 0, "outside the core: density 0")


func test_erase_keeps_height(_pg) -> void:
	var p := _paint()
	p.image.set_pixel(16, 16, Color8(0, 0, 77, 255))
	p.paint(Vector3(0.0, 0, 0.0), 2.0, GrassField.PaintMode.ERASE, 1.0, 1.0, 0.0)
	var c := p.image.get_pixel(16, 16)
	check_eq(c.r8, 0, "R 0")
	check_eq(c.g8, 255, "G full")
	check_eq([c.b8, c.a8], [77, 255], "B/A untouched")


func test_density_and_height_modes(_pg) -> void:
	var p := _paint()
	var r := p.paint(Vector3.ZERO, 1.0, GrassField.PaintMode.DENSITY, 0.6, 1.0, 0.0)
	var c := p.image.get_pixel(16, 16)
	check_eq([c.r8, c.g8, c.b8, c.a8], [153, 255, 0, 0], "density: R target, G full")
	check(r.has_point(Vector2i(16, 16)), "rect has the dab (x = j, y = i)")
	p.paint(Vector3.ZERO, 1.0, GrassField.PaintMode.HEIGHT, 0.2, 1.0, 0.0)
	c = p.image.get_pixel(16, 16)
	check_eq([c.r8, c.g8, c.b8, c.a8], [153, 255, 51, 255], "height: B target, A full")
	p.paint(Vector3(-3.0, 0, 0.0), 1.0, GrassField.PaintMode.DENSITY, 1.0, 0.5, 0.0)
	check_near(p.image.get_pixel(13, 16).g8, 128, 1, "half strength: half weight")


func test_restore_lowers_only_its_weight(_pg) -> void:
	var p := _paint()
	p.image.set_pixel(16, 16, Color8(10, 255, 20, 255))
	p.paint(Vector3.ZERO, 2.0, GrassField.PaintMode.DENSITY, 1.0, 1.0, 0.0, true)
	var c := p.image.get_pixel(16, 16)
	check_eq(c.g8, 0, "density weight restored")
	check_eq(c.a8, 255, "height weight kept")


func test_paint_clips_at_core_edge(_pg) -> void:
	var p := _paint()
	var r := p.paint(Vector3(15.9, 0, 15.9), 4.0, GrassField.PaintMode.DENSITY, 1.0, 1.0, 0.0)
	check(r.end.x <= 32 and r.end.y <= 32 and r.has_area(), "rect clipped to the core")
	check(p.paint(Vector3(100, 0, 100), 4.0, GrassField.PaintMode.DENSITY, 1.0, 1.0, 0.0) == Rect2i(), "outside: nothing")


func test_paint_wrong_size_refused(_pg) -> void:
	var dir := DIR
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir).path_join("edits"))
	Image.create(10, 10, false, Image.FORMAT_RGBA8).save_png(ProjectSettings.globalize_path(dir).path_join(GrassPaint.FILE))
	expect_error("grass_paint.png is 10x10")
	var p := GrassPaint.load_for(dir, 32, -16.0)
	check(not p.valid, "invalid")
	check(p.paint(Vector3.ZERO, 2.0, GrassField.PaintMode.DENSITY, 1.0, 1.0, 0.0) == Rect2i(), "painting refused")
	check(not p.save(), "save refused")
	check_eq(p.combined_tile(0, 0, 8, _gen(32, 100), 0.5)[0], 100, "generated unchanged")


func test_missing_file_is_blank_and_saves(_pg) -> void:
	var dir := DIR
	var file := ProjectSettings.globalize_path(dir).path_join(GrassPaint.FILE)
	if FileAccess.file_exists(file):
		DirAccess.remove_absolute(file)
	var p := GrassPaint.load_for(dir, 32, -16.0)
	check(p.valid, "missing file: valid")
	check_eq(p.image.get_size(), Vector2i(32, 32), "core size")
	check_eq(p.image.get_data().count(0), 32 * 32 * 4, "all zero")
	check(p.paint(Vector3(2.0, 0, -3.0), 2.0, GrassField.PaintMode.DENSITY, 0.8, 1.0, 0.5).has_area(), "painted")
	check(p.save(), "saved")
	check(FileAccess.file_exists(file), "edits/grass_paint.png written")
	var q := GrassPaint.load_for(dir, 32, -16.0)
	check(q.valid, "reloads")
	check_eq(q.image.get_data(), p.image.get_data(), "same pixels")


func test_set_data_replaces(_pg) -> void:
	var p := _paint()
	p.paint(Vector3.ZERO, 2.0, GrassField.PaintMode.DENSITY, 1.0, 1.0, 0.0)
	p.set_data(Image.create(32, 32, false, Image.FORMAT_RGBA8))
	check_eq(p.image.get_data().count(0), 32 * 32 * 4, "undo to blank")


func test_set_data_refusal_is_reported(_pg) -> void:
	var p := _paint()
	p.paint(Vector3.ZERO, 2.0, GrassField.PaintMode.DENSITY, 1.0, 1.0, 0.0)
	var painted := p.image.get_data()
	expect_error("the core is 32x32")
	check(not p.set_data(Image.create(16, 16, false, Image.FORMAT_RGBA8)), "wrong size refused")
	check_eq(p.image.get_data(), painted, "image unchanged")
	p.valid = false
	expect_error("is invalid")
	check(not p.set_data(Image.create(32, 32, false, Image.FORMAT_RGBA8)), "invalid layer refused")


func test_diff_rect_bounds_the_change(_pg) -> void:
	var p := _paint()
	var other := p.image.duplicate() as Image
	check(not p.diff_rect(other).has_area(), "identical: empty")
	other.set_pixel(10, 20, Color8(0, 255, 0, 0))
	other.set_pixel(13, 21, Color8(9, 255, 0, 0))
	var r := p.diff_rect(other)
	check(r.encloses(Rect2i(10, 20, 4, 2)), "covers every changed sample (got %s)" % r)
	check(r.position.y == 20 and r.size.y == 2, "exact rows (got %s)" % r)
	check(r.position.x >= 8 and r.end.x <= 16, "columns within the changed 8-sample block (got %s)" % r)
	check_eq(p.diff_rect(Image.create(4, 4, false, Image.FORMAT_RGBA8)), Rect2i(0, 0, 32, 32), "wrong size: whole core")
