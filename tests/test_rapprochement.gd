extends "res://tests/test_loneliness.gd"

func _run() -> void:
	await ordinary_starts()
	await ordinary_start_capacity()
	await loneliness_followup()
	await pair_modifiers()
	await pair_events()
	await capacity_after_start()
	await pair_endings()
	print("Rapprochement: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func pair_cast(first: RefCounted, second: RefCounted) -> Dictionary:
	return {"first":first, "second":second}

func ordinary_starts() -> void:
	for level in range(-3, 4):
		var world := prepare_main(true, true)
		var director: RefCounted = world.story_director
		var definition: Dictionary = director._definitions.rapprochement
		check(director.configure([definition]), "Isolate the real production definition from other nightly candidates")
		var first: RefCounted = world.residents[0]
		var second: RefCounted = world.residents[1]
		if level != 0: link(world, first, second, level)
		var probe := RandomNumberGenerator.new()
		for seed_value in 100:
			probe.seed = seed_value
			if probe.randi_range(0, world.residents.size() - 1) == 0:
				director.rng.seed = seed_value
				break
		var outcome := night(world)
		check(outcome.started.size() == int(level == 1), "Only acquaintance level +1 participates in ordinary casting")
		if level == 1 and outcome.started.size() == 1:
			var active: Array = director.active_stories()
			var assignment: Dictionary = active[0].roles
			check(outcome.started[0].source == "new" and active[0].duration_days == 15 and active[0].state.is_empty(), "The ordinary start lasts fifteen days and needs no story counter")
			var occupants: Array = [assignment.first.instance, assignment.second.instance]
			check(first.get_instance_id() in occupants and second.get_instance_id() in occupants, "Only the established acquaintances can play the two roles")
			check(not director._can_assign(definition, world.residents, pair_cast(second, first), world.player_control), "Reversing the cast cannot admit a mirror story")
			var third: RefCounted = world.residents[2]
			link(world, first, third, 1)
			check(director._can_assign(definition, world.residents, pair_cast(first, third), world.player_control), "Another acquaintance is a different cast")
		world.free()
		await process_frame

func fill_friend_slots(world: Node, owner: RefCounted) -> RefCounted:
	var first_friend: RefCounted
	for index in Config.SOCIAL_LINK_POSITIVE_LIMITS[1]:
		var peer := Data.new("%s_friend_%d" % [owner.id, index], "Приятель", 25)
		world.player_control.register_resident(peer)
		link(world, owner, peer, 3 if index == 0 else 2)
		if index == 0: first_friend = peer
	return first_friend

func ordinary_start_capacity() -> void:
	for blocked_side in [0, 1, 2]:
		var world := prepare_main(true, true)
		var director: RefCounted = world.story_director
		var definition: Dictionary = director._definitions.rapprochement
		check(director.configure([definition]), "Use only the production Rapprochement definition")
		var first: RefCounted = world.residents[0]
		var second: RefCounted = world.residents[1]
		link(world, first, second, 1)
		var owner := second if blocked_side == 1 else first
		var friend := fill_friend_slots(world, owner)
		if blocked_side == 2: link(world, owner, friend, 0)
		var probe := RandomNumberGenerator.new()
		for seed_value in 100:
			probe.seed = seed_value
			if probe.randi_range(0, world.player_control.get_residents().size() - 1) == 0:
				director.rng.seed = seed_value
				break
		var result := night(world)
		check(result.started.size() == int(blocked_side == 2), "Ordinary casting requires an open friend slot on each side")
		if blocked_side != 2:
			check(not director._start(definition, pair_cast(first, second), world.player_control, 1, {"started":[]}, "new"), "The final start rechecks either participant's capacity")
		world.free()
		await process_frame

func loneliness_followup() -> void:
	for scenario in ["success", "friend_at_level_two", "friend_departed", "duplicate", "deadline_success", "timeout", "hero_full", "friend_full"]:
		var world := prepare_main(true, true)
		var director: RefCounted = world.story_director
		var loneliness: Dictionary = director._definitions.loneliness.duplicate(true)
		var next: Dictionary = director._definitions.rapprochement.duplicate(true)
		loneliness.weight = 0
		next.weight = 0
		check(director.configure([loneliness, next]), "The actual continuation is isolated from independent night casting")
		var hero := cast_loneliness(world)
		var friend: RefCounted = world.residents[1]
		if scenario != "timeout": link(world, hero, friend, 2 if scenario == "friend_at_level_two" else 1)
		if scenario == "friend_departed":
			world.player_control.unregister_resident(friend.id)
			world.player_control.register_resident(Data.new(friend.id, "Замена", 30))
		elif scenario in ["success", "friend_at_level_two", "duplicate"]:
			# A second eligible acquaintance cannot replace the first recorded friend.
			link(world, hero, world.residents[2], 1)
			if scenario == "duplicate":
				check(director._start(next, pair_cast(friend, hero), world.player_control, 1, {"started":[]}, "new"), "The reversed pair already has a valid story")
		elif scenario in ["hero_full", "friend_full"]:
			fill_friend_slots(world, hero if scenario == "hero_full" else friend)
		var outcome := night(world, 16 if scenario in ["deadline_success", "timeout"] else 2)
		var expected: bool = scenario in ["success", "deadline_success"]
		check(outcome.started.size() == int(expected), "Continuation availability: " + scenario)
		if expected and not outcome.started.is_empty():
			var offer := story_of(world, hero, "rapprochement")
			check(outcome.started[0].source == "continuation" and outcome.started[0].predecessor == "loneliness", "Success always takes the continuation without a probability gate")
			check(offer.roles.first.instance == hero.get_instance_id() and offer.roles.second.instance == friend.get_instance_id(), "The original hero and first new friend fill the matching roles")
		if scenario in ["hero_full", "friend_full"]:
			check(outcome.finished.size() == 1 and outcome.finished[0].reasons == ["positive_link_formed"] and outcome.finished[0].state.new_friend.id == friend.id, "A full quota blocks only the sequel and preserves the successful original outcome")
		world.free()
		await process_frame

func cast_acquaintances(world: Node) -> void:
	var first: RefCounted = world.residents[0]
	var second: RefCounted = world.residents[1]
	link(world, first, second, 1)
	var director: RefCounted = world.story_director
	check(director._start(director._definitions.rapprochement, pair_cast(first, second), world.player_control, 1, {"started":[]}, "new"), "Isolate the production pair")
	world.game_time.total_minutes = 1860

func pair_modifiers() -> void:
	var world := prepare_main(true, true)
	cast_acquaintances(world)
	var director: RefCounted = world.story_director
	var first: RefCounted = world.residents[0]
	var second: RefCounted = world.residents[1]
	var outsider: RefCounted = world.residents[2]
	for pair in [[first, second], [second, first]]:
		var mods: Dictionary = director.contact_modifiers(pair[0], pair[1])
		check(mods.actor == {"positive_to_negative":-20.0} and mods.other == mods.actor, "Both directions change only the probability")
		check(director.conversation_weight(pair[0], pair[1]) == 3, "Both residents triple the other's conversation weight")
		check(director.contact_modifiers(pair[0], outsider).is_empty() and director.conversation_weight(pair[0], outsider) == 1, "No changes apply outside the pair")
	for attitude in range(-100, 101):
		var ordinary := SocialService.reaction_probabilities(attitude)
		var changed := SocialService.reaction_probabilities(attitude, -20.0)
		var moved := minf(20, minf(ordinary[0] - 10, 80 - ordinary[2]))
		check(changed == [ordinary[0] - moved, ordinary[1], ordinary[2] + moved], "The transfer is clamped with neutral probability intact")
	check(director._start(director._definitions.quarrel, pair_cast(first, second), world.player_control, 1, {"started":[]}, "new"), "A newer Quarrel shares both residents")
	var overlap: Dictionary = director.contact_modifiers(first, second)
	check(overlap.actor.positive_to_negative == 35 and overlap.actor.negative_opinion_delta == -2 and director.conversation_weight(first, second) == 3, "The newest overlapping shift wins and leaves the independent weight in place")
	world.free()
	await process_frame

func pair_events() -> void:
	var world := prepare_main(true, true)
	cast_acquaintances(world)
	var first: RefCounted = world.residents[0]
	var second: RefCounted = world.residents[1]
	var commits: Array = []
	world.day_events.event_committed.connect(func(context, _fact):
		if context.definition_id.begins_with("rapprochement."): commits.append(context))
	var reactions := ["POSITIVE","NEUTRAL","NEGATIVE"]
	var cases := {
		"POSITIVE/POSITIVE":["pleasant",3,3,"Приятное общение"],
		"NEGATIVE/POSITIVE":["kindness_actor",3,0,"Неожиданная доброта"],
		"POSITIVE/NEGATIVE":["kindness_other",0,3,"Неожиданная доброта"],
		"NEGATIVE/NEGATIVE":["blame",-3,-3,"Взаимные обвинения"],
	}
	for pair in [[first,second],[second,first]]:
		for left in reactions:
			for right in reactions:
				pair[0].set_opinion(pair[1].id,25)
				pair[1].set_opinion(pair[0].id,25)
				var history: int = commits.size()
				var expected: Array = cases.get(left + "/" + right, ["",0,0,""])
				var contact := meet(world, pair[0], pair[1], left, right)
				var facts: Dictionary = contact.confirmed_result().snapshot().context
				check(commits.size() == history + int(expected[0] != ""), "Every reaction combination admits at most one matching event")
				check(pair[0].get_opinion(pair[1].id) == facts.opinion_after_1 + expected[1] and pair[1].get_opinion(pair[0].id) == facts.opinion_after_2 + expected[2], "The extra opinion applies to exactly the intended sides")
				if commits.size() > history:
					check(commits.back().definition_id == "rapprochement." + expected[0] and world.chat_controller.format_context(commits.back()).contains(expected[3]), "The technical title and event are correct")
				world.social_events.interaction_committed.emit(contact)
				check(commits.size() == history + int(expected[0] != "") and pair[0].get_opinion(pair[1].id) == facts.opinion_after_1 + expected[1] and pair[1].get_opinion(pair[0].id) == facts.opinion_after_2 + expected[2], "The same receipt cannot execute twice")
	var history := commits.size()
	meet(world, first, world.residents[2], "POSITIVE", "POSITIVE")
	meet(world, first, second, "POSITIVE", "POSITIVE", false)
	check(commits.size() == history, "An outsider or failed admission cannot execute these events")
	check(first.moodlets.size() == 0 and second.moodlets.size() == 0, "The events create no moodlets")
	first.set_opinion(second.id,41)
	second.set_opinion(first.id,41)
	meet(world, first, second, "POSITIVE", "POSITIVE")
	check(world.player_control.social_links.get_level(first,second) == 2, "The atomic opinion effect can produce a natural transition")
	world.free()
	await process_frame

func capacity_after_start() -> void:
	var world := prepare_main(true, true)
	var director: RefCounted = world.story_director
	check(director.configure([director._definitions.rapprochement]), "Isolate the running pair")
	cast_acquaintances(world)
	var first: RefCounted = world.residents[0]
	var second: RefCounted = world.residents[1]
	var friend := fill_friend_slots(world, first)
	var links: RefCounted = world.player_control.social_links
	first.set_opinion(second.id,41)
	second.set_opinion(first.id,41)
	meet(world, first, second, "POSITIVE", "POSITIVE")
	check(links.get_level(first,second) == 1 and first.get_opinion(second.id) == 45 and second.get_opinion(first.id) == 45, "An event still applies opinion while the full quota prevents a promotion")
	var result := night(world, 2)
	check(result.finished.is_empty() and director.conversation_weight(first, second) == 3 and not story_of(world, first, "rapprochement").is_empty(), "Filling a quota after start neither ends the story nor removes its modifier")
	link(world, first, friend, 1)
	meet(world, first, second, "POSITIVE", "POSITIVE")
	check(links.get_level(first,second) == 2, "The pair can become friends after a slot frees up")
	result = night(world, 3)
	check(result.finished.size() == 1 and result.finished[0].reasons == ["new_friendship"], "The same story ends through its original friendship outcome")
	world.free()
	await process_frame

func pair_endings() -> void:
	for row in [
		[2,2,false,["new_friendship"]], [3,16,false,["duration","new_friendship"]],
		[0,2,false,["disappointment"]], [-1,16,false,["duration","disappointment"]],
		[1,16,false,["duration","stayed_acquaintances"]],
		[1,15,false,[]], [1,16,true,["duration","participant_unavailable:second"]],
	]:
		var world := prepare_main(true, true)
		var director: RefCounted = world.story_director
		var definition: Dictionary = director._definitions.rapprochement.duplicate(true)
		definition.weight = 0
		check(director.configure([definition]), "Isolate the original pair's ending")
		cast_acquaintances(world)
		var first: RefCounted = world.residents[0]
		var second: RefCounted = world.residents[1]
		if row[0] != 1: link(world, first, second, row[0])
		if row[2]:
			world.player_control.unregister_resident(second.id)
			world.player_control.register_resident(Data.new(second.id, "Замена", 30))
		var outcome := night(world, row[1])
		if row[3].is_empty():
			check(outcome.finished.is_empty() and director.conversation_weight(first,second) == 3, "At fourteen elapsed days the story still applies")
		else:
			check(outcome.finished.size() == 1 and outcome.finished[0].reasons == row[3], "Every applicable nightly outcome is recorded")
			check(outcome.started.is_empty() and director.contact_modifiers(first,second).is_empty() and director.conversation_weight(first,second) == 1, "The story ends without a sequel and drops both modifiers")
		world.free()
		await process_frame
