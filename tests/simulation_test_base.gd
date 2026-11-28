extends SceneTree
const Data = preload("res://scripts/resident_data.gd")
const Skill = preload("res://scripts/skill_type.gd")
const PlayerRegistry = preload("res://scripts/player_control.gd")
const Clock = preload("res://scripts/game_time.gd")
const Setup = preload("res://tests/behavior_test_setup.gd")
const Profession = preload("res://scripts/resident_profession.gd")
const Definition = preload("res://scripts/building_definition.gd")
const BuildingType = preload("res://scripts/building_type.gd")
const Resources = preload("res://scripts/resource_type.gd")
class CountingRng extends RefCounted:
	var draws := 0
	var value := 0.0
	var on_draw: Callable
	func randf() -> float:
		draws += 1
		if on_draw.is_valid(): on_draw.call(draws)
		return value
var checks := 0
var failures := 0

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)

func _initialize() -> void: call_deferred("_run")

const Moodlets = preload("res://scripts/moodlet_store.gd")
class SequenceRng extends RefCounted:
	var values: Array = []
	var draws := 0
	var on_draw: Callable
	func randf() -> float:
		draws += 1
		if on_draw.is_valid(): on_draw.call(draws)
		return values[draws - 1] if draws <= values.size() else 0.0
class RejectingStore extends Moodlets:
	var validations := 0
	var reject_after := 0
	func prepare_add(record: Dictionary) -> Dictionary:
		validations += 1
		return {} if validations > reject_after else super.prepare_add(record)
