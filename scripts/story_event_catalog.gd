extends RefCounted
## A small ID index and cast filter. Selection and execution belong to DayEventProcessor.
const Processor = preload("res://scripts/day_event_processor.gd")
const Result = preload("res://scripts/confirmed_game_result.gd")
const Data = preload("res://scripts/event_store_data.gd")
var _index: Dictionary = {}
var _revision := 0

func configure(definitions: Array) -> bool:
	if not Data.json_value(definitions): return false
	var prepared: Dictionary = {}
	for value in definitions:
		if not value is Dictionary: return false
		var event: Dictionary = value.duplicate(true)
		var roles: Variant = event.get("story_roles", {})
		var pair: Variant = event.get("story_pair", [])
		var professional_raise: Variant = event.get("professional_skill_raised", false)
		for key in ["story_roles", "story_pair", "professional_skill_raised"]: event.erase(key)
		if not roles is Dictionary or not Processor.valid_definition(event) or prepared.has(event.id): return false
		if not pair is Array or not Data.tags(pair) or (not pair.is_empty() and (pair.size() != 2 or event.trigger != "social.resolved")): return false
		if not professional_raise is bool or (professional_raise and event.trigger != "skill.raised"): return false
		for role in pair:
			if not role.is_valid_identifier(): return false
		for result_role in roles:
			if not Data.text(result_role) or not Data.text(roles[result_role]) or not roles[result_role].is_valid_identifier(): return false
		prepared[event.id] = {"event": event, "roles": roles.duplicate(true), "pair": pair.duplicate(), "professional_raise": professional_raise}
	_index = prepared
	_revision += 1
	return true

func prepare(fact: Result, director: RefCounted, registry: RefCounted) -> Dictionary:
	var empty: Dictionary = {"definitions": [], "guard": Callable(), "story": {}}
	if fact == null or director == null or registry == null: return empty
	var actor := fact.active_resident("actor", registry)
	if actor == null: return empty
	var offer: Dictionary = director.events_for(actor)
	if offer.is_empty(): return empty # No definition lookup or event checks without a story.
	if not _current_story(fact, director, registry, offer): return empty
	var definitions: Array = []
	var kind: String = fact.snapshot().type
	for id in offer.events:
		var entry: Dictionary = _index.get(id, {})
		if entry.is_empty() or entry.event.trigger != kind: continue
		if _cast_matches(entry, fact, registry, offer): definitions.append(entry.event.duplicate(true))
	if definitions.is_empty(): return empty
	return {"definitions": definitions, "guard": _still_allowed.bind(fact, director, registry, offer, _revision), "story": {"definition_id": offer.definition_id, "instance_id": offer.instance_id, "roles": offer.roles}}

func _still_allowed(event: Dictionary, fact: Result, director: RefCounted, registry: RefCounted, offer: Dictionary, revision: int) -> bool:
	if revision != _revision or not _current_story(fact, director, registry, offer): return false
	var entry: Dictionary = _index.get(event.id, {})
	return not entry.is_empty() and event.id in offer.events and entry.event == event and _cast_matches(entry, fact, registry, offer)

func _current_story(fact: Result, director: RefCounted, registry: RefCounted, offer: Dictionary) -> bool:
	var actor := fact.active_resident("actor", registry)
	if actor == null: return false
	var current: Dictionary = director.events_for(actor)
	if current.is_empty() or current.instance_id != offer.instance_id or current.roles != offer.roles or current.events != offer.events or current.get("state", {}) != offer.get("state", {}): return false
	for identity in current.roles.values():
		var person: RefCounted = registry.get_resident(identity.id)
		if person == null or not registry.is_resident_active(person) or person.get_instance_id() != identity.instance: return false
	return true

func _cast_matches(entry: Dictionary, fact: Result, registry: RefCounted, offer: Dictionary) -> bool:
	var roles: Dictionary = entry.roles
	var lesson: Dictionary = fact.snapshot().context.get("lesson", {})
	if not lesson.is_empty() and lesson.get("instance_id") != offer.instance_id: return false
	if not entry.pair.is_empty():
		var first := fact.active_resident("actor", registry)
		var second := fact.active_resident("other", registry)
		if first == null or second == null: return false
		var expected: Array = entry.pair.map(func(role): return offer.roles.get(role, {}).get("instance", 0))
		if 0 in expected or first.get_instance_id() not in expected or second.get_instance_id() not in expected or first == second: return false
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
