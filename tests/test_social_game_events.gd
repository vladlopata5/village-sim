extends "res://tests/test_event_effects.gd"
const SocialService = preload("res://scripts/social_event_service.gd")
const SocialResult = preload("res://scripts/social_event.gd")
# Existing stories retain their three original contexts; new contexts have separate coverage.
const LEGACY_STORY_CONTEXTS=[SocialResult.Context.CONVERSATION,SocialResult.Context.MEAL,SocialResult.Context.WORK]
const PairFacts = preload("res://scripts/resident_event_facts.gd")
const Traits = preload("res://scripts/trait_type.gd")
const Activity = preload("res://scripts/resident_activity.gd")
const Need = preload("res://scripts/need_type.gd")
class SocialRng extends RefCounted:
	var probability := 0.0
	var rolls: Array = [0, 100]
	var cursor := 0
	var chances := 0
	var neutral_participants: Array = []
	func randf() -> float:
		chances += 1
		return probability
	func randi_range(low: int, _high: int) -> int: return low
	func randf_range(_low: float, _high: float) -> float:
		var roll: float = rolls[cursor % rolls.size()]
		cursor += 1
		if roll == 50 and not neutral_participants.is_empty():
			var owner: RefCounted = neutral_participants[(cursor - 1) % 2]
			var partner: RefCounted = neutral_participants[cursor % 2]
			var probabilities: Array = SocialService.reaction_probabilities(SocialService.attitude(owner, partner))
			return probabilities[0] + probabilities[1] / 2.0
		return roll
class PairRegistry extends PlayerRegistry:
	var population_reads := 0
	func get_residents() -> Array:
		population_reads += 1
		return super.get_residents()

func fixture(people: Array = []) -> Dictionary:
	if people.is_empty(): people = [Data.new("a", "Марина", 25), Data.new("b", "Степан", 30)]
	var control := PairRegistry.new()
	for person in people: control.register_resident(person)
	var clock := Clock.new(); root.add_child(clock); clock.set_process(false); clock.total_minutes = 635
	var history := preload("res://scripts/settlement_chronicle.gd").new()
	var service := Service.new(history); root.add_child(service)
	service.setup(control, clock, func(person): return not person.id.begins_with("inactive"))
	# This fixture keeps the real skill channel and reads social results.
	# No disabled production social story is re-enabled.
	var historical: Array = []
	for trigger in ["skill.raised", "social.resolved"]:
		historical.append_array(service.catalog.definitions_for(trigger).filter(func(definition): return definition.id in ["personal.skill_progress"]))
	service.catalog.load_data({"definitions": historical}, service.facts)
	service.selector.set_chance("social.resolved", 1)
	service.selector.rng = CountingRng.new(); service.executor.rng = SequenceRng.new()
	var social := SocialService.new(); root.add_child(social); social.clock = clock; social.rng = SocialRng.new()
	service.attach_social(social)
	return {"control": control, "clock": clock, "service": service, "social": social, "rng": service.selector.rng, "a": people[0], "b": people.back()}

func cleanup(f: Dictionary) -> void:
	f.social.free()
	super.cleanup(f)

func prime(f: Dictionary, person: RefCounted = null, skill: int = Skill.Type.GATHERING) -> void:
	if person == null: person = f.b
	person.add_skill_xp(skill as Skill.Type, 400) # Actual skill.raised produces the real pride context.
	f.service.selector.rng = CountingRng.new(); f.rng = f.service.selector.rng
	f.service.executor.rng = SequenceRng.new()

func social_content(f: Dictionary) -> Dictionary:
	return {"definitions": f.service.catalog.definitions_for("social.resolved")}

func social_count(f: Dictionary) -> int:
	return f.service.completed_events().values().filter(func(row): return row.definition_id.begins_with("social.")).size()

func _run() -> void:
	confirmed_results(); hotheaded_result(); calm_result()
	await real_controllers()
	print("Confirmed social mechanics: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func hotheaded_result() -> void:
	var f := fixture(); prime(f)
	f.a.add_trait(Traits.Type.HOTHEADED)
	var rounding := CountingRng.new(); f.a.opinion_rng = rounding
	var result: RefCounted = f.social.resolve(f.a, f.b, SocialResult.Context.CONVERSATION)
	var payload: Dictionary = result.confirmed_context().payload
	check(payload.opinion_delta_1 == -1 and payload.applied_delta_1 == -2 and payload.opinion_after_1 == -2 and f.a.get_opinion("b") == -2 and f.b.get_opinion("a") == 1 and rounding.draws == 1, "HOTHEADED commits exactly one rounded directed change before JSON follow-up")
	check(social_count(f) == 0 and f.a.moodlets.size() == 0, "Retired story adds no effects or opinion")
	var event_draws: int = f.rng.draws; var effect_draws: int = f.service.executor.rng.draws
	f.social.interaction_committed.emit(result)
	check(social_count(f) == 0 and rounding.draws == 1 and f.rng.draws == event_draws and f.service.executor.rng.draws == effect_draws and f.a.get_opinion("b") == -2, "Duplicate event notification neither rerolls nor changes opinion")
	cleanup(f)

func calm_result() -> void:
	for draw in [0.0, 0.9]:
		var f := fixture(); prime(f)
		f.a.add_trait(Traits.Type.CALM)
		var rounding := SequenceRng.new(); rounding.values = [draw]; f.a.opinion_rng = rounding
		var result: RefCounted = f.social.resolve(f.a, f.b, SocialResult.Context.CONVERSATION)
		var payload: Dictionary = result.confirmed_context().payload
		var expected := -1 if draw < 0.75 else 0
		check(payload.opinion_delta_1 == -1 and payload.applied_delta_1 == expected and payload.opinion_before_1 == 0 and payload.opinion_after_1 == expected and f.a.get_opinion("b") == expected and f.b.get_opinion("a") == 1 and rounding.draws == 1, "CALM JSON context keeps zero outcome and independent reverse reaction")
		check(social_count(f) == 0, "Rounding to zero cannot resurrect old social events")
		var event_draws: int = f.rng.draws; var effect_draws: int = f.service.executor.rng.draws
		f.social.interaction_committed.emit(result)
		check(social_count(f) == 0 and rounding.draws == 1 and f.rng.draws == event_draws and f.service.executor.rng.draws == effect_draws and f.a.get_opinion("b") == expected, "Duplicate notification never rerolls CALM zero/nonzero outcomes")
		cleanup(f)

func confirmed_results() -> void:
	for context in SocialResult.Context.values():
		var f := fixture(); prime(f)
		var population_reads: int = f.control.population_reads
		var result: RefCounted = f.social.resolve(f.a, f.b, context, ["VISITOR"], ["WORKER"], &"kitchen")
		var confirmed: Dictionary = result.confirmed_context()
		check(confirmed.trigger == "social.resolved" and confirmed.actor.id == "a" and confirmed.other.id == "b" and confirmed.minute == 635, "Confirmed identity, initiator and game minute")
		check(confirmed.payload.interaction == SocialResult.Context.keys()[context] and confirmed.payload.reaction_1 == "NEGATIVE" and confirmed.payload.reaction_2 == "POSITIVE" and confirmed.payload.location_id == "kitchen", "Common adapter receives real result for " + str(context))
		check(confirmed.payload.opinion_delta_1 == -1 and confirmed.payload.applied_delta_1 == -1 and f.a.get_opinion("b") == -1 and f.b.get_opinion("a") == 1, "Only legacy directional changes apply once")
		check(social_count(f) == 0 and f.a.moodlets.size() == 0, "Social result creates no retired moodlets or old social completion")
		check(f.control.population_reads == population_reads, "New pair processing does not enumerate the settlement")
		check(not f.service.facts.read(confirmed.other, "moodlets.active").known, "No persistent duplicate of the pair stores in engine facts")
		var draws: int = f.rng.draws; var effect_draws: int = f.service.executor.rng.draws
		confirmed.payload.reaction_1 = "POSITIVE"
		f.social.interaction_committed.emit(result)
		check(social_count(f) == 0 and f.rng.draws == draws and f.service.executor.rng.draws == effect_draws and f.a.get_opinion("b") == -1, "Duplicate result neither rerolls nor reapplies legacy/new mechanics")
		check(result.confirmed_context().payload.reaction_1 == "NEGATIVE", "Read-only confirmed context remains immutable")
		cleanup(f)
	var bounded_fixture := fixture()
	bounded_fixture.a.set_opinion("b", 25); bounded_fixture.b.set_opinion("a", -25); bounded_fixture.social.rng.rolls = [100, 0]
	var bounded: Dictionary = bounded_fixture.social.resolve(bounded_fixture.a, bounded_fixture.b, SocialResult.Context.WORK).confirmed_context().payload
	check(bounded.opinion_delta_1 == 1 and bounded.applied_delta_1 == 0 and bounded.opinion_delta_2 == -1 and bounded.applied_delta_2 == 0, "Requested social deltas are distinct from clamped actual deltas")
	cleanup(bounded_fixture)

func configure_world(scene: Node) -> void:
	scene.game_time.set_process(false); scene.game_time.total_minutes = 635
	scene.game_logger.console_enabled = false
	scene.social_events.enabled = true
	scene.social_events.rng = SocialRng.new()
	scene.social_contacts.operation_rng=CountingRng.new();scene.social_contacts.participant_rng=CountingRng.new()
	scene.game_events.selector.set_chance("social.resolved", 1)
	scene.game_events.executor.rng = SequenceRng.new()

func real_controllers() -> void:
	var scene := Setup.make_scene(self); configure_original_events(scene)
	var actor: Node = scene.resident_runtimes[1]; var target: Node = scene.resident_runtimes[3]
	target.data.add_skill_xp(Skill.Type.GATHERING, 400)
	var contexts: Array = []
	scene.social_events.interaction_committed.connect(func(result): contexts.append(result.confirmed_context()))
	actor.data.get_need(Need.Type.SOCIAL).value = 100; target.data.get_need(Need.Type.SOCIAL).value = 100
	check(actor.social.try_social_at(StringName(target.data.id), 8000), "Actual social controller begins conversation")
	actor.view._process(100)
	check(contexts.size() == 2 and contexts[0].occurrence_id != contexts[1].occurrence_id and scene.social_contacts.operation_statistics.contacts == 2, "Both confirmed conversation operations enter the common branch once")
	check(actor.data.moodlets.find({"type":"success_envy"}).is_empty() and scene.game_events.completed_events().values().all(func(e): return not e.definition_id.begins_with("social.")), "Actual conversation remains mechanical plus the new channel, without old story effects")
	actor.social._on_minute(636)
	check(contexts.size() == 2, "Conversation minute ticks do not create new universal triggers")
	scene.free(); await process_frame
	scene = Setup.make_scene(self); configure_original_events(scene)
	actor = scene.resident_runtimes[1]; target = scene.resident_runtimes[3]
	target.data.add_skill_xp(Skill.Type.GATHERING, 400)
	target.data.activity = Activity.Type.WORKING; target.decision._work_cycle_active = true; target.decision._work_assignment = {"location_id": scene.kitchen_data.id}
	scene.kitchen_data.resources.add(Resources.Type.FOOD, 5); actor.data.hunger = 50
	contexts = []
	scene.social_events.interaction_committed.connect(func(result): contexts.append(result.confirmed_context()))
	check(actor.needs.try_eat(8000) and contexts.is_empty(), "Real meal route does not trigger before paid arrival")
	actor.view._process(100)
	check(contexts.is_empty() and actor.needs.meal_location_id().is_empty(), "Food pickup does not pretend standing diner and kitchen worker share a meal place")
	scene.free(); await process_frame
	scene = Setup.make_scene(self); configure_original_events(scene)
	actor = scene.resident_runtimes[1]; target = scene.resident_runtimes[3]
	scene.player_control.assign_profession(actor.data.id, Profession.Type.BUILDER); scene.player_control.assign_profession(target.data.id, Profession.Type.BUILDER)
	target.data.add_skill_xp(Skill.Type.CONSTRUCTION, 400)
	var definition: RefCounted = Definition.for_type(BuildingType.Type.HOME)
	definition.construction_requirements = {Resources.Type.PLANK: 1}
	preload("res://tests/construction_recipe_expectations.gd").single_stage(definition)
	scene.placement.select(definition); scene.placement.update_position(Vector2(-500, 200))
	var site: RefCounted = scene.placement.confirm(); site.add_delivered_material(Resources.Type.PLANK, 1)
	check(target.builder.request_work(), "Peer accepts real builder work")
	preload("res://tests/handling_test_step.gd").move_domain(target, 100)
	contexts = []
	scene.social_events.interaction_committed.connect(func(result): contexts.append(result.confirmed_context()))
	check(actor.builder.request_work(), "Initiator accepts another actual builder slot")
	preload("res://tests/handling_test_step.gd").move_domain(actor, 100)
	check(contexts.is_empty() and scene.social_contacts.operation_statistics.started>=2, "Outdoor construction cycles enter the common mechanism without random street contacts")
	scene.free(); await process_frame

func configure_original_events(scene: Node) -> void:
	configure_world(scene)
