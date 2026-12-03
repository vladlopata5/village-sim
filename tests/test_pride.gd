extends "res://tests/test_competition_main.gd"

const Receipt = preload("res://scripts/confirmed_game_result.gd")

func _run() -> void:
	await trigger_batch()
	await trigger_limits()
	await weighted_triggers()
	await continuation_weights()
	await pride_events()
	await two_heroes()
	await ending_and_atomic_state()
	print("Pride story: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func link(world: Node, first: RefCounted, second: RefCounted, level: int) -> void:
	var links: RefCounted = world.player_control.social_links
	var now: int = world.game_time.total_minutes
	check(links.commit_transition(links.prepare_transition(first,second,level,now,true),now), "A fixture uses the ordinary link transaction")

func night(world: Node, number: int = 1) -> Dictionary:
	world.game_time.total_minutes = 1380+(number-1)*1440
	var outcome: Dictionary = world.story_director.process_night(world._has_professional_work_context.bind(false))
	world.game_time.total_minutes += 480
	return outcome

func cook(world: Node, person: RefCounted) -> void:
	check(world.player_control.assign_profession(person.id, ProfessionType.COOK), "The actor has a professional skill without needing a workplace")

func pride(world: Node, person: RefCounted) -> Dictionary:
	return story_of(world, person, "pride")

func story_of(world: Node, person: RefCounted, id: String) -> Dictionary:
	for story in world.story_director.stories_for(person):
		if story.definition_id == id: return story
	return {}

func trigger_batch() -> void:
	var world := prepare_main()
	var a: RefCounted = world.residents[0]
	var b: RefCounted = world.residents[1]
	var c: RefCounted = world.residents[2]
	cook(world,a)
	cook(world,b)
	link(world,a,c,1)
	var raised: Array = []
	var capture := func(_id,_skill,_old,_new): raised.append(a.skill_result())
	a.skill_raised.connect(capture)
	a.add_skill_xp(Skills.LOGISTICS,400)
	check(world.story_director._pending_triggers.is_empty(), "An auxiliary rank does not queue a story")
	a.add_skill_xp(Skills.COOKING,400)
	a.add_skill_xp(Skills.COOKING,600)
	check(world.story_director._pending_triggers.size()==1, "Two confirmed raises for one cast create just one candidate")
	check(world.story_director.submit_skill_result(raised[1])=="duplicate_receipt", "Canonical receipt replay cannot queue twice")
	link(world,b,c,1)
	b.add_skill_xp(Skills.COOKING,400)
	link(world,b,c,0)
	var outcome := night(world)
	check(outcome.started[0].source=="trigger" and outcome.started[0].definition_id=="pride" and not pride(world,a).is_empty(), "Triggered Pride is started before regular Quarrel casting")
	check(outcome.triggers.size()==2 and outcome.triggers.any(func(t):return t.status=="start_conditions" and t.resident.id==b.id), "The other candidate is checked again and rejected without a current positive link")
	check(world.story_director._pending_triggers.is_empty() and world.story_director.submit_skill_result(raised[0])=="duplicate_receipt", "The batch is cleared at night and rejected auxiliary facts cannot be reused")
	check(pride(world,a).state.realization==0 and pride(world,a).roles.hero.instance==a.get_instance_id(), "Trigger selects the original hero and initializes zero realization")
	link(world,b,c,1)
	var next := night(world,2)
	a.skill_raised.disconnect(capture)
	check(next.triggers.is_empty() and pride(world,b).is_empty(), "A friend acquired later cannot revive a discarded trigger or cause random Pride")
	world.free()
	await process_frame

func trigger_limits() -> void:
	var world := prepare_main()
	var people: Array = world.residents.duplicate()
	for index in range(people.size(),8):
		var person := Data.new("pride_limit_%d"%index,"Житель",25)
		world.player_control.register_resident(person)
		people.append(person)
	for index in range(0,8,2):
		link(world,people[index],people[index+1],1)
	for person in people:
		cook(world,person)
		person.add_skill_xp(Skills.COOKING,400)
	var removed: RefCounted = people.back()
	world.player_control.unregister_resident(removed.id)
	world.player_control.register_resident(Data.new(removed.id,"Замена",25))
	var outcome := night(world)
	check(outcome.started.size()==5 and world.story_director.active_stories().size()==5, "The trigger stage fills but cannot exceed the normal five slots")
	check(outcome.triggers.filter(func(t):return t.status=="started").size()==5 and outcome.triggers.filter(func(t):return t.status=="capacity").size()==1, "The unchosen eligible candidate is reported as a capacity rejection")
	check(outcome.triggers.filter(func(t):return t.status=="resident_unavailable").any(func(t):return t.resident.instance==removed.get_instance_id()), "Reusing an ID does not inherit the queued resident's candidate")
	check(world.story_director._pending_triggers.is_empty(), "Capacity and invalid identities do not create a multi-day queue")
	world.free()
	await process_frame

func choose_seed(low: float, high: float, person_roll: int = -1) -> int:
	var probe := RandomNumberGenerator.new()
	for value in 1000:
		probe.seed=value
		var draw := probe.randf()
		if draw>=low and draw<high and (person_roll<0 or probe.randi_range(0,1)==person_roll): return value
	return -1

func weighted_triggers() -> void:
	for first_wins in [true,false]:
		var world := prepare_main()
		var hero: RefCounted = world.residents[0]
		var definitions: Array = JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/pride.json"))
		definitions[0].weight = 3
		var alternate: Dictionary = definitions[0].duplicate(true)
		alternate.id = "test.alternate"
		alternate.erase("fall_followup")
		alternate.weight = 1
		definitions.append(alternate)
		definitions.append_array(JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/fall.json")))
		definitions.append_array(JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/redemption.json")))
		definitions.append_array(JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/embitterment.json")))
		check(world.story_director.configure(definitions), "Both weighted definitions can use a confirmed professional raise")
		link(world,hero,world.residents[1],1)
		cook(world,hero)
		hero.add_skill_xp(Skills.COOKING,400)
		world.story_director.rng.seed = choose_seed(0.72 if first_wins else 0.75,0.75 if first_wins else 0.79)
		var outcome := night(world)
		var winning_id: String = "pride" if first_wins else "test.alternate"
		check(outcome.started.size()==2 and outcome.started[0].definition_id==winning_id, "The weighted trigger order has the expected boundary")
		check(outcome.triggers.all(func(row): return row.status == "started"), "Two distinct trigger definitions can cast the same hero")
		world.free()
		await process_frame

func continuation_weights() -> void:
	for scenario in [
		{"name":"empty", "roll":[0.10,0.24], "want":"", "hero":true},
		{"name":"mentor lower edge", "roll":[0.25,0.27], "want":"mentorship", "hero":true},
		{"name":"mentor upper edge", "roll":[0.73,0.75], "want":"mentorship", "hero":true},
		{"name":"pride", "roll":[0.75,0.77], "want":"pride", "hero":true},
		{"name":"pride unavailable", "roll":[0.26,0.48], "want":"", "hero":false},
		{"name":"mentor unavailable", "roll":[0.51,0.73], "want":"", "hero":true, "both":true},
		{"name":"only pride eligible", "roll":[0.75,0.77], "want":"pride", "hero":true, "both":true},
		{"name":"two eligible raised heroes a", "roll":[0.8,0.98], "want":"pride", "hero":true, "both":true,"two":true,"draw":0},
		{"name":"two eligible raised heroes b", "roll":[0.8,0.98], "want":"pride", "hero":true, "both":true,"two":true,"draw":1},
	]:
		var world := start_competition()
		var a: RefCounted = world.residents[0]
		var b: RefCounted = world.residents[1]
		var initial: Dictionary = world.story_director.events_for(a)
		if scenario.hero: link(world,a,world.residents[2],1)
		if scenario.get("two",false): link(world,b,world.residents[3],1)
		a.add_skill_xp(Skills.COOKING,400)
		if scenario.get("both",false): b.add_skill_xp(Skills.COOKING,400)
		world.story_director.rng.seed=choose_seed(scenario.roll[0],scenario.roll[1],scenario.get("draw",-1))
		var outcome := night(world,2)
		var follow: Array = outcome.started.filter(func(s):return s.source=="continuation")
		check(follow.size()==int(not scenario.want.is_empty()), "Explicit continuation and empty buckets keep their probabilities: "+scenario.name)
		if not follow.is_empty():
			check(follow[0].definition_id==scenario.want and follow[0].predecessor=="competition", "The authored branch was selected: "+scenario.name)
			var expected_trigger := "duplicate_cast" if scenario.want == "pride" else "started"
			check(outcome.started[0] == follow[0] and outcome.triggers.any(func(t):return t.status==expected_trigger), "A preceding continuation blocks only an identical trigger cast")
			if scenario.want=="pride":
				var expected_id: String = a.id if not scenario.get("two",false) else initial.roles[["rival_a","rival_b"][scenario.draw]].id
				var winner: RefCounted = world.player_control.get_resident(expected_id)
				check(pride(world,winner).get("instance_id")==follow[0].instance_id, "The lead is drawn from only the eligible raised rivals")
		elif scenario.hero:
			check(outcome.started.any(func(s):return s.source=="trigger" and s.definition_id=="pride"), "An independent queued candidate can still launch after the empty continuation")
		world.free()
		await process_frame

func setup_pride(world: Node, both: bool = false, with_quarrel: bool = false) -> Dictionary:
	var definitions: Array = []
	var ids := ["pride", "fall", "redemption", "embitterment"]
	if with_quarrel: ids.append("quarrel")
	for id in ids:
		var entries: Array = JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/%s.json" % id))
		if id == "quarrel":
			entries[0].continuations = entries[0].continuations.filter(
				func(option): return not option.get("lost_last_positive_link", false))
		definitions.append_array(entries)
	check(world.story_director.configure(definitions), "Load the unchanged arc definitions for this fixture")
	var a: RefCounted = world.residents[0]
	var b: RefCounted = world.residents[1]
	link(world,a,b,1)
	a.set_opinion(b.id,25)
	b.set_opinion(a.id,25)
	cook(world,a)
	a.add_skill_xp(Skills.COOKING,400)
	if both:
		cook(world,b)
		b.add_skill_xp(Skills.COOKING,400)
	return night(world)

func reaction_roll(owner: RefCounted, partner: RefCounted, reaction: String, direction: Dictionary) -> float:
	if reaction=="NEGATIVE": return 0
	if reaction=="POSITIVE": return 100
	var profile := SocialService.reaction_probabilities(SocialService.attitude(owner,partner),direction.get("positive_to_negative",0))
	return profile[0]+0.5*profile[1]

func meet(world: Node, a: RefCounted, b: RefCounted, first: String, second: String, admitted: bool = true) -> RefCounted:
	var modifiers: Dictionary = world.story_director.contact_modifiers(a,b)
	world.social_events.rng.neutral_participants=[]
	world.social_events.rng.cursor=0
	world.social_events.rng.rolls=[reaction_roll(a,b,first,modifiers.get("actor",{})),reaction_roll(b,a,second,modifiers.get("other",{}))]
	world.day_events.rng.seed=gate_seed(admitted)
	return world.social_events.resolve(a,b,SocialResult.Context.CONVERSATION)

func pride_events() -> void:
	for reverse in [false,true]:
		for name in ["boasting","arrogance","argument","criticism","criticism_without_link","denied"]:
			var world := prepare_main()
			setup_pride(world)
			var hero: RefCounted = world.residents[0]
			var guest: RefCounted = world.residents[2] if name=="criticism_without_link" else world.residents[1]
			var tags := {
				"boasting":["POSITIVE","NEGATIVE"],"arrogance":["NEUTRAL","NEGATIVE"],"argument":["NEGATIVE","NEGATIVE"],
				"criticism":["POSITIVE","POSITIVE"],"criticism_without_link":["POSITIVE","POSITIVE"],"denied":["POSITIVE","POSITIVE"]}
			var roll: Array = tags[name]
			var committed: Array = []
			world.day_events.event_committed.connect(func(context,_fact):
				if context.definition_id.begins_with("pride."): committed.append(context))
			var pair: Array = [guest,hero] if reverse else [hero,guest]
			if reverse: roll.reverse()
			var context := meet(world,pair[0],pair[1],roll[0],roll[1],name!="denied")
			var no_story: bool = name in ["denied","criticism_without_link"]
			check(committed.size()==int(not no_story), "Only eligible admitted Pride outcomes select a story: "+name)
			if not no_story and not committed.is_empty():
				var expected := "pride.%s_%s"%[name,"other" if reverse else "actor"]
				check(committed[0].definition_id==expected and committed[0].source=="story", "Correct hero orientation and story priority")
				var text: String = world.chat_controller.format_context(committed[0])
				check(text.contains("Гордыня"), "A committed event has a technical story message")
			match name:
				"boasting": check(hero.get_opinion(guest.id)==26 and guest.get_opinion(hero.id)==20, "Boasting adds -3 only to the negative guest's -2")
				"arrogance":
					var moodlet: Dictionary = guest.moodlets.get_entry("arrogance")
					check(guest.get_opinion(hero.id)==23 and not moodlet.is_empty() and hero.moodlets.get_entry("arrogance").is_empty(), "Arrogance gives the moodlet only to the guest")
					check(moodlet.get("expires_at_minute")==world.game_time.total_minutes+120 and moodlet.get("modifiers")==[{"channel":"mood.offset","value":-10.0}], "Arrogance matches strength and duration")
				"argument": check(hero.get_opinion(guest.id)==21 and guest.get_opinion(hero.id)==20, "Argument adds -3 to both directions while the hero's base reaction is ordinary")
				_:
					check(pride(world,hero).state.realization==int(name=="criticism"), "Only committed criticism from a positive link increases the counter")
					world.social_events.interaction_committed.emit(context)
					check(pride(world,hero).state.realization==int(name=="criticism"), "The same social receipt cannot increment again")
			world.free()
			await process_frame

func two_heroes() -> void:
	var world := prepare_main()
	setup_pride(world,true)
	var a: RefCounted = world.residents[0]
	var b: RefCounted = world.residents[1]
	var c: RefCounted = world.residents[2]
	check(pride(world,a).instance_id!=pride(world,b).instance_id, "Both actors have distinct active instances")
	var pair: Dictionary = world.story_director.contact_modifiers(a,b)
	var solo: Dictionary = world.story_director.contact_modifiers(a,c)
	var newest: Dictionary = world.story_director.active_stories().back()
	var shift_from_a := -20 if newest.roles.hero.instance == a.get_instance_id() else 35
	var shift_from_b := 35 if shift_from_a == -20 else -20
	check(pair.actor.positive_to_negative==shift_from_a and pair.other.positive_to_negative==shift_from_b and pair.actor.negative_opinion_delta==-2 and pair.other.negative_opinion_delta==-2, "The newer Pride sets both directional shifts while compatible opinion modifiers still apply")
	check(solo.actor.positive_to_negative==-20 and solo.other.positive_to_negative==35 and not solo.actor.has("negative_opinion_delta"), "Each direction gets only the applicable single-hero rules")
	for value in range(-100,101):
		var base := SocialService.reaction_probabilities(value)
		var shifted := SocialService.reaction_probabilities(value,-20)
		var shift := minf(20,minf(80-base[2],base[0]-10))
		check(shifted==[base[0]-shift,base[1],base[2]+shift], "The hero shift respects bounds and preserves neutral probability")
	var commits: Array = []
	world.day_events.event_committed.connect(func(context,_fact):
		if context.definition_id.begins_with("pride."): commits.append(context))
	meet(world,a,b,"POSITIVE","POSITIVE")
	check(commits.size()==1 and commits[0].story.instance_id==pride(world,a).instance_id and pride(world,a).state.realization==1 and pride(world,b).state.realization==0, "If both qualify, the actor's story consumes the contact once")
	meet(world,a,b,"NEGATIVE","POSITIVE")
	check(commits.size()==2 and commits[1].definition_id=="pride.boasting_other" and commits[1].story.instance_id==pride(world,b).instance_id, "When the actor has no matching event the other hero can use the one story slot")
	world.free()
	await process_frame

func ending_and_atomic_state() -> void:
	var world := prepare_main()
	setup_pride(world)
	var hero: RefCounted = world.residents[0]
	var other: RefCounted = world.residents[1]
	var another: RefCounted = world.residents[2]
	var original := pride(world,hero)
	var rule := {"id":"test.counter.failure","trigger":"social.resolved","weight":1,"conditions":[],
		"effects":[{"op":"state.increment","field":"missing","amount":1},{"op":"opinion.pair_delta","delta":-3}]}
	for forgotten in [false,true]:
		var occurrence := "prepare"+str(forgotten)
		var fact := Receipt.new(world,"social.resolved",occurrence,world.game_time.total_minutes,[Receipt.resident(hero,"actor"),Receipt.resident(other,"other")],{})
		var instance: String = "expired" if forgotten else original.instance_id
		if forgotten: rule.effects[0].field = "realization"
		var prepared: Dictionary = world.day_events.handle(fact,1.0,[rule],[],func(_event):return true,{"instance_id":instance})
		check(prepared.status=="prepare_failed" and pride(world,hero).state.realization==0 and hero.get_opinion(other.id)==25, "Invalid field or inactive instance rejects all event effects")
	for step in 3: meet(world,hero,other,"POSITIVE","POSITIVE")
	check(pride(world,hero).state.realization==3, "Three actual criticisms set a pending realization")
	link(world,hero,other,3)
	link(world,hero,another,2)
	hero.set_opinion(other.id,85)
	hero.get_relationship(other.id).opinion_changed.connect(func():link(world,hero,another,1),CONNECT_ONE_SHOT)
	link(world,hero,other,2)
	link(world,hero,other,3)
	link(world,hero,another,0)
	var fall: Dictionary = pride(world,hero).state.fall
	check(fall.id==other.id and fall.instance==other.get_instance_id() and fall.previous_level==3 and fall.new_level==2, "First weakening keeps its real partner and levels even after the link recovers")
	world.player_control.unregister_resident(hero.id)
	var outcome := night(world,16)
	var ended: Array = outcome.finished.filter(func(item):return item.instance_id==original.instance_id)
	check(ended.size()==1 and ["duration","participant_unavailable:hero","fall","realization"].all(func(reason):return reason in ended[0].reasons), "Night retains simultaneous expiration, absence, fall and realization")
	check(world.story_director.prepare_state_increment(original.instance_id,"realization",1).is_empty() and world.story_director.contact_modifiers(hero,other).is_empty(), "Ended instances no longer expose state writes or social modifiers")
	check(outcome.started.all(func(item):return item.source!="continuation"), "An unavailable hero cannot continue into Fall")
	world.free()
	await process_frame
