extends "res://tests/test_day_simple_social.gd"
const FINAL_IDS := ["social.work_pleasant_encounter", "social.work_kind_word", "social.meal_pleasant_company"]
const FINAL_CASES := [[SocialResult.Context.WORK, [100,100]], [SocialResult.Context.WORK, [100,50]], [SocialResult.Context.MEAL, [100,100]]]
const FINAL_VARIANTS := [0, 2, 3]
class CompanyStore extends "res://scripts/moodlet_store.gd":
	var calls := 0
	var reject_after := 100
	var callback: Callable
	func prepare_add(record: Dictionary) -> Dictionary:
		if record.type == "pleasant_company":
			calls += 1
			if callback.is_valid():
				var action := callback; callback = Callable(); action.call()
			if calls > reject_after: return {}
		return super.prepare_add(record)

func _run() -> void:
	final_contract()
	await full_catalog_matrix()
	await atomic_company()
	await selection_controls()
	await story_and_anger()
	await actual_positive_meal()
	await generic_legacy_remains()
	print("Final WORK/MEAL migration: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func final_world() -> Node:
	var world := prepare_main()
	world.game_events.free(); world.game_events = null
	return world

func clear_company(world: Node) -> void:
	for person in world.residents: person.moodlets.remove("pleasant_company")

func final_contract() -> void:
	var archive: Array = JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/social_work_meal.json")).definitions
	check(backgrounds().size() == 15 and archive.size() == 18 and archive.all(func(d): return not d.enabled), "Fifteen backgrounds and eighteen disabled archived WORK/MEAL definitions")
	for index in FINAL_IDS.size():
		var definition: Dictionary = backgrounds().filter(func(d): return d.id == FINAL_IDS[index])[0]
		var old: Dictionary = archive.filter(func(d): return d.id == definition.id)[0]
		check(preload("res://scripts/day_event_processor.gd").valid_definition(definition) and definition.weight == 1 and definition.chat.speaker == "actor", "Existing schema, unit weights, and the original A speaker")
		check(definition.chat.text == old.params.chat_text[FINAL_VARIANTS[index]].replace("partner", "other"), "One suitable old wording with ordinary participant bindings")
		check(definition.conditions.size() == (5 if index == 2 else 3) and definition.effects.size() == (0 if index == 1 else 2), "Only confirmed context/reactions and both EATING tags; exactly the requested effects")
		for effect in definition.effects:
			check(effect.op == "moodlet.add" and effect.definition == "pleasant_company" and effect.duration_minutes == 120 and effect.modifiers.size() == 1 and effect.modifiers[0].channel == "mood.offset" and effect.modifiers[0].value == 10 and not effect.has("chance"), "Fixed pleasant_company120 with +10 and no consequence probability")

func full_expected(context: int, rolls: Array, tags_a: Array, tags_b: Array) -> String:
	if context == SocialResult.Context.WORK and rolls == [100,100]: return FINAL_IDS[0]
	if context == SocialResult.Context.WORK and rolls == [100,50]: return FINAL_IDS[1]
	if context == SocialResult.Context.MEAL and rolls == [100,100] and "EATING" in tags_a and "EATING" in tags_b: return FINAL_IDS[2]
	return expected_background(context, rolls, tags_a, tags_b)

func full_catalog_matrix() -> void:
	var world := final_world()
	var history: Array = world.chronicle.entries()
	var xp: Array = world.residents.map(func(p): return p._skill_xp.duplicate(true))
	var messages: Array = []
	world.day_events.resident_message.connect(func(id, name, text): messages.append([id, name, text]))
	for genders in 4:
		for side in 2:
			world.residents[side].resident_name = ("Анна" if genders & 1 else "Степан") if side == 0 else ("Марина" if genders & 2 else "Иван")
			world.residents[side].grammatical_gender = Traits.GrammaticalGender.FEMININE if genders & (1 << side) else Traits.GrammaticalGender.MASCULINE
		for context in SocialResult.Context.values():
			for rolls in REACTIONS:
				for eating in 4:
					clear_company(world)
					var tags_a: Array = ["EATING", "VISITOR"] if eating & 1 else ["WORKING"]
					var tags_b: Array = ["EATING", "VISITOR"] if eating & 2 else ["TALKING"]
					var expected := full_expected(context, rolls, tags_a, tags_b)
					world.day_events.rng.seed = gate_seed(true)
					var control := RandomNumberGenerator.new(); control.seed = gate_seed(true); control.randf()
					if not expected.is_empty(): control.randf()
					var before: int = messages.size()
					var result := tagged_contact(world, context, rolls, tags_a, tags_b)
					check(messages.size() == before + int(not expected.is_empty()) and world.day_events.rng.state == control.state, "Full catalog uses exact ordered reactions, original tags, one admission and at most one weighted choice")
					if not expected.is_empty():
						var definition: Dictionary = backgrounds().filter(func(d): return d.id == expected)[0]
						var speaker: RefCounted = world.residents[0] if definition.chat.speaker == "actor" else world.residents[1]
						var values: Dictionary = {"actor":world.residents[0].event_text_projection(), "other":world.residents[1].event_text_projection(), "speaker":speaker.event_text_projection()}
						check(messages.back() == [speaker.id, speaker.resident_name, Renderer.render(definition.chat.text, values).text] and not "{" in messages.back()[2], "Real renderer and the original speaker work in all four gender combinations")
					var paired: bool = expected in [FINAL_IDS[0], FINAL_IDS[2]]
					for side in 2:
						var person: RefCounted = world.residents[side]
						var entry: Dictionary = person.moodlets.get_entry("pleasant_company")
						check(not entry.is_empty() == paired and person.mood == (60 if paired else 50), "Both moodlets exist only when the selected event requires them; kind word and unmatched contacts grant none")
						if paired: check(entry.expires_at_minute == world.game_time.total_minutes + 120 and entry.target.id == world.residents[1-side].id and entry.tags == ["social", "positive"], "Unchanged duration, mutual targets and standard singleton metadata")
					var context_data: Dictionary = result.confirmed_result().snapshot().context
					check(world.residents[0].get_opinion(world.residents[1].id) == context_data.opinion_after_1 and world.residents[1].get_opinion(world.residents[0].id) == context_data.opinion_after_2, "No opinion delta beyond the two committed social reactions")
					var state: int = world.day_events.rng.state
					var records: Array = world.residents.map(func(p): return p.moodlets.find())
					var count: int = messages.size()
					world.social_events.interaction_committed.emit(result)
					check(world.day_events.rng.state == state and messages.size() == count and records == world.residents.map(func(p): return p.moodlets.find()), "Duplicate receipt cannot reapply, renew, reroll or repeat chat")
	check(world.chronicle.entries() == history and xp == world.residents.map(func(p): return p._skill_xp.duplicate(true)), "The full matrix grants no chronicle entries or XP")
	world.free(); await process_frame

func atomic_company() -> void:
	for index in [0, 2]:
		for mode in ["early", "late", "depart", "text"]:
			var world := final_world()
			if mode == "text":
				world._day_background = backgrounds().duplicate(true)
				for definition in world._day_background:
					if definition.id == FINAL_IDS[index]: definition.chat.text = "{actor.missing}"
			else:
				var refusing := CompanyStore.new(world.residents[1].id)
				refusing.reject_after = 1 if mode == "late" else 100 if mode == "depart" else 0
				if mode == "depart": refusing.callback = func(): world.player_control.unregister_resident(world.residents[0].id, false)
				world.residents[1].moodlets = refusing; refusing.bind_clock(world.game_time)
			var messages: Array = []; var notices: Array = []
			world.day_events.resident_message.connect(func(id, name, text): messages.append([id, name, text]))
			for person in world.residents.slice(0,2): person.moodlets.changed.connect(func(_id): notices.append("moodlet"))
			world.day_events.rng.seed = gate_seed(true)
			var result := tagged_contact(world, FINAL_CASES[index][0], FINAL_CASES[index][1], ["EATING"], ["EATING"])
			check(messages.is_empty() and notices.is_empty() and world.residents.slice(0,2).all(func(p): return p.moodlets.get_entry("pleasant_company").is_empty()), "Neither resident nor chat receives a partial package: " + mode)
			world.social_events.interaction_committed.emit(result)
			check(messages.is_empty() and notices.is_empty(), "Rejected receipt is not retried")
			world.free(); await process_frame

func selection_controls() -> void:
	var world := final_world()
	var messages: Array = []
	world.day_events.resident_message.connect(func(_id, _name, text): messages.append(text))
	for index in 3:
		clear_company(world); world.day_events.rng.seed = gate_seed(false)
		tagged_contact(world, FINAL_CASES[index][0], FINAL_CASES[index][1], ["EATING"], ["EATING"])
		check(messages.is_empty() and world.residents.slice(0,2).all(func(p): return p.moodlets.get_entry("pleasant_company").is_empty()), "A refused native50% admission grants no company even for positive reactions")
	world.day_events.rng.seed = gate_seed(true)
	contact(world, SocialResult.Context.CONVERSATION, [100,100])
	check(messages.is_empty() and world.residents.slice(0,2).all(func(p): return p.moodlets.get_entry("pleasant_company").is_empty()), "An admitted positive contact with no matching event grants no moodlet")
	world.social_events.interaction_committed.disconnect(world._on_day_social_committed)
	var result := tagged_contact(world, SocialResult.Context.WORK, [100,100], ["WORKING"], ["WORKING"])
	var chat_only: Dictionary = {"id":"test.chat_only_story", "trigger":"social.resolved", "weight":1, "conditions":[], "effects":[], "chat":{"speaker":"actor", "text":"Рад нашей встрече."}}
	check(world.day_events.handle(result.confirmed_result(),1.0,[chat_only],backgrounds()).source == "story" and messages.size() == 1 and world.residents.slice(0,2).all(func(p): return p.moodlets.get_entry("pleasant_company").is_empty()), "A different selected story does not inherit background moodlets from positive reactions")
	world.free(); await process_frame

func story_and_anger() -> void:
	var world := start_competition()
	world.game_events.free(); world.game_events = null
	var messages: Array = []
	world.day_events.resident_message.connect(func(id, _name, text): messages.append([id, text]))
	for context in [SocialResult.Context.WORK, SocialResult.Context.MEAL]:
		clear_company(world); world.day_events.rng.seed = gate_seed(true)
		var before: int = messages.size()
		tagged_contact(world, context, [100,100], ["EATING"], ["EATING"])
		check(messages.size() == before + 1 and world.residents.slice(0,2).all(func(p): return p.moodlets.get_entry("pleasant_company").source_occurrence_id.contains("competition.techniques")), "Competition techniques wins over the matching background and owns the single mandatory package")
	clear_company(world); world.day_events.rng.seed = gate_seed(true)
	tagged_contact(world, SocialResult.Context.WORK, [100,50], ["WORKING"], ["VISITOR"])
	check(world.residents.slice(0,2).all(func(p): return p.moodlets.get_entry("pleasant_company").is_empty()), "Kind-word fallback remains chat-only when Competition has no suitable event")
	world.free(); await process_frame
	world = final_world()
	MoodSetup.set_value(world.residents[0], 20); MoodSetup.set_value(world.residents[1], 50)
	world.day_events.rng.seed = gate_seed(true)
	contact(world, SocialResult.Context.WORK, [0,0])
	check(world.residents[0].moodlets.is_active("angry",world.game_time.total_minutes) and world.residents.slice(0,2).all(func(p): return p.moodlets.get_entry("pleasant_company").is_empty()), "The independent anger outburst still matches negative low-mood contacts")
	world.free(); await process_frame

func actual_positive_meal() -> void:
	var world := final_world()
	var first: Node = world.resident_runtimes[0]; var second: Node = world.resident_runtimes[1]
	for runtime in [first, second]: runtime.data.hunger = 80
	world.social_events.enabled = false
	check(first.needs.try_eat(8000), "First resident obtains a real meal"); arrive(first)
	world.social_events.enabled = true; world.social_events.rng.rolls = [100,100]; world.social_events.rng.cursor = 0
	world.social_contacts.operation_rng = CountingRng.new(); world.social_contacts.participant_rng = CountingRng.new()
	world.day_events.rng.seed = gate_seed(true)
	var messages: Array = []; var facts: Array = []
	world.day_events.resident_message.connect(func(id, name, text): messages.append([id, name, text]))
	world.social_events.interaction_committed.connect(func(result): facts.append(result.confirmed_result()))
	var history: Array = world.chronicle.entries()
	check(second.needs.try_eat(8000), "Second resident independently obtains food"); arrive(second)
	check(facts.size() == 1 and first.data.activity == Activity.Type.EATING and second.data.activity == Activity.Type.EATING, "Real operation-start pipeline confirms exactly one contact between actual diners")
	check(messages.size() == 1 and messages[0][0] == second.data.id and [first.data, second.data].all(func(p): return p.moodlets.is_active("pleasant_company",world.game_time.total_minutes)), "Real MEAL selects the new A-chat and guarantees both company moodlets")
	check("EATING" in facts[0].snapshot().context.tags_1 and "EATING" in facts[0].snapshot().context.tags_2 and world.chronicle.entries() == history, "Both original EATING tags are retained and no narrative chronicle is added")
	check(world.kitchen_data.resources.get_amount(Goods.FOOD) == 2 and first.needs._minutes_left == 30 and second.needs._minutes_left == 30, "No food transfer, extra serving or duration change")
	world.game_time.debug_skip_minutes(30)
	check(first.data.hunger == 20 and second.data.hunger == 20, "Actual ordinary meal recovery is unchanged")
	world.free(); await process_frame

func generic_legacy_remains() -> void:
	var world := prepare_main()
	var warm: Dictionary = world.game_events.catalog.definitions_for("social.resolved").filter(func(d): return d.id == "social.warm_sympathy")[0]
	check(world.game_events.catalog.load_data({"definitions":[warm]},world.game_events.facts), "Unrelated generic warm sympathy remains active")
	world.game_events.selector.set_chance("social.resolved",1.0); world.game_events.selector.rng = CountingRng.new(); world.game_events.executor.rng = SequenceRng.new()
	world.day_events.rng.seed = gate_seed(false)
	contact(world, SocialResult.Context.WORK, [100,100])
	check(world.game_events.completed_events().values().any(func(e): return e.definition_id == "social.warm_sympathy") and world.residents[0].moodlets.is_active("pleasant_company",world.game_time.total_minutes), "Any remaining generic Engine company comes from a selected generic event, not direct contact or the refused new channel")
	world.free(); await process_frame
