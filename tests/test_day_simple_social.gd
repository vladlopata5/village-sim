extends "res://tests/test_competition_main.gd"
const SIMPLE_IDS := ["social.work_useful_hint", "social.work_extra_questions", "social.meal_funny_story", "social.meal_quiet_lunch"]
const VARIANTS := [0, 3, 2, 3]

func _run() -> void:
	catalog_contract()
	await production_matrix()
	await original_meal_snapshot()
	legacy_disabled()
	await real_meal_start()
	await competition_priority()
	print("Simple day social: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func backgrounds() -> Array:
	return JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/day_background.json"))

func catalog_contract() -> void:
	var definitions := backgrounds()
	var archive: Array = JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/social_work_meal.json")).definitions
	check(definitions.size() == 5 and definitions[0].id == BUSINESS, "Five backgrounds retain the original business definition")
	for index in SIMPLE_IDS.size():
		var id: String = SIMPLE_IDS[index]
		var old: Dictionary = archive.filter(func(d): return d.id == id)[0]
		var current: Dictionary = definitions.filter(func(d): return d.id == id)[0]
		check(not old.enabled and current.effects.is_empty() and current.weight == old.weight, "Migrated ID is disabled only in the old channel, with one unchanged weight and no effects")
		check(current.chat.speaker == old.effects[0].owner.role, "Original speaker A/B is preserved")
		var partner: String = "actor" if current.chat.speaker == "other" else "other"
		check(current.chat.text == old.params.chat_text[VARIANTS[index]].replace("partner", partner), "One existing wording is rebound to the actual counterpart")
		check(preload("res://scripts/day_event_processor.gd").valid_definition(current), "Production definition uses the unchanged processor schema")
		check(current.conditions.size() == (5 if id.begins_with("social.meal_") else 3), "MEAL adds only the two original EATING checks")
	check(archive.filter(func(d): return d.enabled and d.id.begins_with("social.work_")).size() == 6, "Six remaining WORK definitions are unchanged and enabled")
	check(archive.filter(func(d): return d.enabled and d.id.begins_with("social.meal_")).size() == 7, "Seven remaining MEAL definitions are unchanged and enabled")

func tagged_contact(world: Node, context: int, rolls: Array, tags_a: Array, tags_b: Array) -> RefCounted:
	var a: RefCounted = world.residents[0]
	var b: RefCounted = world.residents[1]
	world.social_events.rng.rolls = rolls.duplicate()
	world.social_events.rng.cursor = 0
	world.social_events.rng.neutral_participants = [a, b]
	return world.social_events.resolve(a, b, context, tags_a, tags_b, &"shared-place")

func expected_background(context: int, rolls: Array, tags_a: Array, tags_b: Array) -> String:
	if rolls[0] != 50: return ""
	if context == SocialResult.Context.WORK:
		if rolls[1] == 100: return SIMPLE_IDS[0]
		if rolls[1] == 0: return SIMPLE_IDS[1]
		if rolls[1] == 50: return BUSINESS
	if context == SocialResult.Context.MEAL and "EATING" in tags_a and "EATING" in tags_b:
		if rolls[1] == 100: return SIMPLE_IDS[2]
		if rolls[1] == 50: return SIMPLE_IDS[3]
	return ""

func production_matrix() -> void:
	var world := prepare_main()
	var history: RefCounted = world.game_events.chronicle
	var history_before: Array = history.entries()
	world.game_events.free(); world.game_events = null
	var messages: Array = []
	world.day_events.resident_message.connect(func(id, name, text): messages.append([id, name, text]))
	var original_stores := stores(world)
	var definitions := backgrounds()
	for gender_pair in 4:
		for index in 2:
			var feminine: bool = (gender_pair & (1 << index)) != 0
			world.residents[index].resident_name = ("Анна" if feminine else "Степан") if index == 0 else ("Марина" if feminine else "Иван")
			world.residents[index].grammatical_gender = Traits.GrammaticalGender.FEMININE if feminine else Traits.GrammaticalGender.MASCULINE
		for context in SocialResult.Context.values():
			for rolls in REACTIONS:
				for eating in 4:
					var tags_a: Array = ["EATING", "VISITOR"] if eating & 1 else ["WORKING", "WORKER"]
					var tags_b: Array = ["EATING", "VISITOR"] if eating & 2 else ["TALKING", "VISITOR"]
					var expected := expected_background(context, rolls, tags_a, tags_b)
					world.day_events.rng.seed = gate_seed(true)
					var before: int = messages.size()
					var result := tagged_contact(world, context, rolls, tags_a, tags_b)
					check(result != null and result.confirmed_result() != null, "Real source emits a canonical result without EventEngine")
					check(messages.size() == before + int(not expected.is_empty()), "Exact context, ordered reactions and both original meal tags determine eligibility")
					if not expected.is_empty():
						var definition: Dictionary = definitions.filter(func(d): return d.id == expected)[0]
						var speaker: RefCounted = world.residents[0] if definition.chat.speaker == "actor" else world.residents[1]
						var values: Dictionary = {"actor": world.residents[0].event_text_projection(), "other": world.residents[1].event_text_projection(), "speaker": speaker.event_text_projection()}
						check(messages.back() == [speaker.id, speaker.resident_name, Renderer.render(definition.chat.text, values).text] and not "{" in messages.back()[2], "Correct author and real renderer work in all four gender combinations")
					var snapshot: Dictionary = result.confirmed_result().snapshot().context
					check(world.residents[0].get_opinion(world.residents[1].id) == snapshot.opinion_after_1 and world.residents[1].get_opinion(world.residents[0].id) == snapshot.opinion_after_2, "Narration adds no directed opinion beyond the confirmed contact")
					var rng_state: int = world.day_events.rng.state
					world.social_events.interaction_committed.emit(result)
					check(messages.size() == before + int(not expected.is_empty()) and world.day_events.rng.state == rng_state, "Repeating an admitted, refused or unmatched receipt neither rerolls nor republishes")
	check(stores(world) == original_stores and history.entries() == history_before, "Entire matrix leaves moodlets, memories, XP and chronicle unchanged")
	for index in SIMPLE_IDS.size():
		for admitted in [false, true]:
			var context: int = SocialResult.Context.WORK if index < 2 else SocialResult.Context.MEAL
			var rolls: Array = [50, 100] if index in [0, 2] else [50, 0] if index == 1 else [50, 50]
			var probe := RandomNumberGenerator.new(); probe.seed = gate_seed(admitted)
			probe.randf()
			if admitted: probe.randf()
			world.day_events.rng.seed = gate_seed(admitted)
			var before: int = messages.size()
			tagged_contact(world, context, rolls, ["EATING"], ["EATING"])
			check(messages.size() == before + int(admitted) and world.day_events.rng.state == probe.state, "All four definitions share one native 50-percent gate and one actual weighted choice")
	world.free(); await process_frame

func original_meal_snapshot() -> void:
	var world := prepare_main()
	world.game_events.free(); world.game_events = null
	var messages: Array = []
	world.day_events.resident_message.connect(func(id, name, text): messages.append([id, name, text]))
	var edit_snapshot := func(observed):
		var legacy_copy: Dictionary = observed.confirmed_context(); legacy_copy.payload.tags_1.clear(); legacy_copy.payload.tags_2.clear()
		for person in world.residents: person.activity = Activity.Type.IDLE
	world.social_events.event_resolved.connect(edit_snapshot)
	world.day_events.rng.seed = gate_seed(true)
	var tags_a: Array = ["EATING", "VISITOR"]; var tags_b: Array = ["EATING", "VISITOR"]
	var result := tagged_contact(world, SocialResult.Context.MEAL, [50, 100], tags_a, tags_b)
	tags_a.clear(); tags_b.clear()
	var fact: RefCounted = result.confirmed_result()
	var copy: Dictionary = fact.snapshot(); copy.context.tags_1.clear(); copy.context.tags_2.append("EDITED")
	check(fact.snapshot().context.tags_1 == ["EATING", "VISITOR"] and fact.snapshot().context.tags_2 == ["EATING", "VISITOR"], "Both confirmed tag lists survive caller, legacy payload and reader-copy edits")
	check(messages.size() == 1 and world.residents[0].activity == Activity.Type.IDLE, "MEAL preserves original presence semantics even when a callback changes the later activity")
	world.social_events.event_resolved.disconnect(edit_snapshot)
	for person in world.residents: person.activity = Activity.Type.EATING
	var before: int = messages.size(); world.day_events.rng.seed = gate_seed(true)
	tagged_contact(world, SocialResult.Context.MEAL, [50, 100], ["EATING"], ["WORKING"])
	check(messages.size() == before, "Live EATING alone cannot substitute missing confirmed EATING on the other side")
	# Historical/unknown tags fail closed instead of inferring state from context.
	var receipt := preload("res://scripts/confirmed_game_result.gd").new(world.social_events, "social.resolved", "missing-meal-tags", world.game_time.total_minutes, [preload("res://scripts/confirmed_game_result.gd").resident(world.residents[0], "actor"), preload("res://scripts/confirmed_game_result.gd").resident(world.residents[1], "other")], {"interaction": "MEAL", "reaction_1": "NEUTRAL", "reaction_2": "POSITIVE"})
	check(world.day_events.handle(receipt, 1.0, [], backgrounds()).status == "no_match" and messages.size() == before, "Absent confirmed tags never manufacture a shared meal")
	world.free(); await process_frame

func legacy_disabled() -> void:
	for index in SIMPLE_IDS.size():
		var f := fixture()
		only(f, SIMPLE_IDS[index])
		f.social.rng.rolls = [50, 100] if index in [0, 2] else [50, 0] if index == 1 else [50, 50]
		var context: int = SocialResult.Context.WORK if index < 2 else SocialResult.Context.MEAL
		var result: RefCounted = f.social.resolve(f.a, f.b, context, ["EATING"], ["EATING"])
		check(f.service.replay(result.confirmed_context().occurrence_id).status == "no_match", "Admitted old executor cannot run the disabled production definition")
		check(f.service.completed_events().is_empty() and f.service.chronicle.size() == 0 and f.a.memories.size() + f.b.memories.size() + f.a.moodlets.size() + f.b.moodlets.size() == 0, "Disabled old definition leaves no history, personal effects or completed occurrence")
		cleanup(f)

func real_meal_start() -> void:
	for rolls in [[50, 100], [50, 50]]:
		var world := prepare_main()
		var history: RefCounted = world.game_events.chronicle
		var history_before: Array = history.entries()
		world.game_events.free(); world.game_events = null
		var first: Node = world.resident_runtimes[0]; var second: Node = world.resident_runtimes[1]
		for actor in [first, second]: actor.data.hunger = 80
		world.social_events.enabled = false
		check(first.needs.try_eat(8000), "First resident buys and approaches a real meal")
		arrive(first)
		world.social_events.enabled = true
		world.social_events.rng.rolls = rolls.duplicate(); world.social_events.rng.cursor = 0
		world.social_events.rng.neutral_participants = [second.data, first.data]
		world.social_contacts.operation_rng = CountingRng.new(); world.social_contacts.participant_rng = CountingRng.new()
		world.day_events.rng.seed = gate_seed(true)
		var received: Array = []; var facts: Array = []
		world.day_events.resident_message.connect(func(id, name, text): received.append([id, name, text]))
		world.social_events.interaction_committed.connect(func(result): facts.append(result.confirmed_result()))
		check(second.needs.try_eat(8000), "Second resident independently buys a real meal")
		arrive(second)
		check(first.data.activity == Activity.Type.EATING and second.data.activity == Activity.Type.EATING and facts.size() == 1, "Real operation-start pipeline confirms two physical diners exactly once")
		if facts.is_empty(): world.free(); continue
		var snapshot: Dictionary = facts[0].snapshot()
		check("EATING" in snapshot.context.tags_1 and "EATING" in snapshot.context.tags_2, "Canonical receipt retains both real operation tags")
		var speaker: RefCounted = first.data if rolls[1] == 100 else second.data
		check(received.size() == 1 and received[0][0] == speaker.id and history.entries() == history_before, "Production MEAL chat uses the original B/A author without an old engine or additional chronicle")
		check(world.kitchen_data.resources.get_amount(Goods.FOOD) == 2 and first.needs._minutes_left == 30 and second.needs._minutes_left == 30, "Narrative does not transfer food or change the ordinary meal duration")
		world.free(); await process_frame

func competition_priority() -> void:
	var world := start_competition()
	world.game_events.free(); world.game_events = null
	var messages: Array = []
	world.day_events.resident_message.connect(func(id, name, text): messages.append([id, name, text]))
	var before: Dictionary = world.story_director.events_for(world.residents[0])
	world.day_events.rng.seed = gate_seed(true)
	tagged_contact(world, SocialResult.Context.MEAL, [50, 50], ["EATING"], ["EATING"])
	var silent: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/story_competition.json")).filter(func(d): return d.id == "competition.silent_rivalry")[0]
	var values: Dictionary = {"actor": world.residents[0].event_text_projection(), "other": world.residents[1].event_text_projection()}
	check(messages.size() == 1 and messages[0][2] == Renderer.render(silent.chat.text, values).text, "Competition wins over the matching migrated quiet-lunch background with exactly one chat")
	world.day_events.rng.seed = gate_seed(true)
	tagged_contact(world, SocialResult.Context.WORK, [50, 100], ["WORKING"], ["VISITOR"])
	check(messages.size() == 2 and messages.back()[0] == world.residents[1].id, "When competition has no matching reaction pattern the new useful-hint background is available")
	check(world.story_director.events_for(world.residents[0]) == before, "Background migration neither changes the story event set nor nightly state")
	world.free(); await process_frame
