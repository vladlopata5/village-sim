extends RefCounted
## Named area with stable assignments. Only default building zones use circles.
const Region = preload("res://scripts/cell_region.gd")
const PALETTE := [Color("#ff626d"), Color("#ffa34f"), Color("#f5d454"), Color("#79d582"),
	Color("#5fb9ff"), Color("#ae8aff"), Color("#f084ce"), Color("#e8e9ee")]
const COLOR_NAMES := ["Красный", "Оранжевый", "Жёлтый", "Зелёный", "Синий", "Фиолетовый", "Розовый", "Белый"]

signal changed
signal presentation_changed
var id: StringName
var display_name: String
var center: Vector2
var radius: float
var region: Region
var revision := 0
var presentation_revision := 0
var color_index := 4
var color: Color:
	get: return PALETTE[color_index]

func _init(identity: StringName, point: Vector2, extent: float, cells: Region = null) -> void:
	id = identity
	display_name = str(identity)
	region = cells
	center = region.center() if region != null else point
	radius = extent if region == null else 0.0

static func valid_name(value: String) -> bool:
	return not value.strip_edges().is_empty() and not "\n" in value and not "\r" in value

func rename(value: String) -> bool:
	if not valid_name(value): return false
	if value.strip_edges() != display_name:
		display_name = value.strip_edges()
		presentation_revision += 1
		presentation_changed.emit()
	return true

func contains(point: Vector2) -> bool:
	if region != null: return region.contains(point)
	return point.is_finite() and point.distance_squared_to(center) <= radius * radius

func update(cells: Region) -> bool:
	return apply_edit(cells, display_name, color_index)

func apply_edit(cells: Region, label: String, palette_index: int) -> bool:
	if cells == null or cells.cells.is_empty() or not valid_name(label): return false
	if palette_index < 0 or palette_index >= PALETTE.size(): return false
	var geometry_changed := not cells.same_cells(region)
	var appearance_changed := display_name != label.strip_edges() or color_index != palette_index
	if geometry_changed:
		region = cells
		center = region.center()
		revision += 1
	if appearance_changed:
		display_name = label.strip_edges()
		color_index = palette_index
		presentation_revision += 1
	# All fields are committed before either observer sees the change.
	if geometry_changed: changed.emit()
	if appearance_changed: presentation_changed.emit()
	return true

func snapshot():
	return get_script().new(id, center, radius, region)
