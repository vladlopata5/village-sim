extends RefCounted
## Shared geometry only. Buffers, assignments and service slots belong to the building.
const Area = preload("res://scripts/work_area.gd")
const Coordinates = preload("res://scripts/world_3d/world_coordinates.gd")
const Types = preload("res://scripts/building_type.gd").Type
const Grid = preload("res://scripts/build_grid.gd")
const Region = preload("res://scripts/cell_region.gd")
const Balance = preload("res://scripts/balance_config.gd")
static var _authored_grid := Grid.new()

static func supports(building: RefCounted) -> bool:
	return building != null and building.is_built() and supports_type(building.type)

static func supports_type(type: int) -> bool:
	return square_size(type) != Vector2i.ZERO or type in [Types.SHEPHERD_HUT, Types.FARM]

static func square_size(type: int) -> Vector2i:
	return Balance.EXTRACTION_WORK_AREA_SIZE.get(type,Vector2i.ZERO)

static func square_region(grid: Grid, point: Vector3, size: Vector2i) -> Region:
	var center := (Coordinates.world_plane(point) - grid.bounds.position) / Grid.CELL_SIZE
	var start := Vector2i((center - Vector2(size) * 0.5).round())
	var bounds := Rect2i(start,size).intersection(Rect2i(Vector2i.ZERO,grid.grid_size()))
	return Region.new(grid,Region.rectangle(bounds))

static func resolve(building: RefCounted, registry: RefCounted = null) -> Area:
	if not supports(building): return null
	if registry != null and not building.work_area_override_id.is_empty():
		var custom: Area = registry.get_area(building.work_area_override_id)
		if custom != null: return custom
	var size := square_size(building.type)
	if size == Vector2i.ZERO:
		return Area.new(building.id,building.position,Coordinates.length_to_sim(building.definition.work_radius))
	var grid: Grid = registry.grid if registry != null and registry.grid != null else _authored_grid
	var key := [grid,building.position,size]
	if building._standard_area_key != key:
		var region := square_region(grid,Coordinates.to_world(building.position),size)
		building._standard_area = Area.new(building.id,building.position,0.0,region)
		building._standard_area_key = key
	return building._standard_area

static func editable_region(area: Area, grid: Grid) -> Region:
	if area.region != null: return Region.new(grid,area.region.cells)
	# Farm and shepherd defaults remain circles until the player saves a custom cell area.
	var center := Coordinates.to_world(area.center)
	var radius := Coordinates.length_to_world(area.radius)
	var extent := Vector3(radius,0.0,radius)
	var low := grid.world_to_cell(center - extent).max(Vector2i.ZERO)
	var end := (grid.world_to_cell(center + extent) + Vector2i.ONE).min(grid.grid_size())
	var cells := Region.rectangle(Rect2i(low,end-low))
	return Region.new(grid,cells.filter(func(cell): return area.contains(Coordinates.to_sim(grid.cell_to_world(cell)))))
