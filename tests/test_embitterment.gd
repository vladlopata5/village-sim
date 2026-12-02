extends "res://tests/test_redemption.gd"

func _run() -> void:
	await starts()
	await solo_modifiers()
	await social_events()
	await personal_events()
	await story_thoughts()
	await tragic_transitions()
	await delayed_old_receipt()
	await endings_and_cleanup()
	print("Embitterment story: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func embitterment(world: Node, hero: RefCounted) -> Dictionary:
	var offer: Dictionary = world.story_director.events_for(hero)
	return offer if offer.get("definition_id") == "embitterment" else {}

func resentment(world: Node, hero: RefCounted) -> int:
	return int(embitterment(world, hero).state.resentment)

func set_resentment(world: Node, hero: RefCounted, value: int) -> void:
	var change: Dictionary = world.story_director.prepare_state_increment(embitterment(world, hero).instance_id, "resentment", value - resentment(world, hero))
	if not change.is_empty(): world.story_director._apply_state_increment(change)

func begin_embitterment(world: Node) -> void:
	start_fall(world)
	adjust(world, world.residents[0], -5)
	night(world, 3)

func starts() -> void:
	for mode in ["fall", "relapse", "friend_left", "hero_replaced", "ordinary_night"]:
		var world := prepare_main()
		var hero: RefCounted = world.residents[0]
		var friend: RefCounted = world.residents[1]
		var previous: Dictionary = {}
		var ending_night := 3
		if mode == "relapse":
			start_redemption(world, 3, 1)
			previous = redemption(world, hero)
			link(world, hero, friend, 0)
			ending_night = 4
		elif mode != "ordinary_night":
			start_fall(world)
			previous = fall(world, hero)
			# Three admitted accusations against the original pair are enough to end Fall.
			for count in 3: meet(world, hero, friend, "NEGATIVE", "NEGATIVE")
			check(score(world, hero) == -6, "Real contacts reach the embitterment threshold")
		if mode == "friend_left": world.player_control.unregister_resident(friend.id)
		if mode == "hero_replaced":
			world.player_control.unregister_resident(hero.id)
			world.player_control.register_resident(Data.new(hero.id, "Замена", 30))
		var outcome := night(world, ending_night)
		var started: Array = outcome.started.filter(func(item): return item.definition_id == "embitterment")
		var expected: bool = mode in ["fall", "relapse", "friend_left"]
		check(started.size() == int(expected), "Only an available original hero gets a continuation: " + mode)
		if expected and not started.is_empty():
			var offer := embitterment(world, hero)
			var stories: Array = world.story_director.active_stories()
			check(offer.roles.keys() == ["hero"] and offer.roles.hero == previous.roles.hero, "Only the previous hero is reserved")
			check(offer.state.lost_link == previous.state.lost_link and offer.state.lost_link.instance == friend.get_instance_id(), "The original friend is still recorded by identity")
			check(offer.state.resentment == 5 and not offer.state.tragedy, "Each new story has five resentment and no inherited tragedy")
			check(started[0].source == "continuation" and started[0].predecessor == previous.definition_id, "The outcome names the actual arc predecessor")
			check(stories.any(func(story): return story.instance_id == offer.instance_id and story.duration_days == 15) and stories.size() <= 5, "The continuation has its own slot and fifteen days")
		world.free()
		await process_frame

func solo_modifiers() -> void:
	var world := prepare_main()
	begin_embitterment(world)
	var hero: RefCounted = world.residents[0]
	var friend: RefCounted = world.residents[1]
	var outsider: RefCounted = world.residents[2]
	for guest in [friend, outsider]:
		var mods: Dictionary = world.story_director.contact_modifiers(hero, guest)
		var reversed: Dictionary = world.story_director.contact_modifiers(guest, hero)
		check(mods.actor == {"positive_to_negative":25.0,"negative_opinion_delta":-2} and mods.other == {"positive_to_negative":0.0}, "The hero gets the negative shift and fixed loss with any partner")
		check(reversed.other == mods.actor and reversed.actor == mods.other, "Only the hero is modified in either orientation")
		check(world.story_director.conversation_weight(hero, guest) == 1 and world.story_director.conversation_weight(guest, hero) == 1, "The story leaves choice weights alone")
	check(world.story_director.contact_modifiers(friend, outsider).is_empty(), "Unrelated contacts are unaffected")
	for attitude in range(-100, 101):
		var ordinary := SocialService.reaction_probabilities(attitude)
		var shifted := SocialService.reaction_probabilities(attitude, 25)
		var moved := minf(25, minf(80 - ordinary[0], ordinary[2] - 10))
		check(shifted == [ordinary[0] + moved, ordinary[1], ordinary[2] - moved], "The shift preserves bounds and neutral probability")
	hero.set_opinion(outsider.id, 0)
	outsider.set_opinion(hero.id, 0)
	MoodSetup.set_value(hero, 50)
	MoodSetup.set_value(outsider, 50)
	world.day_events.rng.seed = gate_seed(false)
	world.social_events.rng.neutral_participants = []
	world.social_events.rng.rolls = [50, 50]
	world.social_events.rng.cursor = 0
	var contact: RefCounted = world.social_events.resolve(outsider, hero, SocialResult.Context.WORK)
	check(contact.reaction_1 == SocialResult.Reaction.NEUTRAL and contact.reaction_2 == SocialResult.Reaction.NEGATIVE, "An identical roll confirms the asymmetry in the actual resolver")
	check(hero.get_opinion(outsider.id) == -2 and outsider.get_opinion(hero.id) == 0, "Only the negative hero loses two opinion")
	world.free()
	await process_frame

func story_commits(world: Node) -> Array:
	var commits: Array = []
	world.day_events.event_committed.connect(func(context, _fact):
		if context.definition_id.begins_with("embitterment."): commits.append(context))
	return commits

func social_events() -> void:
	var world := prepare_main()
	begin_embitterment(world)
	var hero: RefCounted = world.residents[0]
	var commits := story_commits(world)
	var cases := {
		"NEGATIVE/POSITIVE":["kindness", -2, "Неожиданная доброта"],
		"POSITIVE/POSITIVE":["pleasant", -1, "Приятное общение"],
		"NEGATIVE/NEGATIVE":["blame", 1, "Взаимные обвинения"]}
	for reversed in [false, true]:
		var guest: RefCounted = world.residents[2 if reversed else 1]
		MoodSetup.set_value(hero, 50)
		MoodSetup.set_value(guest, 50)
		for first in ["POSITIVE","NEUTRAL","NEGATIVE"]:
			for second in ["POSITIVE","NEUTRAL","NEGATIVE"]:
				var effect: Array = cases.get(first + "/" + second, ["",0,""])
				var before := commits.size()
				var initial := resentment(world, hero)
				var people: Array = [guest, hero] if reversed else [hero, guest]
				hero.set_opinion(guest.id, 0)
				guest.set_opinion(hero.id, 0)
				var moodlets: Array = [hero.moodlets.find(), guest.moodlets.find()]
				var contact := meet(world, people[0], people[1], second if reversed else first, first if reversed else second)
				check(resentment(world, hero) == initial + effect[1] and commits.size() == before + int(effect[1] != 0), "Only admitted matching reactions change resentment")
				if effect[1] != 0:
					var expected := "embitterment.%s_%s" % [effect[0], "other" if reversed else "actor"]
					check(commits.back().definition_id == expected and world.chat_controller.format_context(commits.back()).contains(effect[2]), "The right orientation produces a technical message")
					var payload: Dictionary = contact.confirmed_result().snapshot().context
					check(people[0].get_opinion(people[1].id) == payload.opinion_after_1 and people[1].get_opinion(people[0].id) == payload.opinion_after_2, "The event adds no opinion effects")
					check([hero.moodlets.find(), guest.moodlets.find()] == moodlets, "The event adds no moodlets")
				world.social_events.interaction_committed.emit(contact)
				check(resentment(world, hero) == initial + effect[1], "Replaying a confirmed contact cannot affect resentment again")
	var count := commits.size()
	var score_before := resentment(world, hero)
	meet(world, hero, world.residents[1], "POSITIVE", "POSITIVE", false)
	check(commits.size() == count and resentment(world, hero) == score_before, "Denied social events leave the score unchanged")
	var background: Array = []
	world.day_events.event_committed.connect(func(context, _fact): background.append(context))
	meet(world, hero, world.residents[1], "NEUTRAL", "NEUTRAL")
	check(background.size() == 1 and background[0].source == "background", "A non-story combination can still use the background")
	world.free()
	await process_frame

func personal_events() -> void:
	var world := prepare_main()
	begin_embitterment(world)
	world.social_events.enabled = false
	var actor: Node = world.resident_runtimes[0]
	var commits := story_commits(world)
	var receipts: Array = []
	actor.social.leisure_completed.connect(func(fact): receipts.append(fact))
	actor.social.leisure_options_provider = func(): return []
	for row in [[70,true,false,4],[30,true,false,5],[50,true,false,5],[80,false,false,5],[20,true,true,5]]:
		check(MoodSetup.set_value(actor.data, row[0]), "Set the mood for the next actual leisure operation")
		var before := receipts.size()
		world.day_events.rng.seed = gate_seed(row[1])
		check(actor.social.try_leisure(4500), "Start the resident's normal leisure operation")
		world.game_time.debug_skip_minutes(Config.RELAX_DURATION_MINUTES - 1)
		check(receipts.size() == before, "There is no result before successful completion")
		if row[2]: actor.intents.abort_current(actor.intents.current_intent)
		world.game_time.debug_skip_minutes(1)
		check(receipts.size() == before + int(not row[2]) and resentment(world, actor.data) == row[3], "The real receipt checks the mood threshold and the single gate")
	check(commits.map(func(context): return context.definition_id) == ["embitterment.reconsider","embitterment.self_pity"], "Both personal event definitions are wired")
	world._on_personal_result(receipts[0], actor.social)
	check(commits.size() == 2 and resentment(world, actor.data) == 5, "A replayed leisure receipt does not change the score")
	world.free()
	await process_frame

func story_thoughts() -> void:
	var world := prepare_main()
	begin_embitterment(world)
	var hero: RefCounted = world.residents[0]
	var registry: RefCounted = world.player_control
	var candidates: Array = registry.get_residents()
	for row in [[6,"Обвинение окружающих"],[5,"Обвинение окружающих"],[4,"Сомнения"],[1,"Сомнения"],[0,"Принятие"],[-1,"Принятие"]]:
		set_resentment(world, hero, row[0])
		var feed := ThoughtFeed.new()
		var ordinary := ThoughtFeed.new()
		var chat := Chat.new()
		var control := Chat.new()
		chat.thought_provider = world.story_director.thought_for
		for channel in [chat, control]:
			channel.thought_min_seconds = 15
			channel.thought_max_seconds = 15
		chat.setup(feed, registry)
		control.setup(ordinary, registry)
		var probe := RandomNumberGenerator.new()
		for seed_value in 100:
			probe.seed = seed_value
			if candidates[probe.randi_range(0, candidates.size() - 1)] == hero:
				chat.rng.seed = seed_value
				control.rng.seed = seed_value
				break
		for channel in [chat, control]:
			channel.advance(14.9)
			channel.advance(1.0, true)
		check(feed.messages.is_empty() and ordinary.messages.is_empty(), "Story thoughts respect the usual schedule and pause")
		for channel in [chat, control]: channel.advance(0.2)
		check(feed.messages.size() == 1 and feed.messages[0].contains("Озлобление; " + row[1]) and feed.messages[0].ends_with("resentment=%d" % row[0]), "The normal thought gets the expected technical topic")
		check(ordinary.messages.size() == 1 and ordinary.messages[0].contains(hero.resident_name) and chat.rng.state == control.rng.state and resentment(world, hero) == row[0], "Author selection, chat RNG and simulation state are unchanged")
	check(world.story_director.thought_for(world.residents[1]).is_empty(), "The original friend has no story thought")
	world.free()
	await process_frame

func tragic_transitions() -> void:
	for row in [
		["positive_loss", 2, 1, true], ["old_enemy", -2, -3, false],
		["new_enemy", -1, -2, true], ["new_mortal_enemy", 0, -3, true],
		["ordinary_dislike", 0, -1, false], ["improvement", 1, 2, false],
		["original_friend_positive_loss", 1, 0, false], ["original_friend_new_enemy", 0, -2, true],
		["unrelated_pair", 1, 0, false], ["replaced_original_friend", 1, 0, true],
	]:
		var world := prepare_main()
		# The unrelated positive pair is needed for the test and must be free of Quarrel.
		var definitions: Array = []
		for id in ["pride", "fall", "redemption", "embitterment"]:
			definitions.append_array(JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/%s.json" % id)))
		check(world.story_director.configure(definitions), "The scenario uses the production arc definitions")
		var hero: RefCounted = world.residents[0]
		var friend: RefCounted = world.residents[1]
		var outsider: RefCounted = world.residents[2]
		var first := friend if row[0] == "unrelated_pair" else hero
		var other := friend if row[0].begins_with("original_friend") else outsider
		if row[1] != 0 and other == outsider: link(world, other, first, row[1])
		begin_embitterment(world)
		check(not embitterment(world, hero).state.tragedy, "Existing negative ties do not cause tragedy")
		if row[0] == "replaced_original_friend":
			world.player_control.unregister_resident(friend.id)
			other = Data.new(friend.id, "Новый знакомый", 30)
			world.player_control.register_resident(other)
			link(world, other, first, 1)
		if row[0] == "original_friend_positive_loss": link(world, other, first, 1)
		link(world, other, first, row[2])
		check(embitterment(world, hero).state.tragedy == row[3], "Tragedy observes only qualifying new transitions: " + row[0])
		if row[0] == "positive_loss": link(world, first, other, 2)
		var outcome := night(world, 4)
		var ended: Array = outcome.finished.filter(func(item): return item.definition_id == "embitterment")
		check(ended.size() == int(row[3]) and ended.all(func(item): return item.reasons == ["tragedy"]), "The night retains confirmed tragedy even if the link was restored")
		world.free()
		await process_frame

func delayed_old_receipt() -> void:
	var world := prepare_main()
	var hero: RefCounted = world.residents[0]
	var outsider: RefCounted = world.residents[2]
	link(world, hero, outsider, 2)
	start_fall(world)
	adjust(world, hero, -5)
	hero.set_opinion(outsider.id, 70)
	var relation: RefCounted = hero.get_relationship(outsider.id)
	# Opinion listeners run before transition_committed. Start the story from such a listener
	# so the old transition is first seen by the director only after the story is active.
	relation.opinion_changed.connect(func(): night(world, 3), CONNECT_ONE_SHOT)
	link(world, hero, outsider, 1)
	var offer := embitterment(world, hero)
	check(not offer.is_empty() and not offer.state.tragedy, "A pre-start committed loss delivered after start is ignored")
	world.free()
	await process_frame

func endings_and_cleanup() -> void:
	for row in [
		["acceptance", 0, 4, ["acceptance"]],
		["expired", 1, 18, ["duration"]],
		["simultaneous", -1, 18, ["duration","acceptance","tragedy"]],
		["departed", 5, 4, ["participant_unavailable:hero"]],
		["still_active", 1, 17, []],
	]:
		var world := prepare_main()
		begin_embitterment(world)
		var hero: RefCounted = world.residents[0]
		var outsider: RefCounted = world.residents[2]
		set_resentment(world, hero, row[1])
		if row[0] == "simultaneous": link(world, hero, outsider, -2)
		if row[0] == "departed": world.player_control.unregister_resident(hero.id)
		var before := embitterment(world, hero)
		var outcome := night(world, row[2])
		var ended: Array = outcome.finished.filter(func(item): return item.definition_id == "embitterment")
		check(ended.size() == int(not row[3].is_empty()), "Night determines the ending from the current score and recorded facts")
		if not ended.is_empty():
			check(ended[0].reasons == row[3] and ended[0].state.resentment == row[1] and ended[0].state.lost_link.instance == world.residents[1].get_instance_id(), "The result preserves all simultaneous reasons and the original friend")
			check(outcome.started.all(func(item): return item.source != "continuation"), "Embitterment is the end of the arc")
			check(world.story_director.contact_modifiers(hero, outsider).is_empty() and world.story_director.thought_for(hero).is_empty() and embitterment(world, hero).is_empty(), "An ended story cannot affect later contacts or thoughts")
			if not before.is_empty():
				check(world.story_director.prepare_state_increment(before.instance_id, "resentment", 1).is_empty(), "An ended story no longer accepts effect writes")
		world.free()
		await process_frame
