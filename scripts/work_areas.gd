extends RefCounted
## World-owned geometry. ResidentData owns assignment references.
const Area = preload("res://scripts/work_area.gd")
const Balance = preload("res://scripts/balance_config.gd")
signal changed
signal presentation_changed
var _areas: Dictionary = {}
var _next_id := 1
const Region = preload("res://scripts/cell_region.gd")
const Grid = preload("res://scripts/build_grid.gd")
var grid: Grid

func grid_bounds() -> Rect2i: return Rect2i(Vector2i.ZERO, grid.grid_size())

func validation_error(region: Region) -> String:
	if region == null or region.grid != grid: return "Некорректная сетка"
	if region.cells.size() < Balance.WORK_AREA_MIN_CELLS: return "Нужна хотя бы одна клетка"
	if not grid_bounds().encloses(region.bounds): return "За пределами карты"
	if region.bounds.size.x > Balance.WORK_AREA_MAX_SIZE.x or region.bounds.size.y > Balance.WORK_AREA_MAX_SIZE.y:
		return "Достигнут предел ширины или высоты"
	if region.cells.size() > Balance.WORK_AREA_MAX_CELLS: return "Достигнут предел площади"
	return ""

func next_name() -> String: return "Область %d" % _next_id

func next_color() -> int:
	var counts: Array[int] = []
	counts.resize(Area.PALETTE.size())
	counts.fill(0)
	for area in _areas.values(): counts[area.color_index] += 1
	return counts.find(counts.min())

func create(region: Region, label: String = "", palette_index: int = -1) -> Area:
	if not validation_error(region).is_empty(): return null
	var area := Area.new(StringName("work_area_%04d" % _next_id), Vector2.ZERO, 0.0, region)
	var name := next_name() if label.is_empty() else label
	var color := next_color() if palette_index == -1 else palette_index
	if not area.apply_edit(region, name, color): return null
	_next_id += 1
	_areas[area.id] = area
	area.changed.connect(_on_changed)
	area.presentation_changed.connect(_on_presentation_changed)
	changed.emit()
	return area

func get_area(id: StringName) -> Area: return _areas.get(id)
func all() -> Array: return _areas.values()

func update_area(id: StringName, region: Region) -> bool:
	var area := get_area(id)
	return area != null and validation_error(region).is_empty() and area.update(region)

func commit_edit(id: StringName, region: Region, label: String, palette_index: int) -> bool:
	var area := get_area(id)
	return area != null and validation_error(region).is_empty() and area.apply_edit(region, label, palette_index)

func remove(id: StringName) -> bool:
	var area := get_area(id)
	if area == null: return false
	area.changed.disconnect(_on_changed)
	area.presentation_changed.disconnect(_on_presentation_changed)
	_areas.erase(id)
	changed.emit()
	return true
func _on_changed() -> void: changed.emit()
func _on_presentation_changed() -> void: presentation_changed.emit()
