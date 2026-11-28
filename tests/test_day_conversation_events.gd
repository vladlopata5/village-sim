extends "res://tests/test_day_simple_social.gd"
const CONVERSATION_IDS := ["social.conversation_pleasant","social.conversation_one_sided_actor","social.conversation_awkward_other","social.conversation_one_sided_other","social.conversation_empty","social.conversation_misunderstood_other","social.conversation_awkward_actor","social.conversation_misunderstood_actor","social.conversation_unpleasant"]
const CONVERSATION_SPEAKERS := [0,0,1,1,0,1,0,0,0]
func _run() -> void:
	contract()
	await reaction_and_gender_matrix()
	await wrong_context_and_refusal()
	await anger_weighted_choice()
	await story_priority()
	print("Conversation migration: %d checks, %d failures" % [checks,failures])
	quit(int(failures != 0))
func conversation_definitions() -> Array:
	return backgrounds().filter(func(d): return d.id.begins_with("social.conversation_"))
func contract() -> void:
	var definitions := conversation_definitions()
	check(backgrounds().size() == 24 and definitions.size() == 9, "Nine technical definitions extend the unchanged fifteen backgrounds")
	for index in 9:
		var d: Dictionary = definitions[index]
		check(d.id == CONVERSATION_IDS[index] and d.weight == 1 and d.trigger == "social.resolved" and d.effects.is_empty(), "Only unit weight, confirmed social trigger and mandatory chat")
		check(preload("res://scripts/day_event_processor.gd").valid_definition(d) and d.conditions.size() == 3 and d.conditions[0].value == "CONVERSATION", "Existing simple conditions suffice")
		check(d.chat.speaker == ("actor" if CONVERSATION_SPEAKERS[index] == 0 else "other"), "Positive interest / negative discomfort keeps the correct speaker orientation")
func reset_people(world: Node, mood_a: int = 50, mood_b: int = 50) -> void:
	for person in world.residents.slice(0,2):
		for type in ["angry","pleasant_company","irritation","awkwardness","pride"]: person.moodlets.remove(type)
	MoodSetup.set_value(world.residents[0],mood_a); MoodSetup.set_value(world.residents[1],mood_b)
func old_rng(world: Node) -> Array:
	return [world.game_events.selector.rng.state,world.game_events.executor.rng.state,world.game_events.candidate_picker.rng.state]
func reaction_and_gender_matrix() -> void:
	var world := prepare_main()
	var messages: Array = []
	world.day_events.resident_message.connect(func(id,name,text): messages.append([id,name,text]))
	var history: Array = world.chronicle.entries()
	var xp: Array = world.residents.map(func(p):return p._skill_xp.duplicate(true))
	var legacy_rng := old_rng(world)
	check(not world.social_events.interaction_committed.is_connected(world.game_events._on_social_committed), "Production assembly does not subscribe the old service to contacts")
	for genders in 4:
		for side in 2:
			world.residents[side].resident_name = ("Анна" if genders&1 else "Степан") if side == 0 else ("Марина" if genders&2 else "Иван")
			world.residents[side].grammatical_gender = Traits.GrammaticalGender.FEMININE if genders&(1<<side) else Traits.GrammaticalGender.MASCULINE
		for index in 9:
			reset_people(world)
			var before: int = messages.size()
			world.day_events.rng.seed = gate_seed(true)
			var control := RandomNumberGenerator.new(); control.seed = gate_seed(true); control.randf(); control.randf()
			var before_records: Array = world.residents.map(func(p):return p.moodlets.find())
			var source := contact(world,SocialResult.Context.CONVERSATION,REACTIONS[index])
			var d: Dictionary = conversation_definitions()[index]
			var speaker: RefCounted = world.residents[CONVERSATION_SPEAKERS[index]]
			var values: Dictionary = {"actor":world.residents[0].event_text_projection(),"other":world.residents[1].event_text_projection(),"speaker":speaker.event_text_projection()}
			check(messages.size() == before+1 and messages.back() == [speaker.id,speaker.resident_name,Renderer.render(d.chat.text,values).text] and not "{" in messages.back()[2], "All nine reactions/gender pairs render one correct speaker and partner")
			check(world.day_events.rng.state == control.state, "One admission and one existing weighted selection, with no extra draws")
			check(world.residents.slice(0,2).all(func(p):return p.moodlets.get_entry("angry").is_empty() and p.moodlets.get_entry("pleasant_company").is_empty() and p.mood == 50), "Selected ordinary conversation changes no moodlet or mood")
			check(before_records == world.residents.map(func(p):return p.moodlets.find()), "No additional moodlet of any type is created by a chat-only result")
			var data: Dictionary = source.confirmed_result().snapshot().context
			check(world.residents[0].get_opinion(world.residents[1].id) == data.opinion_after_1 and world.residents[1].get_opinion(world.residents[0].id) == data.opinion_after_2 and world.player_control.social_links.get_level(world.residents[0],world.residents[1]) == 0, "Only confirmed base opinion applies, no old bonus and no link transition")
			var states: Array = world.residents.map(func(p):return p.moodlets.find())
			var state: int = world.day_events.rng.state
			world.social_events.interaction_committed.emit(source)
			check(messages.size() == before+1 and world.day_events.rng.state == state and states == world.residents.map(func(p):return p.moodlets.find()), "Repeating a confirmed result neither republishes nor rerolls")
	check(world.game_events.completed_events().is_empty() and old_rng(world) == legacy_rng and world.chronicle.entries() == history and world.residents.map(func(p):return p._skill_xp.duplicate(true)) == xp, "Old social processing, chronicle and XP remain untouched")
	world.free(); await process_frame
func wrong_context_and_refusal() -> void:
	var world := prepare_main()
	world._day_background = conversation_definitions()
	var messages: Array = []
	world.day_events.resident_message.connect(func(id,name,text):messages.append([id,name,text]))
	for context in SocialResult.Context.values():
		if context == SocialResult.Context.CONVERSATION: continue
		for reactions in REACTIONS:
			world.day_events.rng.seed = gate_seed(true)
			contact(world,context,reactions)
			check(messages.is_empty(), "New conversation definitions never leak into another context")
	for reactions in REACTIONS:
		world.day_events.rng.seed = gate_seed(false)
		var result := contact(world,SocialResult.Context.CONVERSATION,reactions)
		var state: int = world.day_events.rng.state
		world.social_events.interaction_committed.emit(result)
		check(messages.is_empty() and world.day_events.rng.state == state, "Refused50% gate has no chat, no event and no retry")
	world.free(); await process_frame
func anger_weighted_choice() -> void:
	var world := prepare_main()
	var messages: Array = []
	world.day_events.resident_message.connect(func(id,name,text):messages.append([id,name,text]))
	for moods in [[50,50],[20,50],[50,20],[20,20]]:
		var counts: Dictionary = {"actor":0,"other":0,"chat":0,"refused":0}
		var tickets: Array = []
		if moods[0] <= 20: tickets.append("actor")
		if moods[1] <= 20: tickets.append("other")
		tickets.append("chat")
		for seed_value in 300:
			reset_people(world,moods[0],moods[1])
			var probe := RandomNumberGenerator.new(); probe.seed = seed_value
			var allowed: bool = probe.randf() < 0.5
			var expected: String = tickets[mini(int(probe.randf()*tickets.size()),tickets.size()-1)] if allowed else "refused"
			world.day_events.rng.seed = seed_value
			var before: int = messages.size()
			var result := contact(world,SocialResult.Context.CONVERSATION,[0,0])
			var a: Dictionary = world.residents[0].moodlets.get_entry("angry")
			var b: Dictionary = world.residents[1].moodlets.get_entry("angry")
			var actual: String = "actor" if not a.is_empty() else "other" if not b.is_empty() else "chat" if messages.size() > before else "refused"
			counts[actual] += 1
			check(actual == expected and messages.size() == before+int(allowed) and world.day_events.rng.state == probe.state, "Low-mood anger and ordinary chat compete only through existing unit-weight tickets")
			check(int(not a.is_empty())+int(not b.is_empty()) <= 1, "At most one anger recipient per contact")
			if actual in ["actor","other"]:
				var person: RefCounted = world.residents[0] if actual == "actor" else world.residents[1]
				check(messages.back()[0] == person.id and person.moodlets.get_entry("angry").expires_at_minute == world.game_time.total_minutes+120, "Anger still has its mandatory recipient chat and120-minute duration")
			var state: int = world.day_events.rng.state
			world.social_events.interaction_committed.emit(result)
			check(messages.size() == before+int(allowed) and world.day_events.rng.state == state, "Neither selected anger nor ordinary/refused chat replays")
		print("CONVERSATION_ANGER weights=",tickets," moods=",moods," seeds=300 counts=",counts)
	world.free(); await process_frame
func story_priority() -> void:
	var world := start_competition()
	var messages: Array = []
	world.day_events.resident_message.connect(func(id,name,text):messages.append([id,name,text]))
	var expected := ["competition.techniques","social.conversation_one_sided_actor","competition.awkward_other","social.conversation_one_sided_other","competition.silent_rivalry","social.conversation_misunderstood_other","competition.awkward_actor","social.conversation_misunderstood_actor","competition.barbs"]
	for index in 9:
		reset_people(world,20,20)
		world.day_events.rng.seed = gate_seed(true)
		var before: int = messages.size()
		contact(world,SocialResult.Context.CONVERSATION,REACTIONS[index])
		var d: Dictionary = (JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/story_competition.json")) if expected[index].begins_with("competition.") else backgrounds()).filter(func(candidate):return candidate.id == expected[index])[0]
		var speaker: RefCounted = world.residents[0] if d.chat.speaker == "actor" else world.residents[1]
		var values: Dictionary = {"actor":world.residents[0].event_text_projection(),"other":world.residents[1].event_text_projection(),"speaker":speaker.event_text_projection()}
		check(messages.size() == before+1 and messages.back()[2] == Renderer.render(d.chat.text,values).text, "Eligible Competition wins; only unmatched reactions get the ordinary background")
		check(world.residents.slice(0,2).all(func(p):return p.moodlets.get_entry("angry").is_empty()), "Competition barbs suppresses both eligible anger tickets and ordinary unpleasant chat")
	world.free(); await process_frame
