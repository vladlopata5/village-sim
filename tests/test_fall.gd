extends "res://tests/test_pride.gd"
const Chat = preload("res://scripts/chat_controller.gd")
const Config = preload("res://scripts/balance_config.gd")

class ThoughtFeed extends RefCounted:
	var messages: Array[String] = []
	func add_message(text: String) -> bool:
		messages.append(text)
		return true

func _run() -> void:
	await continuation()
	await social_cases()
	await leisure_results()
	await production_results()
	await thoughts()
	await endings()
	print("Fall story: %d checks, %d failures" % [checks,failures])
	quit(int(failures!=0))

func fall(world: Node, hero: RefCounted) -> Dictionary:
	return story_of(world, hero, "fall")

func score(world: Node, hero: RefCounted) -> int:
	return int(fall(world,hero).get("state",{}).get("responsibility",0))

func start_fall(world: Node) -> Dictionary:
	setup_pride(world)
	link(world,world.residents[0],world.residents[1],0)
	return night(world,2)

func adjust(world: Node, hero: RefCounted, delta: int) -> void:
	var prepared: Dictionary = world.story_director.prepare_state_increment(fall(world,hero).instance_id,"responsibility",delta)
	world.story_director._apply_state_increment(prepared)

func current_events(world: Node) -> Array:
	var results: Array = []
	world.day_events.event_committed.connect(func(context,fact):
		if context.definition_id.begins_with("fall."): results.append({"context":context,"fact":fact}))
	return results

func continuation() -> void:
	for mode in ["available", "busy", "replaced", "realization_only", "both_prides"]:
		var world := prepare_main()
		var hero: RefCounted = world.residents[0]
		var friend: RefCounted = world.residents[1]
		var third: RefCounted = world.residents[2]
		if mode == "busy":
			link(world,friend,third,1)
			# First trigger selection consumes the seeded draw. Find a seed that makes the
			# first ordinary lead the friend, who can then form a real Quarrel with third.
			var probe := RandomNumberGenerator.new()
			for candidate in 100:
				probe.seed = candidate
				probe.randf()
				if probe.randi_range(0,world.residents.size()-2) == 0:
					world.story_director.rng.seed = candidate
					break
		setup_pride(world, mode == "both_prides", mode == "busy")
		var before: Array = world.story_director.stories_for(friend).filter(func(story):
			return story.definition_id == "quarrel" and story.roles.values().any(func(role): return role.id == third.id))
		if mode == "busy": check(not before.is_empty(), "The original friend already has a continuing story with someone else")
		if mode in ["available","realization_only"]:
			var active := pride(world,hero)
			var change: Dictionary = world.story_director.prepare_state_increment(active.instance_id,"realization",3)
			world.story_director._apply_state_increment(change)
		if mode != "realization_only":
			link(world,hero,friend,0)
			if mode == "available": link(world,hero,friend,1)
		if mode == "replaced":
			world.player_control.unregister_resident(friend.id)
			world.player_control.register_resident(Data.new(friend.id,"Друг с тем же ID",25))
		var outcome := night(world,2)
		var started: Array = outcome.started.filter(func(row):return row.definition_id=="fall")
		var expected: bool = mode in ["available","both_prides","busy"]
		var expected_count := 2 if mode == "both_prides" else int(expected)
		check(started.size() == expected_count, "Every distinct available saved cast continues exactly once: " + mode)
		check(world.story_director.active_stories().size()<=5,"Continuation respects the usual five-story limit")
		if expected and not started.is_empty():
			var current := fall(world, hero)
			check(started[0].source=="continuation" and started[0].predecessor=="pride","Fall never starts from ordinary casting")
			check([current.roles.hero.instance,current.roles.friend.instance].has(hero.get_instance_id()) and [current.roles.hero.instance,current.roles.friend.instance].has(friend.get_instance_id()),"The exact saved residents occupy the two roles")
			check(current.state.responsibility==0 and current.state.lost_link_level==1 and current.state.lost_link.new_level==0,"The original loss and zero counter initialize the continuation even after recovery")
		if mode=="busy":
			check(not before.is_empty() and not world.story_director.events_for(friend, before[0].instance_id).is_empty(), "The friend remains in their existing story during the guaranteed continuation")
		world.free()
		await process_frame

func social_cases() -> void:
	for reversed in [false,true]:
		for row in [
			["support","NEGATIVE","POSITIVE",2],
			["rejected","POSITIVE","NEGATIVE",-1],
			["blame","NEGATIVE","NEGATIVE",-2],
			["honesty","POSITIVE","POSITIVE",2],
			["community","POSITIVE","POSITIVE",1,true],
			["condemnation","POSITIVE","NEGATIVE",-1,true],
			["alienation","NEGATIVE","NEGATIVE",-1,true],
			["none","NEUTRAL","POSITIVE",0],
			["denied","POSITIVE","POSITIVE",0],
			["denied_condemnation","POSITIVE","NEGATIVE",0,true],
			["denied_alienation","NEGATIVE","NEGATIVE",0,true],
		]:
			var world := prepare_main()
			start_fall(world)
			var hero: RefCounted = world.residents[0]
			var outside: bool = row.size()>4 and row[4]
			var companion: RefCounted = world.residents[2] if outside else world.residents[1]
			var results := current_events(world)
			var first: RefCounted = companion if reversed else hero
			var second: RefCounted = hero if reversed else companion
			var moodlets_before: Array = [first.moodlets.find(),second.moodlets.find()]
			var result := meet(world,first,second,row[2 if reversed else 1],row[1 if reversed else 2],not row[0].begins_with("denied"))
			check(world.story_director.contact_modifiers(hero,companion).is_empty() and world.story_director.conversation_weight(hero,companion)==1,"Fall adds no social or choice modifiers")
			check(score(world,hero)==row[3],"The signed responsibility matches the two reactions")
			var packet: Dictionary = result.confirmed_result().snapshot().context
			check(first.get_opinion(second.id)==packet.opinion_after_1 and second.get_opinion(first.id)==packet.opinion_after_2,"The story never adds opinion beyond the normal contact")
			check(results.size()==int(row[3]!=0),"Only one matching admitted Fall event can execute")
			if not results.is_empty():
				var event_id := "fall.%s_%s"%[row[0],"other" if reversed else "actor"]
				var offered: Dictionary = world.story_event_catalog.prepare(result.confirmed_result(),world.story_director,world.player_control)
				check(offered.definitions.map(func(definition):return definition.id)==[event_id] and results[0].context.definition_id==event_id,"Only the appropriate friend or outsider definition matches each orientation")
				check([first.moodlets.find(),second.moodlets.find()]==moodlets_before,"A Fall social event adds no moodlets")
				var line: String = world.chat_controller.format_context(results[0].context)
				check(line.contains("Падение"),"Fall event produces a technical story line")
				var labels := {"condemnation":"Осуждение окружающих","alienation":"Нарастающее отчуждение"}
				if labels.has(row[0]): check(line.contains(labels[row[0]]),"The outsider event renders its own technical title")
			world.social_events.interaction_committed.emit(result)
			check(score(world,hero)==row[3] and results.size()==int(row[3]!=0),"Replaying the contact grants no second state effect")
			world.free()
			await process_frame

func leisure_results() -> void:
	var world := prepare_main()
	start_fall(world)
	world.social_events.enabled = false
	var actor: Node = world.resident_runtimes[0]
	var events := current_events(world)
	var receipts: Array = []
	actor.social.leisure_completed.connect(func(fact):receipts.append(fact))
	actor.social.leisure_options_provider = func():return []
	for row in [[70,true,false,1],[30,true,false,0],[50,true,false,0],[80,false,false,0],[80,true,true,0]]:
		check(MoodSetup.set_value(actor.data,row[0]),"The fixture sets a numerical mood")
		var before := receipts.size()
		world.day_events.rng.seed = gate_seed(row[1])
		check(actor.social.try_leisure(4500),"An ordinary immediate leisure operation starts")
		world.game_time.debug_skip_minutes(Config.RELAX_DURATION_MINUTES-1)
		check(receipts.size()==before,"Rest has no receipt before its successful terminal minute")
		if row[2]: actor.intents.abort_current(actor.intents.current_intent)
		world.game_time.debug_skip_minutes(1)
		check(receipts.size()==before+int(not row[2]) and score(world,actor.data)==row[3],"Only actual completion can pass the two inclusive mood thresholds")
	check(events.map(func(row):return row.context.definition_id)==["fall.reconsider","fall.self_pity"],"Both personal events use the actual rest producer and 50% admission")
	world._on_personal_result(receipts[0],actor.social)
	check(events.size()==2 and score(world,actor.data)==0,"The same personal receipt is consumed only once")
	world.free()
	await process_frame

func production_results() -> void:
	var world := prepare_main()
	start_fall(world)
	world.social_events.enabled = false
	var actor: Node = world.resident_runtimes[0]
	var events := current_events(world)
	var receipts: Array = []
	actor.recipe_work.production_completed.connect(func(fact):receipts.append(fact))
	var saw := Building.new(&"fall_saw",Definition.for_type(Type.SAWMILL),Coordinates.to_sim(Vector3(-28,0,14)))
	world.buildings.append(saw)
	world._show_building(saw)
	check(world.player_control.assign_workplace(actor.data.id,saw.id,ProfessionType.SAWYER),"The hero receives an actual sawmill workplace")
	saw.resources.add(Resources.Type.LOG,4)
	for attempt in 4:
		if attempt==3: world.game_time.total_minutes+=1440
		world.day_events.rng.seed=gate_seed(attempt!=0)
		check(actor.recipe_work.request_work(),"A real production operation starts")
		arrive(actor)
		check(actor.recipe_work.is_actively_working(),"The producer physically works inside the building")
		world.game_time.debug_skip_minutes(30)
		check(receipts.size()==attempt+1 and receipts.back().snapshot().context.recipe_id=="sawmill_plank","Only a committed ordinary batch emits a production receipt")
		var expected := 0 if attempt==0 else 2 if attempt==3 else 1
		check(events.size()==expected,"Daily marker is committed only after admission, and resets at the calendar day boundary")
	check(actor.data.moodlets.get_entry("fall_work").is_empty() and saw.resources.get_amount(Resources.Type.PLANK)==4 and score(world,actor.data)==0,"The technical work event leaves production and responsibility unchanged")
	world.free()
	await process_frame

func thoughts() -> void:
	var world := prepare_main()
	start_fall(world)
	var resident: RefCounted = world.residents[0]
	var registry: RefCounted = world.player_control
	check(world.chat_controller.thought_provider==world.story_director.thought_for,"The production chat reads the director's thought topic")
	var subjects := ["Сомнения","Принятие ответственности","Самооправдание"]
	for index in subjects.size():
		if index>0: adjust(world,resident,2 if index==1 else -4)
		var feed := ThoughtFeed.new()
		var control_feed := ThoughtFeed.new()
		var chat := Chat.new()
		var control := Chat.new()
		chat.thought_provider=world.story_director.thought_for
		for channel in [chat,control]:
			channel.thought_min_seconds=15
			channel.thought_max_seconds=15
		chat.setup(feed,registry)
		control.setup(control_feed,registry)
		var candidates: Array = registry.get_residents()
		var probe := RandomNumberGenerator.new()
		for candidate in 100:
			probe.seed=candidate
			if candidates[probe.randi_range(0,candidates.size()-1)]==resident:
				chat.rng.seed=candidate
				control.rng.seed=candidate
				break
		var before := score(world,resident)
		for channel in [chat,control]:
			channel.advance(14.9)
			channel.advance(1.0,true)
		check(feed.messages.is_empty() and control_feed.messages.is_empty(),"The story provides no extra thought and respects the pause")
		for channel in [chat,control]: channel.advance(0.2)
		check(feed.messages.size()==1 and feed.messages[0].contains(subjects[index]) and feed.messages[0].ends_with("responsibility=%d"%before),"The same author gets the technical topic matching the score")
		check(control_feed.messages.size()==1 and control_feed.messages[0].contains(resident.resident_name) and chat.rng.state==control.rng.state and score(world,resident)==before,"Thought schedules and author RNG are identical and gameplay does not change")
	check(world.story_director.thought_for(world.residents[1]).is_empty(),"Only the hero has a story thought")
	world.free()
	await process_frame

func endings() -> void:
	for row in [["responsibility_accepted",5,3],["embitterment",-5,3],["duration",0,12],["participant_unavailable:friend",0,3],["",4,3]]:
		var world := prepare_main()
		start_fall(world)
		var hero: RefCounted = world.residents[0]
		var original := fall(world,hero)
		if row[0].is_empty():
			adjust(world,hero,6)
			adjust(world,hero,-2)
		elif row[1]!=0: adjust(world,hero,row[1])
		if row[0]=="participant_unavailable:friend": world.player_control.unregister_resident(world.residents[1].id)
		var outcome := night(world,row[2])
		var finished: Array = outcome.finished.filter(func(r):return r.instance_id==original.instance_id)
		check(finished.size()==int(not row[0].is_empty()),"Night reads the current signed counter, not a past crossing")
		if not finished.is_empty():
			check(row[0] in finished[0].reasons and finished[0].roles==original.roles and finished[0].state.lost_link==original.state.lost_link and finished[0].state.responsibility==row[1],"Termination keeps both original identities, loss context and final score")
			var continuations: Array = outcome.started.filter(func(item):return item.source=="continuation")
			var expected_followup: String = {"responsibility_accepted":"redemption","embitterment":"embitterment"}.get(row[0],"")
			check(continuations.map(func(item):return item.definition_id)==([] if expected_followup.is_empty() else [expected_followup]),"Fall continues only on acceptance or embitterment")
		world.free()
		await process_frame
