extends "res://tests/test_pride.gd"

const StoryCatalog = preload("res://scripts/story_event_catalog.gd")
const Config = preload("res://scripts/balance_config.gd")

func _run() -> void:
	shared_catalog()
	await starts_at_night()
	await quarrel_continuation()
	await modifiers_and_overlap()
	await loneliness_social_events()
	await loneliness_leisure_events()
	await loneliness_endings()
	print("Loneliness: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func production_entries(folder: String, id: String) -> Array:
	return JSON.parse_string(FileAccess.get_file_as_string("res://assets/%s/%s.json" % [folder, id]))

func shared_catalog() -> void:
	var common := production_entries("events", "story_shared")
	var fall_events := production_entries("events", "story_fall")
	var resentment_events := production_entries("events", "story_embitterment")
	var loneliness_events := production_entries("events", "story_loneliness")
	var catalog := StoryCatalog.new()
	check(not catalog.configure(loneliness_events), "A story application needs its shared definition")
	check(catalog.configure(fall_events + resentment_events + loneliness_events, common), "The three production catalogs share common definitions")
	for uses in [
		["embitterment.kindness_actor", "loneliness.kindness_actor"],
		["fall.community_other", "loneliness.community_other"],
		["fall.reconsider", "embitterment.reconsider", "loneliness.reconsider"],
		["fall.self_pity", "embitterment.self_pity", "loneliness.self_pity"],
	]:
		var shared: Dictionary = catalog._index[uses[0]].event
		var effects: Array = []
		for id in uses:
			var event: Dictionary = catalog._index[id].event
			check(event.title == shared.title and event.trigger == shared.trigger and event.conditions == shared.conditions, "Every use shares the same meaning and confirmation conditions")
			check(not event.effects.is_empty() and event.effects not in effects, "Each story keeps its own effects")
			effects.append(event.effects)
	var extra: Dictionary = loneliness_events[0].duplicate(true)
	extra["conditions"] = [{"field":"context.interaction", "op":"eq", "value":"WORK"}]
	var configured := catalog.configure([extra], common)
	var conditions: Array = catalog._index[extra.id].event.conditions
	check(configured and conditions.size() == 3, "An application can add to the common conditions: %s %s" % [configured, conditions])

func starts_at_night() -> void:
	var world := prepare_main(true)
	var first: RefCounted = world.residents[0]
	var second: RefCounted = world.residents[1]
	var hero: RefCounted = world.residents[2]
	link(world, first, second, 1)
	link(world, first, hero, -1)
	MoodSetup.set_value(hero, 90)
	# Visit the hero first and choose Loneliness ahead of the eligible Feud.
	var probe := RandomNumberGenerator.new()
	for seed_value in 100:
		probe.seed = seed_value
		if probe.randi_range(0,world.residents.size()-1) == 2 and probe.randf() < 0.5:
			world.story_director.rng.seed = seed_value
			break
	var outcome := night(world)
	var story := story_of(world, hero, "loneliness")
	check(not story.is_empty() and story.roles.keys() == ["hero"], "The ordinary production night can cast a high-mood hero with a negative tie")
	check(story_of(world, first, "loneliness").is_empty() and story_of(world, second, "loneliness").is_empty(), "Residents with positive ties cannot start Loneliness")
	var started: Array = outcome.started.filter(func(row): return row.definition_id == "loneliness")
	var active: Array = world.story_director.active_stories()
	check(started.any(func(row): return row.instance_id == story.get("instance_id") and row.source == "new") and active.size() <= 5, "The ordinary start uses one slot")
	check(active.any(func(row): return row.definition_id == "loneliness" and row.duration_days == 15), "The new instance uses the authored deadline")
	world.free()
	await process_frame

func quarrel_continuation() -> void:
	var chosen: Dictionary = {}
	for scenario in ["one", "neither", "departed", "weaker", "both_a", "both_b"]:
		var world := prepare_main(true)
		var director: RefCounted = world.story_director
		var quarrel: Dictionary = director._definitions.quarrel.duplicate(true)
		var loneliness: Dictionary = director._definitions.loneliness.duplicate(true)
		loneliness.weight = 0 # Isolate the continuation from independent starts.
		check(director.configure([quarrel, loneliness]), "Use the production continuation with independent starts disabled")
		director.rng.seed = 27
		var a: RefCounted = world.residents[0]
		var b: RefCounted = world.residents[1]
		var c: RefCounted = world.residents[2]
		link(world, a, b, 2 if scenario == "weaker" else 1)
		var original := night(world)
		check(original.started.size() == 1 and original.started[0].definition_id == "quarrel", "The positive pair starts a Quarrel")
		if scenario in ["one", "neither"]: link(world, a, c, 1)
		if scenario == "neither": link(world, b, c, 1)
		if scenario == "departed":
			world.player_control.unregister_resident(b.id)
			world.player_control.register_resident(Data.new(b.id, "Замена", 30))
		else:
			link(world, a, b, 1 if scenario == "weaker" else 0)
		if scenario.begins_with("both"):
			var probe := RandomNumberGenerator.new()
			for seed_value in 100:
				probe.seed = seed_value
				if probe.randi_range(0, 1) != int(scenario == "both_b"): continue
				director.rng.seed = seed_value
				break
		var result := night(world, 2)
		var continued: Array = result.started.filter(func(row): return row.source == "continuation")
		check(continued.size() == int(scenario not in ["neither", "weaker"]), "Only loss of the last positive connection allows the continuation")
		if continued.size() == 1:
			check(continued[0].definition_id == "loneliness" and continued[0].predecessor == "quarrel", "The same night hands the freed slot to Loneliness")
			var hero: RefCounted = b if story_of(world, a, "loneliness").is_empty() else a
			if scenario == "one": check(hero == b, "The remaining positive link disqualifies the other participant")
			if scenario == "departed": check(hero == a, "The reused ID cannot inherit the departed participant's role")
			if scenario.begins_with("both"): chosen[hero.id] = true
		world.free()
		await process_frame
	check(chosen.size() == 2, "Each of the two eligible participants can take the single continuation")

func cast_loneliness(world: Node) -> RefCounted:
	var hero: RefCounted = world.residents[0]
	var director: RefCounted = world.story_director
	check(director._start(director._definitions.loneliness, {"hero":hero}, world.player_control, 1, {"started":[]}, "new"), "Start an isolated hero using the production definition")
	world.game_time.total_minutes = 1860
	return hero

func modifiers_and_overlap() -> void:
	var world := prepare_main(true)
	var hero := cast_loneliness(world)
	var guest: RefCounted = world.residents[1]
	var outsider: RefCounted = world.residents[2]
	for partner in [guest, outsider]:
		var expected := {"positive_to_negative":-20.0,"positive_opinion_delta":2}
		var forward: Dictionary = world.story_director.contact_modifiers(hero, partner)
		var reverse: Dictionary = world.story_director.contact_modifiers(partner, hero)
		check(forward.actor == expected and reverse.other == expected and forward.other == {"positive_to_negative":0.0}, "Only the hero is modified in either direction")
		check(world.story_director.conversation_weight(hero, partner) == 1 and world.story_director.conversation_weight(partner, hero) == 1, "Partner selection is unchanged")
	for attitude in range(-100, 101):
		var baseline := SocialService.reaction_probabilities(attitude)
		var changed := SocialService.reaction_probabilities(attitude, -20)
		var moved := minf(20, minf(baseline[0] - 10, 80 - baseline[2]))
		check(changed == [baseline[0] - moved, baseline[1], baseline[2] + moved], "Transfer respects floors, ceilings and the unchanged neutral probability")
	hero.set_traits([Traits.Type.CALM])
	for context in SocialResult.Context.values():
		hero.set_opinion(guest.id, 0)
		guest.set_opinion(hero.id, 0)
		world.day_events.rng.seed = gate_seed(false)
		world.social_events.rng.rolls = [100,100]
		world.social_events.rng.cursor = 0
		world.social_events.resolve(guest, hero, context)
		check(hero.get_opinion(guest.id) == 2 and guest.get_opinion(hero.id) == 1, "An actual contact in each context grants the hero exactly two opinion on a positive reaction")
	link(world, hero, guest, 1)
	var director: RefCounted = world.story_director
	var pair_roles: Array = director._definitions.quarrel.roles
	var cast := {}
	cast[pair_roles[0]] = hero
	cast[pair_roles[1]] = guest
	check(director._start(director._definitions.quarrel, cast, world.player_control, 1, {"started":[]}, "new"), "A later story can use the same hero")
	var overlap: Dictionary = director.contact_modifiers(hero, guest)
	check(overlap.actor == {"positive_to_negative":35.0,"negative_opinion_delta":-2.0,"positive_opinion_delta":2,"fixed_opinion":true}, "The later shift takes precedence while independent opinion modifiers remain")
	check(director.contact_modifiers(hero, outsider).actor.positive_to_negative == -20.0, "The later pair modifier stays within its own pair")
	var commits: Array = []
	world.day_events.event_committed.connect(func(context, _fact): commits.append(context))
	hero.set_opinion(guest.id, 25)
	guest.set_opinion(hero.id, 25)
	meet(world, hero, guest, "NEGATIVE", "NEGATIVE")
	check(commits.size() == 1 and commits[0].definition_id == "quarrel.conflict", "Concurrent stories still use the existing single-event selector")
	link(world, hero, guest, 0)
	var definitions: Dictionary = director._definitions
	definitions.loneliness.weight = 0
	night(world, 2)
	check(director.contact_modifiers(hero, guest).actor.positive_to_negative == -20.0, "An ended Quarrel restores the older shift")
	world.free()
	await process_frame

func loneliness_social_events() -> void:
	var world := prepare_main(true)
	var hero := cast_loneliness(world)
	var guest: RefCounted = world.residents[1]
	var commits: Array = []
	world.day_events.event_committed.connect(func(context, _fact):
		if context.definition_id.begins_with("loneliness."): commits.append(context))
	for reversed in [false,true]:
		for row in [
			["NEGATIVE","POSITIVE","kindness","Неожиданная доброта",10],
			["POSITIVE","POSITIVE","community","Поддержка окружающих",0],
			["POSITIVE","NEGATIVE","rejected","Отвергнутая попытка сближения",-10],
			["NEUTRAL","NEUTRAL","","",0],
		]:
			var before := commits.size()
			hero.set_opinion(guest.id, 0)
			guest.set_opinion(hero.id, 0)
			var people: Array = [guest, hero] if reversed else [hero, guest]
			var receipt := meet(world, people[0], people[1], row[int(reversed)], row[int(not reversed)])
			check(commits.size() == before + int(row[2] != ""), "Eligible contact publishes exactly one story event in either orientation")
			if row[2] == "" or commits.size() != before + 1: continue
			var expected := "loneliness.%s_%s" % [row[2], "other" if reversed else "actor"]
			check(commits.back().definition_id == expected and world.chat_controller.format_context(commits.back()).contains(row[3]), "The shared title is available in chat for the correct orientation")
			var extra := 3 if row[2] == "community" else 0
			var context: Dictionary = receipt.confirmed_result().snapshot().context
			check(people[0].get_opinion(people[1].id) == context.opinion_after_1 + extra and people[1].get_opinion(people[0].id) == context.opinion_after_2 + extra, "Only support adds three opinion to both sides")
			if row[4] != 0:
				var entry: Dictionary = hero.moodlets.get_entry("loneliness_" + row[2])
				check(entry.get("expires_at_minute") == world.game_time.total_minutes + 120 and entry.get("modifiers", [{}])[0].get("value") == row[4] and guest.moodlets.get_entry("loneliness_" + row[2]).is_empty(), "The correct mood offset lasts 120 minutes on the hero only")
				hero.moodlets.remove("loneliness_" + row[2])
			world.social_events.interaction_committed.emit(receipt)
			check(commits.size() == before + 1 and people[0].get_opinion(people[1].id) == context.opinion_after_1 + extra, "Replaying a contact neither republishes nor reapplies effects")
	var before := commits.size()
	meet(world, hero, guest, "POSITIVE", "POSITIVE", false)
	check(commits.size() == before, "The ordinary admission can reject an otherwise eligible event")
	hero.set_opinion(guest.id, 17)
	guest.set_opinion(hero.id, 17)
	meet(world, hero, guest, "POSITIVE", "POSITIVE")
	check(world.player_control.social_links.get_level(hero, guest) == 1, "Support can form a link through natural progression")
	world.free()
	await process_frame

func loneliness_leisure_events() -> void:
	var world := prepare_main(true)
	var hero := cast_loneliness(world)
	world.social_events.enabled = false
	var actor: Node = world.resident_runtimes[0]
	var commits: Array = []
	var receipts: Array = []
	world.day_events.event_committed.connect(func(context, _fact): commits.append(context))
	actor.social.leisure_completed.connect(func(fact): receipts.append(fact))
	actor.social.leisure_options_provider = func(): return []
	for row in [[30,true,"self_pity",-10],[70,true,"reconsider",10],[50,true,"",0],[80,false,"",0]]:
		check(MoodSetup.set_value(hero, row[0]), "Set the mood at the leisure threshold")
		var before := commits.size()
		var completed := receipts.size()
		world.day_events.rng.seed = gate_seed(row[1])
		check(actor.social.try_leisure(4500), "Start the real leisure operation")
		world.game_time.debug_skip_minutes(Config.RELAX_DURATION_MINUTES)
		check(receipts.size() == completed + 1 and commits.size() == before + int(row[2] != ""), "Only successful completion and the admitted threshold emit an event")
		if row[2] != "" and commits.size() == before + 1:
			var id: String = "loneliness_" + row[2]
			var entry: Dictionary = hero.moodlets.get_entry(id)
			check(commits.back().definition_id == "loneliness." + row[2] and entry.get("expires_at_minute") == world.game_time.total_minutes + 120 and entry.get("modifiers", [{}])[0].get("value") == row[3], "The two shared leisure events give the intended moodlets")
			hero.moodlets.remove(id)
		if receipts.size() > completed: world._on_personal_result(receipts.back(), actor.social)
		check(commits.size() == before + int(row[2] != ""), "Replaying a leisure receipt cannot execute twice")
	world.free()
	await process_frame

func loneliness_endings() -> void:
	for scenario in ["first", "first_lost", "first_reformed", "first_departed", "deadline", "expired", "hero_departed"]:
		var world := prepare_main(true)
		var director: RefCounted = world.story_director
		var loneliness: Dictionary = director._definitions.loneliness.duplicate(true)
		loneliness.weight = 0
		check(director.configure([loneliness]), "Nightly endings isolate the authored Loneliness definition")
		var hero := cast_loneliness(world)
		var first: RefCounted = world.residents[2]
		var later: RefCounted = world.residents[1]
		var friend := first
		var reasons := ["positive_link_formed"]
		if scenario not in ["expired", "hero_departed"]:
			link(world, hero, first, 1)
			link(world, hero, later, 1)
			if scenario in ["first_lost", "first_reformed", "first_departed"]:
				friend = later
				if scenario == "first_departed": world.player_control.unregister_resident(first.id)
				else: link(world, hero, first, 0)
				if scenario == "first_reformed": link(world, hero, first, 1)
			else:
				link(world, hero, first, 2)
		elif scenario == "expired":
			reasons = ["duration"]
			check(night(world, 15).finished.is_empty(), "Loneliness can remain active before fifteen full nights")
		else:
			reasons = ["participant_unavailable:hero"]
			world.player_control.unregister_resident(hero.id)
			world.player_control.register_resident(Data.new(hero.id, "Замена", 30))
		var outcome := night(world, 16 if scenario in ["deadline","expired"] else 2)
		var ended: Array = outcome.finished.filter(func(row): return row.definition_id == "loneliness")
		check(ended.size() == 1 and ended[0].reasons == reasons, "The nightly outcome matches " + scenario)
		if ended.size() == 1 and reasons == ["positive_link_formed"]:
			var identity: Dictionary = ended[0].state.get("new_friend", {})
			check(identity.get("id") == friend.id and identity.get("instance") == friend.get_instance_id(), "Success remembers the first still-positive identity in commit order")
		check(outcome.started.all(func(row): return row.source != "continuation") and world.story_director.contact_modifiers(hero, later).is_empty(), "No sequel starts and the modifier stops with the story")
		world.free()
		await process_frame
