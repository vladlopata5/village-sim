extends "res://tests/test_embitterment.gd"

func _run() -> void:
	probability_boundaries()
	await casts()
	await feud_events()
	await continuations()
	await obsession_events()
	await obsession_endings()
	await parallel_opponents()
	await truce_events()
	await truce_endings()
	print("Understanding arc: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func probability_boundaries() -> void:
	for shift in [-35, -15, 15, 25]:
		for attitude in [-100, -45, -20, 0, 20, 45, 100]:
			var original := SocialService.reaction_probabilities(attitude)
			var adjusted := SocialService.reaction_probabilities(attitude, shift)
			check(adjusted[0] >= 10 and adjusted[0] <= 80 and adjusted[2] >= 10 and adjusted[2] <= 80
				and adjusted[1] == original[1] and is_equal_approx(adjusted[0]+adjusted[1]+adjusted[2],100),
				"Every authored transfer keeps the neutral probability and the existing boundaries")

func setup_arc(weight: int = 0) -> Node:
	var world := prepare_main(true, true)
	var definitions: Array = JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/understanding.json"))
	definitions[0].weight = weight
	check(world.story_director.configure(definitions), "Main3D loads the three production definitions")
	world.story_director.rng.seed = 1
	return world

func cast_story(world: Node, id: String, level: int) -> String:
	var first: RefCounted = world.residents[0]
	var second: RefCounted = world.residents[1]
	link(world, first, second, level)
	var cast := {"hero":first,"opponent":second} if id == "obsession" else {"first":first,"second":second}
	var director: RefCounted = world.story_director
	var source := {"feud":"new","obsession":"continuation","truce":"continuation"}
	check(director._start(director._definitions[id],cast,world.player_control,1,{"started":[]},source[id]), "Set up the authored story")
	world.game_time.total_minutes = 1860
	return story_of(world, first, id).instance_id

func set_counter(world: Node, instance: String, field: String, delta: int) -> void:
	var director: RefCounted = world.story_director
	var prepared: Dictionary = director.prepare_state_increment(instance,field,delta)
	check(not prepared.is_empty(), "The ordinary state operation prepares the change")
	director._apply_state_increment(prepared)

func casts() -> void:
	for level in [-3,-2,-1,0,1]:
		var world := setup_arc(1)
		var first: RefCounted = world.residents[0]
		var second: RefCounted = world.residents[1]
		if level != 0: link(world,first,second,level)
		var result := night(world)
		check(result.started.size() == int(level in [-1,-2]) and result.started.all(func(item): return item.definition_id == "feud" and item.source == "new"), "Only levels -2 and -1 can start Feud in the ordinary pass")
		world.free()
		await process_frame

func feud_events() -> void:
	var world := setup_arc()
	var instance := cast_story(world,"feud",-1)
	var first: RefCounted = world.residents[0]
	var second: RefCounted = world.residents[1]
	var outsider: RefCounted = world.residents[2]
	var mods: Dictionary = world.story_director.contact_modifiers(first,second)
	check(mods == {"actor":{"positive_to_negative":-15.0},"other":{"positive_to_negative":-15.0}} and world.story_director.contact_modifiers(first,outsider).is_empty(), "Feud buffs the two directions of its own pair")
	var tally := 0
	for row in [["NEGATIVE","POSITIVE",1],["POSITIVE","NEGATIVE",1],["POSITIVE","POSITIVE",2],["NEGATIVE","NEGATIVE",-1],["NEUTRAL","POSITIVE",0]]:
		first.set_opinion(second.id,-26)
		second.set_opinion(first.id,-27)
		var fact := meet(world,first,second,row[0],row[1])
		tally += row[2]
		check(story_of(world,first,"feud").state.reconsideration == tally, "Feud applies the shared event with the authored increment")
		world.social_events.interaction_committed.emit(fact)
		check(story_of(world,first,"feud").state.reconsideration == tally, "The same receipt cannot increment the counter twice")
	meet(world,first,outsider,"POSITIVE","POSITIVE")
	meet(world,first,second,"POSITIVE","POSITIVE",false)
	check(story_of(world,first,"feud").instance_id == instance and world.story_director.thought_for(second).value == tally, "An outsider and a rejected event leave the technical thought counter intact")
	world.free()
	await process_frame

func continuations() -> void:
	for scenario in ["truce","obsession","tie_a","tie_b","neutral","expired","departed"]:
		var world := setup_arc()
		var instance := cast_story(world,"feud",-2)
		var first: RefCounted = world.residents[0]
		var second: RefCounted = world.residents[1]
		var director: RefCounted = world.story_director
		first.set_opinion(second.id,-52)
		second.set_opinion(first.id,-62 if scenario not in ["tie_a","tie_b"] else -52)
		if scenario in ["tie_a","tie_b"]:
			var probe := RandomNumberGenerator.new()
			for seed_value in 100:
				probe.seed = seed_value
				if probe.randi_range(0,1) == int(scenario == "tie_b"):
					director.rng.seed = seed_value
					break
		var to_obsession: bool = scenario in ["obsession","tie_a","tie_b"]
		set_counter(world,instance,"reconsideration",-5 if to_obsession else 3)
		if scenario == "neutral": link(world,first,second,0)
		if scenario == "departed": world.player_control.unregister_resident(second.id)
		var result := night(world,16 if scenario == "expired" else 2)
		check(result.finished.size() == 1 and result.finished[0].instance_id == instance, "The original Feud terminates")
		if scenario == "truce" or to_obsession:
			var target := "obsession" if to_obsession else "truce"
			check(result.started.size() == 1 and result.started[0].definition_id == target and result.started[0].source == "continuation", "The eligible threshold starts its guaranteed continuation")
			var hero := first if scenario == "tie_a" else second
			var story := story_of(world,hero,target)
			if to_obsession:
				check(not story.is_empty() and story.roles.opponent.id == (second.id if hero == first else first.id), "Lower directed opinion selects the hero and exactly one RNG draw breaks a tie")
			else:
				check(not story.is_empty() and story.state.initial_link_level == -2, "Truce retains the original pair and starting link")
		else:
			check(result.started.is_empty(), "Natural reconciliation, expiry and departure suppress continuation")
		world.free()
		await process_frame

func obsession_events() -> void:
	var world := setup_arc()
	cast_story(world,"obsession",-1)
	var first: RefCounted = world.residents[0]
	var enemy: RefCounted = world.residents[1]
	var outsider: RefCounted = world.residents[2]
	var director: RefCounted = world.story_director
	var pair: Dictionary = director.contact_modifiers(first,enemy)
	check(pair.actor.positive_to_negative == 25 and pair.other.positive_to_negative == 0 and director.contact_modifiers(enemy,first).other.positive_to_negative == 25, "Only the hero is biased in either opponent orientation")
	check(director.contact_modifiers(first,outsider).actor.positive_to_negative == 15 and director.conversation_weight(first,enemy) == 3 and director.conversation_weight(enemy,first) == 1 and director.conversation_weight(first,outsider) == 1, "Opponent weight and both shifts are scoped")
	var score := 5
	for row in [["NEGATIVE","POSITIVE",-2],["POSITIVE","POSITIVE",-1],["NEGATIVE","NEGATIVE",1],["NEUTRAL","POSITIVE",0]]:
		meet(world,outsider,first,row[1],row[0])
		score += row[2]
		check(story_of(world,first,"obsession").state.resentment == score, "Obsession reuses the same reaction constants and counter effects as Embitterment")
	meet(world,first,enemy,"POSITIVE","POSITIVE")
	score -= 1
	check(story_of(world,first,"obsession").state.resentment == score, "The original opponent can trigger the same events")
	var actor: Node = world.resident_runtimes[0]
	world.social_events.enabled = false
	actor.social.leisure_options_provider = func(): return []
	for row in [[70,-1],[30,1]]:
		check(MoodSetup.set_value(first,row[0]), "Set the mood for the actual rest operation")
		world.day_events.rng.seed = gate_seed(true)
		check(actor.social.try_leisure(4500), "Start the ordinary rest operation")
		world.game_time.debug_skip_minutes(Config.RELAX_DURATION_MINUTES)
		score += row[1]
		check(story_of(world,first,"obsession").state.resentment == score, "Confirmed rest uses the original inclusive mood thresholds")
	check(director.thought_for(first).value == score, "Technical thought shows current resentment")
	world.free()
	await process_frame

func obsession_endings() -> void:
	for scenario in ["cleared","tragedy","friend_loss","enemy_excluded","neutral","expired","hero_left","opponent_left"]:
		var world := setup_arc()
		var instance := cast_story(world,"obsession",-1)
		var first: RefCounted = world.residents[0]
		var enemy: RefCounted = world.residents[1]
		var outsider: RefCounted = world.residents[2]
		if scenario == "tragedy": link(world,first,outsider,-2)
		if scenario == "friend_loss":
			link(world,first,outsider,2)
			link(world,first,outsider,1)
		if scenario == "enemy_excluded": link(world,first,enemy,-3)
		if scenario == "neutral": link(world,first,enemy,0)
		if scenario == "hero_left": world.player_control.unregister_resident(first.id)
		if scenario == "opponent_left": world.player_control.unregister_resident(enemy.id)
		set_counter(world,instance,"resentment",-5)
		var result := night(world,16 if scenario == "expired" else 2)
		check(result.finished.size() == 1 and ("tragedy" in result.finished[0].reasons) == (scenario in ["tragedy","friend_loss"]), "Tragedy uses confirmed transitions with other residents only")
		var should_continue: bool = scenario in ["cleared","enemy_excluded"]
		check(result.started.size() == int(should_continue) and result.started.all(func(item): return item.definition_id == "truce"), "Acceptance continues only with the still-negative original pair when no terminal outcome takes priority")
		if scenario == "enemy_excluded": check(story_of(world,first,"truce").state.initial_link_level == -3, "Truce also accepts the most hostile starting level")
		world.free()
		await process_frame

func parallel_opponents() -> void:
	var world := setup_arc()
	var hero: RefCounted = world.residents[0]
	var first: RefCounted = world.residents[1]
	var second: RefCounted = world.residents[2]
	link(world,hero,second,-1)
	var older := cast_story(world,"obsession",-1)
	var director: RefCounted = world.story_director
	var definition: Dictionary = director._definitions.obsession
	var cast := {"hero":hero,"opponent":second}
	check(director._start(definition,cast,world.player_control,1,{"started":[]},"continuation","feud"), "Distinct opponents can give one hero parallel instances")
	check(not director._start(definition,cast,world.player_control,1,{"started":[]},"continuation","feud"), "The same directed cast still cannot be duplicated")
	check(director.contact_modifiers(hero,first).actor.positive_to_negative == 15 and director.contact_modifiers(hero,second).actor.positive_to_negative == 25, "The newer story wins only the overlapping probability field")
	check(director.conversation_weight(hero,first) == 3 and director.conversation_weight(hero,second) == 3, "The non-overlapping conversation weights both remain available")
	set_counter(world,older,"resentment",-5)
	var result := night(world,2)
	check(result.finished.size() == 1 and result.started.size() == 1 and story_of(world,hero,"obsession").roles.opponent.id == second.id, "Finishing one instance does not terminate the parallel story")
	world.free()
	await process_frame

func truce_events() -> void:
	var world := setup_arc()
	cast_story(world,"truce",-2)
	var first: RefCounted = world.residents[0]
	var second: RefCounted = world.residents[1]
	var director: RefCounted = world.story_director
	check(director.contact_modifiers(first,second).actor.positive_to_negative == -35 and director.contact_modifiers(first,second).other.positive_to_negative == -35 and director.conversation_weight(first,second) == 3 and director.conversation_weight(second,first) == 3, "Truce's symmetric modifiers apply only to its pair")
	for row in [["POSITIVE","POSITIVE",8,8],["NEGATIVE","POSITIVE",5,0],["POSITIVE","NEGATIVE",0,5],["NEGATIVE","NEGATIVE",-3,-3]]:
		first.set_opinion(second.id,-53)
		second.set_opinion(first.id,-53)
		var fact := meet(world,first,second,row[0],row[1])
		var data: Dictionary = fact.confirmed_result().snapshot().context
		check(first.get_opinion(second.id) == data.opinion_after_1 + row[2] and second.get_opinion(first.id) == data.opinion_after_2 + row[3], "Truce adds exactly the authored directed effects")
		world.social_events.interaction_committed.emit(fact)
		check(first.get_opinion(second.id) == data.opinion_after_1 + row[2] and second.get_opinion(first.id) == data.opinion_after_2 + row[3], "Published effects cannot be replayed")
	check(director.thought_for(second).value == -2, "The technical thought shows the current pair level")
	world.free()
	await process_frame

func truce_endings() -> void:
	for row in [[0,2,"reconciled"],[-3,2,"truce_relapse"],[-2,16,"cold_peace"],[-1,16,"cold_peace"],[-2,2,"participant_unavailable:second"]]:
		var world := setup_arc()
		cast_story(world,"truce",-2)
		var first: RefCounted = world.residents[0]
		var second: RefCounted = world.residents[1]
		if row[0] != -2: link(world,first,second,row[0])
		if row[2] == "participant_unavailable:second": world.player_control.unregister_resident(second.id)
		var result := night(world,row[1])
		check(result.finished.size() == 1 and row[2] in result.finished[0].reasons and result.started.is_empty(), "Truce reads the actual ending level and has no sequel")
		check(world.story_director.conversation_weight(first,second) == 1 and world.story_director.contact_modifiers(first,second).is_empty(), "Ending removes all temporary modifiers")
		world.free()
		await process_frame
