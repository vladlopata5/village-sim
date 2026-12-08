extends "res://tests/test_understanding_arc.gd"

const Arc = preload("res://scripts/conspiracy_arc.gd")
const Store = preload("res://scripts/moodlet_store.gd")
const Director = preload("res://scripts/night_story_director.gd")
const Mark := "suspicious"
const Share := "conspiracy.background_share"
const Allies := "conspiracy.background_allies"
const Stages := ["suspicion","investigation","conspiracy_theory","paranoia","enlightenment","cult"]

func _run() -> void:
	moodlet_sources()
	traits_and_topics()
	await group_and_background_sources()
	await natural_cast()
	await suspicion_and_investigation()
	await theory_branches()
	await story_effects()
	await late_stage_effects()
	await cult_background()
	await spread_and_cleanup()
	print("Conspiracy arc: %d checks, %d failures" % [checks,failures])
	quit(int(failures != 0))

func conspiracy_world(weight: int = 0) -> Node:
	var world := prepare_main(true,true,true,true)
	var definitions: Array = world.story_director._definitions.values().filter(func(row): return row.id in Stages)
	check(definitions.size() == 6 and world._temporary_background_index.size() == 2,"Main3D uses the production catalogs")
	definitions[0] = definitions[0].duplicate(true)
	definitions[0].weight = weight
	check(world.story_director.configure(definitions),"Isolate the production arc from other stories")
	return world

func night_with_arc(world: Node, day: int) -> Dictionary:
	world.game_time.total_minutes = 1380+(day-1)*1440
	var outcome: Dictionary = world.story_director.process_night()
	world.game_time.total_minutes += 60
	return outcome

func grant_suspicion(person: RefCounted, minute: int, expiry: int = 1440, scope: String = "") -> bool:
	var row := {"id":Mark,"type":Mark,"source_occurrence_id":"test:%d:%s" % [minute,scope],
		"created_minute":minute,"expires_at_minute":minute+expiry,"keep_longer":true}
	if not scope.is_empty(): row["scope"] = scope
	return person.moodlets.add(row)

func start_arc(world: Node, chapter: String, hero: RefCounted) -> String:
	var director: RefCounted = world.story_director
	world.game_time.total_minutes = 1380
	check(director._start(director._definitions[chapter],{"hero":hero},world.player_control,1,{"started":[]},
		"new" if chapter=="suspicion" else "continuation"),"The authored chapter starts through the ordinary slot transaction")
	return story_of(world,hero,chapter).instance_id

func related(world: Node, first: RefCounted, second: RefCounted, first_reaction: String, second_reaction: String, seed_pick: int) -> RefCounted:
	var modifiers: Dictionary = world.story_director.contact_modifiers(first,second)
	world.social_events.rng.cursor = 0
	world.social_events.rng.neutral_participants = []
	world.social_events.rng.rolls = [reaction_roll(first,second,first_reaction,modifiers.get("actor",{})),
		reaction_roll(second,first,second_reaction,modifiers.get("other",{}))]
	world.day_events.rng.seed = seed_pick
	return world.social_events.resolve(first,second,SocialResult.Context.CONVERSATION)

func admitted(chance: float, passes: bool = true, choose_second: bool = false) -> int:
	var random := RandomNumberGenerator.new()
	for value in range(1000):
		random.seed = value
		if random.randf() >= 0.5: continue
		if (random.randf() >= 0.5) != choose_second: continue
		if (random.randf() < chance) == passes: return value
	return -1

func collect_events(world: Node) -> Array:
	var records: Array = []
	world.day_events.event_committed.connect(func(ctx,_fact): records.append(ctx))
	return records

func moodlet_sources() -> void:
	var resident := Data.new("scope_probe","Герой",25)
	check(grant_suspicion(resident,100,2000) and grant_suspicion(resident,200,1440),"A timed flag can be refreshed")
	var store: RefCounted = resident.moodlets
	check(store.get_entry(Mark).expires_at_minute == 2100,"Reapplication preserves the longer remaining time")
	check(grant_suspicion(resident,201,500,"story-one") and grant_suspicion(resident,202,500,"story-two"),"Two story scopes can coexist with a timer")
	check(store.find({"type":Mark}).size() == 3 and store.mood_offset() == 0.0 and store.xp_double_chance() == 0.0,
		"Sources coexist without numerical effects")
	store.remove(Store.scoped_id(Mark,"story-one"))
	check(store.has_type(Mark,300) and store.find({"type":Mark}).size() == 2,"Removing a scope does not remove the other sources")
	store.remove_type(Mark)
	check(not store.has_type(Mark,300),"Removing a type clears every source")
	check(grant_suspicion(resident,900) and store.has_type(Mark,2339) and not store.has_type(Mark,2340),
		"The day flag expires exactly after 1440 minutes")

func traits_and_topics() -> void:
	var resident := Data.new("trait_probe","Герой",25)
	var types: Variant = Traits.Type
	resident.set_traits([types.SOCIABLE,types.FOOLISH,types.LAZY])
	check(resident.trait_description() == "Общительный балбес","Only the first two traits form the character title")
	check(resident.replace_trait(types.FOOLISH,types.GURU) and resident.traits == [types.SOCIABLE,types.GURU,types.LAZY],
		"Replacing a trait preserves its position and the rest of the list")
	check(resident.trait_description() == "Общительный гуру","The acquired trait uses the authored Russian form")
	check(resident.add_trait(types.CONSPIRACIST) and not resident.add_trait(types.CONSPIRACIST),
		"An acquired trait can be gained only once")
	check(Arc.resident_theme(resident) == "GURU" and not types.CONSPIRACIST in Traits.GENERATION_POOL
		and not types.GURU in Traits.GENERATION_POOL and Traits.conflict(types.GURU) == -1
		and Traits.conflict(types.CONSPIRACIST) == -1,"Both thematic traits are acquired, compatible and independent of generation")
	check(Traits.noun(types.CONSPIRACIST,Traits.GrammaticalGender.FEMININE) == "Конспирологиня",
		"The feminine noun is defined")
	var chat := preload("res://scripts/chat_controller.gd").new()
	var seen := [{},{},{}]
	for id in Stages + ["CONSPIRACIST","GURU"]:
		var theme: Array = Arc.THEMES[id]
		var context := {"source":"thought","theme":id}
		check(chat.story_name(id) == theme[0] and chat._message_theme(context)[2] == theme[2]
			and chat._discussion(context).topic.contains(theme[3]),"Thought, reaction and reply labels share the stage or trait context")
		for index in range(3): seen[index][theme[index+1]] = true
	check(seen.all(func(group): return group.size() == 8),"All eight chat themes have individual labels")

func group_and_background_sources() -> void:
	var world := conspiracy_world()
	var director: RefCounted = world.story_director
	var hero: RefCounted = world.residents[0]
	var outsider: RefCounted = world.residents[1]
	hero.add_trait(Traits.Type.FOOLISH)
	var definitions: Array = director._definitions.values()
	for index in 4:
		definitions.append({"id":"slot_%d"%index,"roles":["hero"],"weight":0,"max_days":30,"events":[],
			"continuations":[{"story":"","weight":1}]})
	check(director.configure(definitions),"Load four unrelated stories alongside the authored group")
	start_arc(world,"suspicion",hero)
	for index in 4:
		var extra: Dictionary = director._definitions["slot_%d"%index]
		check(director._start(extra,{"hero":hero},world.player_control,1,{"started":[]},"new"),
			"An unrelated story may share the hero and count toward the global cap")
	check(not director._start(director._definitions.investigation,{"hero":outsider},world.player_control,1,{"started":[]},"continuation"),
		"The shared cap blocks different chapters and casts")
	set_counter(world,story_of(world,hero,"suspicion").instance_id,"suspicion",5)
	var continued := night_with_arc(world,2)
	check(continued.finished.size() == 1 and continued.started.size() == 1
		and continued.started[0].definition_id == "investigation","Continuation keeps the released group slot before the ordinary night cast")
	check(director.active_stories().size() == 5 and director.active_stories().filter(func(row):return row.definition_id in Stages).size() == 1,
		"Continuation retains the group slot while the settlement has five active stories")
	world.free()
	await process_frame
	world = prepare_main()
	director = world.story_director
	var source_a := {"id":"source_a","roles":["hero"],"weight":0,"max_days":1,"events":[],"temporary_background":[Share],
		"concurrency_group":"shared-fixture","max_concurrent":2,"continuations":[{"story":"","weight":1}]}
	var source_b := source_a.duplicate(true)
	source_b.id = "source_b"
	source_b.max_days = 2
	source_b.max_concurrent = 1
	check(not director.configure([source_a,source_b]),"Definitions of the same concurrency group must agree on its limit")
	source_b.max_concurrent = 2
	check(director.configure([source_a,source_b]),"Two sources are a valid story group")
	check(director._start(source_a,{"hero":world.residents[0]},world.player_control,1,{"started":[]},"new")
		and director._start(source_b,{"hero":world.residents[1]},world.player_control,1,{"started":[]},"new"),
		"A configurable group can occupy two slots")
	check(not director._start(source_b,{"hero":world.residents[2]},world.player_control,1,{"started":[]},"new"),"A third cast is blocked")
	check(director.temporary_background_ids() == [Share] and world._temporary_background("social.resolved").size() == 1,
		"Two sources contribute one candidate")
	night_with_arc(world,2)
	check(director.temporary_background_ids() == [Share],"One finishing source leaves the other candidate available")
	night_with_arc(world,3)
	check(director.temporary_background_ids().is_empty(),"The last ending disables the temporary pool")
	world.free()
	await process_frame

func suspicion_and_investigation() -> void:
	for row in [["suspicion","suspicion",4,10,"",""],["suspicion","suspicion",5,11,"investigation","suspicion_confirmed"],
		["suspicion","suspicion",-2,3,"",""],["suspicion","suspicion",-3,2,"","suspicion_dismissed"],
		["suspicion","suspicion",0,11,"","duration"],
		["investigation","conviction",5,2,"conspiracy_theory","conviction_confirmed"],
		["investigation","conviction",4,2,"",""],["investigation","conviction",-3,2,"enlightenment","conviction_rejected"],
		["investigation","conviction",0,11,"","duration"],["investigation","conviction",-2,2,"",""]]:
		var world := conspiracy_world()
		var hero: RefCounted = world.residents[0]
		hero.add_trait(Traits.Type.FOOLISH)
		var instance := start_arc(world,row[0],hero)
		if row[2] != 0: set_counter(world,instance,row[1],row[2])
		var outcome := night_with_arc(world,row[3])
		check(outcome.finished.size() == int(row[5] != "") and (row[5] == "" or row[5] in outcome.finished[0].reasons),
			"The story resolves its inclusive score boundaries and duration")
		check(outcome.started.size() == int(row[4] != "") and (row[4] == "" or outcome.started[0].definition_id == row[4]),
			"Only the authored branch starts")
		world.free()
		await process_frame

func theory_branches() -> void:
	for row in [[0,0,"paranoia"],[10,0,"paranoia"],[10,1,"enlightenment"],[10,3,"enlightenment"],[10,4,"cult"]]:
		var world := conspiracy_world()
		var hero: RefCounted = world.residents[0]
		hero.set_traits([Traits.Type.SOCIABLE,Traits.Type.FOOLISH,Traits.Type.LAZY])
		for index in range(1,world.residents.size()):
			world.player_control.unregister_resident(world.residents[index].id)
		for index in row[0]:
			var person := Data.new("census_%d"%index,"Житель",20)
			world.player_control.register_resident(person)
			if index < row[1]: grant_suspicion(person,1380,30*1440)
		start_arc(world,"conspiracy_theory",hero)
		var outcome := night_with_arc(world,11)
		check(outcome.started.size() == 1 and outcome.started[0].definition_id == row[2],
			"Spread counts unexpired holders, excludes the hero and respects inclusive 10 and 30 percent")
		check(outcome.finished[0].state.other_residents == row[0] and outcome.finished[0].state.suspicious_others == row[1],
			"The ending retains the exact census")
		if row[2] == "cult":
			check(world.story_director.temporary_background_ids() == [Share,Allies],"Cult offers both backgrounds exactly once")
			night_with_arc(world,14)
			check(hero.traits == [Traits.Type.SOCIABLE,Traits.Type.GURU,Traits.Type.LAZY],
				"Cult replaces only the Foolish trait, at its original position")
			check(not hero.moodlets.has_type(Mark,world.game_time.total_minutes),"The Cult's scoped status ends")
		world.free()
		await process_frame
	for choice in ["recovery","deadline","departure"]:
		var world := conspiracy_world()
		var hero: RefCounted = world.residents[0]
		hero.set_traits([Traits.Type.FOOLISH,Traits.Type.LAZY])
		var instance := start_arc(world,"paranoia",hero)
		check(world.story_director.contact_modifiers(hero,world.residents[1]).actor.positive_to_negative == 25.0
			and world.story_director.temporary_background_ids().is_empty(),"Paranoia uses the existing directed modifier without activating backgrounds")
		if choice == "recovery": set_counter(world,instance,"suspicion",-5)
		if choice == "departure": world.player_control.unregister_resident(hero.id)
		var result := night_with_arc(world,16)
		check(result.started.size() == int(choice == "recovery") and hero.has_trait(Traits.Type.CONSPIRACIST) == (choice == "deadline"),
			"Recovery wins over expiration; only unresolved elapsed Paranoia grants the trait")
		check(hero.traits.slice(0,2) == [Traits.Type.FOOLISH,Traits.Type.LAZY],"The acquired trait preserves existing traits")
		check(not hero.moodlets.has_type(Mark,world.game_time.total_minutes),"Expiration or departure removes the proper scope")
		world.free()
		await process_frame

func story_effects() -> void:
	var world := conspiracy_world()
	var hero: RefCounted = world.residents[0]
	var other: RefCounted = world.residents[1]
	hero.add_trait(Traits.Type.FOOLISH)
	start_arc(world,"suspicion",hero)
	var records := collect_events(world)
	for row in [["NEGATIVE","POSITIVE",1],["POSITIVE","NEGATIVE",2],["NEUTRAL","NEUTRAL",3],["POSITIVE","POSITIVE",2]]:
		related(world,hero,other,row[0],row[1],admitted(0.2))
		check(story_of(world,hero,"suspicion").state.suspicion == row[2],"Each suspicion contact applies its authored score")
	var source: Node = world.resident_runtimes[0].social
	for row in [[30,3],[70,2],[50,2]]:
		var fact := Receipt.new(source,"leisure.completed","conspiracy:%d"%row[0],world.game_time.total_minutes,
			[Receipt.resident(hero,"actor")],{"mood":row[0]})
		world.day_events.rng.seed = gate_seed(true)
		world._on_personal_result(fact,source)
		check(story_of(world,hero,"suspicion").state.suspicion == row[1],"Leisure uses the inclusive bounds and no additional social roll")
	check(records.filter(func(ctx): return ctx.source == "story").size() == 6,"The expected six story events commit exactly once")
	world.free()
	await process_frame

func spread_and_cleanup() -> void:
	var world := conspiracy_world()
	var hero: RefCounted = world.residents[0]
	var a: RefCounted = world.residents[1]
	var b: RefCounted = world.residents[2]
	world._day_background = []
	start_arc(world,"investigation",hero)
	var records := collect_events(world)
	related(world,hero,a,"POSITIVE","POSITIVE",admitted(0.2))
	var minute: int = world.game_time.total_minutes
	check(records.size() == 1 and records[0].source == "story" and story_of(world,hero,"investigation").state.conviction == 1,
		"The story version wins priority and increments conviction")
	check(hero.moodlets.find({"type":Mark}).size() == 2 and a.moodlets.has_type(Mark,minute),"Sharing gives daily markers without replacing the active story scope")
	related(world,a,b,"POSITIVE","POSITIVE",admitted(0.2,false))
	check(not b.moodlets.has_type(Mark,minute) and records.size() == 1,"A rejected 20-percent background changes nothing")
	var contact := related(world,a,b,"POSITIVE","POSITIVE",admitted(0.2))
	check(b.moodlets.has_type(Mark,minute) and records.size() == 2 and records[1].definition_id == Share,
		"A background contact spreads suspicion between two residents outside the cast")
	world.social_events.interaction_committed.emit(contact)
	check(records.size() == 2 and story_of(world,hero,"investigation").state.conviction == 1,"A replay cannot refresh the status or advance the plot")
	var instance: String = story_of(world,hero,"investigation").instance_id
	grant_suspicion(hero,minute+1,7*1440)
	set_counter(world,instance,"conviction",-4)
	night_with_arc(world,2)
	check(hero.moodlets.find({"type":Mark}).size() == 1 and hero.moodlets.has_type(Mark,world.game_time.total_minutes),
		"Investigation ends its own scope and preserves a longer daily marker")
	check(world.story_director.temporary_background_ids().is_empty(),"Enlightenment starts with no ambient events")
	grant_suspicion(a,world.game_time.total_minutes,12*1440)
	grant_suspicion(b,world.game_time.total_minutes,12*1440)
	related(world,a,hero,"POSITIVE","POSITIVE",admitted(0.5))
	check(not a.moodlets.has_type(Mark,world.game_time.total_minutes) and b.moodlets.has_type(Mark,world.game_time.total_minutes),
		"Enlightenment dispels suspicion only from the other participant")
	night_with_arc(world,5)
	check(world.residents.all(func(person):return not person.moodlets.has_type(Mark,world.game_time.total_minutes)),
		"The final update clears the entire settlement")
	world.free()
	await process_frame

func natural_cast() -> void:
	var world := conspiracy_world(1)
	for resident in world.residents: resident.set_traits([])
	var hero: RefCounted = world.residents[0]
	hero.add_trait(Traits.Type.FOOLISH)
	var director: RefCounted = world.story_director
	director.rng.seed = competition_lead_seed(world.residents.size())
	var result := night_with_arc(world,1)
	check(result.started.size() == 1 and result.started[0].definition_id == "suspicion"
		and result.started[0].source == "new" and story_of(world,hero,"suspicion").state.suspicion == 0,
		"The real ordinary caster accepts a Foolish resident and only the opening chapter")
	check(story_of(world,world.residents[1],"suspicion").is_empty() and story_of(world,world.residents[2],"suspicion").is_empty(),
		"Residents without the required trait do not start the arc")
	world.free()
	await process_frame

func late_stage_effects() -> void:
	for stage in ["investigation","paranoia","conspiracy_theory"]:
		var world := conspiracy_world()
		var hero: RefCounted = world.residents[0]
		var other: RefCounted = world.residents[1]
		start_arc(world,stage,hero)
		var records := collect_events(world)
		var rows := []
		if stage == "investigation":
			rows = [["POSITIVE","NEGATIVE",1],["NEGATIVE","POSITIVE",2],["NEGATIVE","NEGATIVE",1]]
		elif stage == "paranoia":
			rows = [["NEGATIVE","POSITIVE",6],["NEGATIVE","NEGATIVE",7],["POSITIVE","POSITIVE",5]]
		if not rows.is_empty():
			var field := "conviction" if stage == "investigation" else "suspicion"
			for row in rows:
				related(world,other,hero,row[1],row[0],admitted(0.2))
				check(story_of(world,hero,stage).state[field] == row[2],"Mirrored contacts apply the exact authored counter changes")
			var producer: Node = world.resident_runtimes[0].social
			for row in [[70,rows.back()[2]-1],[30,rows.back()[2]]]:
				var fact := Receipt.new(producer,"leisure.completed","late:%d"%row[0],world.game_time.total_minutes,
					[Receipt.resident(hero,"actor")],{"mood":row[0]})
				world.day_events.rng.seed = gate_seed(true)
				world._on_personal_result(fact,producer)
				check(story_of(world,hero,stage).state[field] == row[1],"High and low mood use the authored leisure thresholds")
		else:
			var contact := related(world,hero,other,"NEGATIVE","NEGATIVE",admitted(0.5))
			var resolved: Dictionary = contact.confirmed_context().payload
			check(hero.get_opinion(other.id) == resolved.opinion_after_1-3 and other.get_opinion(hero.id) == resolved.opinion_after_2-3,
				"The theory commits the additional directed penalties through the existing relationship store")
			related(world,other,hero,"NEGATIVE","POSITIVE",admitted(0.5))
			var mockery: Dictionary = hero.moodlets.get_entry("conspiracy_mockery")
			check(not mockery.is_empty() and mockery.modifiers.size() == 1 and mockery.modifiers[0].channel == "mood.offset"
				and float(mockery.modifiers[0].value) == -10.0
				and other.moodlets.get_entry("conspiracy_mockery").is_empty(),"Mockery penalizes the hero alone")
			related(world,other,hero,"POSITIVE","POSITIVE",admitted(0.5))
			check(records.filter(func(ctx): return ctx.source=="story").size() == 3
				and not hero.moodlets.get_entry(Mark).is_empty() and not other.moodlets.get_entry(Mark).is_empty(),
				"The theory shares daily markers through an authored event")
		world.free()
		await process_frame

func cult_background() -> void:
	var world := conspiracy_world()
	var hero: RefCounted = world.residents[0]
	var first: RefCounted = world.residents[1]
	var second: RefCounted = world.residents[2]
	hero.set_traits([Traits.Type.FOOLISH,Traits.Type.CONSPIRACIST,Traits.Type.LAZY])
	start_arc(world,"cult",hero)
	world._day_background = []
	var minute: int = world.game_time.total_minutes
	var records := collect_events(world)
	grant_suspicion(first,minute)
	related(world,first,second,"NEUTRAL","NEUTRAL",gate_seed(true))
	check(records.is_empty(),"One suspicious participant does not make a pair of allies")
	grant_suspicion(second,minute)
	for row in [["NEGATIVE","POSITIVE"],["POSITIVE","NEGATIVE"],["NEUTRAL","NEUTRAL"]]:
		var result := related(world,first,second,row[0],row[1],gate_seed(true))
		var resolved: Dictionary = result.confirmed_context().payload
		check(first.get_opinion(second.id) == resolved.opinion_after_1+3 and second.get_opinion(first.id) == resolved.opinion_after_2+3
			and records.back().definition_id == Allies,"Any reactions can trigger Allies once both outsiders hold the marker")
	var deadline := 1380+3*1440
	grant_suspicion(first,deadline-1)
	night_with_arc(world,4)
	check(hero.traits == [Traits.Type.GURU,Traits.Type.CONSPIRACIST,Traits.Type.LAZY]
		and Arc.resident_theme(hero) == "GURU","The terminal trait replaces Foolish and has its own presentation")
	check(first.moodlets.has_type(Mark,world.game_time.total_minutes) and world.story_director.temporary_background_ids().is_empty(),
		"The cult ends its background and leaves daily effects intact")
	var label: Label = world.social_feed.add_message("Проверка темы реакции")
	label.set_meta("chat_reaction_topic","Подозрение")
	check(world.social_feed.set_reactions(label,[1,0,0,0,0,0]) and label.get_parent().get_node("Reactions").tooltip_text.contains("Подозрение"),
		"The technical reaction topic reaches the chat UI")
	world.free()
	await process_frame
