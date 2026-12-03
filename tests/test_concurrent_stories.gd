extends "res://tests/test_story_day_link.gd"

func run() -> void:
	ordinary_casts()
	symmetric_casts()
	directed_modifiers()
	event_priority()
	print("Concurrent stories: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func arc(id: String, roles: Array = ["lead"], days: int = 5) -> Dictionary:
	return {"id": id, "roles": roles, "weight": 0, "max_days": days,
		"state": {"count": 0}, "events": ["test." + id], "continuations": [{"story": "", "weight": 1}]}

func start(f: Dictionary, definition: Dictionary, cast: Dictionary, outcome: Dictionary) -> bool:
	return f.director._start(definition, cast, f.registry, 1, outcome, "new")

func setup_night(f: Dictionary, definitions: Array) -> void:
	f.clock.total_minutes = 1380
	f["director"] = Night.new()
	f.director.setup(f.registry, f.clock)
	f.director.rng.seed = 42
	check(f.director.configure(definitions), "The fixture uses the regular definition validator")
	f.processor.setup(f.registry, f.clock, f.director)

func ordinary_casts() -> void:
	var f := fixture()
	f.registry.unregister_resident(f.b.id)
	var definitions: Array = []
	for index in 6:
		var solo := arc("solo_%d" % index)
		solo.weight = 1
		definitions.append(solo)
	setup_night(f, definitions)
	var outcome: Dictionary = f.director.process_night()
	var offers: Array = f.director.stories_for(f.a)
	check(offers.size() == 5 and outcome.started.size() == 5, "A single resident can fill all five ordinary story slots")
	check(offers.map(func(story): return story.instance_id) == _reversed_ids(outcome.started), "Same-minute starts are read in reverse creation order")
	var extra: Dictionary = definitions.filter(func(d): return not offers.any(func(o): return o.definition_id == d.id))[0]
	check(not start(f, extra, {"lead":f.a}, outcome.duplicate(true)), "Even a distinct sixth cast cannot exceed the world limit")
	cleanup(f)

	f = fixture()
	var c := Person.new("c", "C", 25)
	f.registry.register_resident(c)
	var pair := arc("pair", ["lead","partner"])
	pair["start_conditions"] = [{"role":"lead","field":"traits","op":"has","value":"GLUTTON"}]
	setup_night(f, [pair])
	outcome = {"started":[]}
	check(start(f, pair, {"lead":f.a,"partner":f.b}, outcome), "The first ordered cast is accepted")
	check(not start(f, pair, {"lead":f.a,"partner":f.b}, outcome), "Identical active cast is rejected")
	check(not start(f, pair, {"lead":f.a,"partner":f.a}, outcome), "One resident cannot fill two roles in one instance")
	var fill: Dictionary = f.director._random_cast(pair, [f.a,f.b,c], {"lead":f.a}, f.registry)
	check(fill == {"lead":f.a,"partner":c}, "Matching searches past an occupied exact assignment for another feasible cast")
	check(start(f, pair, fill, outcome), "Changing one role makes a distinct cast")
	check(not f.director._can_assign(pair, [f.a,f.b,c], {"lead":f.a}, f.registry), "Matching rejects a story when all feasible casts are already active")
	cleanup(f)

func symmetric_casts() -> void:
	var f := fixture()
	var pair := arc("symmetric_pair", ["lead", "partner"], 1)
	pair["symmetric_roles"] = true
	pair.weight = 1
	var invalid := pair.duplicate(true)
	invalid["symmetric_roles"] = "true"
	check(not Night.new().configure([invalid]), "Symmetry is a boolean definition property")
	setup_night(f, [pair])
	var outcome: Dictionary = f.director.process_night()
	var started: Array = outcome.started
	check(started.size() == 1 and f.director.active_stories().size() == 1, "Ordinary matching rejects the mirrored pair while it is active")
	var original: Dictionary = f.director.active_stories()[0]
	var reversed := {"lead": f.registry.get_resident(original.roles.partner.id),
		"partner": f.registry.get_resident(original.roles.lead.id)}
	check(not start(f, pair, reversed, {"started": []}), "Final validation also rejects the reverse cast")
	f.clock.total_minutes = 2820
	outcome = f.director.process_night()
	check(outcome.finished.size() == 1 and outcome.started.size() == 1, "The same pair can immediately start again after the old instance ends")
	check(outcome.started[0].instance_id != started[0].instance_id, "The repeated pair receives a new runtime identity")
	cleanup(f)

	f = fixture()
	var c := Person.new("c", "C", 25)
	var d := Person.new("d", "D", 25)
	for person in [c, d]: f.registry.register_resident(person)
	var trio := arc("symmetric_trio", ["lead", "middle", "last"])
	trio["symmetric_roles"] = true
	var ordered := arc("ordered", ["lead", "partner"])
	setup_night(f, [trio, ordered])
	var direct := {"started": []}
	check(start(f, trio, {"lead": f.a, "middle": f.b, "last": c}, direct), "An authored symmetric definition can have three residents")
	check(not start(f, trio, {"lead": c, "middle": f.a, "last": f.b}, direct), "A rotation of the same three roles is a duplicate")
	check(not f.director._can_assign(trio, [f.a, f.b, c], {"lead": f.a}, f.registry), "Permutations alone cannot give the symmetric definition another ticket")
	var kept := {"lead": f.a, "middle": f.b}
	var other_cast: Dictionary = f.director._random_cast(trio, [f.a, f.b, c, d], kept, f.registry)
	check(other_cast.size() == 3 and other_cast.last == d and start(f, trio, other_cast, direct), "Matching can replace one partner and keep overlapping residents in distinct casts")
	check(start(f, ordered, {"lead": f.a, "partner": f.b}, direct) and start(f, ordered, {"lead": f.b, "partner": f.a}, direct), "Ordered roles can still start in either assignment")
	cleanup(f)

func _reversed_ids(started: Array) -> Array:
	var ids: Array = started.map(func(story): return story.instance_id)
	ids.reverse()
	return ids

func directed_modifiers() -> void:
	var f := fixture()
	var old := arc("old_pair", ["lead","partner"])
	old["conversation_weight"] = 2.0
	old["contact_modifiers"] = {"positive_to_negative": 35, "negative_opinion_delta": -4}
	var newer := arc("new_pair", ["hero","friend"], 1)
	newer["hero_contact_modifiers"] = {"positive_shift": 20, "conversation_weight": 3}
	var solo := arc("opinion_only")
	solo["solo_contact_modifiers"] = {"hero_negative_opinion_delta": -2}
	setup_night(f, [old,newer,solo])
	var outcome := {"started":[]}
	check(start(f, old, {"lead":f.a,"partner":f.b}, outcome), "Start the older shared modifier")
	check(start(f, newer, {"hero":f.a,"friend":f.b}, outcome), "Start the newer directional modifier in the same minute")
	check(start(f, solo, {"lead":f.a}, outcome), "Start a third story that only changes negative opinion")
	var mods: Dictionary = f.director.contact_modifiers(f.a, f.b)
	check(mods.actor == {"positive_to_negative":-20.0,"negative_opinion_delta":-2,"fixed_opinion":true}, "Newest applicable source wins independently for shift and opinion")
	check(mods.other == {"positive_to_negative":35,"negative_opinion_delta":-4,"fixed_opinion":true}, "The reverse direction still uses the older pair")
	var reverse: Dictionary = f.director.contact_modifiers(f.b, f.a)
	check(reverse.actor == mods.other and reverse.other == mods.actor, "Swapping initiator swaps the resolved direction")
	check(f.director.conversation_weight(f.a, f.b) == 3.0 and f.director.conversation_weight(f.b, f.a) == 2.0, "Choice weight independently follows the latest applicable story and direction")
	check(f.director.conversation_weight(f.a, f.b, false) == 3.0 and f.director.conversation_weight(f.b, f.a, false) == 1.0, "The usual conversation-only scope remains respected")
	f.clock.total_minutes = 2820
	var ended: Dictionary = f.director.process_night()
	check(ended.finished.size() == 1 and ended.finished[0].instance_id == outcome.started[1].instance_id, "Only the newer directional story expires")
	mods = f.director.contact_modifiers(f.a, f.b)
	check(mods.actor.positive_to_negative == 35 and mods.actor.negative_opinion_delta == -2 and f.director.conversation_weight(f.a, f.b) == 2.0, "The older shift and weight resume without overriding the independent opinion modifier")
	cleanup(f)

func counter_event(id: String, role: String, context: String, neutral_only: bool) -> Dictionary:
	var event := {"id":"test." + id, "trigger":"social.resolved", "weight":1,
		"story_roles":{role:"lead"}, "conditions":[{"field":"context.interaction","op":"eq","value":context}],
		"effects":[{"op":"state.increment","field":"count","amount":1}]}
	if neutral_only:
		event.conditions.append({"field":"context.reaction_1","op":"eq","value":"NEUTRAL"})
	return event

func event_priority() -> void:
	var f := fixture()
	var definitions: Array = [arc("actor_old"),arc("actor_new",["lead"],1),arc("other_old"),arc("other_new")]
	setup_night(f, definitions)
	var started := {"started":[]}
	for index in definitions.size():
		check(start(f, definitions[index], {"lead":f.a if index < 2 else f.b}, started), "Cast both stories on each participant")
	check(f.catalog.configure([counter_event("actor_old","actor","WORK",false),counter_event("actor_new","actor","WORK",true),
		counter_event("other_old","other","MEAL",false),counter_event("other_new","other","MEAL",true)]), "Use four events that increment only the selected instance")
	f.clock.total_minutes = 1500
	var expected := [
		[{"interaction":"WORK","reaction_1":"NEUTRAL"},1],
		[{"interaction":"WORK","reaction_1":"POSITIVE"},0],
		[{"interaction":"MEAL","reaction_1":"NEUTRAL"},3],
		[{"interaction":"MEAL","reaction_1":"POSITIVE"},2]]
	for row in expected:
		var fact := social_fact(f, f.a, f.b, row[0])
		var committed := handle_link(f, fact)
		check(committed.definition_id == "test." + definitions[row[1]].id, "Select the newest eligible story for actor first, then other")
		check(handle_link(f, fact).status == "duplicate", "One receipt cannot execute a second story")
	for story in f.director.active_stories():
		check(story.state.count == 1, "A social result changes only the winning instance's state")
	var actor_fact := social_fact(f)
	var old_offer: Dictionary = f.catalog.prepare(actor_fact, f.director, f.registry)
	var conflict := counter_event("other_new","other","WORK",true)
	f.catalog.configure([counter_event("actor_old","actor","WORK",false),counter_event("actor_new","actor","WORK",true),conflict])
	var preferred: Dictionary = f.catalog.prepare(actor_fact, f.director, f.registry)
	check(old_offer.story == preferred.story and preferred.story.definition_id == "actor_new", "Even a newer eligible story of the other participant yields to the actor")
	f.clock.total_minutes = 2820
	var ended: Dictionary = f.director.process_night()
	check(ended.finished.size() == 1 and ended.finished[0].state.count == 1, "Finishing one instance freezes only its own state")
	var fallback := handle_link(f, social_fact(f))
	check(fallback.definition_id == "test.actor_old" and f.director.events_for(f.a).state.count == 2, "The older actor story continues with its own state and priority")
	cleanup(f)
