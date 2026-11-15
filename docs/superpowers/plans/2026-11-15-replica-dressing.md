# Replica Dressing Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let the user dress the generated terrain replica in the Godot editor: see the site, place props that survive rebuilds, and paint grass over the whole core.

**Architecture:** `ReplicaSite` becomes `@tool` and builds an unsaved preview at a chosen level in the editor. Hand-placed props live under a saved `Props` node per site scene (a shared base scene holds everything else). Painted grass is an RGBA weight layer in `<site>/edits/grass_paint.png` (`GrassPaint`), combined with the generated density when `ReplicaGrass` makes a tile; the existing grass painter paints it through `GrassBrush` when the site node is selected.

**Tech Stack:** Godot 4.6 (GDScript), the project's test runner `tests/run.gd`.

**Spec:** `docs/superpowers/specs/2026-11-15-replica-dressing-design.md` (approved). Background: `docs/TERRAIN_REPLICA.md`.

## Global Constraints

- Godot code style: tabs, `##` doc comments, typed vars. Existing tests stay green: `"$GODOT" --path . -s res://tests/run.gd` windowed and with `--headless`. Known pre-existing failure on master: `test_heavens_basics::test_no_sprint_in_level` (not ours).
- `GODOT=/d/softwares/Godot_v4.6-stable_mono_win64/Godot_v4.6-stable_mono_win64_console.exe`; run from the repo root.
- Replica tests skip without a build (`needs_build()` in `tests/test_replica_site.gd`); new replica tests follow the same rule.
- The grass painter (`addons/grass_painter/plugin.gd`) stays glue only and paints grass and nothing else; logic goes in `GrassBrush` / `GrassPaint` where tests reach it.
- Generated nodes are never owned (never saved into a `.tscn`) and carry meta `replica_built`; `_clear()` frees only those.
- Paint file: `<site_dir>/edits/grass_paint.png`, RGBA8, one pixel per core sample, same size as `build/grass_density.png`; R painted density, G density weight, B painted height, A height weight; `density = lerp(generated, R, G)`, `height = lerp(default, B, A)` (all /255). Missing file = no paint. Size mismatch = not applied, `push_error` naming both sizes, painting refused. `data/` is `.gdignore`d: use `Image.load_from_file` / `Image.save_png`.
- Frame: +x east, +z south; core sample (i, j) at world (origin + j, origin + i), origin = `manifest.grass_density.origin_x`.
- Game perf gate unchanged: walk 1 %-low ≥ 60 fps (`-- --walk-perf`, 1920×1080, `--disable-vsync`).
- Git: branch `replica-dressing`. Commit at the end of each task. **No `Co-Authored-By` trailer in any commit** (user rule).

## Review Focus

1. Saving the scene while the preview is built: the `.tscn` must not gain generated nodes → Task 2 `test_pack_saves_no_generated_nodes`.
2. A paint file of the wrong size (or unreadable): named error, generated grass unchanged, painting refused, no crash → Task 3 `test_paint_wrong_size_refused`.
3. Brushing at or past the core edge: clipped, nothing written out of range → Task 3 `test_paint_clips_at_core_edge`.
4. Undo of a stroke whose tiles have since streamed out and back: the restored image is what new tiles show → Task 4 `test_site_undo_pair_restores_tiles`.
5. A scene opened without a build (fresh clone) in the editor or the game: the named "run fetch + build" error, no crash, `Props` still there → Task 2 `test_build_without_site_keeps_props`.

---

### Task 1: Base scene and per-site Props

**Files:**
- Create: `scenes/replica/replica_base.tscn` (today's `sumber.tscn` content with `site_dir` left at its default)
- Modify: `scenes/replica/sumber.tscn` (inherits the base; `site_dir = "res://data/sites/sumber"`; adds `Props` Node3D)
- Modify: `scenes/replica/smoke.tscn` (inherits the base, not sumber; `site_dir = "res://data/sites/smoke"`; own `Props`)
- Test: `tests/test_replica_scenes.gd` (default playground scene; loads the packed scenes itself)

**Interfaces:**
- Produces: every replica scene has a child `Props` (`Node3D`, owned by the scene). Later tasks rely on the name `Props`.

- [ ] **Step 1: Write the failing tests**

```gdscript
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
```

- [ ] **Step 2: Run** `"$GODOT" --headless --path . -s res://tests/run.gd -- --only=replica_scenes` — expected FAIL (no Props, smoke inherits sumber).
- [ ] **Step 3: Split the scenes** as listed under Files (edit in the editor or by hand; keep node names `Sumber`/`Smoke` roots, exports, sun, environment unchanged).
- [ ] **Step 4: Run** the same command — PASS; then `-- --only=replica` windowed — existing replica tests still pass.
- [ ] **Step 5: Commit** `feat(replica): base scene, per-site Props node`

---

### Task 2: Editor preview (`@tool` ReplicaSite)

**Files:**
- Modify: `scripts/replica/replica_site.gd`, and any replica script whose code runs during `build()` in the editor (`replica_terrain.gd`, `replica_grass.gd`, `replica_capture.gd`) — these need `@tool` too, or they will not run in the editor.
- Test: `tests/test_replica_preview.gd` (`const SCENE := "res://scenes/replica/sumber.tscn"`, `needs_build()` like `test_replica_site.gd`; `after_each` calls `site.build()` so later tests see the full site)

**Interfaces:**
- Produces on `ReplicaSite`:
  - `enum PreviewLevel { OFF, GROUND, GROUND_ROCKS, FULL }`
  - `@export var editor_preview := PreviewLevel.GROUND_ROCKS`
  - `@export var editor_grass := true` (used by Task 3)
  - `@export_tool_button("Rebuild preview") var rebuild_preview_button = rebuild_preview`
  - `func build(level := PreviewLevel.FULL) -> void` — `GROUND`: terrain + its collision only; `GROUND_ROCKS`: + rocks, fill and scatter drawn, gers, but **no fill-piece collision** (boulder and ger collision stay); `FULL`: today's build. `OFF`: clears only.
  - `func rebuild_preview() -> void` — `build(editor_preview)` in the editor.
  - `func built_level() -> PreviewLevel`
- In the editor (`Engine.is_editor_hint()`): `_ready` calls `build(editor_preview)`; no `reset_scene()` player/camera moves, no capture args, no `ReplicaCapture`; the sun is aimed (spec). Building must not mark the scene modified.

- [ ] **Step 1: Write the failing tests**

```gdscript
func test_ground_level_builds_terrain_only(site) -> void:
	if not needs_build(): return
	site.build(ReplicaSite.PreviewLevel.GROUND)
	check(site.terrain != null, "terrain built")
	check_eq(site.rock_count(), 0, "no rocks at GROUND")
	check_eq(site.built_level(), ReplicaSite.PreviewLevel.GROUND, "level recorded")

func test_ground_rocks_has_no_fill_collision(site) -> void:
	if not needs_build(): return
	site.build(ReplicaSite.PreviewLevel.GROUND_ROCKS)
	check(site.scatter_count("fill_round") > 0, "fill drawn")
	check_eq(site.fill_shape_count(), 0, "no fill hulls at GROUND_ROCKS")

func test_generated_nodes_are_unowned(site) -> void:
	if not needs_build(): return
	for child in site.get_children():
		if child.has_meta("replica_built") or child == site.terrain or child == site.grass:
			check(child.owner == null, "%s unowned" % child.name)

func test_pack_saves_no_generated_nodes(site) -> void:
	if not needs_build(): return
	# Mirror what the editor saves: pack the site with its owned children only.
	var packed := PackedScene.new()
	check_eq(packed.pack(site), OK, "packs")
	var state := packed.get_state()
	for i in state.get_node_count():
		var name := str(state.get_node_name(i))
		check(not name in ["Terrain", "Grass", "Rocks"], "no generated node %s saved" % name)

func test_build_keeps_props(site) -> void:
	if not needs_build(): return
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
	if not needs_build(): return
	expect_error("manifest.json")
	var keep: String = site.site_dir
	site.site_dir = "res://data/sites/does_not_exist"
	site.build()
	check(site.terrain == null, "nothing built without a build/")
	check(site.has_node("Props"), "Props untouched")
	site.site_dir = keep
```

(`fill_shape_count() -> int`: number of fill-piece collision shapes — add it beside the existing `_body`/shape-owner helpers if no equivalent exists.)

- [ ] **Step 2: Run** `"$GODOT" --path . -s res://tests/run.gd -- --only=replica_preview` (windowed) — expected FAIL (no `PreviewLevel`).
- [ ] **Step 3: Implement** the interfaces above in `replica_site.gd` (`@tool`, level checks in `build()`, `_ready` editor branch). `_build_scatter`/`_add_shape` take whether to make fill hulls from the level.
- [ ] **Step 4: Run** the new tests and `-- --only=replica` windowed and headless — PASS (headless: data tests skip as today).
- [ ] **Step 5: Editor smoke check.** `"$GODOT" --path . --editor res://scenes/replica/sumber.tscn --quit-after 900` — the output shows `ReplicaSite sumber: built in …` and no script errors. Report the build time at `GROUND_ROCKS`.
- [ ] **Step 6: Commit** `feat(replica): editor preview levels, @tool site`

---

### Task 3: Grass paint layer (data, combine, queued tile refresh)

**Files:**
- Create: `scripts/replica/grass_paint.gd`
- Modify: `scripts/environment/grass_brush.gd` (shared dab weight), `scripts/environment/grass_field.gd` (`paint()` uses it; `PaintMode` unchanged), `scripts/replica/replica_grass.gd`, `scripts/replica/replica_site.gd`
- Test: `tests/test_grass_paint.gd` (default playground scene, synthetic data, no build needed); `tests/test_replica_preview.gd` (one site-level test)

**Interfaces:**
- Produces in `GrassBrush`: `static func dab_weight(d: float, radius: float, strength: float, falloff: float) -> float` — exactly today's formula in `GrassField.paint` (`strength * (1 - smoothstep(radius * (1 - falloff), radius, d))`, `strength` when falloff is 0, 0 beyond radius). `GrassField.paint` calls it; its tests stay green.
- Produces `class_name GrassPaint extends RefCounted` (`scripts/replica/grass_paint.gd`):
  - `const FILE := "edits/grass_paint.png"`
  - `var image: Image` (RGBA8, n × n), `var n: int`, `var origin: float`, `var valid: bool`, `var path: String`
  - `static func load_for(site_dir: String, n: int, origin: float) -> GrassPaint` — missing file → blank image (all zero), valid; wrong size or unreadable → `push_error("grass_paint.png is %dx%d, the core is %dx%d …")`, `valid = false`, blank image.
  - `func paint(world_pos: Vector3, radius: float, mode: GrassField.PaintMode, target: float, strength: float, falloff: float, restore := false) -> Rect2i` — sample rect changed (x = j, y = i), clipped to the core; empty when nothing changed or `not valid`. DENSITY: R → target, G → 255; HEIGHT: B → target, A → 255; ERASE: R → 0, G → 255, B/A untouched; `restore`: G → 0 (DENSITY/ERASE) or A → 0 (HEIGHT). Each moves by `dab_weight`.
  - `func combined_tile(i0: int, j0: int, size: int, generated: PackedByteArray, default_height: float) -> PackedByteArray` — RG8 bytes (size × size) for the tile at sample (i0, j0); samples outside the core give density 0.
  - `func set_data(source: Image) -> void` (undo), `func save() -> bool` (creates `edits/`, writes PNG; refuses when not valid).
- Produces on `ReplicaGrass`: `func setup(terrain: ReplicaTerrain, density: Image, origin: float, paint: GrassPaint = null) -> void`; `func refresh(sample_rect: Rect2i) -> void` (marks made tiles overlapping the rect dirty); `const REBUILDS_PER_FRAME := 4` (dirty tiles rebuilt per frame, nearest the target first); `func dirty_count() -> int`. `_make` uses `paint.combined_tile` when a paint is set.
- Produces on `ReplicaSite`: `var grass_paint: GrassPaint` (loaded in `build()`); `func paint_grass(world_pos: Vector3, radius: float, mode: GrassField.PaintMode, target: float, strength: float, falloff: float, restore := false) -> Rect2i` (paints and calls `grass.refresh`); `func set_grass_paint_data(image: Image) -> void` (undo: set data, refresh all made tiles); `func save_grass_paint() -> bool`. In the editor with `editor_grass` on (and level not OFF), the grass target is the editor camera (`EditorInterface.get_editor_viewport_3d(0).get_camera_3d()`), followed each frame.

- [ ] **Step 1: Write the failing tests** (`tests/test_grass_paint.gd`; build a `GrassPaint` directly: `var p := GrassPaint.new(); p.n = 32; p.origin = -16.0; p.valid = true; p.image = Image.create(32, 32, false, Image.FORMAT_RGBA8)`)

```gdscript
func test_unpainted_tile_is_generated(_pg) -> void:
	var gen := _gen(32, 100)                       # every sample density 100
	var m := _paint().combined_tile(0, 0, 8, gen, 0.5)
	check_eq(m[0], 100, "density = generated"); check_eq(m[1], 128, "height = default")

func test_full_weight_density_replaces(_pg) -> void:
	var p := _paint(); p.image.set_pixel(3, 2, Color8(200, 255, 0, 0))
	var m := p.combined_tile(0, 0, 8, _gen(32, 100), 0.5)
	check_eq(m[(2 * 8 + 3) * 2], 200, "R at full G wins")

func test_half_weight_blends(_pg) -> void:
	var p := _paint(); p.image.set_pixel(0, 0, Color8(0, 128, 255, 128))
	var m := p.combined_tile(0, 0, 8, _gen(32, 100), 0.5)
	check_near(m[0], 50, 1, "lerp(100, 0, 0.5)"); check_near(m[1], 191, 1, "lerp(128, 255, 0.5)")

func test_erase_keeps_height(_pg) -> void:
	var p := _paint(); p.image.set_pixel(16, 16, Color8(0, 0, 77, 255))
	p.paint(Vector3(0.0, 0, 0.0), 2.0, GrassField.PaintMode.ERASE, 1.0, 1.0, 0.0)
	var c := p.image.get_pixel(16, 16)
	check_eq(c.r8, 0, "R 0"); check_eq(c.g8, 255, "G full"); check_eq([c.b8, c.a8], [77, 255], "B/A untouched")

func test_restore_lowers_only_its_weight(_pg) -> void:
	var p := _paint(); p.image.set_pixel(16, 16, Color8(10, 255, 20, 255))
	p.paint(Vector3.ZERO, 2.0, GrassField.PaintMode.DENSITY, 1.0, 1.0, 0.0, true)
	var c := p.image.get_pixel(16, 16)
	check_eq(c.g8, 0, "density weight restored"); check_eq(c.a8, 255, "height weight kept")

func test_paint_clips_at_core_edge(_pg) -> void:
	var p := _paint()
	var r := p.paint(Vector3(15.9, 0, 15.9), 4.0, GrassField.PaintMode.DENSITY, 1.0, 1.0, 0.0)
	check(r.end.x <= 32 and r.end.y <= 32 and r.has_area(), "rect clipped to the core")
	check(p.paint(Vector3(100, 0, 100), 4.0, GrassField.PaintMode.DENSITY, 1.0, 1.0, 0.0) == Rect2i(), "outside: nothing")

func test_paint_wrong_size_refused(_pg) -> void:
	var dir := "user://paint_test_site"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir).path_join("edits"))
	Image.create(10, 10, false, Image.FORMAT_RGBA8).save_png(ProjectSettings.globalize_path(dir).path_join(GrassPaint.FILE))
	expect_error("grass_paint.png is 10x10")
	var p := GrassPaint.load_for(dir, 32, -16.0)
	check(not p.valid, "invalid")
	check(p.paint(Vector3.ZERO, 2.0, GrassField.PaintMode.DENSITY, 1.0, 1.0, 0.0) == Rect2i(), "painting refused")
	check(not p.save(), "save refused")
	check_eq(p.combined_tile(0, 0, 8, _gen(32, 100), 0.5)[0], 100, "generated unchanged")

func test_missing_file_is_blank_and_saves(_pg) -> void: …  # load_for on an empty user:// dir → valid, all zero; paint + save writes edits/grass_paint.png; load_for again reads the same pixels
```

and in `tests/test_replica_preview.gd`:

```gdscript
func test_paint_refreshes_touched_tiles_only(site) -> void:
	if not needs_build(): return
	var before := site.grass.tile_count()
	var p: Vector3 = site.spawn_point()
	var r: Rect2i = site.paint_grass(p, 3.0, GrassField.PaintMode.ERASE, 0.0, 1.0, 0.0)
	check(r.has_area(), "painted")
	check(site.grass.dirty_count() > 0 and site.grass.dirty_count() <= 4, "only the touched tiles are dirty")
	await frames(4)
	check_eq(site.grass.dirty_count(), 0, "queue drained")
	check_eq(site.grass.tile_count(), before, "no tiles lost")
	site.set_grass_paint_data(Image.create(site.grass_paint.n, site.grass_paint.n, false, Image.FORMAT_RGBA8))  # no paint left on disk or in memory
```

- [ ] **Step 2: Run** `-- --only=grass_paint` headless and `-- --only=replica_preview` windowed — expected FAIL.
- [ ] **Step 3: Implement** `GrassBrush.dab_weight` and switch `GrassField.paint` to it; run `-- --only=grass` — existing grass tests PASS.
- [ ] **Step 4: Implement** `GrassPaint`, the `ReplicaGrass` changes and the `ReplicaSite` methods per Interfaces.
- [ ] **Step 5: Run** `-- --only=grass_paint`, `-- --only=grass`, `-- --only=replica` (windowed and headless) — PASS.
- [ ] **Step 6: Perf.** Paint a test patch near the spawn (erase a 10 m disc via a throwaway script or the test helper, saved to `data/sites/sumber/edits/grass_paint.png`), run `--walk-perf` 3× — 1 %-low ≥ 60; record the numbers in the report, then delete the test paint file (do not commit it).
- [ ] **Step 7: Commit** `feat(replica): grass paint layer combined into replica grass tiles`

---

### Task 4: Painter on the replica, undo, docs

**Files:**
- Modify: `scripts/environment/grass_brush.gd`, `addons/grass_painter/plugin.gd`, `docs/TERRAIN_REPLICA.md`
- Test: `tests/test_grass_brush.gd` (existing fixture stays), `tests/test_replica_preview.gd`

**Interfaces:**
- Consumes: Task 3's `ReplicaSite.paint_grass / set_grass_paint_data / save_grass_paint / grass_paint`, `GrassPaint.image`.
- Produces in `GrassBrush`:
  - `var restore := false`
  - `func begin(target: Object) -> void` — `target` is a `GrassField` (today's behaviour) or a `ReplicaSite` (snapshot `site.grass_paint.image`).
  - `func dab(world_pos: Vector3)` — dispatches: field → `paint` + `rebuild(rect)`; site → `site.paint_grass(..., restore)` (spacing rule unchanged).
  - `func end() -> Array[Image]` — `[before, after]` of the field mask or the site paint image.
  - `static func ray_to_layer(node: Node3D, layer: int, from: Vector3, dir: Vector3) -> Variant`; `ray_to_ground(field, …)` calls it with `field.ground_layer`. For a site the painter uses layer 2 (the terrain's `GROUND_LAYERS = 3` includes it).
- Plugin: `_handles` accepts `GrassField` or `ReplicaSite`. For a site: no mask fork; save with `site.save_grass_paint()` at stroke end; undo/redo via `site.set_grass_paint_data` + `save_grass_paint`; a **Restore** `CheckBox` on the toolbar, visible only for a site, sets `_brush.restore`; cursor heights from `site.ground_y`. A site with `editor_preview == OFF` or an invalid paint shows a warning and does not paint.

- [ ] **Step 1: Write the failing tests**

```gdscript
# tests/test_grass_brush.gd
func test_ray_to_layer_matches_ray_to_ground(pg) -> void:
	var from := f.global_position + Vector3(0, 10, 0)
	check_eq(GrassBrush.ray_to_layer(f, f.ground_layer, from, Vector3.DOWN),
			GrassBrush.ray_to_ground(f, from, Vector3.DOWN), "same hit")

# tests/test_replica_preview.gd
func test_site_stroke_returns_undo_pair(site) -> void:
	if not needs_build(): return
	var b := GrassBrush.new(); b.mode = GrassField.PaintMode.ERASE; b.strength = 1.0
	b.begin(site); b.dab(site.spawn_point()); var pair := b.end()
	check_eq(pair.size(), 2, "before/after")
	check(pair[0].get_data() != pair[1].get_data(), "stroke changed the paint")
	site.set_grass_paint_data(pair[0])
	check_eq(site.grass_paint.image.get_data(), pair[0].get_data(), "undo restores the image")

func test_site_undo_pair_restores_tiles(site) -> void:
	if not needs_build(): return
	# paint, then move the grass target 300 m away until the spawn tiles are dropped, undo,
	# come back: the remade tiles' mask equals combined_tile of the restored (unpainted) image.
	…
```

(The last test's body: paint an ERASE disc at the spawn; set `site.grass.target` to a temp `Node3D` 300 m away and drain `_step` with `fill_now()`; `set_grass_paint_data(before)`; move the temp node back to the spawn, `fill_now()`; the tile at the spawn has `mask.get_data() == site.grass_paint.combined_tile(...)` for its (i0, j0), and that equals the generated density there. Restore `site.grass.target = site.player` at the end.)

- [ ] **Step 2: Run** `-- --only=grass_brush` headless and `-- --only=replica_preview` windowed — expected FAIL.
- [ ] **Step 3: Implement** the `GrassBrush` interfaces, then the plugin glue.
- [ ] **Step 4: Run** `-- --only=grass`, `-- --only=replica` windowed and headless, and the full suite once — PASS (except the known heavens failure).
- [ ] **Step 5: Editor smoke check.** `"$GODOT" --path . --editor res://scenes/replica/sumber.tscn --quit-after 900` — no script errors with the plugin enabled.
- [ ] **Step 6: Docs.** Add a section "Dressing the site in the editor" to `docs/TERRAIN_REPLICA.md`: preview levels and the Rebuild preview button; placing props under `Props` (snap to floor); painting grass (select the site, the toolbar, Shift erases, Restore, `[`/`]`), where paint is saved (`edits/grass_paint.png`, committed), the size check; add `grass_paint.png` to the file table.
- [ ] **Step 7: Commit** `feat(replica): paint replica grass with the grass painter; docs`
