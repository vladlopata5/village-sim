extends Resource
## Standard is the only authored profile. Sizes are metres unless marked as cells.
@export var title := "Стандартный"
@export var size_metres := Vector2i(128, 128)
@export var large_bank_fraction := 0.70
@export var river_width := Vector2(3, 6)
@export var river_meander := 7.0
@export var sand_width_cells := Vector2i(1, 3)

## Noise wavelengths in metres for moisture, forest and stone, respectively.
@export var terrain_wavelengths := Vector3(30.0,36.0,26.0)
## Reference probabilities per local sampling square, modulated by the terrain.
@export var dirt_density := 0.32
@export var forest_density := 0.118
@export var scattered_tree_density := 0.11
@export var stone_density := 0.235
@export var clay_density := 0.19
@export var mycelium_density := 0.25
@export var herd_density := 0.20

@export var dirt_radius := Vector2(1.0, 3.0)
@export var trees_per_forest := Vector2i(25, 40)
@export var forest_radius := Vector2(7, 12)
@export var stones_per_group := Vector2i(2, 4)
@export var stone_group_radius := 3.5
@export var mycelium_cells := Vector2i(3, 10)
@export var mushrooms_per_group := Vector2i(2, 4)
@export var sheep_per_herd := Vector2i(3, 5)

@export var min_camp_sites := 4
@export var max_attempts := 8
@export var starting_residents := 6
@export var starting_food := 36
@export var camp_clearance_metres := 2.0
@export var transition_seconds := 1.35

func valid() -> bool:
	if size_metres.x < 48 or size_metres.y < 48 or size_metres.x > 256 or size_metres.y > 256: return false
	if large_bank_fraction < 0.60 or large_bank_fraction > 0.80: return false
	if not _range_valid(river_width, 1, 16) or not _range_valid(dirt_radius, 0.5, 12) or not _range_valid(forest_radius, 3, 24): return false
	if not _range_valid(Vector2(sand_width_cells), 0, 12): return false
	if not is_finite(river_meander) or river_meander < 0 or river_meander > 24: return false
	if not is_finite(stone_group_radius) or stone_group_radius < 2 or stone_group_radius > 12: return false
	if not terrain_wavelengths.is_finite(): return false
	for length in [terrain_wavelengths.x,terrain_wavelengths.y,terrain_wavelengths.z]:
		if length < 2.0 or length > 256.0: return false
	for density in [dirt_density,forest_density,scattered_tree_density,stone_density,clay_density,mycelium_density,herd_density]:
		if not is_finite(density) or density < 0.0 or density > 1.0: return false
	for count in [trees_per_forest, stones_per_group, mycelium_cells, mushrooms_per_group, sheep_per_herd]:
		if not _range_valid(Vector2(count), 1, 100): return false
	return min_camp_sites in range(2, 9) and max_attempts in range(1, 17) and starting_residents in range(1, 11) \
		and starting_food in range(1, 70) and is_finite(transition_seconds) and transition_seconds >= 0 \
		and is_finite(camp_clearance_metres) and camp_clearance_metres >= 0

static func _range_valid(interval: Vector2, lower: float, upper: float) -> bool:
	return interval.is_finite() and interval.x >= lower and interval.x <= interval.y and interval.y <= upper
