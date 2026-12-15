extends RefCounted
## Explicit night pass and confirmed inputs. No world subscriptions or narrative output.
const Data = preload("res://scripts/event_store_data.gd")
const Choice = preload("res://scripts/weighted_choice.gd")
const Clock = preload("res://scripts/game_time.gd")
const Balance = preload("res://scripts/balance_config.gd")
const Conspiracy = preload("res://scripts/conspiracy_arc.gd")
const Love = preload("res://scripts/love_arc.gd")
const Traits = preload("res://scripts/trait_type.gd").Type
const Needs = preload("res://scripts/need_type.gd").Type
const Activity = preload("res://scripts/resident_activity.gd").Type
const Profession = preload("res://scripts/resident_profession.gd")
const Skill = preload("res://scripts/skill_type.gd")
const Result = preload("res://scripts/confirmed_game_result.gd")
const MAX_STORIES := 5
const ATTEMPTS_PER_SLOT := 2
var rng := RandomNumberGenerator.new()
var _registry_ref: WeakRef
var _clock_ref: WeakRef
var _definitions: Dictionary = {}
var _active: Array = []
var _scoped_moodlets: Dictionary = {}
var _last_night := -1
var _sequence := 0
var _busy := false
var _has_work_context: Callable
var _pending_triggers: Dictionary = {}
var _pending_romance: Dictionary = {}
var _has_love_definitions := false
var _trigger_definitions: Array = []
var _input_consumer := RefCounted.new()

func _init() -> void:
	rng.randomize()

func setup(registry: RefCounted, clock: Node) -> void:
	assert(_registry_ref == null, "A director belongs to one world")
	_registry_ref = weakref(registry)
	_clock_ref = weakref(clock)

func configure(definitions: Array) -> bool:
	if _busy or not _active.is_empty() or not Data.json_value(definitions): return false
	var prepared: Dictionary = {}
	var limits: Dictionary = {}
	for definition in definitions:
		if not _valid_definition(definition) or prepared.has(definition.id): return false
		var group: String = definition.get("concurrency_group","")
		if not group.is_empty():
			if limits.has(group) and limits[group] != definition.max_concurrent: return false
			limits[group] = definition.max_concurrent
		prepared[definition.id] = definition.duplicate(true)
	for definition in prepared.values():
		if definition.has("fall_followup"):
			var target: Dictionary = prepared.get(definition.fall_followup, {})
			if target.is_empty() or target.id != "fall": return false
		if definition.has("redemption_followup"):
			var target: Dictionary = prepared.get(definition.redemption_followup, {})
			if target.is_empty() or target.id != "redemption": return false
		if definition.has("embitterment_followup"):
			var target: Dictionary = prepared.get(definition.embitterment_followup, {})
			if target.is_empty() or target.id != "embitterment": return false
		for followup in ["truce", "obsession"]:
			var key: String = followup + "_followup"
			if definition.has(key) and (definition[key] != followup or not prepared.has(followup)): return false
		for continuation in definition.continuations:
			if continuation.story == "": continue
			if not prepared.has(continuation.story): return false
			if continuation.get("same_pair_after_rank_raise", false) and prepared[continuation.story].get("pair_rule") != "mentor_student": return false
			if continuation.get("raised_rival", false) and prepared[continuation.story].get("start_trigger") != "skill.raised": return false
			if continuation.get("lost_last_positive_link", false):
				var target: Dictionary = prepared[continuation.story]
				if target.roles.size() != 1 or not target.get("requires_no_positive_link", false): return false
			if continuation.get("new_friend_pair", false) and prepared[continuation.story].get("pair_rule") != "acquaintance_link": return false
	_definitions = prepared
	_trigger_definitions = prepared.values().filter(func(definition): return definition.get("start_trigger") == "skill.raised" and definition.weight > 0)
	_pending_triggers.clear()
	_pending_romance.clear()
	_has_love_definitions = prepared.keys().any(func(id): return Love.THEMES.has(id))
	return true

func submit_skill_result(fact: Result) -> String:
	if _busy or fact == null: return "ignored"
	var registry: RefCounted = _registry_ref.get_ref() if _registry_ref != null else null
	var packet := fact.snapshot()
	if registry == null or packet.type != "skill.raised" or not packet.time_known: return "ignored"
	var hero := fact.active_resident("actor", registry)
	if hero == null or not fact.belongs_to(hero): return "resident_unavailable"
	if not fact.take_once(_input_consumer): return "duplicate_receipt"
	var skill: int = Profession.professional_skill(hero.profession)
	if skill < 0 or Skill.Type.keys()[skill].to_lower() != packet.context.get("skill"): return "non_professional_skill"
	for story in _active:
		if story.definition_id in CAREER_TOPICS and _has_role(story,hero) and _career_current(story,hero):
			if skill == story.state.career_skill and int(packet.context.get("new_rank",-1)) > story.state.rank_hero:
				story.state["career_rank_raised"] = true
	if _trigger_definitions.is_empty(): return "ignored"
	var added := false
	for definition in _trigger_definitions:
		var identity := Result.resident(hero, definition.roles[0])
		var key := JSON.stringify([definition.id, identity.id, identity.instance])
		if _pending_triggers.has(key): continue
		_pending_triggers[key] = {"definition_id": definition.id, "resident": identity, "receipt_id": packet.id,
			"minute": packet.minute, "skill": packet.context.skill, "new_rank": packet.context.get("new_rank")}
		added = true
	return "queued" if added else "duplicate_cast"

func observe_romance(fact: Result) -> void:
	var registry: RefCounted = _registry_ref.get_ref() if _registry_ref != null else null
	if registry == null or not fact.belongs_to(registry.family): return
	if not _has_love_definitions: return
	var packet := fact.snapshot()
	if packet.type != "romance.changed" or packet.participants.size() != 2 or not fact.take_once(_input_consumer): return
	var ids: Array = packet.participants.map(func(person): return person.instance)
	ids.sort()
	var key := JSON.stringify(ids)
	var old: Dictionary = _pending_romance.get(key,{})
	if not old.is_empty() and int(old.occurrence_id) >= int(packet.occurrence_id): return
	_pending_romance[key] = packet
	for story in _active:
		if Love.THEMES.has(story.definition_id): Love.observe(story,packet)

func _love_live(story: Dictionary) -> bool:
	if not Love.THEMES.has(story.definition_id): return true
	var registry: RefCounted = _registry_ref.get_ref()
	return registry != null and Love.live(story,registry)

func observe_relationship(fact: Result) -> void:
	if fact == null: return
	var registry: RefCounted = _registry_ref.get_ref() if _registry_ref != null else null
	if registry == null or not fact.belongs_to(registry.social_links): return
	var packet := fact.snapshot()
	if packet.type != "relationship.changed" or packet.participants.size() != 2: return
	for role in ["first", "second"]:
		var person := fact.active_resident(role, registry)
		if person != null and person.is_visitor: return
	var previous: int = packet.context.previous_level
	var next: int = packet.context.new_level
	var positive_loss := previous > 0 and next < previous
	var new_hostility := previous > -2 and next <= -2
	var new_relapse := next <= -2 and next < previous
	if not positive_loss and not new_hostility and not new_relapse: return
	if not fact.take_once(_input_consumer): return
	var order := int(packet.occurrence_id)
	for story in _active:
		if story.definition_id == "reconciliation" and new_relapse and order > story.state.link_revision:
			if Love.same_members(story.roles.hero,story.roles.beloved,packet.participants): story.state["new_relapse"] = true
		if not positive_loss and not new_hostility: continue
		if story.definition_id not in ["pride", "embitterment", "obsession"]: continue
		var hero: Dictionary = story.roles.hero
		for index in 2:
			var identity: Dictionary = packet.participants[index]
			if identity.id != hero.id or identity.instance != hero.instance: continue
			var other: Dictionary = packet.participants[1-index]
			if story.definition_id == "pride" and positive_loss:
				# Listeners can deliver nested receipts out of commit order.
				if not story.state.has("fall") or order < story.state.fall.order:
					story.state["fall"] = {"id": other.id, "instance": other.instance, "name": other.get("name", other.id),
						"previous_level": previous, "new_level": next, "order": order}
			elif story.definition_id != "pride" and order > story.state.link_revision_at_start:
				var is_obsession: bool = story.definition_id == "obsession"
				var original: Dictionary = story.roles.opponent if is_obsession else story.state.lost_link
				var original_target: bool = original.id == other.id and original.instance == other.instance
				if (not original_target or (new_hostility and not is_obsession)):
					story.state["tragedy"] = true
			break

func prepare_state_increment(instance_id: String, field: String, amount: int) -> Dictionary:
	if amount == 0: return {}
	return _prepare_number_write(instance_id, field, amount, false)

func prepare_state_day(instance_id: String, field: String, day: int) -> Dictionary:
	if day < 0: return {}
	return _prepare_number_write(instance_id, field, day, true)

func _prepare_number_write(instance_id: String, field: String, amount: int, mark_day: bool) -> Dictionary:
	for story in _active:
		if story.instance_id != instance_id: continue
		if not _definitions[story.definition_id].get("state", {}).has(field): return {}
		var previous: Variant = story.state.get(field)
		if not Data.number(previous): return {}
		if mark_day:
			if not Data.integer(previous) or previous >= amount: return {}
		elif previous is int:
			if amount > 0 and previous > 9223372036854775807 - amount: return {}
			if amount < 0 and previous < -9223372036854775807 - 1 - amount: return {}
		var after: Variant = amount if mark_day else previous + amount
		if not Data.number(after) or after == previous: return {}
		return {"instance_id": instance_id, "field": field, "amount": amount, "before": previous, "after": after}
	return {}

func _apply_state_increment(prepared: Dictionary) -> void:
	for story in _active:
		if story.instance_id == prepared.instance_id:
			story.state[prepared.field] = prepared.after
			return

func temporary_background_ids() -> Array:
	var ids := {}
	for story in _active:
		for id in _definitions[story.definition_id].get("temporary_background", []): ids[id] = true
	return ids.keys()

func _group_has_room(definition: Dictionary) -> bool:
	var group: String = definition.get("concurrency_group","")
	if group.is_empty(): return true
	var occupied := 0
	for story in _active:
		if _definitions[story.definition_id].get("concurrency_group","") == group: occupied += 1
	return occupied < definition.max_concurrent

func active_stories() -> Array:
	return _readonly_copy(_active)

func stories_for(person: RefCounted) -> Array:
	var offers: Array = []
	if _is_active_resident(person):
		for index in range(_active.size() - 1, -1, -1):
			var story: Dictionary = _active[index]
			if _has_role(story, person) and _career_current(story, person) and _love_live(story): offers.append(_event_offer(story))
	return _readonly_copy(offers)

func events_for(person: RefCounted, instance_id: String = "") -> Dictionary:
	if _is_active_resident(person):
		for index in range(_active.size() - 1, -1, -1):
			var story: Dictionary = _active[index]
			if not instance_id.is_empty() and story.instance_id != instance_id: continue
			if _has_role(story, person) and _career_current(story, person) and _love_live(story): return _readonly_copy(_event_offer(story))
	return _readonly_copy({})

func _is_active_resident(person: RefCounted) -> bool:
	var registry: RefCounted = _registry_ref.get_ref() if _registry_ref != null else null
	return registry != null and _current(person, registry)

static func _has_role(story: Dictionary, person: RefCounted) -> bool:
	for identity in story.roles.values():
		if identity.instance == person.get_instance_id() and identity.id == String(person.id): return true
	return false

func _event_offer(story: Dictionary) -> Dictionary:
	var offer := {"instance_id": story.instance_id, "definition_id": story.definition_id,
		"roles": story.roles, "events": story.events, "state": story.state}
	var definition: Dictionary = _definitions[story.definition_id]
	if definition.has("social_event_chance"): offer["social_event_chance"] = definition.social_event_chance
	return offer

const CAREER_TOPICS := {
	"insecurity": ["Уверенность в профессии","confidence"],
	"perseverance": ["Упорство в работе","rank"],
	"disappointment": ["Мотивация к работе","motivation"],
	"inspiration": ["Вдохновение в работе","rank"],
}

static func _career_current(story: Dictionary, person: RefCounted) -> bool:
	return story.definition_id not in CAREER_TOPICS or story.state.career_profession_revision == person.profession_revision

func professional_xp_bonus(person: RefCounted, skill: int) -> float:
	if not _is_active_resident(person): return 0.0
	for index in range(_active.size() - 1, -1, -1):
		var story: Dictionary = _active[index]
		var bonus: float = _definitions[story.definition_id].get("professional_xp_bonus",0.0)
		if bonus > 0.0 and story.state.career_skill == skill and _has_role(story,person) and _career_current(story,person):
			return bonus
	return 0.0

func thought_for(person: RefCounted) -> Dictionary:
	for offer in stories_for(person):
		var story_id: String = offer.definition_id
		if Love.THEMES.has(story_id): return Love.thought(story_id,offer.state)
		if Conspiracy.THEMES.has(story_id): return Conspiracy.thought(story_id,offer.state)
		if story_id in CAREER_TOPICS:
			var topic: Array = CAREER_TOPICS[story_id]
			var field: String = topic[1]
			var value: int = person.get_skill_rank(offer.state.career_skill) if field == "rank" else int(offer.state[field])
			return {"definition_id":story_id,"topic":topic[0],"counter":field,"value":value}
		if story_id == "feud":
			var score := int(offer.state.reconsideration)
			return {"definition_id": story_id, "topic": "Переосмысление вражды", "counter": "reconsideration", "value": score}
		if story_id == "truce":
			var registry: RefCounted = _registry_ref.get_ref()
			var first := _person(offer.roles.first, registry)
			var second := _person(offer.roles.second, registry)
			if first == null or second == null: continue
			return {"definition_id": story_id, "topic": "Отношения с противником",
				"counter": "link_level", "value": registry.social_links.get_level(first, second)}
		if story_id not in ["fall", "embitterment", "obsession"] or offer.roles.hero.instance != person.get_instance_id(): continue
		var topic := "Сомнения"
		if story_id == "fall":
			var score := int(offer.state.responsibility)
			if score > 0: topic = "Принятие ответственности"
			if score < 0: topic = "Самооправдание"
			return {"definition_id": story_id, "topic": topic, "counter": "responsibility", "value": score}
		var score := int(offer.state.resentment)
		if score >= 5: topic = "Обвинение окружающих"
		if score <= 0: topic = "Принятие"
		return {"definition_id": story_id, "topic": topic, "counter": "resentment", "value": score}
	var trait_topic := Conspiracy.resident_theme(person) if _is_active_resident(person) else ""
	return Conspiracy.thought(trait_topic) if not trait_topic.is_empty() else {}

func conversation_weight(first: RefCounted, second: RefCounted, include_conversation_weight: bool = true) -> float:
	if (first != null and first.is_visitor) or (second != null and second.is_visitor): return 1.0
	for index in range(_active.size() - 1, -1, -1):
		var story: Dictionary = _active[index]
		var definition: Dictionary = _definitions[story.definition_id]
		if Love.THEMES.has(story.definition_id):
			var registry: RefCounted = _registry_ref.get_ref()
			if first == null or second == null or registry == null: continue
			var directed := Love.directed(story,first,second,registry)
			if directed.has("weight"): return directed.weight
		if include_conversation_weight and definition.has("opponent_contact_modifiers") and _matches_opponent(story, first, second):
			return float(definition.opponent_contact_modifiers.conversation_weight)
		if not definition.has("conversation_weight") and not definition.has("hero_contact_modifiers"): continue
		if not _matches_pair(story, first, second): continue
		if include_conversation_weight and definition.has("conversation_weight"): return float(definition.conversation_weight)
		if definition.has("hero_contact_modifiers") and story.roles.hero.instance == first.get_instance_id():
			return float(definition.hero_contact_modifiers.conversation_weight)
	return 1.0

func contact_modifiers(first: RefCounted, second: RefCounted) -> Dictionary:
	if first == null or second == null or first == second or first.is_visitor or second.is_visitor: return {}
	var actor: Dictionary = {}
	var other: Dictionary = {}
	var has_solo := false
	for index in range(_active.size() - 1, -1, -1):
		var story: Dictionary = _active[index]
		var definition: Dictionary = _definitions[story.definition_id]
		# The first value for each key wins independently in this direction.
		if Love.THEMES.has(story.definition_id):
			var registry: RefCounted = _registry_ref.get_ref()
			if registry == null: continue
			var a := Love.directed(story,first,second,registry)
			var b := Love.directed(story,second,first,registry)
			if a.has("positive_to_negative"): actor.merge({"positive_to_negative":a.positive_to_negative})
			if b.has("positive_to_negative"): other.merge({"positive_to_negative":b.positive_to_negative})
			continue
		if definition.has("contact_modifiers") and _matches_pair(story, first, second):
			actor.merge(definition.contact_modifiers)
			other.merge(definition.contact_modifiers)
			if definition.contact_modifiers.has("negative_opinion_delta"):
				actor["fixed_opinion"] = true
				other["fixed_opinion"] = true
		if definition.has("hero_contact_modifiers") and _matches_pair(story, first, second):
			var hero := {"positive_to_negative": -float(definition.hero_contact_modifiers.positive_shift)}
			var direction := actor if story.roles.hero.instance == first.get_instance_id() else other
			direction.merge(hero)
		if definition.has("opponent_contact_modifiers"):
			var modifier := {"positive_to_negative": float(definition.opponent_contact_modifiers.negative_shift)}
			if _matches_opponent(story, first, second): actor.merge(modifier)
			if _matches_opponent(story, second, first): other.merge(modifier)
		if not definition.has("solo_contact_modifiers"): continue
		var identity: Dictionary = story.roles[definition.roles[0]]
		if identity.instance == first.get_instance_id():
			_merge_solo_modifiers(definition.solo_contact_modifiers, actor, other)
			has_solo = true
		elif identity.instance == second.get_instance_id():
			_merge_solo_modifiers(definition.solo_contact_modifiers, other, actor)
			has_solo = true
	# Preserve the neutral direction returned for a solo modifier, after all merges.
	if has_solo:
		actor.merge({"positive_to_negative": 0.0})
		other.merge({"positive_to_negative": 0.0})
	var result: Dictionary = {}
	if not actor.is_empty(): result["actor"] = actor
	if not other.is_empty(): result["other"] = other
	return result

static func _merge_solo_modifiers(modifiers: Dictionary, hero: Dictionary, partner: Dictionary) -> void:
	if not hero.has("positive_to_negative") and (modifiers.has("hero_positive_shift") or modifiers.has("hero_negative_shift")):
		hero["positive_to_negative"] = float(modifiers.get("hero_negative_shift", 0)) - float(modifiers.get("hero_positive_shift", 0))
	if not hero.has("negative_opinion_delta") and modifiers.has("hero_negative_opinion_delta"):
		hero["negative_opinion_delta"] = int(modifiers.hero_negative_opinion_delta)
	if not hero.has("positive_opinion_delta") and modifiers.has("hero_positive_opinion_delta"):
		hero["positive_opinion_delta"] = int(modifiers.hero_positive_opinion_delta)
	if not partner.has("positive_to_negative") and modifiers.has("other_negative_shift"):
		partner["positive_to_negative"] = float(modifiers.other_negative_shift)
	if not partner.has("negative_opinion_delta") and modifiers.has("other_negative_opinion_delta"):
		partner["negative_opinion_delta"] = int(modifiers.other_negative_opinion_delta)

func lesson_for(first: RefCounted, second: RefCounted) -> Dictionary:
	for index in range(_active.size() - 1, -1, -1):
		var story: Dictionary = _active[index]
		if _definitions[story.definition_id].get("pair_rule") != "mentor_student" or not _matches_pair(story, first, second): continue
		var mentor_first: bool = story.roles.mentor.instance == first.get_instance_id()
		return {"instance_id": story.instance_id, "student": "other" if mentor_first else "actor", "skill": story.state.professional_skill}
	return {}

static func _matches_pair(story: Dictionary, first: RefCounted, second: RefCounted) -> bool:
	if first == null or second == null or first == second or story.roles.size() != 2: return false
	var identities: Array = story.roles.values()
	return (identities[0].instance == first.get_instance_id() and identities[1].instance == second.get_instance_id()) or (identities[1].instance == first.get_instance_id() and identities[0].instance == second.get_instance_id())

static func _matches_opponent(story: Dictionary, hero: RefCounted, opponent: RefCounted) -> bool:
	return hero != null and opponent != null and story.roles.hero.instance == hero.get_instance_id() and story.roles.opponent.instance == opponent.get_instance_id()

func _minute() -> int:
	var clock: Node = _clock_ref.get_ref() if _clock_ref != null else null
	return clock.total_minutes if is_instance_valid(clock) else -1

func process_night(has_work_context: Callable = Callable()) -> Dictionary:
	if _busy: return {"status": "busy"}
	var registry: RefCounted = _registry_ref.get_ref() if _registry_ref != null else null
	var minute := _minute()
	if registry == null or minute < 0: return {"status": "invalid_world"}
	var time: int = minute % Clock.MINUTES_PER_DAY
	if time >= Clock.NIGHT_END and time < Clock.NIGHT_START: return {"status": "not_night"}
	@warning_ignore("integer_division")
	var night: int = minute / Clock.MINUTES_PER_DAY + int(time >= Clock.NIGHT_START)
	if night <= _last_night: return {"status": "already_processed"}
	_last_night = night # Reserve before reading the registry or considering any candidates.
	_busy = true
	_has_work_context = has_work_context
	var people: Array = registry.get_residents().filter(func(person): return _current(person, registry))
	var outcome: Dictionary = {"status": "processed", "night": night, "finished": [], "started": [], "attempts": [], "triggers": []}
	var continuation_requests: Array = []
	var saved_arc_requests: Array = []
	var love_requests: Array = []
	# Resolve the causes before evaluating other chapters against the resulting status.
	for index in range(_active.size()-1,-1,-1):
		var story: Dictionary = _active[index]
		if story.definition_id not in ["courtship","family_discord"]: continue
		var cast := Love.cast_of(story,registry)
		var status := Love.night_status(story,cast,registry)
		if status >= 0:
			registry.family.set_romantic_status(cast.hero,cast.beloved,status,minute,story.instance_id)
	# Remove all finished casts before checking which continuations can start.
	for story in _active.duplicate():
		var definition: Dictionary = _definitions[story.definition_id]
		var reasons := _finish_reasons(story, definition, registry, night)
		var ending := {}
		if Conspiracy.THEMES.has(story.definition_id):
			ending = Conspiracy.ending(story,_person(story.roles.hero,registry),people,minute,"duration" in reasons)
			if not ending.is_empty(): reasons.append(ending.reason)
		if Love.THEMES.has(story.definition_id):
			var final := Love.ending(story,Love.cast_of(story,registry),registry,"duration" in reasons,rng)
			if not final.is_empty():
				reasons.append(final.reason)
				if not final.next.is_empty(): love_requests.append({"ending":final,"predecessor":story.definition_id})
		if reasons.is_empty(): continue
		_active.erase(story)
		_remove_story_moodlet(story.instance_id)
		if Conspiracy.THEMES.has(story.definition_id):
			_finish_conspiracy(story,ending,registry,people)
		outcome.finished.append({"instance_id": story.instance_id, "definition_id": story.definition_id, "reasons": reasons, "state": story.state.duplicate(true), "roles": story.roles.duplicate(true)})
		var followup: String = ending.get("next","")
		if not followup.is_empty() and _definitions.has(followup):
			saved_arc_requests.append({"story":story,"followup":followup})
			continue
		if "fall" in reasons: followup = definition.get("fall_followup", "")
		elif "responsibility_accepted" in reasons: followup = definition.get("redemption_followup", "")
		elif "embitterment" in reasons or "relapse" in reasons: followup = definition.get("embitterment_followup", "")
		elif "feud_obsession" in reasons: followup = definition.get("obsession_followup", "")
		elif "feud_truce" in reasons or ("obsession_cleared" in reasons and "tragedy" not in reasons and "duration" not in reasons):
			followup = definition.get("truce_followup", "")
		if followup.is_empty():
			continuation_requests.append({"story": story, "definition": definition, "reasons": reasons})
		else:
			saved_arc_requests.append({"story": story, "followup": followup})
	for request in continuation_requests:
		_continue_story(request.story, request.definition, request.reasons, people, registry, night, outcome)
	# Saved arcs use the same slot and duplicate-cast checks as other starts.
	for request in saved_arc_requests:
		_continue_saved_arc(request.story, _definitions[request.followup], registry, night, outcome)
	for request in love_requests:
		var followup: Dictionary = request.ending
		if _definitions.has(followup.next):
			_start(_definitions[followup.next],followup.cast,registry,night,outcome,"continuation",request.predecessor,followup.saved)
	_run_triggers(registry, night, outcome)
	_run_romance_triggers(registry,night,outcome)
	# Five slots, at most two lead residents per free slot. No retries hidden in matching.
	var slots: int = MAX_STORIES - _active.size()
	for slot in slots:
		for attempt in ATTEMPTS_PER_SLOT:
			var available: Array = people.filter(func(person): return _current(person, registry))
			var row: Dictionary = {"slot": slot, "attempt": attempt + 1, "resident": "", "status": "no_residents"}
			outcome.attempts.append(row)
			if available.is_empty(): break
			var lead: RefCounted = available[rng.randi_range(0, available.size() - 1)]
			row.resident = String(lead.id)
			var candidates: Array = []
			for definition in _definitions.values():
				if definition.weight <= 0 or definition.has("start_trigger") or definition.get("continuation_only", false): continue
				var kept: Dictionary = {definition.roles[0]: lead}
				if _can_assign(definition, people, kept, registry):
					candidates.append({"option_weight": float(definition.weight), "definition": definition, "kept": kept})
			row.status = "no_match"
			if candidates.is_empty(): continue
			var selected: Dictionary = _pick(candidates)
			var cast := _random_cast(selected.definition, people, selected.kept, registry)
			row.status = "started" if _start(selected.definition, cast, registry, night, outcome, "new") else "invalid_cast"
			if row.status == "started": break
	_has_work_context = Callable()
	_busy = false
	return _readonly_copy(outcome)

func _run_romance_triggers(registry: RefCounted, night: int, outcome: Dictionary) -> void:
	var pending := _pending_romance.values()
	_pending_romance.clear()
	pending.sort_custom(func(a,b): return int(a.occurrence_id) < int(b.occurrence_id))
	for packet in pending:
		if not packet.context.story_instance.is_empty(): continue
		var followup := Love.followup(packet,registry,rng)
		if followup.is_empty() or not _definitions.has(followup.next): continue
		var started := _start(_definitions[followup.next],followup.cast,registry,night,outcome,"trigger","",followup.saved)
		outcome.triggers.append({"trigger":"romance.changed","result_id":packet.id,"definition_id":followup.next,
			"status":"started" if started else "unavailable"})

func _finish_conspiracy(story: Dictionary, ending: Dictionary, registry: RefCounted, people: Array) -> void:
	if story.definition_id == "enlightenment":
		for person in people: person.moodlets.remove_type(Conspiracy.STATUS)
	var hero := _person(story.roles.hero,registry)
	if hero == null: return
	if ending.has("grant"): hero.add_trait(ending.grant)
	if ending.has("replace"): hero.replace_trait(Traits.FOOLISH,ending.replace)

func _continue_saved_arc(story: Dictionary, next: Dictionary, registry: RefCounted, night: int, outcome: Dictionary) -> void:
	if Conspiracy.THEMES.has(next.id):
		var hero := _person(story.roles.hero,registry)
		if hero != null: _start(next,{"hero":hero},registry,night,outcome,"continuation",story.definition_id)
		return
	if next.id == "obsession" or next.id == "truce":
		var identities: Dictionary = story.roles
		var first := _person(identities.get("first", identities.get("hero", {})), registry)
		var second := _person(identities.get("second", identities.get("opponent", {})), registry)
		if first == null or second == null: return
		if next.id == "truce":
			_start(next, {"first": first, "second": second}, registry, night, outcome, "continuation", story.definition_id)
			return
		var first_opinion: int = first.get_opinion(second.id)
		var second_opinion: int = second.get_opinion(first.id)
		var first_is_hero := first_opinion < second_opinion or (first_opinion == second_opinion and rng.randi_range(0, 1) == 0)
		var hero := first if first_is_hero else second
		var opponent := second if first_is_hero else first
		_start(next, {"hero": hero, "opponent": opponent}, registry, night, outcome, "continuation", story.definition_id)
		return
	var saved: Dictionary = story.state.fall if next.id == "fall" else story.state.lost_link
	var cast := {"hero": _person(story.roles.hero, registry)}
	if next.id != "embitterment":
		var friend_identity: Dictionary = saved if next.id == "fall" else story.roles.friend
		cast["friend"] = _person(friend_identity, registry)
	_start(next, cast, registry, night, outcome, "continuation", story.definition_id, saved)

func _continue_story(story: Dictionary, definition: Dictionary, reasons: Array, people: Array, registry: RefCounted, night: int, outcome: Dictionary) -> void:
	if story.definition_id in CAREER_TOPICS:
		_continue_career(story,reasons,people,registry,night,outcome)
		return
	var options: Array = []
	var no_continuation: Dictionary = {}
	var unused_weight := 0.0
	var guaranteed: Dictionary = {}
	for continuation in definition.continuations:
		if continuation.weight <= 0: continue
		if continuation.story == "":
			no_continuation = {"option_weight": float(continuation.weight), "definition": {}}
			options.append(no_continuation)
			continue
		var next: Dictionary = _definitions[continuation.story]
		var casts := _continuation_casts(story, next, continuation, reasons, people, registry)
		if not casts.is_empty():
			var option := {"option_weight": float(continuation.weight), "definition": next, "casts": casts}
			if continuation.get("lost_last_positive_link", false) or continuation.get("new_friend_pair", false):
				guaranteed = option
				break
			options.append(option)
		elif continuation.get("same_pair_after_rank_raise", false) or continuation.get("raised_rival", false):
			unused_weight += float(continuation.weight)
	var selected := guaranteed
	if selected.is_empty():
		no_continuation.option_weight += unused_weight
		selected = _pick(options)
	if selected.definition.is_empty(): return
	var casts: Array = selected.casts
	var kept: Dictionary = casts[0] if casts.size() == 1 else casts[rng.randi_range(0, casts.size() - 1)]
	var cast := _random_cast(selected.definition, people, kept, registry)
	_start(selected.definition, cast, registry, night, outcome, "continuation", story.definition_id)

func _continue_career(story: Dictionary, reasons: Array, people: Array, registry: RefCounted, night: int, outcome: Dictionary) -> void:
	var hero := _person(story.roles.hero, registry)
	if hero == null or not _career_current(story,hero) or "career_inactivity" in reasons: return
	var target := ""
	if "career_rank_raised" in reasons: target = "inspiration"
	elif "career_discouraged" in reasons or (story.definition_id == "perseverance" and "duration" in reasons):
		target = "disappointment"
	var retry_used: bool = story.state.career_retry_used
	var cast := {"hero":hero}
	if "career_ready" in reasons:
		var perseverance: Dictionary = _definitions.get("perseverance",{})
		var mentorship: Dictionary = _definitions.get("mentorship",{})
		var student := {"student":hero}
		var can_continue := not retry_used and not perseverance.is_empty() and _can_assign(perseverance,people,cast,registry)
		var has_mentor := not mentorship.is_empty() and _can_assign(mentorship,people,student,registry)
		if has_mentor and (not can_continue or rng.randi_range(0,1) == 0):
			target = "mentorship"
			cast = _random_cast(mentorship,people,student,registry)
		elif can_continue:
			target = "perseverance"
			retry_used = story.definition_id == "disappointment"
	if not target.is_empty() and _definitions.has(target):
		_start(_definitions[target],cast,registry,night,outcome,"continuation",story.definition_id,
			{"career_retry_used":retry_used,"career_arc":story.state.career_arc})

func _continuation_casts(story: Dictionary, next: Dictionary, continuation: Dictionary, reasons: Array, people: Array, registry: RefCounted) -> Array:
	if continuation.get("new_friend_pair", false):
		if "positive_link_formed" not in reasons: return []
		var cast := {
			next.roles[0]: _person(story.roles.hero, registry),
			next.roles[1]: _person(story.state.get("new_friend", {}), registry),
		}
		return [cast] if _can_assign(next, people, cast, registry) else []
	var raised_rival: bool = continuation.get("raised_rival", false)
	var lost_last_link: bool = continuation.get("lost_last_positive_link", false)
	if raised_rival or lost_last_link:
		var casts: Array = []
		for role in story.roles:
			if raised_rival and "professional_rank_raised:" + role not in reasons: continue
			var person := _person(story.roles[role], registry)
			var candidate := {next.roles[0]: person}
			if _can_assign(next, people, candidate, registry): casts.append(candidate)
		return casts
	var kept: Dictionary = {}
	if continuation.get("same_pair_after_rank_raise", false):
		kept = _rank_raise_cast(story, reasons, registry)
		if kept.is_empty(): return []
	else:
		for role in next.roles:
			var person := _person(story.roles.get(role, {}), registry)
			if person != null and _fits(person, next, role, registry): kept[role] = person
	return [kept] if _can_assign(next, people, kept, registry) else []

func _run_triggers(registry: RefCounted, night: int, outcome: Dictionary) -> void:
	var pending := _pending_triggers.values()
	_pending_triggers.clear()
	while not pending.is_empty():
		var options: Array = []
		var eligible: Array = []
		for row in pending:
			var definition: Dictionary = _definitions[row.definition_id]
			var person := _person(row.resident, registry)
			var status := ""
			if person == null: status = "resident_unavailable"
			elif _has_active_cast(definition, {definition.roles[0]: person}): status = "duplicate_cast"
			elif not _fits(person, definition, definition.roles[0], registry): status = "start_conditions"
			elif _active.size() >= MAX_STORIES: status = "capacity"
			if not status.is_empty():
				row["status"] = status
				outcome.triggers.append(row)
				continue
			eligible.append(row)
			options.append({"option_weight": float(definition.weight), "definition": definition, "person": person, "row": row})
		if options.is_empty(): break
		var draw := _pick(options)
		var chosen: Dictionary = draw.row
		var cast := {draw.definition.roles[0]: draw.person}
		var started := _start(draw.definition, cast, registry, night, outcome, "trigger")
		chosen["status"] = "started" if started else "invalid_cast"
		outcome.triggers.append(chosen)
		eligible.erase(chosen)
		pending = eligible

func _rank_raise_cast(story: Dictionary, reasons: Array, registry: RefCounted) -> Dictionary:
	if not reasons.any(func(reason): return reason.begins_with("professional_rank_raised:")): return {}
	var identities: Array = story.roles.values()
	var first := _person(identities[0], registry)
	var second := _person(identities[1], registry)
	if first == null or second == null or first.profession != second.profession: return {}
	var skill: int = Profession.professional_skill(first.profession)
	if skill < 0: return {}
	var first_rank: Skill.Rank = first.get_skill_rank(skill as Skill.Type)
	var second_rank: Skill.Rank = second.get_skill_rank(skill as Skill.Type)
	if first_rank == second_rank: return {}
	return {"mentor": first, "student": second} if first_rank > second_rank else {"mentor": second, "student": first}

func _finish_reasons(story: Dictionary, definition: Dictionary, registry: RefCounted, night: int) -> Array:
	var reasons: Array = []
	if night - story.start_day >= story.duration_days: reasons.append("duration")
	for role in story.roles:
		if _person(story.roles[role], registry) == null: reasons.append("participant_unavailable:" + role)
	if story.definition_id in CAREER_TOPICS:
		_finish_career(story,registry,reasons)
	if definition.get("finish_on_pair_change", false):
		var skill: int = Skill.Type[story.state.professional_skill.to_upper()]
		for role in story.roles:
			var participant := _person(story.roles[role], registry)
			if participant == null: continue
			if participant.profession != story.state.profession: reasons.append("profession_changed:" + role)
			if participant.get_skill_rank(skill as Skill.Type) > story.state["rank_" + role]: reasons.append("professional_rank_raised:" + role)
	var pair_rule: String = definition.get("pair_rule", "")
	if pair_rule in ["positive_link", "acquaintance_link"]:
		var first := _person(story.roles[definition.roles[0]], registry)
		var second := _person(story.roles[definition.roles[1]], registry)
		if first != null and second != null:
			var level: int = registry.social_links.get_level(first, second)
			if pair_rule == "positive_link":
				if level < story.state.initial_link_level: reasons.append("link_level_lowered")
			elif level >= 2: reasons.append("new_friendship")
			elif level <= 0: reasons.append("disappointment")
			elif "duration" in reasons: reasons.append("stayed_acquaintances")
	if definition.get("pair_rule") == "mentor_student":
		var mentor := _person(story.roles.mentor, registry)
		var student := _person(story.roles.student, registry)
		for role in story.roles:
			var participant := _person(story.roles[role], registry)
			if participant != null and participant.profession != story.state.profession: reasons.append("profession_changed:" + role)
		if mentor != null and student != null:
			var skill: Skill.Type = Skill.Type[story.state.professional_skill.to_upper()]
			if student.get_skill_rank(skill) >= mentor.get_skill_rank(skill): reasons.append("student_caught_up")
			if registry.social_links.get_level(mentor, student) <= -2: reasons.append("became_enemies")
	if story.definition_id == "pride":
		if story.state.has("fall"): reasons.append("fall")
		if story.state.realization >= 3: reasons.append("realization")
	if story.definition_id == "fall":
		if story.state.responsibility >= 5: reasons.append("responsibility_accepted")
		if story.state.responsibility <= -5: reasons.append("embitterment")
	if story.definition_id == "redemption":
		var hero := _person(story.roles.hero, registry)
		var friend := _person(story.roles.friend, registry)
		if hero != null and friend != null:
			var level: int = registry.social_links.get_level(hero, friend)
			if level >= story.state.lost_link_level:
				reasons.append("redemption_completed")
			else:
				if level < story.state.initial_link_level: reasons.append("relapse")
				if "duration" in reasons: reasons.append("bitter_lesson")
	if story.definition_id == "loneliness":
		var hero := _person(story.roles.hero, registry)
		if hero != null:
			var friend: RefCounted = registry.social_links.first_positive_link_since(hero,
				story.state.link_revision_at_start, registry.is_resident_active)
			if friend != null:
				story.state["new_friend"] = Result.resident(friend, "friend")
				reasons.erase("duration")
				reasons.append("positive_link_formed")
	if story.definition_id == "embitterment":
		if story.state.resentment <= 0: reasons.append("acceptance")
		if story.state.tragedy: reasons.append("tragedy")
	if story.definition_id in ["feud", "truce"]:
		var first := _person(story.roles.first, registry)
		var second := _person(story.roles.second, registry)
		if first != null and second != null:
			var level: int = registry.social_links.get_level(first, second)
			if story.definition_id == "feud":
				if level >= 0: reasons.append("natural_reconciliation")
				elif "duration" not in reasons:
					if story.state.reconsideration >= 3: reasons.append("feud_truce")
					elif story.state.reconsideration <= -5: reasons.append("feud_obsession")
			elif level >= 0: reasons.append("reconciled")
			elif level < story.state.initial_link_level: reasons.append("truce_relapse")
			elif "duration" in reasons: reasons.append("cold_peace")
	if story.definition_id == "obsession":
		if story.state.tragedy: reasons.append("tragedy")
		if reasons.is_empty() and story.state.resentment <= 0: reasons.append("obsession_cleared")
	for index in definition.get("finish_conditions", []).size():
		var condition: Dictionary = definition.finish_conditions[index]
		var person: RefCounted = _person(story.roles.get(condition.get("role", ""), {}), registry)
		if _test(condition, person, night - story.start_day): reasons.append("condition:%d" % index)
	return reasons

func _finish_career(story: Dictionary, registry: RefCounted, reasons: Array) -> void:
	var hero := _person(story.roles.hero,registry)
	if hero == null: return
	if not _career_current(story,hero):
		reasons.append("profession_changed:hero")
		return
	if story.definition_id == "inspiration":
		if hero.get_skill_rank(story.state.career_skill) == Skill.Rank.MASTER: reasons.append("career_mastered")
		return
	if story.definition_id == "perseverance":
		var last_active := maxi(story.state.started_minute, hero.last_professional_xp_minute)
		if _minute() - last_active >= Balance.CAREER_INACTIVE_DAYS * Clock.MINUTES_PER_DAY:
			reasons.append("career_inactivity")
			return
	if story.state.get("career_rank_raised",false):
		reasons.append("career_rank_raised")
		return
	if "duration" in reasons: return
	if story.definition_id == "insecurity":
		if story.state.confidence >= 3: reasons.append("career_ready")
		elif story.state.confidence <= -3: reasons.append("career_discouraged")
	elif story.definition_id == "disappointment":
		if story.state.motivation >= 3: reasons.append("career_ready")
		elif story.state.motivation <= -3: reasons.append("career_lost_interest")

func _start(definition: Dictionary, cast: Dictionary, registry: RefCounted, night: int, outcome: Dictionary, source: String, predecessor: String = "", saved_loss: Dictionary = {}) -> bool:
	if _active.size() >= MAX_STORIES or not _group_has_room(definition) or cast.size() != definition.roles.size(): return false
	var identities: Dictionary = {}
	var used: Array = []
	for role in definition.roles:
		var person: RefCounted = cast.get(role)
		if not _current(person, registry) or person in used or not _fits(person, definition, role, registry): return false
		used.append(person)
		identities[role] = {"id": String(person.id), "instance": person.get_instance_id()}
	var state: Dictionary = definition.get("state", {}).duplicate(true)
	if definition.id in CAREER_TOPICS:
		var skill := Profession.professional_skill(cast.hero.profession)
		state["career_skill"] = skill
		state["career_profession_revision"] = cast.hero.profession_revision
		state["rank_hero"] = cast.hero.get_skill_rank(skill)
		state["career_retry_used"] = saved_loss.get("career_retry_used",false)
		if definition.id == "perseverance": state["started_minute"] = _minute()
	if definition.get("continuation_only", false) and definition.id in ["obsession", "truce"] and source != "continuation": return false
	if definition.id == "obsession":
		state["tragedy"] = false
		state["link_revision_at_start"] = registry.social_links.latest_revision()
	if definition.id == "loneliness":
		state["link_revision_at_start"] = registry.social_links.latest_revision()
	if definition.id in ["fall", "redemption", "embitterment"]:
		if saved_loss.is_empty(): return false
		state["lost_link_level"] = saved_loss.previous_level
		state["lost_link"] = saved_loss.duplicate(true)
		if definition.id == "embitterment":
			state["tragedy"] = false
			state["link_revision_at_start"] = registry.social_links.latest_revision()
		if definition.id == "redemption":
			var level: int = registry.social_links.get_level(cast.hero, cast.friend)
			if level >= state.lost_link_level: return false
			state["initial_link_level"] = level
	if Love.THEMES.has(definition.id):
		if not Love.can_start(definition.id,cast,registry,_minute(),source,saved_loss): return false
		Love.initialize(definition.id,state,cast,registry,saved_loss)
	if _has_active_cast(definition, cast): return false
	if definition.has("pair_rule"):
		var first: RefCounted = cast[definition.roles[0]]
		var second: RefCounted = cast[definition.roles[1]]
		if not _pair_fits(first, second, definition.pair_rule, registry): return false
		if definition.pair_rule in ["positive_link", "negative_link"]:
			state["initial_link_level"] = registry.social_links.get_level(first, second)
		elif definition.pair_rule in ["same_profession_rank", "mentor_student"]:
			var skill: int = Profession.professional_skill(first.profession)
			state["profession"] = first.profession
			state["professional_skill"] = Skill.Type.keys()[skill].to_lower()
			for role in definition.roles: state["rank_" + role] = cast[role].get_skill_rank(skill as Skill.Type)
	_sequence += 1
	var story: Dictionary = {"definition_id": definition.id, "instance_id": JSON.stringify([get_instance_id(), _sequence]), "roles": identities, "start_day": night, "duration_days": int(definition.max_days), "state": state, "events": definition.events.duplicate()}
	if definition.id in CAREER_TOPICS: state["career_arc"] = saved_loss.get("career_arc",story.instance_id)
	_active.append(story)
	if definition.has("story_moodlet"):
		var marker: Dictionary = definition.story_moodlet
		var store: RefCounted = cast[marker.role].moodlets
		var time := _minute()
		if store.add({"id":marker.type,"type":marker.type,"scope":story.instance_id,
				"created_minute":time,"source_occurrence_id":story.instance_id,
				"context":{"display_name":marker.title},"modifiers":[{"channel":"mood.offset","value":marker.mood_offset}] if marker.has("mood_offset") else []}):
			_scoped_moodlets[story.instance_id] = {"store":weakref(store),"entry":store.scoped_id(marker.type,story.instance_id)}
	var announcement := {"instance_id": story.instance_id, "definition_id": story.definition_id, "source": source}
	if not predecessor.is_empty(): announcement["predecessor"] = predecessor
	outcome.started.append(announcement)
	return true

func _remove_story_moodlet(instance: String) -> void:
	var marker: Dictionary = _scoped_moodlets.get(instance,{})
	if marker.is_empty(): return
	_scoped_moodlets.erase(instance)
	var store: RefCounted = marker.store.get_ref()
	if store != null: store.remove(marker.entry)

func _current(person: RefCounted, registry: RefCounted) -> bool:
	return person != null and not person.is_visitor and registry.get_resident(person.id) == person and registry.is_resident_active(person)

func _person(identity: Dictionary, registry: RefCounted) -> RefCounted:
	if identity.is_empty(): return null
	var person: RefCounted = registry.get_resident(identity.id)
	return person if _current(person, registry) and person.get_instance_id() == identity.instance else null

func _has_active_cast(definition: Dictionary, cast: Dictionary) -> bool:
	var members: Dictionary = {}
	if definition.get("symmetric_roles", false):
		for person in cast.values(): members[person.get_instance_id()] = true
	for story in _active:
		if story.definition_id != definition.id: continue
		if not members.is_empty():
			if story.roles.values().all(func(identity): return members.has(identity.instance)): return true
			continue
		var same := true
		for role in definition.roles:
			if story.roles[role].instance != cast[role].get_instance_id():
				same = false
				break
		if same: return true
	return false

func _fits(person: RefCounted, definition: Dictionary, role: String, registry: RefCounted) -> bool:
	if definition.id in CAREER_TOPICS:
		var skill := Profession.professional_skill(person.profession)
		if skill < 0: return false
		if definition.id in ["insecurity","perseverance"]:
			var last_xp: int = person.last_professional_xp_minute
			var elapsed := _minute() - last_xp
			if last_xp < 0 or elapsed < 0 or elapsed > Balance.CAREER_RECENT_XP_DAYS * Clock.MINUTES_PER_DAY: return false
			if _has_work_context.is_valid() and not _has_work_context.call(person): return false
			var rank: int = person.get_skill_rank(skill)
			if definition.id == "insecurity" and rank != Skill.Rank.PROFANE: return false
			if definition.id == "perseverance" and rank == Skill.Rank.MASTER: return false
	if definition.get("requires_positive_link", false) and not registry.social_links.has_positive_link(person): return false
	if definition.get("requires_no_positive_link", false) and registry.social_links.has_positive_link(person): return false
	for condition in definition.get("start_conditions", []):
		if condition.role == role and not _test(condition, person): return false
	return true

func _pools(definition: Dictionary, people: Array, kept: Dictionary, registry: RefCounted) -> Dictionary:
	var pools: Dictionary = {}
	for role in definition.roles:
		if kept.has(role):
			var person: RefCounted = kept[role]
			if not _current(person, registry) or not _fits(person, definition, role, registry): return {}
			pools[role] = [person]
		else:
			pools[role] = people.filter(func(person): return _current(person, registry) and person not in kept.values() and _fits(person, definition, role, registry))
		if pools[role].is_empty(): return {}
	return pools

func _love_casts(definition: Dictionary, people: Array, kept: Dictionary, registry: RefCounted) -> Array:
	var lead: RefCounted = kept.get("hero")
	if lead == null: return []
	return Love.candidates(definition.id,lead,people,registry,_minute()).filter(func(cast): return not _has_active_cast(definition,cast))

func _can_assign(definition: Dictionary, people: Array, kept: Dictionary, registry: RefCounted) -> bool:
	if Love.THEMES.has(definition.id): return not _love_casts(definition,people,kept,registry).is_empty()
	if not _group_has_room(definition) or kept.values().size() != _unique_people(kept.values()).size(): return false
	var pools := _pools(definition, people, kept, registry)
	if pools.size() != definition.roles.size(): return false
	if definition.has("pair_rule"):
		var first_role: String = definition.roles[0]
		var second_role: String = definition.roles[1]
		for first in pools[first_role]:
			for second in pools[second_role]:
				if _pair_fits(first, second, definition.pair_rule, registry) and not _has_active_cast(definition, {first_role: first, second_role: second}):
					return true
		return false
	return _has_unused_matching(definition, pools)

func _has_unused_matching(definition: Dictionary, pools: Dictionary) -> bool:
	var assigned: Dictionary = {}
	for role in definition.roles:
		if not _augment(role, pools, assigned, {}): return false
	var cast: Dictionary = {}
	for role in pools:
		for person in pools[role]:
			if assigned.get(person.get_instance_id()) == role:
				cast[role] = person
				break
	if not _has_active_cast(definition, cast): return true
	# A different symmetric cast must include someone outside this matching.
	# For ordered roles it is enough to change one role's assignment.
	var symmetric: bool = definition.get("symmetric_roles", false)
	for role in definition.roles:
		if pools[role].size() < 2: continue
		var excluded := assigned if symmetric else {cast[role].get_instance_id(): true}
		var candidates: Array = pools[role].filter(func(person): return not excluded.has(person.get_instance_id()))
		if candidates.is_empty(): continue
		var alternative := pools.duplicate()
		alternative[role] = candidates
		if _has_unused_matching(definition, alternative): return true
	return false

func _augment(role: String, pools: Dictionary, assigned: Dictionary, visited: Dictionary) -> bool:
	for person in pools[role]:
		var identity: int = person.get_instance_id()
		if visited.has(identity): continue
		visited[identity] = true
		if not assigned.has(identity) or _augment(assigned[identity], pools, assigned, visited):
			assigned[identity] = role
			return true
	return false

func _random_cast(definition: Dictionary, people: Array, kept: Dictionary, registry: RefCounted) -> Dictionary:
	if Love.THEMES.has(definition.id):
		var eligible := _love_casts(definition,people,kept,registry)
		return {} if eligible.is_empty() else eligible[rng.randi_range(0,eligible.size()-1)]
	var cast: Dictionary = kept.duplicate()
	for role in definition.roles:
		if cast.has(role): continue
		var options: Array = []
		for person in people:
			if person in cast.values() or not _current(person, registry) or not _fits(person, definition, role, registry): continue
			var probe := cast.duplicate()
			probe[role] = person
			if _can_assign(definition, people, probe, registry): options.append(person)
		if options.is_empty(): return {}
		cast[role] = options[rng.randi_range(0, options.size() - 1)]
	return cast

func _pair_fits(first: RefCounted, second: RefCounted, rule: String, registry: RefCounted) -> bool:
	if first == second: return false
	if rule == "positive_link": return registry.social_links.get_level(first, second) > 0
	if rule == "acquaintance_link":
		return registry.social_links.get_level(first, second) == 1 and registry.social_links.has_capacity_for_transition(first, second, 2)
	if rule == "feuding_link": return registry.social_links.get_level(first, second) in [-1, -2]
	if rule == "negative_link": return registry.social_links.get_level(first, second) < 0
	if first.profession != second.profession: return false
	var skill: int = Profession.professional_skill(first.profession)
	if skill < 0: return false
	var rank: Skill.Rank = first.get_skill_rank(skill as Skill.Type)
	var other_rank: Skill.Rank = second.get_skill_rank(skill as Skill.Type)
	if rule == "mentor_student":
		if rank <= other_rank or registry.social_links.get_level(first,second) < 0: return false
	elif rank == Skill.Rank.MASTER or rank != other_rank: return false
	return not _has_work_context.is_valid() or (_has_work_context.call(first) and _has_work_context.call(second))

static func _unique_people(people: Array) -> Array:
	var result: Array = []
	for person in people:
		if person not in result: result.append(person)
	return result

func _pick(options: Array) -> Dictionary:
	var maximum := 0.0
	for option in options: maximum = maxf(maximum, option.option_weight)
	for option in options: option.option_weight /= maximum
	return Choice.pick(options, rng)

func _test(condition: Dictionary, person: RefCounted, elapsed: int = 0) -> bool:
	var value: Variant
	if condition.field == "elapsed_days": value = elapsed
	else:
		if person == null: return false
		match condition.field:
			"mood": value = person.mood
			"traits": value = person.traits.map(func(trait_id): return Traits.keys()[trait_id])
			"activity": value = Activity.keys()[person.activity]
			_: value = person.get_need(Needs[condition.field.trim_prefix("need.").to_upper()]).value
	match condition.op:
		"eq": return value == condition.value
		"has": return value is Array and condition.value in value
		"gte": return Data.number(value) and value >= condition.value
		"lte": return Data.number(value) and value <= condition.value
	return false

static func _valid_condition(value: Variant, roles: Array, finish: bool) -> bool:
	if not value is Dictionary or not Data.only_keys(value, ["role", "field", "op", "value"]) or not value.has("value"): return false
	if not Data.text(value.get("field")): return false
	if value.value is Array or value.value is Dictionary or value.get("op") not in ["eq", "has", "gte", "lte"]: return false
	if value.op in ["gte", "lte"] and not Data.number(value.value): return false
	if value.get("field") == "elapsed_days":
		return finish and not value.has("role") and value.op != "has" and Data.integer(value.value) and value.value >= 0
	if value.get("role") not in roles: return false
	return value.get("field") in ["mood", "activity", "traits"] or (value.get("field", "").begins_with("need.") and value.field.trim_prefix("need.").to_upper() in Needs)

static func _valid_definition(value: Variant) -> bool:
	if not value is Dictionary or not Data.only_keys(value, ["id", "roles", "weight", "max_days", "start_conditions", "finish_conditions", "state", "events", "continuations", "pair_rule", "symmetric_roles", "finish_on_pair_change", "conversation_weight", "contact_modifiers", "solo_contact_modifiers", "start_trigger", "requires_positive_link", "requires_no_positive_link", "continuation_only", "fall_followup", "redemption_followup", "embitterment_followup", "hero_contact_modifiers", "truce_followup", "obsession_followup", "opponent_contact_modifiers", "professional_xp_bonus", "social_event_chance", "concurrency_group", "max_concurrent", "temporary_background", "story_moodlet"]): return false
	if not Data.text(value.get("id")) or not Data.number(value.get("weight")) or value.weight < 0 or not Data.integer(value.get("max_days")) or value.max_days <= 0: return false
	if not value.get("roles") is Array or value.roles.is_empty() or not Data.tags(value.roles): return false
	for role in value.roles:
		if not role.is_valid_identifier(): return false
	if value.has("concurrency_group") != value.has("max_concurrent"): return false
	if value.has("concurrency_group"):
		if not Data.text(value.concurrency_group) or not Data.integer(value.max_concurrent) or value.max_concurrent < 1: return false
	if not Data.tags(value.get("temporary_background", [])): return false
	if value.has("story_moodlet"):
		var marker: Variant = value.story_moodlet
		if not marker is Dictionary or not Data.only_keys(marker,["role","type","title","mood_offset"]): return false
		if marker.has("mood_offset") and (not Data.number(marker.mood_offset) or absf(marker.mood_offset) > 100): return false
		if marker.get("role") not in value.roles or not Data.text(marker.get("type")) or not Data.text(marker.get("title")): return false
	if not value.get("state", {}) is Dictionary: return false
	if Conspiracy.THEMES.has(value.id) and value.roles != ["hero"]: return false
	if Love.THEMES.has(value.id):
		if value.roles != Love.ROLES[value.id]: return false
		if Love.COUNTERS.has(value.id) and not Data.integer(value.get("state",{}).get(Love.COUNTERS[value.id])): return false
	if value.id in ["suspicion","paranoia"] and not Data.integer(value.get("state",{}).get("suspicion")): return false
	if value.id == "investigation" and not Data.integer(value.get("state",{}).get("conviction")): return false
	if not value.get("symmetric_roles", false) is bool: return false
	if value.id in CAREER_TOPICS:
		if value.roles != ["hero"] or value.get("continuation_only",false) != (value.id != "insecurity"): return false
		if not Data.integer(value.get("state",{}).get("last_work_day")): return false
		if value.id == "insecurity" and not Data.integer(value.state.get("confidence")): return false
		if value.id == "disappointment" and not Data.integer(value.state.get("motivation")): return false
	var chance: Variant = value.get("social_event_chance", 1.0)
	if not Data.number(chance) or chance < 0.0 or chance > 1.0: return false
	if value.has("professional_xp_bonus"):
		var bonus: Variant = value.professional_xp_bonus
		if value.id not in ["perseverance","inspiration"] or not Data.number(bonus) or bonus <= 0.0 or bonus > 1.0: return false
	if value.has("pair_rule") and (value.pair_rule not in ["same_profession_rank","mentor_student","positive_link","acquaintance_link","feuding_link","negative_link"] or value.roles.size() != 2): return false
	if value.get("pair_rule") == "mentor_student" and value.roles != ["mentor","student"]: return false
	if value.has("conversation_weight") and (value.roles.size()!=2 or not Data.number(value.conversation_weight) or value.conversation_weight<=0): return false
	if not value.get("requires_positive_link", false) is bool or not value.get("requires_no_positive_link", false) is bool or not value.get("continuation_only", false) is bool: return false
	if value.get("requires_positive_link", false) and value.get("requires_no_positive_link", false): return false
	if value.id == "loneliness" and (value.roles != ["hero"] or not value.get("requires_no_positive_link", false)): return false
	if value.has("fall_followup") and (value.id != "pride" or not Data.text(value.fall_followup)): return false
	if value.has("redemption_followup") and (value.id != "fall" or not Data.text(value.redemption_followup)): return false
	if value.has("embitterment_followup") and (value.id not in ["fall", "redemption"] or not Data.text(value.embitterment_followup)): return false
	if value.has("truce_followup") and (value.id not in ["feud", "obsession"] or not Data.text(value.truce_followup)): return false
	if value.has("obsession_followup") and (value.id != "feud" or not Data.text(value.obsession_followup)): return false
	if value.id == "feud" and (value.roles != ["first", "second"] or value.get("pair_rule") != "feuding_link" or not Data.integer(value.get("state", {}).get("reconsideration"))): return false
	if value.id == "truce" and (value.roles != ["first", "second"] or value.get("pair_rule") != "negative_link" or not value.get("continuation_only", false)): return false
	if value.id == "obsession" and (value.roles != ["hero", "opponent"] or value.get("pair_rule") != "negative_link" or not value.get("continuation_only", false) or not Data.integer(value.get("state", {}).get("resentment"))): return false
	if value.has("opponent_contact_modifiers"):
		var modifiers: Variant = value.opponent_contact_modifiers
		if value.id != "obsession" or not modifiers is Dictionary or not Data.only_keys(modifiers, ["conversation_weight", "negative_shift"]): return false
		if not Data.number(modifiers.get("conversation_weight")) or modifiers.conversation_weight <= 0: return false
		if not Data.number(modifiers.get("negative_shift")) or modifiers.negative_shift < 0 or modifiers.negative_shift > 70: return false
	if value.get("continuation_only", false) and value.has("start_trigger"): return false
	if value.has("start_trigger") and (value.start_trigger != "skill.raised" or value.roles.size() != 1): return false
	if value.has("solo_contact_modifiers"):
		var solo: Variant = value.solo_contact_modifiers
		var shifts := ["hero_positive_shift", "hero_negative_shift", "other_negative_shift"]
		var opinion_deltas := ["hero_negative_opinion_delta", "other_negative_opinion_delta"]
		if (value.roles.size() != 1 and value.id != "obsession") or not solo is Dictionary or solo.is_empty() or not Data.only_keys(solo, shifts + opinion_deltas + ["hero_positive_opinion_delta"]): return false
		for field in shifts:
			if not solo.has(field): continue
			if not Data.number(solo[field]) or solo[field] < 0 or solo[field] > 70: return false
		for field in opinion_deltas:
			if not solo.has(field): continue
			var delta: Variant = solo[field]
			if not Data.integer(delta) or delta < -100 or delta >= 0: return false
		var positive: Variant = solo.get("hero_positive_opinion_delta", 1)
		if not Data.integer(positive) or positive <= 0 or positive > 100: return false
	if value.has("hero_contact_modifiers"):
		var directed: Variant = value.hero_contact_modifiers
		if value.roles != ["hero", "friend"] or not directed is Dictionary or not Data.only_keys(directed, ["conversation_weight", "positive_shift"]): return false
		if not Data.number(directed.get("conversation_weight")) or directed.conversation_weight <= 0: return false
		if not Data.number(directed.get("positive_shift")) or directed.positive_shift < 0 or directed.positive_shift > 70: return false
	if value.has("contact_modifiers"):
		var modifiers: Variant = value.contact_modifiers
		if value.roles.size() != 2 or not modifiers is Dictionary or not Data.only_keys(modifiers, ["positive_to_negative", "negative_opinion_delta"]): return false
		var shift: Variant = modifiers.get("positive_to_negative")
		if not Data.number(shift) or absf(shift) > 70: return false
		if modifiers.has("negative_opinion_delta"):
			var delta: Variant = modifiers.negative_opinion_delta
			if not Data.integer(delta) or delta < -100 or delta >= 0: return false
	if not value.get("finish_on_pair_change", false) is bool: return false
	if value.get("finish_on_pair_change", false) and value.get("pair_rule") != "same_profession_rank": return false
	if value.get("pair_rule") in ["positive_link", "negative_link"]:
		if value.get("state", {}).has("initial_link_level") or value.get("state", {}).size() >= 32: return false
	elif value.get("pair_rule") in ["same_profession_rank", "mentor_student"]:
		if value.get("state", {}).size() > 28: return false
		for key in ["profession", "professional_skill", "rank_" + value.roles[0], "rank_" + value.roles[1]]:
			if value.get("state", {}).has(key): return false
	if not value.get("events") is Array or not Data.tags(value.events): return false
	if not value.get("state", {}) is Dictionary or value.get("state", {}).size() > 32: return false
	for item in value.get("state", {}).values():
		if item is Array or item is Dictionary: return false
	for field in ["start_conditions", "finish_conditions"]:
		if not value.get(field, []) is Array: return false
		for condition in value.get(field, []):
			if not _valid_condition(condition, value.roles, field == "finish_conditions"): return false
	if value.id == "pride" and (value.roles != ["hero"] or not Data.number(value.get("state", {}).get("realization"))): return false
	if value.id == "fall":
		if value.roles != ["hero", "friend"] or not value.get("continuation_only", false): return false
		if not Data.integer(value.state.get("responsibility")) or not Data.integer(value.state.get("last_work_day")): return false
	if value.id == "redemption" and (value.roles != ["hero", "friend"] or not value.get("continuation_only", false)): return false
	if value.id == "embitterment":
		if value.roles != ["hero"] or not value.get("continuation_only", false): return false
		if not Data.integer(value.get("state", {}).get("resentment")): return false
	if not value.get("continuations") is Array: return false
	var seen: Dictionary = {}
	var has_lost_link_followup := false
	var has_new_friend_followup := false
	for continuation in value.continuations:
		if not continuation is Dictionary or not Data.only_keys(continuation, ["story", "weight", "same_pair_after_rank_raise", "raised_rival", "lost_last_positive_link", "new_friend_pair"]): return false
		if not continuation.get("same_pair_after_rank_raise", false) is bool or not continuation.get("raised_rival", false) is bool: return false
		if continuation.get("raised_rival", false) and (continuation.get("same_pair_after_rank_raise", false) or continuation.get("story", "") == "" or not value.get("finish_on_pair_change", false)): return false
		if not continuation.get("story") is String or not Data.number(continuation.get("weight")) or continuation.weight < 0 or seen.has(continuation.story): return false
		if not continuation.get("lost_last_positive_link", false) is bool: return false
		if not continuation.get("new_friend_pair", false) is bool: return false
		if continuation.get("new_friend_pair", false):
			if has_new_friend_followup or value.id != "loneliness" or continuation.story.is_empty() or continuation.weight <= 0: return false
			has_new_friend_followup = true
		if continuation.get("lost_last_positive_link", false):
			if has_lost_link_followup or value.get("pair_rule") != "positive_link" or continuation.story.is_empty() or continuation.weight <= 0: return false
			if continuation.get("same_pair_after_rank_raise", false) or continuation.get("raised_rival", false): return false
			has_lost_link_followup = true
		if continuation.story.is_empty() and continuation.weight <= 0: return false
		if continuation.get("same_pair_after_rank_raise", false) and (continuation.story.is_empty() or not value.get("finish_on_pair_change", false)): return false
		seen[continuation.story] = true
	return seen.has("")

static func _readonly_copy(value: Variant) -> Variant:
	var result: Variant = value.duplicate(true)
	_freeze(result)
	return result

static func _freeze(value: Variant) -> void:
	if value is Dictionary:
		for item in value.values(): _freeze(item)
		value.make_read_only()
	elif value is Array:
		for item in value: _freeze(item)
		value.make_read_only()
