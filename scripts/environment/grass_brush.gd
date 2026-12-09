class_name GrassBrush
extends RefCounted
## One brush stroke on a GrassField's mask or on a ReplicaSite's painted grass layer
## (GrassPaint): begin() snapshots the mask / paint image, dab() paints a disc and rebuilds only
## the chunks (or queues only the replica tiles) it touched, end() hands back what undo needs:
## [before, after] masks, or on a site only the stroke's rect, [before, after, rect].
##
## Holds the testable logic of the grass painter (addons/grass_painter), which is glue only.

var mode := GrassField.PaintMode.DENSITY
## Brush radius in metres.
var radius := 3.0
## How far one dab moves a texel toward the target (0..1).
var strength := 0.3
## Density or height the brush paints toward (0..1); ignored when erasing.
var target := 1.0
## Fraction of the radius over which the dab fades out at its rim.
var falloff := 0.5
## On a ReplicaSite: move the mode's weight back toward 0 (the generated density / the default
## height) instead of painting toward the target. Ignored on a GrassField.
var restore := false

const RAY_LENGTH := 2000.0

var _field: GrassField
var _site: ReplicaSite
var _before: Image
var _rect := Rect2i()  # site strokes: union of the samples the dabs changed
var _last_dab := Vector3.INF


## Starts a stroke on `on`, a GrassField (remembers its mask for undo) or a ReplicaSite
## (remembers its grass_paint image until end(), which keeps only the stroke's rect of it).
## Anything else, or a site without a paint layer, opens no stroke. (Not named `target`: that is
## the brush's paint target.)
func begin(on: Object) -> void:
	_field = null
	_site = null
	_before = null
	_rect = Rect2i()
	_last_dab = Vector3.INF
	if on is GrassField:
		_field = on
		_field.ensure_mask()
		_before = _field.mask.duplicate()
	elif on is ReplicaSite and (on as ReplicaSite).grass_paint != null:
		_site = on
		_before = _site.grass_paint.image.duplicate()


## Paints one dab at `world_pos`. Skipped if it is within radius * 0.25 of the stroke's last
## dab, so a slow drag doesn't pile dabs on one spot.
func dab(world_pos: Vector3) -> void:
	if not _target_ok():
		return
	if _last_dab != Vector3.INF and world_pos.distance_to(_last_dab) < radius * 0.25:
		return
	_last_dab = world_pos
	if _site != null:
		var changed := _site.paint_grass(world_pos, radius, mode, target, strength, falloff, restore)
		if changed.has_area():
			_rect = changed if not _rect.has_area() else _rect.merge(changed)
		return
	var rect := _field.paint(world_pos, radius, mode, target, strength, falloff)
	if rect.has_area():  # an empty rect would mean "rebuild everything"
		_field.rebuild(rect)


## True between begin() and end().
func is_painting() -> bool:
	return _field != null or _site != null


## Ends the stroke. A GrassField: [before, after] copies of the mask. A ReplicaSite:
## [before, after, rect], the paint image's samples in `rect` (x = j, y = i, the union of what
## the dabs changed) before and after the stroke, for ReplicaSite.set_grass_paint_region; a few
## KB for a stroke instead of two 16 MB copies of a 2001 x 2001 layer. Empty if no stroke was
## open, its target is gone or (site) nothing changed.
func end() -> Array:
	var pair: Array = []
	if _target_ok() and _before != null:
		if _site == null:
			pair = [_before, _field.mask.duplicate()]
		elif _rect.has_area():
			pair = [_before.get_region(_rect), _site.grass_paint.image.get_region(_rect), _rect]
	_field = null
	_site = null
	_before = null
	_rect = Rect2i()
	_last_dab = Vector3.INF
	return pair


func _target_ok() -> bool:
	if _site != null:
		return is_instance_valid(_site) and _site.grass_paint != null
	return _field != null and is_instance_valid(_field)


## Where a ray from `from` along `dir` hits `field.ground_layer`, or null.
static func ray_to_ground(field: GrassField, from: Vector3, dir: Vector3) -> Variant:
	return ray_to_layer(field, field.ground_layer, from, dir)


## Where a ray from `from` along `dir` hits physics layer `layer` (1-32) in `node`'s world, or
## null (also when `node` is not in the tree).
static func ray_to_layer(node: Node3D, layer: int, from: Vector3, dir: Vector3) -> Variant:
	if not node.is_inside_tree() or dir.is_zero_approx():
		return null
	var space := node.get_world_3d().direct_space_state
	if space == null:
		return null
	var query := PhysicsRayQueryParameters3D.create(from, from + dir.normalized() * RAY_LENGTH,
			1 << (layer - 1))
	var hit := space.intersect_ray(query)
	return hit.position if hit else null


## True when painting `mask` in the scene saved at `scene_path` would overwrite a mask another
## field or scene owns, so the painter must paint a copy (saved as <scene>_grass[_N].res) instead:
## another GrassField of the scene holds the same mask (`other_masks`, e.g. after Ctrl+D), or the
## mask's file isn't this scene's (named <scene>_grass*, in any folder, or embedded in the scene).
static func mask_needs_fork(mask: Image, scene_path: String, other_masks: Array) -> bool:
	if mask == null:
		return false
	for other in other_masks:
		if is_same(other, mask):
			return true
	var path := mask.resource_path
	if path.is_empty() or scene_path.is_empty():
		return false  # unsaved mask (the painter saves it next to the scene), or unknown scene
	if path.contains("::"):
		return path.get_slice("::", 0) != scene_path
	return not path.get_file().begins_with(scene_path.get_file().get_basename() + "_grass")


## How far a dab moves a texel `d` metres from its centre toward the target:
## strength * (1 - smoothstep(radius * (1 - falloff), radius, d)); `strength` everywhere inside
## when falloff is 0, 0 beyond the radius. Shared by GrassField.paint and GrassPaint.paint.
static func dab_weight(d: float, radius: float, strength: float, falloff: float) -> float:
	if d > radius:
		return 0.0
	var inner := radius * (1.0 - clampf(falloff, 0.0, 1.0))
	return strength * (1.0 - smoothstep(inner, radius, d)) if inner < radius else strength
