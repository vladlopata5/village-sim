extends "res://tests/test_fall.gd"

func _run() -> void:
	await beginning()
	await asymmetry()
	await redemption_events()
	await link_limits()
	await redemption_endings()
	print("Redemption story: %d checks, %d failures" % [checks,failures])
	quit(int(failures!=0))

func redemption(world: Node, person: RefCounted) -> Dictionary:
	var offer: Dictionary = world.story_director.events_for(person)
	return offer if offer.get("definition_id") == "redemption" else {}

func prepare_fall(world: Node, original_level: int, current_level: int) -> void:
	setup_pride(world)
	var hero: RefCounted = world.residents[0]
	var friend: RefCounted = world.residents[1]
	if original_level > 1: link(world,hero,friend,original_level)
	link(world,hero,friend,original_level-1)
	night(world,2)
	if current_level != original_level-1: link(world,hero,friend,current_level)

func start_redemption(world: Node, original_level: int = 1, current_level: int = 0) -> Dictionary:
	prepare_fall(world,original_level,current_level)
	adjust(world,world.residents[0],5)
	return night(world,3)

func beginning() -> void:
	for mode in ["normal","already_restored","above_restored","friend_replaced","no_acceptance"]:
		var world := prepare_main()
		prepare_fall(world,2,0)
		var hero: RefCounted = world.residents[0]
		var friend: RefCounted = world.residents[1]
		var outsider: RefCounted = world.residents[2]
		var previous := fall(world,hero)
		hero.set_opinion(friend.id,2)
		friend.set_opinion(hero.id,2)
		meet(world,hero,friend,"POSITIVE","POSITIVE")
		meet(world,friend,hero,"POSITIVE","POSITIVE")
		if mode!="no_acceptance": meet(world,outsider,hero,"POSITIVE","POSITIVE")
		check(score(world,hero)==(4 if mode=="no_acceptance" else 5),"Real Fall events drive acceptance without a test-only score override")
		if mode in ["already_restored","above_restored"]: link(world,hero,friend,2 if mode=="already_restored" else 3)
		if mode=="friend_replaced":
			world.player_control.unregister_resident(friend.id)
			world.player_control.register_resident(Data.new(friend.id,"Друг с тем же ID",30))
		var outcome := night(world,3)
		var started: Array = outcome.started.filter(func(item):return item.definition_id=="redemption")
		check(started.size()==int(mode=="normal"),"Only accepted responsibility with the real pair and a lower link starts Redemption: "+mode)
		if not started.is_empty():
			var current := redemption(world,hero)
			check(started[0].source=="continuation" and started[0].predecessor=="fall" and current.roles==previous.roles,"Both original roles are preserved")
			check(current.state.lost_link_level==2 and current.state.initial_link_level==0 and current.state.lost_link==previous.state.lost_link,"It preserves the original loss and snapshots the distinct current level")
			check(world.story_director.active_stories().any(func(story): return story.instance_id==current.instance_id and story.duration_days==10),"The new instance is assigned ten days")
		check(world.story_director.active_stories().size()<=5,"Ordinary director slot limits stay in force")
		world.free()
		await process_frame

func asymmetry() -> void:
	var world := prepare_main()
	start_redemption(world)
	var hero: RefCounted = world.residents[0]
	var friend: RefCounted = world.residents[1]
	var outsider: RefCounted = world.residents[2]
	check(world.story_director.conversation_weight(hero,friend)==3 and world.story_director.conversation_weight(friend,hero)==1,"Only the hero's directed choice is tripled")
	check(world.story_director.conversation_weight(hero,outsider)==1 and world.story_director.conversation_weight(outsider,hero)==1,"All other choices keep their original factors")
	for kind in ["CONVERSATION","RECIPE","MEAL"]:
		var selected_by_hero := 0
		var selected_by_friend := 0
		for i in 100:
			var roll := (i+0.5)/100.0
			selected_by_hero += int(world.social_contacts._pick_participant(hero,[friend,outsider],kind,roll)==friend)
			selected_by_friend += int(world.social_contacts._pick_participant(friend,[hero,outsider],kind,roll)==hero)
		check(selected_by_hero==75 and selected_by_friend==50,"The real operation picker applies the directed weight without adding a roll: "+kind)
	var modifiers: Dictionary = world.story_director.contact_modifiers(hero,friend)
	check(modifiers=={"actor":{"positive_to_negative":-20.0}} and world.story_director.contact_modifiers(friend,hero)=={"other":{"positive_to_negative":-20.0}},"The shared reaction resolver changes only the hero in either contact orientation")
	check(world.story_director.contact_modifiers(hero,outsider).is_empty(),"The hero has no modifiers with unrelated residents")
	for attitude in range(-100,101):
		var ordinary := SocialService.reaction_probabilities(attitude)
		var shifted := SocialService.reaction_probabilities(attitude,modifiers.actor.positive_to_negative)
		var transfer := minf(20,minf(ordinary[0]-10,80-ordinary[2]))
		check(shifted==[ordinary[0]-transfer,ordinary[1],ordinary[2]+transfer],"Transfer preserves neutral and the original caps")
	hero.set_opinion(friend.id,0)
	friend.set_opinion(hero.id,0)
	MoodSetup.set_value(hero,50)
	MoodSetup.set_value(friend,50)
	world.social_events.rng.neutral_participants=[]
	world.social_events.rng.rolls=[60,60]
	world.social_events.rng.cursor=0
	world.day_events.rng.seed=gate_seed(false)
	var contact: RefCounted = world.social_events.resolve(hero,friend,SocialResult.Context.CONVERSATION)
	check(contact.reaction_1==SocialResult.Reaction.POSITIVE and contact.reaction_2==SocialResult.Reaction.NEUTRAL,"The same confirmed roll produces a positive hero reaction and the friend's normal neutral reaction")
	check(hero.get_opinion(friend.id)==1 and friend.get_opinion(hero.id)==0,"Normal reaction deltas remain in effect")
	world.free()
	await process_frame

func redemption_events() -> void:
	for reversed in [false,true]:
		for row in [
			["reconciliation","POSITIVE","POSITIVE",3,3,"Искреннее примирение"],
			["amends","POSITIVE","NEUTRAL",0,2,"Попытка загладить вину"],
			["rejected","POSITIVE","NEGATIVE",0,0,"Отвергнутые извинения"],
			["grudges","NEGATIVE","NEGATIVE",-3,-3,"Возвращение старых обид"],
			["background","NEUTRAL","NEUTRAL",0,0,""],
			["denied","POSITIVE","POSITIVE",0,0,""],
			["outsider","POSITIVE","POSITIVE",0,0,""],
		]:
			var world := prepare_main()
			start_redemption(world)
			var hero: RefCounted = world.residents[0]
			var partner: RefCounted = world.residents[2] if row[0]=="outsider" else world.residents[1]
			hero.set_opinion(partner.id,10)
			partner.set_opinion(hero.id,10)
			var events: Array = []
			world.day_events.event_committed.connect(func(context,_fact):events.append(context))
			var first := partner if reversed else hero
			var second := hero if reversed else partner
			var result := meet(world,first,second,row[2 if reversed else 1],row[1 if reversed else 2],row[0]!="denied")
			var packet: Dictionary = result.confirmed_result().snapshot().context
			var hero_expected: int = (packet.opinion_after_2 if reversed else packet.opinion_after_1)+row[3]
			var friend_expected: int = (packet.opinion_after_1 if reversed else packet.opinion_after_2)+row[4]
			check(hero.get_opinion(partner.id)==hero_expected and partner.get_opinion(hero.id)==friend_expected,"Story opinion is added in the correct direction after base deltas")
			var applied: bool = not row[5].is_empty()
			var story_events := events.filter(func(context):return context.definition_id.begins_with("redemption."))
			check(story_events.size()==int(applied),"At most one event matches the original cast, reactions and 50 percent admission")
			if not story_events.is_empty():
				check(story_events[0].definition_id=="redemption.%s_%s"%[row[0],"other" if reversed else "actor"],"The authored event is correct in both orientations")
				var line: String = world.chat_controller.format_context(story_events[0])
				check(line.contains(row[5]) and line.contains("Искупление"),"The existing chat renders a technical story line")
			elif row[0]=="background":
				check(events.size()==1 and events[0].source=="background","Unspecified reactions fall through to background")
			var moodlet: Dictionary = hero.moodlets.get_entry("rejected_apology")
			if row[0]=="rejected":
				check(moodlet.get("expires_at_minute")==world.game_time.total_minutes+120 and moodlet.get("modifiers")==[{"channel":"mood.offset","value":-10.0}],"Rejected apologies give the hero the prescribed moodlet")
			else:
				check(moodlet.is_empty(),"Other Redemption outcomes carry no rejected-apology moodlet")
			check(partner.moodlets.get_entry("rejected_apology").is_empty(),"The friend never receives the hero's moodlet")
			var count := events.size()
			world.social_events.interaction_committed.emit(result)
			check(events.size()==count and hero.get_opinion(partner.id)==hero_expected and partner.get_opinion(hero.id)==friend_expected and hero.moodlets.get_entry("rejected_apology")==moodlet,"The same confirmed contact cannot repeat the atomic effect")
			world.free()
			await process_frame

func link_limits() -> void:
	for capped in [false,true]:
		var world := prepare_main()
		start_redemption(world)
		var hero: RefCounted = world.residents[0]
		var friend: RefCounted = world.residents[1]
		var links: RefCounted = world.player_control.social_links
		if capped:
			for index in Config.SOCIAL_LINK_POSITIVE_SOFT_LIMITS[0]:
				var person := Data.new("redemption_limit_%d"%index,"Житель",25)
				world.player_control.register_resident(person)
				link(world,hero,person,1)
			check(links.counts_for(hero).positive_1==Config.SOCIAL_LINK_POSITIVE_SOFT_LIMITS[0] and links.counts_for(hero).positive_1<Config.SOCIAL_LINK_POSITIVE_HARD_LIMITS[0],"The hero fills only the soft quota")
		hero.set_opinion(friend.id,16)
		friend.set_opinion(hero.id,16)
		var transitions: Array = []
		links.transition_committed.connect(func(fact):transitions.append(fact))
		var contact := meet(world,hero,friend,"POSITIVE","POSITIVE")
		var base: Dictionary = contact.confirmed_result().snapshot().context
		check(base.opinion_after_1==17 and base.opinion_after_2==17,"Ordinary reactions alone do not meet the natural threshold")
		check(hero.get_opinion(friend.id)==20 and friend.get_opinion(hero.id)==20,"The event still grants the opinion bonus at a filled quota")
		check(links.get_level(hero,friend)==int(not capped) and transitions.size()==int(not capped),"Reconciliation advances only through normal soft-limited relationship rules")
		world.free()
		await process_frame

func redemption_endings() -> void:
	for row in [
		["success",2,2,4,["redemption_completed"]],
		["above_target",2,3,4,["redemption_completed"]],
		["relapse",3,0,4,["relapse"]],
		["bitter_lesson",3,1,13,["duration","bitter_lesson"]],
		["success_at_expiry",3,3,13,["duration","redemption_completed"]],
		["relapse_at_expiry",3,0,13,["duration","relapse","bitter_lesson"]],
		["friend_left",3,1,4,["participant_unavailable:friend"]],
		["hero_left",3,1,4,["participant_unavailable:hero"]],
		["still_restoring",3,2,4,[]],
	]:
		var world := prepare_main()
		# Isolate the arc so a newly cast Quarrel cannot substitute its own pair modifiers.
		var definitions: Array = []
		for id in ["pride","fall","redemption","embitterment"]:
			definitions.append_array(JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/%s.json" % id)))
		check(world.story_director.configure(definitions),"The fixture uses the production arc definitions")
		start_redemption(world,row[1],1)
		var hero: RefCounted = world.residents[0]
		var friend: RefCounted = world.residents[1]
		var original := redemption(world,hero)
		if row[2]!=1: link(world,hero,friend,row[2])
		if row[0]=="friend_left": world.player_control.unregister_resident(friend.id)
		if row[0]=="hero_left": world.player_control.unregister_resident(hero.id)
		var outcome := night(world,row[3])
		var finished: Array = outcome.finished.filter(func(item):return item.instance_id==original.instance_id)
		var expected: Array = row[4]
		check(finished.size()==int(not expected.is_empty()),"The night evaluates the current link and participant availability: "+row[0])
		if not finished.is_empty():
			check(finished[0].reasons==expected and finished[0].state==original.state and finished[0].roles==original.roles,"All applicable reasons and the original context survive, including success on the deadline: "+row[0])
			var continuations: Array = outcome.started.filter(func(item):return item.source=="continuation")
			check(continuations.map(func(item):return item.definition_id)==(["embitterment"] if "relapse" in expected else []),"Only relapse continues into Embitterment")
			var modifiers: Dictionary = world.story_director.contact_modifiers(hero,friend)
			check(modifiers.get("actor",{}).get("positive_to_negative",0)!=-20 and world.story_director.conversation_weight(hero,friend)==1,"Redemption's two modifiers stop on completion")
		world.free()
		await process_frame
