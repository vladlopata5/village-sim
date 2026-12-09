extends "res://tests/test_work_meal_events.gd"
const BUSINESS := "social.work_business_chat"

func _run() -> void:
	production_definition()
	await main_matrix()
	await both_channels()
	await operation_route()
	print("Day WORK business chat: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func production_definition() -> void:
	var definitions: Array = JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/day_background.json"))
	var baseline: Array = JSON.parse_string(FileAccess.get_file_as_string("res://tests/fixtures/day_social_baseline.json"))
	check(definitions.size() == 27 and definitions.slice(0,24) == baseline, "All twenty-four social definitions remain byte-equivalent as parsed data")
	check(definitions[0].id == BUSINESS and definitions[0].effects.is_empty() and not definitions[0].has("chat"), "Business event remains unique and has no gameplay effects or message content")

func gate_seed(allow: bool) -> int:
	var probe := RandomNumberGenerator.new()
	for value in 1000:
		probe.seed = value
		if (probe.randf() < 0.5) == allow: return value
	check(false, "Both sides of the native 50-percent admission are reachable")
	return 0

func contact(world: Node, context: int, reactions: Array) -> RefCounted:
	world.chat_controller.advance(3.0) # Scripted independent contacts are spaced in real chat time.
	var a: RefCounted = world.residents[0]
	var b: RefCounted = world.residents[1]
	world.social_events.rng.rolls = reactions.duplicate()
	world.social_events.rng.cursor = 0
	world.social_events.rng.neutral_participants = [a, b]
	return world.social_events.resolve(a, b, context)

func prepare_main(with_loneliness: bool = false, with_rapprochement: bool = false, with_career: bool = false, with_conspiracy: bool = false, with_love: bool = false) -> Node:
	var world := live_scene()
	if not with_loneliness or not with_rapprochement or not with_career or not with_conspiracy or not with_love:
		# Keep each older fixture focused on its own casts.
		var definitions: Array = world.story_director._definitions.values().duplicate(true)
		definitions = definitions.filter(func(definition):
			if definition.id == "loneliness": return with_loneliness
			if definition.id == "rapprochement": return with_rapprochement
			if definition.get("concurrency_group") == "conspiracy": return with_conspiracy
			if preload("res://scripts/love_arc.gd").THEMES.has(definition.id): return with_love
			if definition.id in ["insecurity","perseverance","disappointment","inspiration"]: return with_career
			return true)
		var retained: Array = definitions.map(func(definition): return definition.id)
		for definition in definitions:
			definition.continuations = definition.get("continuations", []).filter(
				func(option): return option.story.is_empty() or option.story in retained)
		check(world.story_director.configure(definitions), "The fixture isolates the story catalog for its scenario")
	world.social_events.enabled = true
	world.social_events.rng = SocialRng.new()
	world.chat_controller.setup(world.social_feed) # Deterministic manual chat clock.
	world.chat_controller.advance(3.0)
	return world

func stores(world: Node) -> Array:
	var result: Array = []
	for person in world.residents:
		result.append([person.moodlets.find(), person._skill_xp.duplicate(true)])
	return result

func main_matrix() -> void:
	var world := prepare_main()
	# Isolate this definition's exhaustive matrix; test_day_simple_social covers the full catalog.
	world._day_background = world._day_background.filter(func(d): return d.id == BUSINESS)
	var chronicle: RefCounted = world.chronicle
	var history: Array = chronicle.entries()
	var messages: Array = []
	world.day_events.event_committed.connect(func(context,_receipt):messages.append(preload("res://tests/day_effect_test_setup.gd").row(context)))
	check(world.social_events.interaction_committed.is_connected(world._on_day_social_committed), "Main3D actually wires the confirmed producer")
	var before_stores := stores(world)
	for context in SocialResult.Context.values():
		for reactions in REACTIONS:
			world.day_events.rng.seed = gate_seed(true)
			var before: int = messages.size()
			var feed_before: int = world.social_feed.messages.size()
			var result := contact(world, context, reactions)
			check(result != null and result.confirmed_result() != null, "Domain service publishes a real confirmed contact without EventEngine")
			if result == null: continue
			var eligible: bool = context == SocialResult.Context.WORK and reactions == [50, 50]
			check(messages.size() == before + int(eligible), "Only WORK with two neutral reactions matches")
			check(world.social_feed.messages.size() == feed_before + int(eligible), "Actual Main3D feed receives exactly the successful message")
			var snapshot: Dictionary = result.confirmed_result().snapshot().context
			check(world.residents[0].get_opinion(world.residents[1].id) == snapshot.opinion_after_1 and world.residents[1].get_opinion(world.residents[0].id) == snapshot.opinion_after_2, "New event never changes either committed opinion")
			var state: int = world.day_events.rng.state
			world.social_events.interaction_committed.emit(result)
			check(messages.size() == before + int(eligible) and world.day_events.rng.state == state, "Repeated notification never rerolls or republishes")
	check(stores(world) == before_stores, "Matrix leaves moodlets, personal memory and XP unchanged")
	check(messages.size() == 1 and messages[0][0] == world.residents[0].id and messages[0][1] == world.residents[0].resident_name, "Context identifies the original actor A")
	check(not "{" in messages[0][2] and world.social_feed.messages.back().text.contains(messages[0][2]), "Technical context is actually displayed through ChatController")
	# One native admission roll, then exactly one weighted choice only on success.
	for allowed in [false, true]:
		world.day_events.rng.seed = gate_seed(allowed)
		var control := RandomNumberGenerator.new()
		control.seed = gate_seed(allowed)
		control.randf()
		if allowed: control.randf()
		var before: int = messages.size()
		contact(world, SocialResult.Context.WORK, [50, 50])
		check(messages.size() == before + int(allowed) and world.day_events.rng.state == control.state, "Main3D uses exactly the native 50-percent gate, independent of the old service")
	var count := 0
	var probe := RandomNumberGenerator.new()
	for value in 1000:
		world.day_events.rng.seed = value
		probe.seed = value
		var allowed: bool = probe.randf() < 0.5
		var before: int = messages.size()
		contact(world, SocialResult.Context.WORK, [50, 50])
		check(messages.size() == before + int(allowed), "Every seeded admission maps directly to one or zero mandatory chats")
		count += int(allowed)
	print("DAY_WORK_GATE ", JSON.stringify({"samples": 1000, "messages": count}))
	check(chronicle.entries() == history, "No writes to the retained settlement chronicle after removing EventEngine")
	world.free()
	await process_frame

func both_channels() -> void:
	var world := prepare_main()
	check(not world.social_contacts.ordinary_attempt.is_valid(), "Ordinary branch has no retired narrative receiver")
	var history: Array = world.chronicle.entries(); var before_stores := stores(world)
	var before: int = world.social_feed.messages.size()
	world.day_events.rng.seed = gate_seed(true)
	var result := contact(world, SocialResult.Context.WORK, [50,50])
	check(world.social_feed.messages.size() == before+1 and stores(world) == before_stores and world.chronicle.entries() == history, "One new-channel chat without old moodlets or chronicle")
	world.social_events.interaction_committed.emit(result)
	check(world.social_feed.messages.size() == before+1, "Repeated receipt cannot republish chat")
	world.free(); await process_frame

func operation_route() -> void:
	var world := prepare_main()
	var venue = preload("res://scripts/building_instance.gd").new(&"business_venue", preload("res://scripts/building_definition.gd").for_type(preload("res://scripts/building_type.gd").Type.GAZEBO), preload("res://scripts/world_3d/world_coordinates.gd").to_sim(Vector3(-18, 0, 20)))
	world.buildings.append(venue)
	world._show_building(venue)
	var a: Node = world.resident_runtimes[0]
	var b: Node = world.resident_runtimes[1]
	# Use genuine physical visitor occupancy; this fixture isolates operation-start routing.
	for actor in [a, b]:
		actor.view.global_position = Vector3(-16, 0, 24)
		var options: Array = actor.social.leisure_options_provider.call()
		var probe := RandomNumberGenerator.new()
		for value in 10000:
			probe.seed = value
			if preload("res://scripts/weighted_choice.gd").pick(options, probe).id == venue.id:
				actor.social.leisure_rng.seed = value
				break
		check(actor.social.try_leisure(4500), "Real leisure approach begins")
		arrive(actor)
		check(actor.view.is_inside_building(venue.id), "Participants physically occupy the same building")
	world.social_contacts.operation_rng = CountingRng.new()
	world.social_contacts.participant_rng = CountingRng.new()
	world.day_events.rng.seed = gate_seed(true)
	world.social_events.rng.rolls = [50, 50]
	world.social_events.rng.cursor = 0
	world.social_events.rng.neutral_participants = [b.data, a.data]
	var before: int = world.social_feed.messages.size()
	world.chat_controller.advance(3.0) # Earlier genuine LEISURE starts may have published a background.
	var contacts_before: int = world.social_contacts.operation_statistics.contacts
	var owner := RefCounted.new()
	b.begin_operation(owner, "RECIPE")
	b.begin_operation(owner, "RECIPE")
	check(world.social_contacts.operation_statistics.contacts == contacts_before + 1 and world.social_feed.messages.size() == before + 1, "Operation start reaches the real contact and chat once without EventEngine")
	world.free()
	await process_frame
