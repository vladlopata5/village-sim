extends Node
## Rolls only at action boundaries. No persistent event pool and no AI feedback.
const ConfirmedResult=preload("res://scripts/confirmed_game_result.gd")
const Event = preload("res://scripts/social_event.gd")
const Balance = preload("res://scripts/balance_config.gd")
const Activity = preload("res://scripts/resident_activity.gd")
const EventLog = preload("res://scripts/game_logger.gd")
const SocialLinks = preload("res://scripts/social_link_store.gd")
signal event_resolved(result: Event)
signal interaction_committed(result: Event)
var enabled := true
var rng: RefCounted = RandomNumberGenerator.new()
var logger: EventLog
var world: Node
var clock: Node
var buildings: Array = []
var operation_started: Callable
var lesson_provider: Callable
var contact_modifiers_provider: Callable
var _attempt_sequence := 0
var _resolve_depth := 0
var _publishing_commits := false
var _committed: Array[Event] = []
var _resolving: Array[Event] = []
var _resident_active: Callable
var _links: SocialLinks
func _init() -> void:
	rng.randomize()
func set_seed(value: int) -> void:
	rng.seed = value
func setup(social_world: Node, game_clock: Node, locations: Array, resident_active: Callable = Callable(), links: SocialLinks = null) -> void:
	_resident_active = resident_active
	_links = links
	world = social_world
	clock = game_clock
	buildings = locations
	world.conversation_joined.connect(_on_conversation_joined)
func chance_for(context: Event.Context) -> float:
	match context:
		Event.Context.CONVERSATION, Event.Context.WORK_QUESTIONS: return Balance.SOCIAL_EVENT_CHANCE_CONVERSATION
		Event.Context.MEAL: return Balance.SOCIAL_EVENT_CHANCE_MEAL
		_: return Balance.SOCIAL_EVENT_CHANCE_WORK
static func attitude(a: RefCounted, b: RefCounted) -> float:
	var mood_bonus := clampf(a.mood - 50.0, -25.0, 25.0)
	return 1.5 * a.get_opinion(b.id) + a.get_trait_preference_score(b) + mood_bonus

## Negative, neutral and positive, in percent.
static func reaction_probabilities(value: float, positive_to_negative: float = 0.0) -> Array[float]:
	var positive := clampf(35.0 + value, 10.0, 80.0)
	var negative := clampf(35.0 - value, 10.0, 80.0)
	var neutral := 100.0 - positive - negative
	var shift := clampf(positive_to_negative, -minf(negative - 10.0, 80.0 - positive), minf(positive - 10.0, 80.0 - negative))
	return [negative + shift, neutral, positive - shift]

static func reaction(value: float, roll: float, positive_to_negative: float = 0.0) -> Event.Reaction:
	var chances := reaction_probabilities(value, positive_to_negative)
	if roll < chances[0]: return Event.Reaction.NEGATIVE
	if roll >= 100.0 - chances[2]: return Event.Reaction.POSITIVE
	return Event.Reaction.NEUTRAL
static func delta(value: Event.Reaction, negative_delta: int = Balance.SOCIAL_EVENT_NEGATIVE_DELTA, positive_delta: int = Balance.SOCIAL_EVENT_POSITIVE_DELTA) -> int:
	match value:
		Event.Reaction.NEGATIVE: return negative_delta
		Event.Reaction.POSITIVE: return positive_delta
		_: return Balance.SOCIAL_EVENT_NEUTRAL_DELTA
static func _use_opinion_traits(modifier: Dictionary, outcome: Event.Reaction) -> bool:
	if modifier.get("fixed_opinion", false): return false
	if outcome == Event.Reaction.NEGATIVE: return not modifier.has("negative_opinion_delta")
	if outcome == Event.Reaction.POSITIVE: return not modifier.has("positive_opinion_delta")
	return true

func presence(runtime: Node) -> Dictionary:
	if not runtime.data.is_visitor and runtime.data.activity == Activity.Type.EATING and not runtime.needs.meal_location_id().is_empty():
		return {"building_id": runtime.needs.meal_location_id(), "tags": ["EATING", "VISITOR"]}
	if not runtime.data.is_visitor and runtime.data.activity == Activity.Type.WORKING:
		if runtime.builder.phase == runtime.builder.Phase.BUILDING and runtime.builder.site != null:
			return {"building_id": runtime.builder.site.id, "tags": ["WORKING", "WORKER"]}
		if runtime.recipe_work.phase == runtime.recipe_work.Phase.WORKING and runtime.recipe_work.building != null:
			return {"building_id":runtime.recipe_work.building.id,"tags":["WORKING","WORKER"]}
		var work: Dictionary = runtime.decision.get_committed_work_assignment()
		if not work.is_empty(): return {"building_id": work.location_id, "tags": ["WORKING", "WORKER"]}
	if runtime.data.activity == Activity.Type.TALKING:
		var group = world.group_of(runtime.data.id)
		if group != null:
			# A stationary conversation is meaningful presence; a passing route is not.
			for building in buildings:
				if building.is_built() and building.footprint().has_point(group.center):
					return {"building_id": building.id, "tags": ["TALKING", "VISITOR"]}
			return {"tags": ["TALKING", "VISITOR"]}
	return {}
func participant_pool(runtime: Node, context: Event.Context, location_id: StringName = &"") -> Array:
	var pool: Array = []
	var group = world.group_of(runtime.data.id) if context == Event.Context.CONVERSATION else null
	for other in world.residents.values():
		if other == runtime or not is_instance_valid(other) or world.get_runtime(other.data.id) != other: continue
		if context == Event.Context.CONVERSATION:
			if group != null and other.data.activity == Activity.Type.TALKING and other.data.id in group.participants: pool.append(other)
		else:
			var state := presence(other)
			if not location_id.is_empty() and state.get("building_id", &"") == location_id: pool.append(other)
	return pool
# Explicit mechanical probe used by isolated regression/diagnostics, never a live action hook.
func trigger(runtime: Node, context: Event.Context, location_id: StringName = &"") -> Event:
	if not enabled or not is_instance_valid(runtime) or world.get_runtime(runtime.data.id) != runtime: return null
	var chance := chance_for(context)
	var roll: float = rng.randf() # Keep the existing draw even at 100%.
	if chance < 1.0 and roll >= chance: return null
	var pool := participant_pool(runtime, context, location_id)
	if pool.is_empty(): return null
	var other: Node = pool[rng.randi_range(0, pool.size() - 1)]
	var first := presence(runtime)
	var second := presence(other)
	return resolve(runtime.data, other.data, context, first.get("tags", []), second.get("tags", []), location_id if not location_id.is_empty() else first.get("building_id", &""))
func resolve(a: RefCounted, b: RefCounted, context: Event.Context, tags_a: Array = [], tags_b: Array = [], location_id: StringName = &"", operation: Dictionary = {}) -> Event:
	# The receipt distinguishes a refused contact from committed opinions whose
	# later callbacks cancelled the narrative. Existing six-argument callers stay unchanged.
	if operation.is_empty():operation={} # Never mutate a shared empty default container.
	operation["committed"]=false
	var operation_guard: Callable=operation.get("guard",Callable())
	if not _active_pair(a, b) or (operation_guard.is_valid() and not operation_guard.call()): return null
	var lesson: Dictionary = {}
	if context == Event.Context.CONVERSATION and lesson_provider.is_valid():
		lesson = lesson_provider.call(a,b)
		if not lesson.is_empty(): context = Event.Context.WORK_QUESTIONS
	_attempt_sequence += 1
	var attempt := _attempt_sequence
	var minute: int = clock.total_minutes if is_instance_valid(clock) else 0
	_resolve_depth += 1
	var result := Event.new()
	result.operation_guard=operation_guard
	result.context = context
	result.resident_1_id = a.id
	result.resident_2_id = b.id
	result._participant_sources = [weakref(a), weakref(b)]
	_resolving.append(result)
	# Snapshot BOTH attitudes before either direction is mutated.
	result.attitude_1_to_2 = attitude(a, b)
	result.attitude_2_to_1 = attitude(b, a)
	var modifiers: Dictionary = contact_modifiers_provider.call(a, b) if contact_modifiers_provider.is_valid() else {}
	var actor: Dictionary = modifiers.get("actor", {})
	var other: Dictionary = modifiers.get("other", {})
	var shift_actor: float = actor.get("positive_to_negative", 0.0)
	var shift_other: float = other.get("positive_to_negative", 0.0)
	result.roll_1 = rng.randf_range(0.0, 100.0)
	result.roll_2 = rng.randf_range(0.0, 100.0)
	result.reaction_1 = reaction(result.attitude_1_to_2, result.roll_1, shift_actor)
	result.reaction_2 = reaction(result.attitude_2_to_1, result.roll_2, shift_other)
	result.opinion_delta_1 = delta(result.reaction_1, int(actor.get("negative_opinion_delta", Balance.SOCIAL_EVENT_NEGATIVE_DELTA)),
		int(actor.get("positive_opinion_delta", Balance.SOCIAL_EVENT_POSITIVE_DELTA)))
	result.opinion_delta_2 = delta(result.reaction_2, int(other.get("negative_opinion_delta", Balance.SOCIAL_EVENT_NEGATIVE_DELTA)),
		int(other.get("positive_opinion_delta", Balance.SOCIAL_EVENT_POSITIVE_DELTA)))
	if result.cancelled or not _active_pair(a, b):
		_finish_resolution(result)
		return null
	var applied_1: Dictionary = a._prepare_opinion_change(b.id, result.opinion_delta_1, _use_opinion_traits(actor, result.reaction_1))
	var applied_2: Dictionary = b._prepare_opinion_change(a.id, result.opinion_delta_2, _use_opinion_traits(other, result.reaction_2))
	if result.cancelled or not _active_pair(a, b) or (operation_guard.is_valid() and not operation_guard.call()) or a.get_opinion(b.id) != applied_1.before or b.get_opinion(a.id) != applied_2.before:
		_finish_resolution(result)
		return null
	# Install both directions before allowing relationship listeners to run.
	var first_change = a.get_relationship(b.id) if a._write_opinion(b.id, applied_1.after, false) else null
	var second_change = b.get_relationship(a.id) if b._write_opinion(a.id, applied_2.after, false) else null
	operation["committed"]=true # Both directed writes exist before any external notification.
	var advanced := _links != null and _links.advance_from_contact(a, b, minute, Vector2i(applied_1.before, applied_2.before))
	if not advanced:
		if first_change != null: first_change.opinion_changed.emit()
		if second_change != null and b.get_relationship(a.id) == second_change and second_change.opinion == applied_2.after:
			second_change.opinion_changed.emit()
	if result.cancelled or not _active_pair(a, b):
		_finish_resolution(result)
		return null
	# Owned operation values are historical facts, not later callback-edited state.
	result._confirmed_context = {
		"occurrence_id": JSON.stringify(["social.resolved", attempt]),
		"trigger": "social.resolved", "minute": minute,
		"actor": {"kind": "resident", "id": a.id},
		"other": {"kind": "resident", "id": b.id},
		"payload": {
			"interaction": Event.Context.keys()[context],
			"reaction_1": Event.Reaction.keys()[result.reaction_1],
			"reaction_2": Event.Reaction.keys()[result.reaction_2],
			"opinion_delta_1": result.opinion_delta_1, "opinion_delta_2": result.opinion_delta_2,
			"applied_delta_1": applied_1.after - applied_1.before, "applied_delta_2": applied_2.after - applied_2.before,
			"opinion_before_1": applied_1.before, "opinion_after_1": applied_1.after,
			"opinion_before_2": applied_2.before, "opinion_after_2": applied_2.after,
			"attitude_1_to_2": result.attitude_1_to_2, "attitude_2_to_1": result.attitude_2_to_1,
			"roll_1": result.roll_1, "roll_2": result.roll_2,
			"location_id": String(location_id), "time_known": is_instance_valid(clock),
			"tags_1": tags_a.duplicate(), "tags_2": tags_b.duplicate()
		}
	}
	var operation_payload: Dictionary=operation.get("payload",{})
	if not operation_payload.is_empty():
		result._confirmed_context.payload["operation"]=operation_payload.duplicate(true)
		var place: Dictionary=operation_payload.get("place",{})
		result._confirmed_context.payload["place"]=place.duplicate(true)
		if not place.is_empty():result._confirmed_context["object"]={"kind":"building","id":place.id}
	var fact_context: Dictionary={}
	for key in ["interaction","reaction_1","reaction_2","applied_delta_1","applied_delta_2","opinion_before_1","opinion_after_1","opinion_before_2","opinion_after_2","location_id","tags_1","tags_2"]:
		fact_context[key]=result._confirmed_context.payload[key]
	if not lesson.is_empty():
		var actor_student: bool = lesson.student == "actor"
		lesson["student_reaction"] = fact_context.reaction_1 if actor_student else fact_context.reaction_2
		lesson["mentor_reaction"] = fact_context.reaction_2 if actor_student else fact_context.reaction_1
		lesson["negative_count"] = int(result.reaction_1 == Event.Reaction.NEGATIVE) + int(result.reaction_2 == Event.Reaction.NEGATIVE)
		fact_context["lesson"] = lesson
		result._confirmed_context.payload["lesson"] = lesson.duplicate()
	if operation_payload.has("id") and operation_payload.has("kind"):fact_context["operation"]={"id":operation_payload.id,"kind":operation_payload.kind}
	result._confirmed_result=ConfirmedResult.new(self,"social.resolved",result._confirmed_context.occurrence_id,minute if is_instance_valid(clock) else -1,[ConfirmedResult.resident(a,"actor"),ConfirmedResult.resident(b,"other")],fact_context)
	_committed.append(result)
	if logger != null:
		var first_log := _reaction_log(result.attitude_1_to_2, result.roll_1, result.reaction_1, result.opinion_delta_1, applied_1.after - applied_1.before, shift_actor)
		var second_log := _reaction_log(result.attitude_2_to_1, result.roll_2, result.reaction_2, result.opinion_delta_2, applied_2.after - applied_2.before, shift_other)
		var description := "context=%s A=%s B=%s" % [Event.Context.keys()[context], a.resident_name, b.resident_name]
		logger.info(EventLog.SOCIAL_EVENT, "%s | %s | %s" % [description, first_log, second_log])
		logger.debug(EventLog.SOCIAL, "%s | A %s | B %s" % [description, first_log, second_log])
	if result.cancelled or not _active_pair(a, b):
		_finish_resolution(result)
		return null
	event_resolved.emit(result)
	_finish_resolution(result)
	return result

func cancel_resident(id: String) -> void:
	for result in _resolving + _committed:
		if result.involves_resident(id):
			result.cancelled = true

func _active_pair(a: RefCounted, b: RefCounted) -> bool:
	if a == null or b == null or a.id == b.id: return false
	if _resident_active.is_valid() and (not _resident_active.call(a) or not _resident_active.call(b)): return false
	return a.is_current_opinion_partner(b) and b.is_current_opinion_partner(a)

func _finish_resolution(result: Event) -> void:
	_resolving.erase(result)
	_resolve_depth -= 1
	_publish_commits()

static func _reaction_log(value: float, roll: float, outcome: Event.Reaction, requested: int, applied: int, shift: float) -> String:
	var chances := reaction_probabilities(value, shift)
	return "attitude=%.3f roll=%.3f P(-/0/+)=%.3f/%.3f/%.3f reaction=%s delta=%+d applied=%+d" % [value, roll, chances[0], chances[1], chances[2], Event.Reaction.keys()[outcome], requested, applied]
func _publish_commits() -> void:
	if _resolve_depth > 0 or _publishing_commits: return
	_publishing_commits = true
	while not _committed.is_empty():
		var result: Event = _committed.front()
		if not result.cancelled and _active_pair(result._participant_sources[0].get_ref(), result._participant_sources[1].get_ref()) and (not result.operation_guard.is_valid() or result.operation_guard.call()):
			result._fact_published=true
			interaction_committed.emit(result)
		_committed.pop_front()
	_publishing_commits = false
func _on_conversation_joined(id: String) -> void:
	var runtime = world.get_runtime(id)
	if runtime != null and operation_started.is_valid():operation_started.call(runtime)
