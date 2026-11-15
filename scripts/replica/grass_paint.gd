class_name GrassPaint
extends RefCounted
## The replica's painted grass: `<site>/edits/grass_paint.png`, one RGBA8 pixel per core sample
## (the frame of build/grass_density.png: pixel (j, i) is world (origin + j, origin + i)):
##   R painted density, G its weight (0 = the generated density, 255 = R),
##   B painted blade height (0-1 of the replica's blade height range), A its weight (0 = default).
## Per sample: density = lerp(generated, R, G), height = lerp(default, B, A). Kept apart from the
## generated data, so a rebuild that changes grass_density.png keeps the paint.
##
## A file whose size is not the core's is never applied, resized or shifted: load_for() reports
## it and the layer is invalid (no paint applied, painting and saving refused) until it is fixed.
## data/ has a .gdignore: the file is read and written on the filesystem (globalized paths).

const FILE := "edits/grass_paint.png"
## Column granularity of diff_rect (samples): the replica's grass tile size.
const DIFF_BLOCK := 8

## RGBA8, n x n.
var image: Image
## Core samples per side, and the world x / z of sample 0.
var n := 0
var origin := 0.0
## False when the file on disk does not fit the core.
var valid := false
## Absolute path of the file.
var path := ""


## The paint layer of `site_dir` (res:// or absolute) for an n x n core at `origin`. A missing
## file is a blank (all zero, valid) layer.
static func load_for(site_dir: String, n: int, origin: float) -> GrassPaint:
	var p := GrassPaint.new()
	p.n = n
	p.origin = origin
	p.path = ProjectSettings.globalize_path(site_dir).path_join(FILE)
	p.image = Image.create(n, n, false, Image.FORMAT_RGBA8)
	p.valid = true
	if not FileAccess.file_exists(p.path):
		return p
	var loaded := Image.load_from_file(p.path)
	if loaded == null or loaded.is_empty():
		push_error("grass_paint.png at %s is unreadable: the paint is not applied and painting is refused until the file is fixed or removed" % p.path)
		p.valid = false
		return p
	if loaded.get_width() != n or loaded.get_height() != n:
		push_error("grass_paint.png is %dx%d, the core is %dx%d (%s): the paint is not applied and painting is refused until the file is fixed or removed" % [
				loaded.get_width(), loaded.get_height(), n, n, p.path])
		p.valid = false
		return p
	if loaded.get_format() != Image.FORMAT_RGBA8:
		loaded.convert(Image.FORMAT_RGBA8)
	p.image = loaded
	return p


## Paints a disc (radius m) around world_pos; each sample moves toward its goal by
## GrassBrush.dab_weight. DENSITY: R -> target, G -> 255. HEIGHT: B -> target, A -> 255.
## ERASE: R -> 0, G -> 255 (B / A untouched). `restore`: the mode's weight (G, or A for HEIGHT)
## -> 0. Returns the samples changed (x = j, y = i), clipped to the core; empty when nothing
## changed or the layer is invalid.
func paint(world_pos: Vector3, radius: float, mode: GrassField.PaintMode, target: float,
		strength: float, falloff: float, restore := false) -> Rect2i:
	if not valid:
		return Rect2i()
	var cx := world_pos.x - origin
	var cz := world_pos.z - origin
	var j0 := maxi(0, ceili(cx - radius))
	var j1 := mini(n - 1, floori(cx + radius))
	var i0 := maxi(0, ceili(cz - radius))
	var i1 := mini(n - 1, floori(cz + radius))
	if j0 > j1 or i0 > i1:
		return Rect2i()
	# The mode's channel pair: value (R or B) and its weight (G or A); restore moves the weight only.
	var height := mode == GrassField.PaintMode.HEIGHT
	var value_ch := -1 if restore else (2 if height else 0)
	var weight_ch := 3 if height else 1
	var value_goal := 0.0 if mode == GrassField.PaintMode.ERASE else clampf(target, 0.0, 1.0) * 255.0
	var weight_goal := 0.0 if restore else 255.0
	var lo := Vector2i(n, n)
	var hi := Vector2i(-1, -1)
	for i in range(i0, i1 + 1):
		for j in range(j0, j1 + 1):
			var w := clampf(GrassBrush.dab_weight(Vector2(j - cx, i - cz).length(), radius, strength, falloff), 0.0, 1.0)
			if w <= 0.0:
				continue
			var c := image.get_pixel(j, i)
			var bytes: Array[int] = [c.r8, c.g8, c.b8, c.a8]
			var was := bytes.duplicate()
			if value_ch >= 0:
				bytes[value_ch] = clampi(roundi(lerpf(bytes[value_ch], value_goal, w)), 0, 255)
			bytes[weight_ch] = clampi(roundi(lerpf(bytes[weight_ch], weight_goal, w)), 0, 255)
			if bytes == was:
				continue
			image.set_pixel(j, i, Color8(bytes[0], bytes[1], bytes[2], bytes[3]))
			lo = lo.min(Vector2i(j, i))
			hi = hi.max(Vector2i(j, i))
	if hi.x < 0:
		return Rect2i()
	return Rect2i(lo, hi - lo + Vector2i.ONE)


## RG8 mask bytes (size x size, row-major) for the tile whose first sample is (i0, j0):
## `generated` is the core's n x n density bytes (L8), `default_height` the 0-1 height of
## unpainted blades. Samples outside the core have density 0. An invalid layer adds nothing.
func combined_tile(i0: int, j0: int, size: int, generated: PackedByteArray, default_height: float) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(size * size * 2)
	var g := clampi(roundi(default_height * 255.0), 0, 255)
	for y in size:
		var i := i0 + y
		for x in size:
			var j := j0 + x
			var k := (y * size + x) * 2
			if i < 0 or j < 0 or i >= n or j >= n:
				out[k] = 0
				out[k + 1] = g
				continue
			var density: int = generated[i * n + j]
			var height := g
			if valid:
				var c := image.get_pixel(j, i)
				if c.g8 > 0:
					density = clampi(roundi(lerpf(density, c.r8, c.g8 / 255.0)), 0, 255)
				if c.a8 > 0:
					height = clampi(roundi(lerpf(g, c.b8, c.a8 / 255.0)), 0, 255)
			out[k] = density
			out[k + 1] = height
	return out


## Bounding rect (x = j, y = i) of the samples where `other` differs from the layer: exact rows,
## columns widened to DIFF_BLOCK-sample blocks (ReplicaGrass.TILE_M, so the tiles it touches
## are exactly the changed ones). Empty when equal; the whole core when `other` is not n x n.
## Compares byte slices, so a small change to a 2000 x 2000 layer costs a few ms.
func diff_rect(other: Image) -> Rect2i:
	if other == null or other.get_width() != n or other.get_height() != n:
		return Rect2i(0, 0, n, n)
	var b := other
	if b.get_format() != Image.FORMAT_RGBA8:
		b = other.duplicate() as Image
		b.convert(Image.FORMAT_RGBA8)
	var da := image.get_data()
	var db := b.get_data()
	if da == db:
		return Rect2i()
	var row := n * 4
	var blocks := ceili(float(n) / DIFF_BLOCK)
	var lo_i := -1
	var hi_i := -1
	var lo_b := blocks
	var hi_b := -1
	for i in n:
		var r0 := i * row
		if da.slice(r0, r0 + row) == db.slice(r0, r0 + row):
			continue
		if lo_i < 0:
			lo_i = i
		hi_i = i
		# Only blocks outside the columns already found can widen the rect.
		for k in lo_b:
			var c0 := r0 + k * DIFF_BLOCK * 4
			var c1 := mini(c0 + DIFF_BLOCK * 4, r0 + row)
			if da.slice(c0, c1) != db.slice(c0, c1):
				lo_b = k
				break
		for k in range(blocks - 1, maxi(hi_b, lo_b - 1), -1):
			var c0 := r0 + k * DIFF_BLOCK * 4
			var c1 := mini(c0 + DIFF_BLOCK * 4, r0 + row)
			if da.slice(c0, c1) != db.slice(c0, c1):
				hi_b = k
				break
		hi_b = maxi(hi_b, lo_b)
	var x0 := lo_b * DIFF_BLOCK
	var x1 := mini(n, (hi_b + 1) * DIFF_BLOCK)
	return Rect2i(x0, lo_i, x1 - x0, hi_i - lo_i + 1)


## Replaces the whole layer (undo). Refused (reported, false) when the layer is invalid or
## `source` is not n x n, so a dropped undo step is visible.
func set_data(source: Image) -> bool:
	if not valid:
		push_error("grass_paint.png at %s is invalid: the paint was not replaced (undo / redo dropped)" % path)
		return false
	if source == null or source.get_width() != n or source.get_height() != n:
		var size := "null" if source == null else "%dx%d" % [source.get_width(), source.get_height()]
		push_error("grass paint image is %s, the core is %dx%d: the paint was not replaced (undo / redo dropped)" % [size, n, n])
		return false
	var copy := source.duplicate() as Image
	if copy.get_format() != Image.FORMAT_RGBA8:
		copy.convert(Image.FORMAT_RGBA8)
	image = copy
	return true


## Writes the layer to `path` (creating edits/). False when invalid or the write failed.
func save() -> bool:
	if not valid or path == "":
		return false
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	return image.save_png(path) == OK
