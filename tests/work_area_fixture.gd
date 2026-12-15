extends RefCounted
## Converts the old circular fixture footprints to legal sets of map cells for adjacent tests.
const Grid = preload("res://scripts/build_grid.gd")
const Region = preload("res://scripts/cell_region.gd")
const C = preload("res://scripts/world_3d/world_coordinates.gd")
const Balance = preload("res://scripts/balance_config.gd")

static func around(areas: RefCounted, center: Vector2, radius: float) -> Region:
	var world := C.to_world(center)
	var extent := C.length_to_world(radius)
	var middle: Vector2i = areas.grid.world_to_cell(world)
	var low: Vector2i = areas.grid.world_to_cell(world - Vector3(extent, 0.0, extent))
	var high: Vector2i = areas.grid.world_to_cell(world + Vector3(extent, 0.0, extent))
	var half := Vector2i(Vector2(Balance.WORK_AREA_MAX_SIZE) * 0.5)
	low = low.max(middle - half)
	high = high.min(low + Balance.WORK_AREA_MAX_SIZE - Vector2i.ONE)
	var rect := Rect2i(low, high - low + Vector2i.ONE)
	var points := Region.rectangle(rect.intersection(areas.grid_bounds()))
	points = points.filter(func(cell): return C.to_sim(areas.grid.cell_to_world(cell)).distance_squared_to(center) <= radius * radius)
	if points.is_empty() and areas.grid_bounds().has_point(middle): points.append(middle)
	if points.size() > Balance.WORK_AREA_MAX_CELLS:
		points.sort_custom(func(a, b): return Vector2(a - middle).length_squared() < Vector2(b - middle).length_squared())
		points.resize(Balance.WORK_AREA_MAX_CELLS)
	return Region.new(areas.grid, points)

static func create(areas: RefCounted, center: Vector2, radius: float) -> RefCounted:
	var area: RefCounted = areas.create(around(areas, center, radius))
	if area != null: area.set_meta("fixture_radius", radius)
	return area

static func edit(control: RefCounted, id: StringName, center: Vector2, radius: float) -> bool:
	var area: RefCounted = control.work_areas.get_area(id)
	if area == null: return false
	var accepted: bool = control.edit_work_area(id, around(control.work_areas, center, radius))
	if accepted: area.set_meta("fixture_radius", radius)
	return accepted

static func update(areas: RefCounted, id: StringName, center: Vector2, radius: float) -> bool:
	return areas.update_area(id, around(areas, center, radius))
