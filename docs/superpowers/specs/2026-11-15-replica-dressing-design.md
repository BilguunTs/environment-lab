# Replica dressing: edit the replica in the Godot editor — design

Date: 2026-11-15. Status: approved 2026-11-15.

## Intent

The terrain replica (`docs/TERRAIN_REPLICA.md`) is generated: the Python build owns the ground,
the traced rocks, the rule fill and the base grass, and `ReplicaSite` builds all of it at runtime
from `<site>/build/`. In the Godot editor `sumber.tscn` shows only the player, camera, sun and
wind, so the user cannot do what they want to do: **dress the site by hand on top of the
generated result** — place props (grass, rocks, kit assets, anything) on the real ground and paint
grass where they want it — and keep that work across rebuilds.

## Goals

1. Opening a replica scene in the editor shows the site (ground, and the rocks) so you can see
   where you are and place things on it.
2. Props placed by hand are ordinary nodes saved in the scene, sit on the real ground (editor
   snapping / raycasts hit the terrain), and appear in the game unchanged.
3. Grass can be painted anywhere on the 2 km core with the existing grass painter: add grass,
   thin or remove the generated grass, change blade height, and put an area back to the
   generated grass.
4. Hand work survives `python -I -m replica build` and changes to the generated grass.

## Non-goals

- Sculpting the terrain or repainting surface classes / ground colour.
- Editing traced rocks in 3D (the 2D rock editor, `scenes/replica/rock_editor.tscn`, does that).
- Scatter brushes for props (props are placed one by one, as in any Godot scene).
- Painting the ring (outside the 2 km core there is no grass).

## Anti-goals (a failure even if it works)

- A rebuild, a re-open of the scene, or a code change wiping hand-placed props or painted grass.
- Generated nodes (terrain chunks, rocks, grass tiles) getting saved into the `.tscn`: they would
  bloat it and be built twice in the game.
- The game getting slower because of the paint layer: the existing gate (≥ 60 fps 1 %-low on the
  scripted walk, RTX 3070, Ruling 30 of the replica plan) still holds with paint applied.
- An editor so slow on 2 km that nobody uses it.

## Constraints

- Godot 4.6; project code style: tabs, `##` doc comments, typed vars. Existing tests stay green
  (`-s res://tests/run.gd`, windowed and `--headless`); the replica tests skip without a build.
- The grass painter (`addons/grass_painter`) is the project's one approved editor plugin and
  "paints grass masks and nothing else"; extending it to the replica's grass stays inside that.
  Its logic lives in `GrassBrush` (`scripts/environment/grass_brush.gd`, testable); the plugin
  is glue. Keep that split.
- Licence rule: imagery stays local and is never a game texture. Nothing here uses imagery.
- `data/` has a `.gdignore`, so Godot does not import files there; files under
  `<site>/edits/` are read and written with `Image.load_from_file` / `save_png`, not as
  resources.
- The replica's frame: +x east, +z south, core sample (i, j) at world
  (origin + j, origin + i), 1 m step; `manifest.grass_density.origin_x` gives the origin.
- Hand edits live in `<site>/edits/` and are committed (precedent: `rocks_edits.json`,
  `classes_override.png`); the Python build never writes there.

## Approaches considered

- **A. Paint layer over the whole site (chosen by the user).** Strokes go into a full-site paint
  image in `edits/`, combined with the generated density when the grass tiles are made; the
  painter learns to paint the replica's streamed grass. One tool everywhere, can add *and* remove
  grass. Costs more painter work and an editor preview light enough for 2 km.
- **B. Paintable `GrassField` patches** placed over chosen spots and painted with the painter as
  it is. Little new code, but patches only add grass (cannot thin or remove the generated grass),
  are fixed rectangles, and a large patch builds all its blades at once — the cost that forced
  the replica's 8 m tiles. Rejected: removing grass (paths, around the gers) is wanted.

## Design

### 1. Editor preview

`ReplicaSite` becomes a `@tool` script. In the editor it builds the site from `build/` as in the
game, with three differences:

- Every generated node has no owner (it is not saved) and keeps the existing `replica_built`
  meta; `_clear()` frees only those, so user nodes under the site are never touched.
- An exported `editor_preview` setting chooses what the editor builds: `OFF`, `GROUND` (terrain
  + its collision), `GROUND_ROCKS` (+ boulders, fill pieces and scatter, drawn but **without** the
  ~170k fill collision shapes), `FULL` (as the game). Default `GROUND_ROCKS`. Grass is controlled
  separately (section 3).
- Nothing game-only runs in the editor: no player placement / spawn reset, no capture modes, no
  `_process` streaming tied to the player.

An inspector button (or tool menu entry) "Rebuild preview" reloads `build/` after a Python
rebuild. Building must not mark the scene modified.

### 2. Props

The replica scenes get a `Props` node (`Node3D`, saved, owned by the scene). The user places any
scene or mesh under it with normal editor tools. Props are ordinary game content: they render
and collide in the game exactly as placed. Placement on the ground works through the terrain's
collision in the editor preview (editor snapping, "Snap Object to Floor"). Nothing in the build
or the preview moves, re-grounds or deletes props.

A smoke check: rebuilding (Python build + "Rebuild preview" + reopening the scene) leaves every
prop's transform unchanged.

### 3. Painted grass

**Paint layer file:** `<site>/edits/grass_paint.png`, one pixel per core sample (same size and
frame as `build/grass_density.png`), RGBA8:

| channel | meaning |
|---|---|
| R | painted density (0–255 → 0–1) |
| G | density weight: 0 = use the generated density, 255 = use R |
| B | painted blade height (0–255 → 0–1 of the replica's blade height range) |
| A | height weight: 0 = the replica's default height, 255 = use B |

Per sample: `density = lerp(generated, R, G)`, `height = lerp(default, B, A)`. A missing file
means no paint. Weights let a soft brush blend, let erase be "paint density 0 at full weight", and
let **Restore** lower the weight back towards the generated value. Because paint is stored apart
from the generated density, a rebuild that changes `grass_density.png` keeps the paint and the
unpainted areas follow the new data.

**Where they combine:** in Godot, when `ReplicaGrass` makes a tile (`_make`): it reads the
generated density and the paint layer for that tile's samples and writes the combined density and
height into the tile's `GrassField` mask. No Python change; no rebuild needed after painting.

**Painting:** the grass painter handles the replica's grass (select the site's `Grass` node, or
the site — builder's call) with the same feel as for a `GrassField`: LMB paints, Shift+LMB
erases, `[` / `]` resize, the toolbar's radius / strength / target / falloff, density and height
modes, plus a **Restore** mode (paints the weights back towards 0). The cursor follows the
terrain. Each dab updates the paint image and rebuilds only the tiles it touched. One stroke is
one undo step; the paint file is saved at the end of every stroke (as the painter saves a
`GrassField` mask today).

**Grass in the editor:** with painting in mind, the editor shows grass tiles around the editor
camera (the same streaming as in the game, following the camera instead of the player), within a
radius small enough to stay responsive. Off when `editor_preview` is `OFF`; an inspector toggle
turns it off by itself.

**Game:** the game reads the paint layer the same way; painting has no per-frame cost (it only
changes the tile masks when tiles are made).

### 4. Tests (Godot, `tests/`)

- Combine rule: a tile's mask equals `lerp(generated, R, G)` / `lerp(default, B, A)` on a
  synthetic paint image; missing file = generated.
- Brush on the paint layer: a dab writes R/G (B/A) inside its radius only; erase writes density 0
  at full weight; Restore lowers G; a dab rebuilds only the touched tiles; undo restores the image.
- Preview: generated nodes have no owner, `_clear()` leaves a user child under the site intact,
  and building does not need a player.
- Props survive a rebuild (transform unchanged).
- Walk perf with a painted area still meets the gate.

## Decided

- Approach A (user).
- Props are plain scene nodes under a `Props` node in the replica scene (user agreed with the
  playback; tool choice mine).
- Paint layer is an RGBA image in `edits/` with weights, combined in Godot at tile build
  (my call: keeps painting live and keeps hand data apart from generated data, as the rock edits
  do).
- Editor preview levels and the `GROUND_ROCKS` default without fill collision (my call: the 170k
  fill hulls are the slow part, and props snap to the ground, not into tors).

- **Paint target = the site root (my call).** Grass tiles are generated and unowned, so they
  cannot be selected. Selecting the `ReplicaSite` node shows the grass painter toolbar; the
  plugin's `_handles()` also accepts `ReplicaSite`, and an adapter exposes the whole-site paint
  image to the brush.
- **Paint file is checked against the core (my call).** The core size and origin come from
  `site.json` and do not change between rebuilds, but if `grass_paint.png`'s size differs from
  `grass_density.png` the paint is not applied, a `push_error` names both sizes, and painting is
  refused until the file is fixed (no silent resize or shift). Test it.
- **Tile rebuilds while painting are queued (my call).** A dab writes the paint image at once and
  marks the touched tiles dirty; dirty tiles rebuild a few per frame (nearest the cursor first),
  so a big brush does not hitch the editor. Painting outside the editor grass radius still writes
  the image; those tiles show the paint when they are made.
- **Channels and modes (my call).** The paint image is RGBA8 with its own paint routine (the
  `GrassField` RG8 mask is unchanged; shared maths such as the falloff moves into `GrassBrush`
  helpers rather than being copied). Density mode writes R at G → 255; height mode writes B at
  A → 255; Erase writes R = 0 at G → 255 and leaves B/A; Restore lowers the weight of the current
  channel pair (G in density mode, A in height mode) towards 0.
- **Separate props per site (my call).** `smoke.tscn` inherits `sumber.tscn` today, so a `Props`
  node in `sumber.tscn` would carry Sumber's props into the smoke site. The shared content moves
  to a base scene (`scenes/replica/replica_base.tscn`); `sumber.tscn` and `smoke.tscn` each
  inherit it and own their own `Props` node.
- **Sun in the editor (my call).** The preview aims the sun from the manifest as the game does,
  so editor lighting matches the game; the value it sets is the one the game sets anyway. The
  player and follow camera are left alone in the editor (no spawn reset).
- Brush ground hits: the terrain body uses `GROUND_LAYERS = 3` (layers 1 and 2), and the painter
  raycasts layer 2, so the brush hits the terrain once its collision exists in the editor
  (`GROUND` and above).

## Left to the builder

- The adapter's shape (how `GrassBrush` paints through it), keeping the plugin glue-only.
- How the editor camera position reaches `ReplicaGrass` in the editor, and the editor grass
  radius.
- How "Rebuild preview" is exposed (inspector button via `@export_tool_button`, or a menu entry).
- Exact undo mechanics (image snapshot pair per stroke, like `GrassBrush` today).
- `@tool` guards for game-only code paths (command-line capture args, `ReplicaCapture`), and
  keeping `tests/run.gd` working.
