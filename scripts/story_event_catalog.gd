extends RefCounted
## A small ID index and cast filter. Selection and execution belong to DayEventProcessor.
const Processor = preload("res://scripts/day_event_processor.gd")
const Result = preload("res://scripts/confirmed_game_result.gd")
const Data = preload("res://scripts/event_store_data.gd")
const Clock = preload("res://scripts/game_time.gd")
const WorkOperations = preload("res://scripts/work_operation_skills.gd")
var _index: Dictionary = {}
var _revision := 0

func configure(definitions: Array, shared_definitions: Array = []) -> bool:
	if not Data.json_value(definitions) or not Data.json_value(shared_definitions): return false
	var shared: Dictionary = {}
	for definition in shared_definitions:
		if not _valid_shared_definition(definition) or shared.has(definition.id): return false
		shared[definition.id] = definition
	var prepared: Dictionary = {}
	for value in definitions:
		if not value is Dictionary: return false
		var event: Dictionary = value.duplicate(true)
		if event.has("chance"): return false # The additional story gate belongs to its active definition.
		if event.has("shared"):
			if not _expand_shared(event, shared): return false
		elif event.has("perspective"):
			return false
		var roles: Variant = event.get("story_roles", {})
		var pair: Variant = event.get("story_pair", [])
		var professional_raise: Variant = event.get("professional_skill_raised", false)
		var positive_link: Variant = event.get("positive_link", false)
		var outsider: Variant = event.get("outside_story", "")
		for key in ["story_roles", "story_pair", "professional_skill_raised", "positive_link", "outside_story"]: event.erase(key)
		if outsider not in ["", "actor", "other"] or (outsider != "" and event.get("trigger") != "social.resolved"): return false
		if not positive_link is bool or (positive_link and event.get("trigger") != "social.resolved"): return false
		if not roles is Dictionary or not Processor.valid_definition(event) or prepared.has(event.id): return false
		if not pair is Array or not Data.tags(pair) or (not pair.is_empty() and (pair.size() != 2 or event.trigger != "social.resolved")): return false
		if not professional_raise is bool or (professional_raise and event.trigger != "skill.raised"): return false
		for role in pair:
			if not role.is_valid_identifier(): return false
		for result_role in roles:
			if not Data.text(result_role) or not Data.text(roles[result_role]) or not roles[result_role].is_valid_identifier(): return false
		prepared[event.id] = {"event": event, "roles": roles.duplicate(true), "pair": pair.duplicate(), "professional_raise": professional_raise, "positive_link": positive_link, "outsider": outsider}
	_index = prepared
	_revision += 1
	return true

static func _valid_shared_definition(definition: Variant) -> bool:
	if not definition is Dictionary or not Data.only_keys(definition, ["id", "title", "trigger", "conditions", "reactions"]): return false
	if not Data.text(definition.get("title")): return false
	var base: Dictionary = definition.duplicate(true)
	if base.has("reactions"):
		var reactions: Variant = base.reactions
		if base.get("trigger") != "social.resolved" or not reactions is Array or reactions.size() != 2: return false
		for reaction in reactions:
			if reaction not in ["POSITIVE", "NEUTRAL", "NEGATIVE"]: return false
		base.erase("reactions")
	return Processor.valid_definition(base)

static func _expand_shared(event: Dictionary, shared: Dictionary) -> bool:
	var reference: Variant = event.shared
	if not Data.text(reference) or not shared.has(reference) or event.has("trigger"): return false
	var extra: Variant = event.get("conditions", [])
	if not extra is Array: return false
	var common: Dictionary = shared[reference]
	var conditions: Array = common.get("conditions", []).duplicate(true)
	if common.has("reactions"):
		var perspective: Variant = event.get("perspective")
		if perspective not in ["actor", "other"]: return false
		var first := 0 if perspective == "actor" else 1
		conditions.append({"field": "context.reaction_1", "op": "eq", "value": common.reactions[first]})
		conditions.append({"field": "context.reaction_2", "op": "eq", "value": common.reactions[1 - first]})
	elif event.has("perspective"):
		return false
	conditions.append_array(extra)
	event["conditions"] = conditions
	event["trigger"] = common.trigger
	if not event.has("title"): event["title"] = common.title
	event.erase("shared")
	event.erase("perspective")
	return true

func prepare(fact: Result, director: RefCounted, registry: RefCounted) -> Dictionary:
	var empty: Dictionary = {"definitions": [], "guard": Callable(), "story": {}}
	if fact == null or director == null or registry == null: return empty
	var actor := fact.active_resident("actor", registry)
	if actor == null or actor.is_visitor: return empty
	var other := fact.active_resident("other", registry) if fact.snapshot().type == "social.resolved" else null
	if other != null and other.is_visitor: return empty
	var offered := _prepare_for(fact, director, registry, actor, "actor")
	if not offered.is_empty(): return offered
	if other != null:
		offered = _prepare_for(fact, director, registry, other, "other")
		if not offered.is_empty(): return offered
	return empty

func _prepare_for(fact: Result, director: RefCounted, registry: RefCounted, person: RefCounted, participant_role: String) -> Dictionary:
	var packet := fact.snapshot()
	var kind: String = packet.type
	for offer in director.stories_for(person):
		if not _cast_current(offer, registry): continue
		var definitions: Array = []
		for id in offer.events:
			var entry: Dictionary = _index.get(id, {})
			if entry.is_empty() or entry.event.trigger != kind: continue
			if not _cast_matches(entry, fact, registry, offer): continue
			if not Processor.matches_conditions(fact, packet, entry.event.get("conditions", []), registry): continue
			definitions.append(entry.event.duplicate(true))
		if not definitions.is_empty():
			var guard := _still_allowed.bind(fact, director, registry, offer, participant_role, _revision)
			var story := {"definition_id": offer.definition_id, "instance_id": offer.instance_id, "roles": offer.roles}
			if offer.has("social_event_chance"): story["social_event_chance"] = offer.social_event_chance
			return {"definitions": definitions, "guard": guard, "story": story}
	return {}

func _still_allowed(event: Dictionary, fact: Result, director: RefCounted, registry: RefCounted, offer: Dictionary, participant_role: String, revision: int) -> bool:
	if revision != _revision or not _current_story(fact, director, registry, offer, participant_role): return false
	var entry: Dictionary = _index.get(event.id, {})
	return not entry.is_empty() and event.id in offer.events and entry.event == event and _cast_matches(entry, fact, registry, offer)

func _current_story(fact: Result, director: RefCounted, registry: RefCounted, offer: Dictionary, participant_role: String) -> bool:
	var actor := fact.active_resident(participant_role, registry)
	if actor == null: return false
	var current: Dictionary = director.events_for(actor, offer.instance_id)
	return current == offer and _cast_current(current, registry)

static func _cast_current(offer: Dictionary, registry: RefCounted) -> bool:
	for identity in offer.roles.values():
		var person: RefCounted = registry.get_resident(identity.id)
		if person == null or not registry.is_resident_active(person) or person.get_instance_id() != identity.instance: return false
	return true

func _cast_matches(entry: Dictionary, fact: Result, registry: RefCounted, offer: Dictionary) -> bool:
	var roles: Dictionary = entry.roles
	var snapshot := fact.snapshot()
	if snapshot.type == "production.completed" and offer.state.has("career_skill"):
		var recipe: Array = WorkOperations.RECIPES.get(StringName(snapshot.context.get("recipe_id","")),[])
		if recipe.is_empty() or recipe[0] != offer.state.career_skill: return false
	var lesson: Dictionary = snapshot.context.get("lesson", {})
	if not lesson.is_empty() and lesson.get("instance_id") != offer.instance_id: return false
	if not entry.pair.is_empty():
		var first := fact.active_resident("actor", registry)
		var second := fact.active_resident("other", registry)
		if first == null or second == null: return false
		var expected: Array = entry.pair.map(func(role): return offer.roles.get(role, {}).get("instance", 0))
		if 0 in expected or first.get_instance_id() not in expected or second.get_instance_id() not in expected or first == second: return false
	if entry.positive_link:
		var first := fact.active_resident("actor", registry)
		var second := fact.active_resident("other", registry)
		if first == null or second == null or registry.social_links.get_level(first, second) <= 0: return false
	if entry.outsider != "":
		var person := fact.active_resident(entry.outsider, registry)
		if person == null or offer.roles.values().any(func(identity): return identity.instance == person.get_instance_id()): return false
	for effect in entry.event.get("effects", []):
		if effect.op != "state.mark_day": continue
		@warning_ignore("integer_division")
		var day: int = int(snapshot.minute) / Clock.MINUTES_PER_DAY
		var previous: Variant = offer.state.get(effect.field)
		if not Data.integer(previous) or previous >= day: return false
	if entry.professional_raise and not _professional_raise(fact, registry, offer): return false
	for result_role in roles:
		var expected: Dictionary = offer.roles.get(roles[result_role], {})
		var actual := fact.active_resident(result_role, registry)
		if expected.is_empty() or actual == null or String(actual.id) != expected.id or actual.get_instance_id() != expected.instance: return false
	return true

func _professional_raise(fact: Result, registry: RefCounted, offer: Dictionary) -> bool:
	var snapshot := fact.snapshot()
	var state: Dictionary = offer.get("state", {})
	if snapshot.type != "skill.raised" or snapshot.context.get("skill") != state.get("professional_skill", ""): return false
	var rank: Variant = snapshot.context.get("new_rank")
	if not rank is int: return false
	var actor := fact.active_resident("actor", registry)
	if actor == null: return false
	for role in offer.roles:
		if offer.roles[role].instance == actor.get_instance_id():
			var original: Variant = state.get("rank_" + role)
			return original is int and rank > original
	return false
