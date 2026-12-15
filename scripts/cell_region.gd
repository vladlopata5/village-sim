extends RefCounted
## Immutable set of map cells. The grid supplies the world's origin and cell size.
const Grid = preload("res://scripts/build_grid.gd")
const Coordinates = preload("res://scripts/world_3d/world_coordinates.gd")

var grid: Grid
var cells: Array[Vector2i] = []
var bounds := Rect2i()
var _occupied: Dictionary[Vector2i, bool] = {}

func _init(map_grid: Grid, points: Array) -> void:
	grid = map_grid
	for cell: Vector2i in points:
		if _occupied.has(cell): continue
		_occupied[cell] = true
		cells.append(cell)
		if cells.size() == 1: bounds = Rect2i(cell, Vector2i.ONE)
		else: bounds = bounds.merge(Rect2i(cell, Vector2i.ONE))
	cells.make_read_only()

static func rectangle(rect: Rect2i) -> Array[Vector2i]:
	var points: Array[Vector2i] = []
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			points.append(Vector2i(x, y))
	return points

func has(cell: Vector2i) -> bool: return _occupied.has(cell)

func contains(point: Vector2) -> bool:
	return point.is_finite() and has(grid.world_to_cell(Coordinates.to_world(point)))

func center() -> Vector2:
	var plane := grid.bounds.position + (Vector2(bounds.position) + Vector2(bounds.size) * 0.5) * Grid.CELL_SIZE
	return Coordinates.to_sim(Coordinates.from_plane(plane))

func same_cells(other) -> bool:
	return other != null and grid == other.grid and bounds == other.bounds and _occupied == other._occupied

func translated(delta: Vector2i) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for cell in cells: result.append(cell + delta)
	return result

func resized(rect: Rect2i) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			# Outside edges repeat the nearest existing row/column, including holes.
			var source := Vector2i(x, y).clamp(bounds.position, bounds.end - Vector2i.ONE)
			if has(source): result.append(Vector2i(x, y))
	return result

# Test each crossed grid interval, since a path segment can cross a hole between waypoints.
func segment_samples(from: Vector3, to: Vector3) -> PackedVector3Array:
	var a := (Coordinates.world_plane(from) - grid.bounds.position) / Grid.CELL_SIZE
	var b := (Coordinates.world_plane(to) - grid.bounds.position) / Grid.CELL_SIZE
	var cuts: Array[float] = [0.0, 1.0]
	for axis in 2:
		if is_equal_approx(a[axis], b[axis]): continue
		for edge in range(floori(minf(a[axis], b[axis])) + 1, ceili(maxf(a[axis], b[axis]))):
			cuts.append((edge - a[axis]) / (b[axis] - a[axis]))
	cuts.sort()
	var result := PackedVector3Array()
	for index in range(1, cuts.size()):
		if cuts[index] > cuts[index - 1]: result.append(from.lerp(to, (cuts[index] + cuts[index - 1]) * 0.5))
	result.append(to)
	return result
