extends "res://tests/test_day_simple_social.gd"
const AngerProcessor = preload("res://scripts/day_event_processor.gd")
const AngerIntent = preload("res://scripts/resident_intent.gd")
class RefuseAngry extends "res://scripts/moodlet_store.gd":
	var before_anger: Callable
	func prepare_add(record: Dictionary) -> Dictionary:
		if record.type == "angry":
			if before_anger.is_valid(): before_anger.call()
			return {}
		return super.prepare_add(record)

func _run() -> void:
	anger_contract()
	await anger_matrix()
	await selection_and_refresh()
	await mandatory_and_atomic()
	await story_precedence()
	await new_source_vent_cycle()
	print("Day anger outburst: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func anger_definitions() -> Array:
	return backgrounds().filter(func(d): return d.id.begins_with("social.anger_outburst_"))

func anger_contract() -> void:
	var definitions := anger_definitions()
	check(backgrounds().size() == 24 and definitions.size() == 2, "Two unchanged anger mirrors coexist with twenty-two other backgrounds")
	for index in 2:
		var definition: Dictionary = definitions[index]
		var role: String = "actor" if index == 0 else "other"
		check(AngerProcessor.valid_definition(definition) and definition.weight == 1 and definition.trigger == "social.resolved", "Unchanged schema, trigger and unit weights")
		check(definition.conditions == JSON.parse_string(JSON.stringify([{"field":"context.reaction_1","op":"eq","value":"NEGATIVE"},{"field":"context.reaction_2","op":"eq","value":"NEGATIVE"},{"role":role,"field":"mood","op":"lte","value":20}])), "Only ordered negative reactions and the recipient's real mood are checked")
		check(definition.effects == JSON.parse_string(JSON.stringify([{"op":"moodlet.add","owner":role,"definition":"angry","duration_minutes":120,"modifiers":[]}] )) and definition.chat.speaker == role, "One mandatory inert angry120 and one mandatory recipient chat, no extra effects")
		check(definition.chat.text == "Меня сейчас всё раздражает!", "Subjective first-person line makes no claim about unperformed actions")

func anger_world() -> Node:
	var world := prepare_main()
	world._day_background = anger_definitions() # Isolated conditions/action tests; full conversation competition is tested separately.
	world.game_events.free(); world.game_events = null
	return world

func anger_count(world: Node) -> int:
	return int(not world.residents[0].moodlets.get_entry("angry").is_empty()) + int(not world.residents[1].moodlets.get_entry("angry").is_empty())

func set_pair(world: Node, mood_a: int, mood_b: int) -> void:
	for person in world.residents.slice(0, 2): person.moodlets.remove("angry")
	MoodSetup.set_value(world.residents[0], mood_a); MoodSetup.set_value(world.residents[1], mood_b)

func anger_matrix() -> void:
	var world := anger_world()
	var messages: Array = []
	world.day_events.resident_message.connect(func(id, name, text): messages.append([id, name, text]))
	var xp: Array = world.residents.map(func(p): return p._skill_xp.duplicate(true))
	var level: int = world.player_control.social_links.get_level(world.residents[0], world.residents[1])
	for context in SocialResult.Context.values():
		for mood_a in [19, 20, 21]:
			for mood_b in [19, 20, 21]:
				for rolls in REACTIONS:
					set_pair(world, mood_a, mood_b)
					world.day_events.rng.seed = gate_seed(true)
					var before: int = messages.size()
					var result := tagged_contact(world, context, rolls, ["EATING"], ["EATING"])
					var eligible: bool = rolls == [0, 0] and mini(mood_a, mood_b) <= 20
					check(anger_count(world) == int(eligible), "All reaction pairs, mood boundaries and existing contexts select at most one eligible recipient: " + str([context, mood_a, mood_b, rolls]))
					if eligible:
						var speaker: RefCounted = world.residents[0] if world.residents[0].moodlets.is_active("angry", world.game_time.total_minutes) else world.residents[1]
						check(speaker.mood <= 20 and messages.size() == before + 1 and messages.back() == [speaker.id, speaker.resident_name, "Меня сейчас всё раздражает!"], "The low-mood recipient always receives the moodlet and speaks exactly once")
						check(speaker.moodlets.get_entry("angry").expires_at_minute == world.game_time.total_minutes + 120 and speaker.moodlets.get_entry("angry").modifiers.is_empty(), "Duration and numerical effects are unchanged")
					var opinions: Dictionary = result.confirmed_result().snapshot().context
					check(world.residents[0].get_opinion(world.residents[1].id) == opinions.opinion_after_1 and world.residents[1].get_opinion(world.residents[0].id) == opinions.opinion_after_2, "No opinion change beyond the mechanically committed reactions")
					var state: int = world.day_events.rng.state
					var after: int = messages.size()
					var entries: Array = world.residents.slice(0, 2).map(func(p): return p.moodlets.get_entry("angry"))
					world.social_events.interaction_committed.emit(result)
					check(world.day_events.rng.state == state and messages.size() == after and entries == world.residents.slice(0, 2).map(func(p): return p.moodlets.get_entry("angry")), "Duplicate receipt never rerolls, refreshes or repeats chat")
	check(xp == world.residents.map(func(p): return p._skill_xp.duplicate(true)) and world.player_control.social_links.get_level(world.residents[0], world.residents[1]) == level, "Neither XP nor link_level is changed by the new backgrounds")
	world.free(); await process_frame

func selection_and_refresh() -> void:
	var world := anger_world()
	var messages: Array = []
	world.day_events.resident_message.connect(func(id, _name, _text): messages.append(id))
	var counts := [0, 0]
	var admitted := 0
	for seed_value in 600:
		set_pair(world, 20, 20)
		var control := RandomNumberGenerator.new(); control.seed = seed_value
		var allowed: bool = control.randf() < 0.5
		var selected: int = 0 if allowed and control.randf() < 0.5 else 1
		world.day_events.rng.seed = seed_value
		var before: int = messages.size()
		contact(world, SocialResult.Context.CONVERSATION, [0, 0])
		check(anger_count(world) == int(allowed) and messages.size() == before + int(allowed) and world.day_events.rng.state == control.state, "Exactly one native50% admission and one ordinary weighted draw, without a separate recipient draw")
		if allowed:
			admitted += 1; counts[selected] += 1
			check(messages.back() == world.residents[selected].id and world.residents[selected].moodlets.is_active("angry", world.game_time.total_minutes), "Two unit-weight definitions split the existing selection into equal halves")
	check(absf(float(admitted) / 600 - 0.5) < 0.08 and absf(float(counts[0]) / admitted - 0.5) < 0.08, "Fixed-seed distribution matches the stated gate and symmetric recipient weights")
	print("Outburst seeds=600 admitted=", admitted, " actor/other=", counts)
	set_pair(world, 20, 50); world.day_events.rng.seed = gate_seed(true)
	var first := contact(world, SocialResult.Context.WORK, [0, 0])
	var old: Dictionary = world.residents[0].moodlets.get_entry("angry")
	world.game_time.debug_skip_minutes(10)
	world.social_events.interaction_committed.emit(first)
	check(world.residents[0].moodlets.get_entry("angry") == old, "Replayed original receipt does not renew the duration")
	world.day_events.rng.seed = gate_seed(true)
	contact(world, SocialResult.Context.WORK, [0, 0])
	var fresh: Dictionary = world.residents[0].moodlets.get_entry("angry")
	check(fresh.expires_at_minute == world.game_time.total_minutes + 120 and fresh.source_occurrence_id != old.source_occurrence_id and anger_count(world) == 1, "Distinct contact refreshes the normal singleton without inheriting the old event cooldown")
	world.game_time.debug_skip_minutes(119)
	check(anger_count(world) == 1, "Angry persists for119 minutes")
	world.game_time.debug_skip_minutes(1)
	check(anger_count(world) == 0, "Standard runtime removes angry at the120-minute boundary")
	world.free(); await process_frame

func mandatory_and_atomic() -> void:
	for mode in ["store", "text", "depart"]:
		var world := anger_world()
		if mode != "text":
			world.residents[0].moodlets = RefuseAngry.new(world.residents[0].id)
			world.residents[0].moodlets.bind_clock(world.game_time)
			if mode == "depart": world.residents[0].moodlets.before_anger = func(): world.player_control.unregister_resident(world.residents[1].id, false)
		else:
			world._day_background = anger_definitions().duplicate(true)
			world._day_background[0].chat.text = "{actor.missing}"
		set_pair(world, 20, 50)
		var messages: Array = []
		world.day_events.resident_message.connect(func(id, name, text): messages.append([id, name, text]))
		world.day_events.rng.seed = gate_seed(true)
		contact(world, SocialResult.Context.WORK, [0, 0])
		check(anger_count(world) == 0 and messages.is_empty(), "Failure leaves neither angry nor chat: " + mode)
		world.free(); await process_frame

func story_precedence() -> void:
	var world := start_competition()
	var history: RefCounted = world.game_events.chronicle
	var before: Array = history.entries()
	world.game_events.free(); world.game_events = null
	set_pair(world, 20, 20)
	var messages: Array = []
	world.day_events.resident_message.connect(func(id, name, text): messages.append([id, name, text]))
	resolve_pair(world, world.residents[0], world.residents[1], [0, 0])
	check(messages.size() == 1 and anger_count(world) == 0 and world.residents[0].moodlets.is_active("irritation", world.game_time.total_minutes), "Competition barbs wins over both eligible anger backgrounds with one mandatory chat")
	check(history.entries() == before, "New story/background path does not write to the settlement chronicle")
	world.free(); await process_frame

func new_source_vent_cycle() -> void:
	for recipient in 2:
		var world := anger_world()
		var actor: Node = world.resident_runtimes[recipient]
		set_pair(world, 20 if recipient == 0 else 50, 50 if recipient == 0 else 20)
		world.day_events.rng.seed = gate_seed(true)
		contact(world, SocialResult.Context.WORK, [0, 0])
		check(actor.decision.collect_actions(false).any(func(row): return row.id == "VENT_ANGER"), "Main3D AI recognizes angry received through the new daytime channel without EventEngine")
		var trees_before: Array = world.trees.map(func(t): return [t.id, t.state, t.work_done, t.reservation_owner_id])
		var xp: Dictionary = actor.data._skill_xp.duplicate(true)
		actor.decision._deciding = false; actor.decision.wander = null
		actor.decision.rng.seed = preload("res://tests/utility_test_seed.gd").for_action(actor.decision.collect_actions(false), "VENT_ANGER")
		check(actor.decision._choose_need(false) and actor.intents.current_intent.reason_id == &"vent_anger", "Actual UtilitySelector selects and starts the unchanged action")
		actor.decision._deciding = true
		var vent: Node = actor.get_node("VentAnger")
		for step in 12000:
			if vent._active == null or vent._ends_at >= 0: break
			actor.view._physics_process(0.05)
		check(vent._active != null and vent._ends_at == world.game_time.total_minutes + 10 and actor.intents.current_intent.type == AngerIntent.Type.NONE, "Real navigation physically reaches a suitable tree and starts the unchanged10-minute stationary vent")
		world.game_time.debug_skip_minutes(9)
		check(actor.data.moodlets.is_active("angry", world.game_time.total_minutes) and vent._active != null, "No premature removal before ten complete minutes")
		world.game_time.debug_skip_minutes(1)
		check(vent._active == null and not actor.intents.has_current_action() and not actor.data.moodlets.is_active("angry", world.game_time.total_minutes), "Successful vent removes the new angry and releases its owned action")
		check(actor.data._skill_xp == xp and trees_before == world.trees.map(func(t): return [t.id, t.state, t.work_done, t.reservation_owner_id]), "Venting does not cut trees, claim resources or grant XP")
		world.free(); await process_frame
