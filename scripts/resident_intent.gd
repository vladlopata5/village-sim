extends RefCounted
## Intent data contains no resident, scene, UI or movement implementation.
enum Type { NONE, MOVE_TO }

var visitor_reservation := 0 # Scoped to this action; occupancy starts only on arrival.
var meal_concrete_type := -1 # EAT identity survives source removal and outcome callbacks.
var building_id: StringName = &""
var slot_purpose := -1
var sleep_household_id: StringName = &"" # Committed sleep target, not permanent membership.
var courier_outside := false # Ground surplus unload: keep the acquired source slot at its exterior.
# Optional one-use Builder route hint. Geometry only; no resource ownership.
var prepared_path: Dictionary = {}
var initial_route_budget: RefCounted
var resource_handling: StringName = &"" # Committed stationary resource operation.
var overtime_work := false # Permission belongs to this accepted action, never to the resident's day.
var type: Type
var reason_id: StringName
var target_position: Vector2
var priority: int
var interruptible: bool

func _init(intent_type: Type = Type.NONE, reason: StringName = &"", target: Vector2 = Vector2.ZERO, intent_priority: int = 0, can_interrupt: bool = true) -> void:
	type = intent_type
	reason_id = reason
	target_position = target
	priority = intent_priority
	interruptible = can_interrupt
