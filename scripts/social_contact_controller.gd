extends Node
## Owns the once-only operation lottery and physical contacts, without narrative catalogs.
const Facts=preload("res://scripts/event_facts.gd") # Plain-value validation only; no engine instance.
const Balance=preload("res://scripts/balance_config.gd")
const Operation=preload("res://scripts/operation_event_start.gd")
const SocialResult=preload("res://scripts/social_event.gd")
const Activity=preload("res://scripts/resident_activity.gd").Type
var operation_rng: RefCounted=RandomNumberGenerator.new()
var participant_rng: RefCounted=RandomNumberGenerator.new()
var conversation_weight: Callable
var operation_partner_weight: Callable
var presence_provider: Callable
var ordinary_attempt: Callable # Optional narrative sink. It never decides the contact branch.
var operation_observed: Callable # Optional aggregate diagnostics.
var operation_statistics: Dictionary={"started":0,"social_possible":0,"contacts":0,"ordinary_attempts":0,"nothing":0,"cancelled":0,"microseconds":0}
var _control: RefCounted
var _clock: Node
var _active_guard: Callable
var _social_source: Node
var _queue: Array=[]
var _draining:=false

func _init() -> void:
	operation_rng.randomize()
	participant_rng.randomize()

func setup(control: RefCounted, clock: Node, active_guard: Callable, social: Node) -> void:
	assert(_control==null or _control==control,"Contacts belong to one world")
	assert(_social_source==null or _social_source==social,"One mechanical social producer")
	_control=control
	_clock=clock
	_active_guard=active_guard
	_social_source=social
	if is_instance_valid(social):social.operation_started=_on_conversation_started

func _active(data: RefCounted) -> bool:
	return data!=null and is_inside_tree() and not is_queued_for_deletion() and _control!=null and _control.get_resident(data.id)==data and _active_guard.is_valid() and _active_guard.call(data)

func minimal(runtime: Node, kind: String, parameters: Dictionary) -> Dictionary:
	var present: Dictionary=presence_provider.call(runtime) if presence_provider.is_valid() else {}
	return {"kind":kind,"parameters":parameters.duplicate(true),"place":present.get("place",{}),"people":present.get("people",[])}

func _drain_queue() -> void:
	if _draining:return
	_draining=true
	while not _queue.is_empty():_process_operation(_queue.pop_front())
	_draining=false

func _exit_tree() -> void:
	if is_instance_valid(_social_source) and _social_source.operation_started==_on_conversation_started:
		_social_source.operation_started=Callable()
	_queue.clear()

func _on_conversation_started(runtime: Node) -> void:
	# Intentional conversations use their real group even outdoors, not a random street pool.
	var intent: RefCounted=runtime.social._active
	if intent!=null:submit_operation(runtime,intent,"CONVERSATION")

func submit_operation(runtime: Node, progress_owner: Object, kind: String, generation: int = 0, parameters: Dictionary = {}) -> void:
	if not is_instance_valid(runtime) or not _active(runtime.data):return
	if kind.is_empty() or not Facts.plain(parameters):return
	var receipt: RefCounted=Operation.capture(progress_owner,generation)
	if receipt==null or receipt.submitted:return
	receipt.submitted=true # Reserve before providers, RNG or callbacks can reenter.
	# Capture identities before presence providers can cancel, replace or free a runtime.
	var item: Dictionary={"source":runtime.data,"operation":receipt,"runtime":weakref(runtime),"intent":runtime.intents.current_intent}
	var present: Dictionary=minimal(runtime,kind,parameters)
	if kind=="CONVERSATION" and present.place.is_empty() and is_instance_valid(runtime) and is_instance_valid(_social_source) and is_instance_valid(_social_source.world):
		present.people=_social_source.participant_pool(runtime,SocialResult.Context.CONVERSATION).map(func(other):return other.data)
	var context: Dictionary={"trigger":"operation.started","occurrence_id":receipt.id,"minute":_clock.total_minutes,"actor":{"kind":"resident","id":item.source.id},"payload":{"operation":{"id":receipt.id,"kind":kind,"moment":"started","parameters":parameters.duplicate(true)},"place":present.place}}
	if not present.place.is_empty():context["object"]={"kind":"building","id":present.place.id}
	item["context"]=context
	item["people"]=present.people
	_queue.append(item)
	_drain_queue()

func _process_operation(item: Dictionary) -> Dictionary:
	var started: int=Time.get_ticks_usec()
	operation_statistics.started+=1
	var result: Dictionary=_choose_operation_branch(item)
	operation_statistics.microseconds+=Time.get_ticks_usec()-started
	item.operation.outcome=result.duplicate(true)
	if operation_observed.is_valid():operation_observed.call(item.context.duplicate(true),result.duplicate(true))
	return result

func _choose_operation_branch(item: Dictionary) -> Dictionary:
	if not _operation_current(item):
		operation_statistics.cancelled+=1
		return {"status":"inactive_operation"}
	var context: Dictionary=item.context
	var kind: String=context.payload.operation.kind
	var pool: Array=[]
	if item.source.activity!=Activity.SLEEPING and is_instance_valid(_social_source) and _social_source.enabled:
		for person in item.people:
			if person!=item.source and _active(person) and person.activity!=Activity.SLEEPING and person not in pool:pool.append(person)
	if not pool.is_empty():
		operation_statistics.social_possible+=1
		var contact_roll: float=operation_rng.randf()
		if not _valid_roll(contact_roll):return {"status":"invalid_rng"}
		if contact_roll<Balance.OPERATION_SOCIAL_CONTACT_CHANCE:
			var partner_roll: float=participant_rng.randf()
			if not _valid_roll(partner_roll):return {"status":"invalid_rng"}
			var other: RefCounted=_pick_participant(item.source,pool,kind,partner_roll)
			if not _operation_current(item):return {"status":"inactive_operation"}
			var location: StringName=context.payload.place.get("id",&"")
			var reaction_context: int=_operation_interaction(kind)
			var tags_a: Array=_operation_tags(item.source)
			var tags_b: Array=_operation_tags(other)
			var guard:=func():return _contact_current(item,other)
			var operation: Dictionary=context.payload.operation.duplicate(true)
			operation["place"]=context.payload.place.duplicate(true)
			var attempt: Dictionary={"payload":operation,"guard":guard}
			var contact: RefCounted=_social_source.resolve(item.source,other,reaction_context,tags_a,tags_b,location,attempt)
			if attempt.get("committed",false):
				operation_statistics.contacts+=1
				return {"status":"contact","other":other.id,"social_occurrence":contact.confirmed_context().get("occurrence_id","") if contact!=null else ""}
			# No mechanical contact occurred: the approved ordinary fallback may run,
			# but never with an invalid source and never after installed opinions.
			if not _operation_current(item):return {"status":"inactive_operation"}
	var ordinary_roll: float=operation_rng.randf()
	if not _valid_roll(ordinary_roll):return {"status":"invalid_rng"}
	if ordinary_roll>=Balance.OPERATION_ORDINARY_EVENT_CHANCE:
		operation_statistics.nothing+=1
		return {"status":"nothing"}
	operation_statistics.ordinary_attempts+=1
	if not _operation_current(item):return {"status":"inactive_operation"}
	# Narrative is an optional observer of the already admitted, exclusive branch.
	var story: Dictionary=ordinary_attempt.call(item,_operation_current.bind(item)) if ordinary_attempt.is_valid() else {"status":"unavailable"}
	return {"status":"ordinary","story":story.status}

func _operation_current(item: Dictionary) -> bool:
	var runtime: Node=item.runtime.get_ref()
	if not item.operation.is_owner_live() or not is_instance_valid(runtime) or not runtime.is_inside_tree() or runtime.is_queued_for_deletion() or not _active(item.source) or runtime.data!=item.source or runtime.intents.current_intent!=item.intent:return false
	var place: Dictionary=item.context.payload.place
	if not place.is_empty():
		var building: RefCounted=_control.get_building(place.id)
		if building==null or building.get_instance_id()!=place.instance:return false
	return true

func _contact_current(item: Dictionary, other: RefCounted) -> bool:
	if not _operation_current(item) or not _active(other) or other.activity==Activity.SLEEPING:return false
	var runtime: Node=item.runtime.get_ref()
	if item.context.payload.operation.kind=="CONVERSATION" and item.context.payload.place.is_empty():
		return is_instance_valid(_social_source.world) and _social_source.participant_pool(runtime,SocialResult.Context.CONVERSATION).any(func(actor):return actor.data==other)
	var present: Dictionary=minimal(runtime,item.context.payload.operation.kind,{})
	return _operation_current(item) and _active(other) and other.activity!=Activity.SLEEPING and other in present.people and present.place==item.context.payload.place

func _pick_participant(actor: RefCounted, pool: Array, kind: String, roll: float) -> RefCounted:
	var weight_for := conversation_weight if kind == "CONVERSATION" else operation_partner_weight
	if not weight_for.is_valid():
		return pool[mini(floori(roll*pool.size()),pool.size()-1)]
	var weights: Array[float] = []
	var total := 0.0
	var weighted := false
	for person in pool:
		var weight: float = weight_for.call(actor,person)
		weights.append(weight)
		total += weight
		weighted = weighted or weight != 1.0
	if not weighted: return pool[mini(floori(roll*pool.size()),pool.size()-1)]
	var remaining:=roll*total
	for index in pool.size():
		remaining-=weights[index]
		if remaining<0.0:return pool[index]
	return pool.back()

static func _valid_roll(value: float) -> bool:return is_finite(value) and value>=0.0 and value<=1.0
static func _operation_tags(person: RefCounted) -> Array:
	var tags: Array=[Activity.keys()[person.activity]]
	if person.activity==Activity.WORKING:tags.append("WORKER")
	elif person.activity in [Activity.EATING,Activity.TALKING,Activity.RELAXING,Activity.RESTING]:tags.append("VISITOR")
	return tags
static func _operation_interaction(kind: String) -> int:
	if kind in SocialResult.Context:return SocialResult.Context[kind]
	if kind in ["RECIPE","CONSTRUCTION","CHOP_TREE","PLANT_TREE","MINE_STONE","MINE_CLAY","SHEARING","CAPTURE_SHEEP","GATHER_MUSHROOM"] or kind.begins_with("FARM_"):return SocialResult.Context.WORK
	return SocialResult.Context.OTHER
