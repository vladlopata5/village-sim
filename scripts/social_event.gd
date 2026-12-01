extends RefCounted
## Transient directed mechanical result and its immutable confirmed context.
enum Context { CONVERSATION, MEAL, WORK, LEISURE, REST, SLEEP, WANDER, LOGISTICS, VENT_ANGER, CLOTHING, OTHER, WORK_QUESTIONS }
enum Reaction { NEGATIVE, NEUTRAL, POSITIVE }
var context: Context
var resident_1_id: StringName
var resident_2_id: StringName
var attitude_1_to_2: float
var attitude_2_to_1: float
var roll_1: float
var roll_2: float
var reaction_1: Reaction
var reaction_2: Reaction
var opinion_delta_1: int
var opinion_delta_2: int
var cancelled := false
var operation_guard: Callable # Optional liveness check for a confirmed operation source.
var _confirmed_result: RefCounted
var _fact_published:=false
var _confirmed_context: Dictionary = {}
var _participant_sources: Array = [] # Weak data identities, never retained runtimes.

func involves_resident(id: String) -> bool:
	return resident_1_id == id or resident_2_id == id

func confirmed_result() -> RefCounted:
	return _confirmed_result if _fact_published else null

func confirmed_context() -> Dictionary:
	return _confirmed_context.duplicate(true)

func has_participants(first: RefCounted, second: RefCounted) -> bool:
	return _participant_sources.size() == 2 and _participant_sources[0].get_ref() == first and _participant_sources[1].get_ref() == second
