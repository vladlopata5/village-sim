extends "res://tests/test_day_work_business_chat.gd"

func _run() -> void:
	await actual_night_and_day()
	print("Main3D story/day link: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func actual_night_and_day() -> void:
	var world := prepare_main()
	world.game_events.free()
	world.game_events = null
	world.residents[0].add_trait(Traits.Type.GLUTTON)
	world.residents[1].add_trait(Traits.Type.SOCIABLE)
	var event: Dictionary = {"id": "test.pair_chat", "trigger": "social.resolved", "weight": 1,
		"conditions": [{"field": "context.interaction", "op": "eq", "value": "WORK"}], "effects": [],
		"chat": {"speaker": "actor", "text": "Тест истории: мы поговорили {other.with}."},
		"story_roles": {"actor": "lead", "other": "partner"}}
	var pair: Dictionary = {"id": "test.pair", "roles": ["lead", "partner"], "weight": 1, "max_days": 1,
		"start_conditions": [{"role": "lead", "field": "traits", "op": "has", "value": "GLUTTON"}, {"role": "partner", "field": "traits", "op": "has", "value": "SOCIABLE"}],
		"events": ["test.pair_chat"], "continuations": [{"story": "", "weight": 1}]}
	check(world.story_event_catalog.configure([event]) and world.story_director.configure([pair]), "Only tests inject a story and a matching story-event index")
	var probe := RandomNumberGenerator.new()
	for value in 1000:
		probe.seed = value
		if probe.randi_range(0, world.residents.size() - 1) == 0:
			world.story_director.rng.seed = value
			break
	world.game_time.debug_skip_minutes(960)
	check(world.story_director.active_stories().size() == 1 and world.story_director.active_stories()[0].roles.lead.instance == world.residents[0].get_instance_id(), "The real 23:00 transition starts the test story with the actual actors")
	world.game_time.debug_skip_minutes(480)
	check(world.game_time.get_phase() == "День", "The next contact occurs during the actual daytime phase")
	var messages: Array = []
	world.day_events.resident_message.connect(func(id, name, text): messages.append([id, name, text]))
	world.day_events.rng.seed = gate_seed(true)
	probe.seed = gate_seed(true)
	probe.randf()
	probe.randf()
	var private_before := stores(world)
	var before: int = world.social_feed.messages.size()
	var result := contact(world, SocialResult.Context.WORK, [50, 50])
	check(result != null and messages.size() == 1 and messages[0][0] == world.residents[0].id and messages[0][2].begins_with("Тест истории:"), "A real confirmed daytime contact selects the mapped story over the production background, without EventEngine")
	check(world.social_feed.messages.size() == before + 1 and world.day_events.rng.state == probe.state, "One mandatory chat reaches the real feed after exactly one admission and one selection")
	check(stores(world) == private_before and world.residents[0].get_opinion(world.residents[1].id) == result.confirmed_context().payload.opinion_after_1, "A chat-only story adds no private effects or opinion changes")
	var state: int = world.day_events.rng.state
	world.social_events.interaction_committed.emit(result)
	check(messages.size() == 1 and world.day_events.rng.state == state, "Repeating the canonical contact does not produce a second story or background")
	world.day_events.rng.seed = gate_seed(false)
	probe.seed = gate_seed(false)
	probe.randf()
	contact(world, SocialResult.Context.WORK, [50, 50])
	check(messages.size() == 1 and world.day_events.rng.state == probe.state, "The ordinary 50-percent rejection suppresses both pools with exactly one admission draw")
	# A missing story condition allows the unchanged background, with the same gate.
	event.conditions.append({"role": "actor", "field": "need.hunger", "op": "gte", "value": 100})
	world.residents[0].hunger = 0
	world.story_event_catalog.configure([event])
	world.day_events.rng.seed = gate_seed(true)
	contact(world, SocialResult.Context.WORK, [50, 50])
	check(messages.size() == 2 and not messages.back()[2].begins_with("Тест истории:"), "Ineligible story falls back to the unchanged work business chat")
	# The other participant's story is not used for an outsider's contact.
	world.day_events.rng.seed = gate_seed(true)
	world.social_events.rng.rolls = [50, 50]
	world.social_events.rng.cursor = 0
	world.social_events.rng.neutral_participants = [world.residents[2], world.residents[0]]
	world.social_events.resolve(world.residents[2], world.residents[0], SocialResult.Context.WORK)
	check(messages.size() == 3 and not messages.back()[2].begins_with("Тест истории:"), "Main3D uses the original actor A, never the other participant's story")
	world.residents[0].remove_trait(Traits.Type.GLUTTON)
	world.game_time.debug_skip_minutes(960)
	check(world.story_director.active_stories().is_empty(), "The next real night finishes the story before more day candidates are collected")
	event.conditions.pop_back()
	world.story_event_catalog.configure([event])
	world.day_events.rng.seed = gate_seed(true)
	contact(world, SocialResult.Context.WORK, [50, 50])
	check(messages.size() == 4 and not messages.back()[2].begins_with("Тест истории:"), "Even a matching indexed definition is inaccessible after its story ends")
	world.free()
	await process_frame
