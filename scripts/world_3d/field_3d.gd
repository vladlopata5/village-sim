extends Node
## Same playable bounds as the 2D field, with no Node2D drawing.
const FIELD := Rect2(-1600, -1000, 3200, 2000)
var playable_bounds := FIELD

func set_world_bounds(bounds: Rect2) -> void:
	var scale_factor := preload("res://scripts/world_3d/world_coordinates.gd").SIM_UNITS_PER_WORLD_UNIT
	playable_bounds = Rect2(bounds.position*scale_factor,bounds.size*scale_factor)
func show_phase(_phase: String) -> void: pass
