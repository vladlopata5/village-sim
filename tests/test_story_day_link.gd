extends "res://tests/test_day_event_processor.gd"
const Night = preload("res://scripts/night_story_director.gd")
const StoryCatalog = preload("res://scripts/story_event_catalog.gd")
class TrackingRegistry extends "res://scripts/player_control.gd":
	var population_reads := 0
	func get_residents() -> Array:
		population_reads += 1
		return super.get_residents()
class CallbackStore extends "res://scripts/moodlet_store.gd":
	var before_prepare: Callable
	func prepare_add(record: Dictionary) -> Dictionary:
		if before_prepare.is_valid():
			var action := before_prepare
			before_prepare = Callable()
			action.call()
		return super.prepare_add(record)

func fixture() -> Dictionary:
	var f: Dictionary = {"registry": TrackingRegistry.new(), "clock": Clock.new(), "processor": Processor.new(), "a": Person.new("a", "Иван", 25), "b": Person.new("b", "Анна", 22), "messages": [], "catalog": StoryCatalog.new()}
	root.add_child(f.clock)
	f.clock.set_process(false)
	f.clock.total_minutes = 600
	f.b.grammatical_gender = preload("res://scripts/trait_type.gd").GrammaticalGender.FEMININE
	f.a.set_traits([Trait.GLUTTON])
	f.b.set_traits([Trait.SOCIABLE])
	for person in [f.a, f.b]:
		f.registry.register_resident(person)
		person.bind_result_clock(f.clock)
		person.moodlets.bind_clock(f.clock)
		person.memories.bind_clock(f.clock)
	f.processor.setup(f.registry, f.clock)
	f.processor.resident_message.connect(func(id, name, text): f.messages.append([id, name, text]))
	f["background"] = JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/day_background.json"))
	return f

func story_definition(id: String = "pair", events: Array = ["test.story"]) -> Dictionary:
	return {"id": id, "roles": ["lead", "partner"], "weight": 1, "max_days": 1,
		"start_conditions": [{"role": "lead", "field": "traits", "op": "has", "value": "GLUTTON"}, {"role": "partner", "field": "traits", "op": "has", "value": "SOCIABLE"}],
		"events": events, "continuations": [{"story": "", "weight": 1}]}

func story_event(id: String = "test.story") -> Dictionary:
	return {"id": id, "trigger": "social.resolved", "weight": 1,
		"conditions": [{"field": "context.interaction", "op": "eq", "value": "WORK"}, {"field": "context.reaction_1", "op": "eq", "value": "NEUTRAL"}, {"field": "context.reaction_2", "op": "eq", "value": "NEUTRAL"}],
		"effects": [], "chat": {"speaker": "actor", "text": "Тест истории: {other.with}."}, "story_roles": {"actor": "lead", "other": "partner"}}

func launch(f: Dictionary, definitions: Array, count: int = 1) -> void:
	f.clock.total_minutes = 1380
	var found := false
	for value in 100:
		f["director"] = Night.new()
		f.director.setup(f.registry, f.clock)
		check(f.director.configure(definitions), "Test-only story definitions validate")
		f.director.rng.seed = value
		f.director.process_night()
		if f.director.active_stories().size() == count:
			found = true
			break
	check(found, "Night processing assigns the expected stories and identities")
	f.clock.total_minutes = 1860
	f.registry.population_reads = 0

func social_fact(f: Dictionary, actor: RefCounted = null, other: RefCounted = null, context: Dictionary = {}) -> RefCounted:
	sequence += 1
	var payload: Dictionary = {"interaction": "WORK", "reaction_1": "NEUTRAL", "reaction_2": "NEUTRAL"}
	payload.merge(context, true)
	return Result.new(self, "social.resolved", "link:%d" % sequence, f.clock.total_minutes, [Result.resident(actor if actor != null else f.a, "actor"), Result.resident(other if other != null else f.b, "other")], payload)

func handle_link(f: Dictionary, input: RefCounted, chance: float = 1.0) -> Dictionary:
	var prepared: Dictionary = f.catalog.prepare(input, f.director, f.registry)
	return f.processor.handle(input, chance, prepared.definitions, f.background, prepared.guard)

func run() -> void:
	priority_and_fallback()
	casts_and_identities()
	two_stories_actor_only()
	ended_and_atomic()
	index_validation()
	print("Story/day link: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func priority_and_fallback() -> void:
	var f := fixture()
	launch(f, [story_definition()])
	check(f.catalog.configure([story_event()]), "A day definition plus a small role map configures the ID index")
	var events_before: Dictionary = f.director.events_for(f.a)
	var input := social_fact(f)
	var random := RandomNumberGenerator.new()
	random.seed = 42
	random.randf()
	random.randf()
	f.processor.rng.seed = 42
	var outcome := handle_link(f, input)
	check(outcome.status == "completed" and outcome.source == "story" and outcome.definition_id == "test.story" and f.messages.size() == 1, "The story has priority over a matching production background")
	check(f.processor.rng.state == random.state, "Exactly one admission and one weighted selection, without another story gate")
	check(handle_link(f, input).status == "duplicate" and f.messages.size() == 1 and f.processor.rng.state == random.state, "The same canonical receipt cannot execute twice")
	check(f.registry.population_reads == 0 and f.director.events_for(f.a) == events_before, "Day routing never enumerates the population or changes the story event set")
	var mismatch := story_event()
	mismatch.conditions.append({"role": "actor", "field": "need.hunger", "op": "gte", "value": 100})
	f.a.hunger = 0
	f.catalog.configure([mismatch])
	check(handle_link(f, social_fact(f)).definition_id == "social.work_business_chat", "No eligible story allows the unchanged background")
	f.catalog.configure([])
	check(handle_link(f, social_fact(f)).source == "background", "Unknown event IDs do not turn into other catalog entries")
	f.catalog.configure([story_event("test.not_allowed")])
	check(handle_link(f, social_fact(f)).source == "background", "Only the fixed IDs of the active story are looked up")
	f.catalog.configure([story_event()])
	var before: int = f.messages.size()
	check(handle_link(f, social_fact(f), 0.0).status == "not_admitted" and f.messages.size() == before, "Zero admission applies to story and background together")
	cleanup(f)

func casts_and_identities() -> void:
	var f := fixture()
	var outsider := Person.new("outside", "Степан", 30)
	f.registry.register_resident(outsider)
	launch(f, [story_definition()])
	f.catalog.configure([story_event()])
	check(handle_link(f, social_fact(f, f.a, outsider)).source == "background", "A specific-cast event requires the actual other participant to match the assigned partner")
	check(handle_link(f, social_fact(f, f.b, f.a)).source == "background", "Roles are not silently swapped when the story partner becomes result actor")
	check(f.catalog.prepare(social_fact(f, outsider, f.a), f.director, f.registry).definitions.is_empty(), "An outsider does not receive the other participant's story")
	check(handle_link(f, social_fact(f, outsider, f.a)).source == "background", "Residents without stories use only the background pool")
	var reverse := story_event()
	reverse.story_roles = {"actor": "partner", "other": "lead"}
	f.catalog.configure([reverse])
	check(handle_link(f, social_fact(f, f.b, f.a)).source == "story", "An explicit map permits the authored reversed perspective")
	var open_cast := story_event()
	open_cast.erase("story_roles")
	f.catalog.configure([open_cast])
	check(handle_link(f, social_fact(f, f.a, outsider)).source == "story", "Omitting a cast requirement permits a live story actor to interact with someone else")
	f.registry.unregister_resident(f.b.id, false)
	var replacement := Person.new(f.b.id, "Анна", 22)
	f.registry.register_resident(replacement)
	check(handle_link(f, social_fact(f, f.a, replacement)).source == "background", "All assigned identities must remain alive, even without a specific contact-cast requirement")
	check(f.registry.population_reads == 0, "No population scan is hidden in cast and identity checks")
	cleanup(f)

func two_stories_actor_only() -> void:
	var f := fixture()
	var c := Person.new("c", "Степан", 30)
	var d := Person.new("d", "Марина", 25)
	c.set_traits([Trait.INTROVERTED])
	d.set_traits([Trait.PRUDENT])
	f.registry.register_resident(c)
	f.registry.register_resident(d)
	var second := story_definition("second", ["test.second"])
	second.start_conditions[0].value = "INTROVERTED"
	second.start_conditions[1].value = "PRUDENT"
	launch(f, [story_definition(), second], 2)
	var first_event := story_event()
	first_event.erase("story_roles")
	var second_event := story_event("test.second")
	second_event.erase("story_roles")
	second_event.weight = 100000
	f.catalog.configure([first_event, second_event])
	check(handle_link(f, social_fact(f, f.a, c)).definition_id == "test.story", "Actor A's story alone participates, regardless of the other story's weight")
	check(handle_link(f, social_fact(f, c, f.a)).definition_id == "test.second" and f.messages.size() == 2, "Reversing the actual initiator changes the one relevant story")
	cleanup(f)

func ended_and_atomic() -> void:
	var f := fixture()
	launch(f, [story_definition()])
	f.catalog.configure([story_event()])
	var input := social_fact(f)
	var stale: Dictionary = f.catalog.prepare(input, f.director, f.registry)
	f.a.remove_trait(Trait.GLUTTON)
	f.clock.total_minutes = 2820
	f.director.process_night()
	check(f.director.events_for(f.a).is_empty(), "The next night ends the test story and releases its events")
	check(f.processor.handle(input, 1.0, stale.definitions, f.background, stale.guard).status == "prepare_failed" and f.messages.is_empty(), "Even a previously prepared story packet cannot execute after the story ends")
	check(handle_link(f, social_fact(f)).source == "background", "Fresh results after the end use only the background")
	cleanup(f)
	var atomic_fixture := fixture()
	launch(atomic_fixture, [story_definition()])
	var event := story_event()
	event.effects = [mood(), memory()]
	atomic_fixture.catalog.configure([event])
	var store := CallbackStore.new("a")
	atomic_fixture.a.moodlets = store
	# The story ends during preflight at the SAME minute: clock checks alone cannot catch it.
	atomic_fixture.clock.total_minutes = 2820
	store.before_prepare = func():
		atomic_fixture.a.remove_trait(Trait.GLUTTON)
		atomic_fixture.director.process_night()
	var outcome := handle_link(atomic_fixture, social_fact(atomic_fixture))
	check(outcome.status == "prepare_failed" and atomic_fixture.a.moodlets.size() == 0 and atomic_fixture.b.memories.size() == 0 and atomic_fixture.messages.is_empty(), "Final story validation preserves all-or-nothing effects and suppresses chat when the story ended during preparation")
	cleanup(atomic_fixture)
	var refused_fixture := fixture()
	launch(refused_fixture, [story_definition()])
	event = story_event()
	event.effects = [mood("actor", "first"), mood("other", "second")]
	refused_fixture.catalog.configure([event])
	refused_fixture.b.moodlets = RejectingStore.new("b")
	outcome = handle_link(refused_fixture, social_fact(refused_fixture))
	check(outcome.status == "prepare_failed" and refused_fixture.a.moodlets.size() == 0 and refused_fixture.b.moodlets.size() == 0 and refused_fixture.messages.is_empty(), "An unapplicable mandatory effect does not commit the first write or retry the background")
	cleanup(refused_fixture)

func index_validation() -> void:
	var f := fixture()
	launch(f, [story_definition()])
	for mode in ["duplicate", "bad_map", "chance"]:
		var event := story_event()
		if mode == "bad_map": event.story_roles = {"actor": 7}
		if mode == "chance": event.effects = [mood()]; event.effects[0].chance = 1.0
		check(not f.catalog.configure([event, event] if mode == "duplicate" else [event]), "Invalid catalog configuration is rejected: " + mode)
	f.catalog.configure([story_event()])
	var input := social_fact(f)
	var prepared: Dictionary = f.catalog.prepare(input, f.director, f.registry)
	f.catalog.configure([story_event()])
	check(f.processor.handle(input, 1.0, prepared.definitions, f.background, prepared.guard).status == "prepare_failed" and f.messages.is_empty(), "Catalog replacement invalidates a pending packet without a retry")
	var target := Node.new()
	var invalid_guard := Callable(target, "is_inside_tree")
	target.free()
	prepared = f.catalog.prepare(social_fact(f), f.director, f.registry)
	check(f.processor.handle(social_fact(f), 1.0, prepared.definitions, f.background, invalid_guard).status == "prepare_failed" and f.messages.is_empty(), "A non-null but invalid story guard cannot silently disable final validation")
	cleanup(f)
