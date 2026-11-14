extends "res://scripts/building_placement.gd"
## Uses the shared ID/registry/lifecycle flow, with world-grid placement rules.
const Coordinates = preload("res://scripts/world_3d/world_coordinates.gd")
var entrance_zones: RefCounted
var grid: RefCounted
var runtime_blockers: RefCounted
var ground_resources: Node
var quarter_turns := 0
var world_position := Vector3.ZERO
var has_ground_position := false
var _cursor_position := Vector3.ZERO
func select(definition: Definition) -> void:
	quarter_turns = 0
	has_ground_position = false
	super.select(definition)
func update_world_position(point: Vector3) -> void:
	has_ground_position = point.is_finite()
	if not is_active() or not has_ground_position: return
	_cursor_position = point
	world_position = grid.snap(point, selected_definition.footprint_cells, quarter_turns)
	position = Coordinates.to_sim(world_position)
func rotate() -> void:
	set_orientation(quarter_turns + 1)
func set_orientation(turns: int) -> void:
	if not is_active(): return
	quarter_turns = posmod(turns,4)
	if has_ground_position: update_world_position(_cursor_position)
	changed.emit()
func proposed_cells() -> Array:
	if not is_active() or not has_ground_position: return []
	return grid.footprint_cells(world_position, selected_definition.footprint_cells, quarter_turns)
func proposed_footprint() -> Rect2:
	var size: Vector2 = Vector2(grid.rotated_size(selected_definition.footprint_cells, quarter_turns)) * grid.CELL_SIZE
	return Rect2(Coordinates.world_plane(world_position) - size / 2.0, size)
func validation_reason() -> String:
	if not is_active() or not selected_definition.player_buildable or (not debug_ignore_unlocks and not unlocks.is_unlocked(selected_definition.type)): return "Здание недоступно для строительства"
	var reason: String = grid.validation_reason(proposed_cells())
	if not reason.is_empty(): return reason
	if ground_resources!=null and ground_resources.has_resources_in_cells(proposed_cells()):
		return "Невозможно построить: на участке лежат ресурсы"
	var zone := proposed_entrance_zone()
	if grid.terrain_allowed.is_valid():
		for cell in grid.footprint_cells(Coordinates.from_plane(zone.get_center()),Vector2i((zone.size/grid.CELL_SIZE).ceil())):
			if not grid.terrain_allowed.call(cell):return "Вход находится в воде"
	if entrance_zones!=null:
		var entrance_reason: String = entrance_zones.validation_reason(proposed_footprint(),zone)
		if not entrance_reason.is_empty(): return entrance_reason
	if runtime_blockers!=null and entrance_zones!=null and not runtime_blockers.first_overlap(zone).is_empty(): return "Вход занят физическим объектом"
	if runtime_blockers != null and not runtime_blockers.first_overlap(proposed_footprint()).is_empty():
		return "Место занято подвижным объектом"
	return ""
func can_place() -> bool: return is_active() and has_ground_position and validation_reason().is_empty()
func _create_instance(id: StringName) -> Instance:
	var building := super._create_instance(id)
	building.quarter_turns = quarter_turns
	return building

func proposed_entrance_zone() -> Rect2:
	return preload("res://scripts/world_3d/building_layouts_3d.gd").entrance_zone(selected_definition,world_position,quarter_turns)
