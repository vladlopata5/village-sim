extends RefCounted
## The generated plan lives in cells. The scene materializes it through the real registries.
const Grid = preload("res://scripts/build_grid.gd")
enum Bank { WATER, LARGE, SMALL }
var size: Vector2i
var bounds: Rect2
var seed_value: int
var attempt: int
var vertical: bool
var large_on_low_side: bool
var channel: Array[Vector2i] = [] # Across each row: inclusive start, exclusive end.
var water: Array[Vector2i] = []
var sand: Array[Vector2i] = []
var dirt: Array[Vector2i] = []
var camp_sites: Array[Rect2i] = []
var forest_groups: Array = []
var lone_trees: Array[Vector2i] = []
var stone_groups: Array = []
var clay_groups: Array = []
var mycelium_groups: Array = []
var mushrooms: Array[Vector2i] = []
var herds: Array = []

func _init(metres: Vector2i, map_seed: int, index: int) -> void:
	size = Vector2i(Vector2(metres)/Grid.CELL_SIZE)
	bounds = Rect2(-Vector2(metres)*0.5,Vector2(metres))
	seed_value = map_seed
	attempt = index

func to_cell(across: int, along: int) -> Vector2i:
	return Vector2i(across,along) if vertical else Vector2i(along,across)

func bank_at(cell: Vector2i) -> Bank:
	if not Rect2i(Vector2i.ZERO,size).has_point(cell): return Bank.WATER
	var span := channel[cell.y if vertical else cell.x]
	var cross := cell.x if vertical else cell.y
	if cross >= span.x and cross < span.y: return Bank.WATER
	return Bank.LARGE if (cross < span.x) == large_on_low_side else Bank.SMALL

func tree_cells() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for group in forest_groups: cells.append_array(group)
	cells.append_array(lone_trees)
	return cells

func stone_cells() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for group in stone_groups: cells.append_array(group)
	return cells

func clay_cells() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for group in clay_groups: cells.append_array(group)
	return cells

func signature() -> String:
	return var_to_str([size,vertical,large_on_low_side,water,sand,dirt,forest_groups,lone_trees,stone_groups,clay_groups,mycelium_groups,mushrooms,herds,camp_sites]).sha256_text()
