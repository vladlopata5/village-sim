extends "res://tests/test_story_day_link.gd"
const Prof = preload("res://scripts/resident_profession.gd")

func production_stories() -> Array:
	var stories: Array = JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/competition.json"))
	stories.append_array(JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/mentorship.json")))
	stories.append_array(JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/pride.json")))
	stories.append_array(JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/fall.json")))
	stories.append_array(JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/redemption.json")))
	stories.append_array(JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/embitterment.json")))
	return stories

func competition_events() -> Array:
	return JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/story_competition.json"))

func competing(xp_a: int = 0, xp_b: int = 0) -> Dictionary:
	var f := fixture()
	f.a.profession = Prof.Type.COOK
	f.b.profession = Prof.Type.COOK
	if xp_a > 0: f.a.add_skill_xp(Skill.COOKING, xp_a)
	if xp_b > 0: f.b.add_skill_xp(Skill.COOKING, xp_b)
	# Fix the role orientation for scenarios that follow one specific instance.
	var definitions := production_stories()
	definitions[0].start_conditions = [{"role": "rival_a", "field": "traits", "op": "has", "value": "GLUTTON"}]
	launch(f, definitions)
	check(f.catalog.configure(competition_events()), "All six production definitions configure from real JSON")
	return f

func run() -> void:
	professions_and_casts()
	social_matrix()
	repeats_and_atomicity()
	story_invariants()
	rank_results()
	nightly_endings()
	rank_continuations()
	continuation_at_capacity()
	print("Competition story: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func professions_and_casts() -> void:
	var expected: Dictionary = {Prof.Type.PORTER: Skill.LOGISTICS, Prof.Type.GATHERER: Skill.GATHERING, Prof.Type.BUILDER: Skill.CONSTRUCTION, Prof.Type.LUMBERJACK: Skill.FORESTRY, Prof.Type.SAWYER: Skill.WOODWORKING, Prof.Type.MINER: Skill.MINING, Prof.Type.COOK: Skill.COOKING, Prof.Type.SHEPHERD: Skill.ANIMAL_HUSBANDRY, Prof.Type.WEAVER: Skill.WEAVING, Prof.Type.TAILOR: Skill.TAILORING, Prof.Type.FARMER: Skill.FARMING, Prof.Type.MILLER: Skill.MILLING, Prof.Type.CLAY_DIGGER: Skill.MINING, Prof.Type.POTTER: Skill.POTTERY, Prof.Type.STONEMASON: Skill.STONEWORKING}
	check(Prof.professional_skill(Prof.Type.NONE) == -1, "Residents without a profession have no professional skill")
	for profession in expected:
		check(Prof.professional_skill(profession) == expected[profession], "Existing core operation provides the professional skill for " + str(profession))
		var f := fixture()
		f.a.profession = profession
		f.b.profession = profession
		launch(f, production_stories(), 2)
		check(f.director.active_stories().size() == 2, "All fifteen professions can form a pair in either authored role orientation")
		cleanup(f)
	for mode in ["different_profession", "different_rank", "no_profession"]:
		var f := fixture()
		f.a.profession = Prof.Type.COOK if mode != "no_profession" else Prof.Type.NONE
		f.b.profession = Prof.Type.MINER if mode == "different_profession" else f.a.profession
		if mode == "different_rank": f.a.add_skill_xp(Skill.COOKING, 400)
		launch(f, production_stories(), int(mode == "different_rank"))
		check(not f.director.active_stories().any(func(story): return story.definition_id == "competition"), "Competition rejects an invalid professional pair: " + mode)
		cleanup(f)
	var shared_skill := fixture()
	shared_skill.a.profession = Prof.Type.MINER
	shared_skill.b.profession = Prof.Type.CLAY_DIGGER
	launch(shared_skill, production_stories(), 0)
	check(shared_skill.director.active_stories().is_empty(), "A shared MINING skill does not make different professions equal")
	cleanup(shared_skill)
	var shared := competing(401, 999)
	var active: Dictionary = shared.director.active_stories()[0]
	check(active.duration_days == 10 and active.state.profession == Prof.Type.COOK and active.state.professional_skill == "cooking", "The production story snapshots its profession and original skill for ten days")
	check(active.state.rank_rival_a == 1 and active.state.rank_rival_b == 1 and shared.a.get_skill_xp(Skill.COOKING) != shared.b.get_skill_xp(Skill.COOKING), "Unequal XP inside the same rank does not prevent a story")
	check(active.events.size() == 6 and competition_events().size() == 6, "Five semantic events use six fixed definitions for the asymmetric case")
	cleanup(shared)
	var definitions := production_stories()
	definitions[0].max_days = 10.5
	check(not Night.new().configure(definitions), "Fractional JSON day durations are rejected rather than rounded")
	var fractional_event: Dictionary = competition_events()[0]
	fractional_event.effects[0].duration_minutes = 120.5
	check(not StoryCatalog.new().configure([fractional_event]), "Fractional JSON moodlet durations are rejected rather than rounded")

func social_matrix() -> void:
	for reverse in [false, true]:
		for context in ["CONVERSATION", "MEAL", "WORK"]:
			for first in ["NEGATIVE", "NEUTRAL", "POSITIVE"]:
				for second in ["NEGATIVE", "NEUTRAL", "POSITIVE"]:
					var f := competing()
					var actor: RefCounted = f.b if reverse else f.a
					var other: RefCounted = f.a if reverse else f.b
					var input := social_fact(f, actor, other, {"interaction": context, "reaction_1": first, "reaction_2": second})
					var result := handle_link(f, input)
					var expected := ""
					if first == "NEGATIVE" and second == "NEGATIVE": expected = "competition.barbs"
					elif first == "POSITIVE" and second == "POSITIVE": expected = "competition.techniques"
					elif first == "NEGATIVE" and second == "POSITIVE": expected = "competition.awkward_actor"
					elif first == "POSITIVE" and second == "NEGATIVE": expected = "competition.awkward_other"
					elif first == "NEUTRAL" and second == "NEUTRAL": expected = "competition.silent_rivalry"
					var fallback: String = ""
					if expected == "" and context == "WORK" and first == "NEUTRAL":
						if second == "POSITIVE": fallback = "social.work_useful_hint"
						elif second == "NEGATIVE": fallback = "social.work_extra_questions"
					if expected == "" and context == "WORK" and first == "NEGATIVE" and second == "NEUTRAL": fallback = "social.work_in_the_way"
					if expected == "" and context == "WORK" and first == "POSITIVE" and second == "NEUTRAL": fallback = "social.work_kind_word"
					if expected == "" and context == "CONVERSATION":
						if first == "POSITIVE": fallback = "social.conversation_one_sided_actor"
						elif second == "POSITIVE": fallback = "social.conversation_one_sided_other"
						elif first == "NEGATIVE": fallback = "social.conversation_misunderstood_actor"
						else: fallback = "social.conversation_misunderstood_other"
					var selected: String = expected if expected != "" else fallback
					check(result.get("definition_id", "") == selected and result.status == ("completed" if selected != "" else "no_match"), "Competition keeps priority in both orientations; its unmatched reactions allow the actual production background")
					if expected == "": cleanup(f); continue
					var asymmetric: bool = expected.begins_with("competition.awkward_")
					var negative: RefCounted = actor if first == "NEGATIVE" else other
					var sender: RefCounted = negative if asymmetric else actor
					check(f.messages.size() == 1 and f.messages[0][3].participants.any(func(p):return p.id==sender.id) and not "{" in f.messages[0][2], "One committed context retains the confirmed story participants")
					for person in [actor, other]:
						var effects_expected: bool = expected != "competition.silent_rivalry" and (not asymmetric or person == negative)
						var target: RefCounted = other if person == actor else actor
						check(person.moodlets.size() == int(effects_expected), "Only the specified people receive mandatory moodlets; nobody receives memories")
						if effects_expected:
							var moodlet: Dictionary = person.moodlets.find()[0]
							var positive: bool = expected == "competition.techniques"
							check(moodlet.type == ("awkwardness" if asymmetric else "pleasant_company" if positive else "irritation") and moodlet.target.id == target.id and moodlet.expires_at_minute == f.clock.total_minutes + 120 and moodlet.modifiers == [{"channel": "mood.offset", "value": 10.0 if positive else -10.0}], "Existing moodlet target, type, +/-10 and 120-minute duration are preserved")
					check(actor.get_opinion(other.id) == 0 and other.get_opinion(actor.id) == 0, "Story effects do not add opinion changes")
					var state: int = f.processor.rng.state
					check(handle_link(f, input).status == "duplicate" and f.processor.rng.state == state and f.messages.size() == 1, "One canonical result cannot repeat its consequences or chat")
					cleanup(f)

func repeats_and_atomicity() -> void:
	var f := competing()
	var outsider := Person.new("outsider", "Степан", 30)
	outsider.profession = Prof.Type.COOK
	f.registry.register_resident(outsider)
	for first in [f.a, outsider]:
		var second: RefCounted = outsider if first == f.a else f.a
		var input := social_fact(f, first, second, {"reaction_1": "NEGATIVE", "reaction_2": "NEGATIVE"})
		check(handle_link(f, input).status == "no_match" and f.messages.is_empty(), "A same-profession outsider never receives the rivals' effects in either direction")
	var original: Dictionary = f.director.events_for(f.a)
	for pair in [["NEUTRAL", "NEUTRAL"], ["NEGATIVE", "NEGATIVE"], ["POSITIVE", "POSITIVE"], ["NEGATIVE", "NEGATIVE"]]:
		check(handle_link(f, social_fact(f, f.a, f.b, {"reaction_1": pair[0], "reaction_2": pair[1]})).source == "story", "Semantic events repeat in arbitrary order without required stages")
	check(f.messages.size() == 4 and f.director.events_for(f.a) == original, "Repeated moodlets/chat create no memories and do not consume story IDs or modify its state")
	cleanup(f)
	f = competing()
	f.b.moodlets = RejectingStore.new("b")
	var outcome := handle_link(f, social_fact(f, f.a, f.b, {"reaction_1": "NEGATIVE", "reaction_2": "NEGATIVE"}))
	check(outcome.status == "prepare_failed" and f.messages.is_empty() and f.a.moodlets.size() + f.b.moodlets.size() == 0, "Refusal of one mandatory effect cancels every rival's writes and chat, without a retry")
	cleanup(f)

func rank_results() -> void:
	for person_index in 2:
		var f := competing()
		var person: RefCounted = f.a if person_index == 0 else f.b
		var outcomes: Array = []
		var receipts: Array = []
		person.skill_raised.connect(func(_id, _skill, _previous, _new):
			var receipt: RefCounted = person.skill_result()
			receipts.append(receipt)
			outcomes.append(handle_link(f, receipt)))
		person.add_skill_xp(Skill.LOGISTICS, 400)
		check(outcomes.size() == 1 and outcomes[0].status == "no_match" and f.messages.is_empty() and person.moodlets.size() == 0, "Raising an auxiliary skill creates no boasting event")
		person.add_skill_xp(Skill.COOKING, 200)
		check(outcomes.size() == 1, "XP within the rank is not a skill.raised result")
		person.add_skill_xp(Skill.COOKING, 200)
		check(outcomes.size() == 2 and outcomes[1].definition_id == "competition.boasting" and f.messages.size() == 1 and f.messages[0][0] == person.id, "The existing professional rank fact guarantees pride and chat for either rival")
		var pride: Dictionary = person.moodlets.get_entry("pride")
		check(pride.expires_at_minute == f.clock.total_minutes + 120 and pride.modifiers.is_empty() and pride.context.skill == "cooking" and pride.context.new_rank == 1, "Pride retains its existing inert 120-minute effect and exact fact context for old narratives")
		check(person.get_skill_xp(Skill.COOKING) == 400 and person.get_skill_rank(Skill.COOKING) == 1 and f.director.active_stories().size() == 1, "Boasting neither changes XP nor closes the story during the day")
		check(handle_link(f, receipts.back()).status == "duplicate" and f.messages.size() == 1, "The same rank receipt does not refresh pride or repeat chat")
		cleanup(f)
	var dual := fixture()
	dual.a.profession = Prof.Type.SAWYER
	dual.b.profession = Prof.Type.SAWYER
	dual.a.add_skill_xp(Skill.WOODWORKING, 399)
	dual.a.add_skill_xp(Skill.CRAFTING, 399)
	dual.b.add_skill_xp(Skill.WOODWORKING, 350)
	launch(dual, production_stories(), 2)
	dual.catalog.configure(competition_events())
	var ranks: Array = []
	dual.a.skill_raised.connect(func(_id, _skill, _previous, _new): ranks.append(handle_link(dual, dual.a.skill_result())))
	check(dual.a.award_skill_xp(preload("res://scripts/work_operation_skills.gd").for_operation(&"sawmill_plank")), "A normal dual-skill recipe reward is accepted")
	check(ranks.size() == 2 and ranks.filter(func(row): return row.get("definition_id", "") == "competition.boasting").size() == 1 and dual.messages.size() == 1, "A simultaneous auxiliary Crafting rank creates no second boasting event")
	check(dual.a.get_skill_xp(Skill.WOODWORKING) == 402 and dual.a.get_skill_xp(Skill.CRAFTING) == 400, "The story does not change primary or secondary operation XP")
	cleanup(dual)

func story_invariants() -> void:
	var f := competing()
	var level: int = f.registry.social_links.get_level(f.a, f.b)
	for pair in [["NEGATIVE", "NEGATIVE"], ["POSITIVE", "POSITIVE"], ["NEGATIVE", "POSITIVE"], ["POSITIVE", "NEGATIVE"], ["NEUTRAL", "NEUTRAL"]]:
		check(handle_link(f, social_fact(f, f.a, f.b, {"reaction_1": pair[0], "reaction_2": pair[1]})).status == "completed", "Every social competition event applies its required current effects")
	var raised: Array = []
	f.b.skill_raised.connect(func(_id, _skill, _previous, _new): raised.append(handle_link(f, f.b.skill_result())))
	f.b.add_skill_xp(Skill.COOKING, 400)
	check(raised.size() == 1 and raised[0].status == "completed" and f.messages.size() == 6 and f.b.moodlets.get_entry("pride").modifiers.is_empty(), "Professional boasting also guarantees its existing inert pride and chat without memory")
	check(f.a.get_opinion(f.b.id) == 0 and f.b.get_opinion(f.a.id) == 0 and f.registry.social_links.get_level(f.a, f.b) == level, "All six technical events add no directed opinion or link-level changes")
	cleanup(f)

func nightly_endings() -> void:
	for mode in ["rank", "both_ranks", "aux_rank", "profession", "departure", "duration", "combined", "return_profession"]:
		var f := competing()
		var old: Dictionary = f.director.active_stories()[0]
		if mode in ["rank", "both_ranks", "combined"]: f.a.add_skill_xp(Skill.COOKING, 400)
		if mode == "both_ranks": f.b.add_skill_xp(Skill.COOKING, 400)
		if mode == "aux_rank": f.a.add_skill_xp(Skill.LOGISTICS, 400)
		if mode in ["profession", "combined", "return_profession"]: f.b.profession = Prof.Type.MINER
		if mode == "return_profession": f.b.profession = Prof.Type.COOK
		if mode == "departure": f.registry.unregister_resident(f.a.id, false)
		check(f.director.active_stories().size() == 1, "Every closure waits for night, not the daytime change: " + mode)
		f.clock.total_minutes = 1380 + (10 if mode in ["duration", "combined"] else 1) * 1440
		var outcome: Dictionary = f.director.process_night()
		if mode in ["return_profession", "aux_rank"]:
			check(outcome.finished.is_empty(), "Neither returning to the original profession nor an auxiliary rank increase finishes the story")
		else:
			check(outcome.finished.size() == 1 and outcome.finished[0].instance_id == old.instance_id, "The nearest night completes the original instance: " + mode)
			var reasons: Array = outcome.finished[0].reasons
			if mode in ["duration", "combined"]: check("duration" in reasons, "Ten elapsed days are an independent completion reason")
			if mode in ["profession", "combined"]: check(reasons.any(func(reason): return reason.begins_with("profession_changed:")), "Profession compares to the original snapshot")
			if mode in ["rank", "both_ranks", "combined"]: check(reasons.any(func(reason): return reason.begins_with("professional_rank_raised:")), "The rank of the original professional skill compares to its original rank")
			if mode == "departure": check(reasons.any(func(reason): return reason.begins_with("participant_unavailable:")), "Departure is checked by original identity")
			if mode == "both_ranks": check(reasons.size() == 2, "Both simultaneous professional rank increases are recorded")
			if mode == "combined": check(reasons.size() == 3, "All simultaneous known reasons are recorded")
		cleanup(f)

func continuation_seed(choose_mentorship: bool) -> int:
	var random := RandomNumberGenerator.new()
	for seed_value in 100:
		random.seed = seed_value
		# The two equal weights put the empty option first and Mentorship second.
		if (random.randf() >= 0.5) == choose_mentorship: return seed_value
	return -1

func rank_continuations() -> void:
	var definitions := production_stories()
	var options: Array = definitions[0].continuations
	check(options.size() == 3 and options[0].weight == 1.0 and options[1].weight == 2.0 and options[2].weight == 1.0, "Mentorship has half the weight and Pride and the empty option each have a quarter")
	for mode in ["a_promoted", "b_promoted", "both_unequal", "empty_draw", "both_tied", "no_work", "negative_link", "replacement", "different_professions", "no_profession", "no_rank_reason"]:
		var f := competing()
		var old: Dictionary = f.director.active_stories()[0]
		var mentor: RefCounted = f.b if mode == "b_promoted" else f.a
		var student: RefCounted = f.a if mode == "b_promoted" else f.b
		if mode != "no_rank_reason":
			mentor.add_skill_xp(Skill.COOKING, 1000 if mode == "both_unequal" else 400)
		if mode in ["both_tied", "both_unequal"]: student.add_skill_xp(Skill.COOKING, 400)
		if mode == "negative_link":
			var links: RefCounted = f.registry.social_links
			check(links.commit_transition(links.prepare_transition(mentor, student, -1, 1860), 1860), "The rivals can lose the required neutral relationship")
		if mode == "replacement":
			f.registry.unregister_resident(student.id)
			var replacement := Person.new(student.id, "Замена", 23)
			replacement.profession = Prof.Type.COOK
			f.registry.register_resident(replacement)
		if mode == "different_professions": student.profession = Prof.Type.MINER
		if mode == "no_profession": student.profession = Prof.Type.NONE
		if mode == "no_rank_reason":
			# Eligible as a Mentorship pair in the new profession, with no promotion in the original profession.
			mentor.profession = Prof.Type.MINER
			student.profession = Prof.Type.MINER
			mentor.add_skill_xp(Skill.MINING, 400)
		f.clock.total_minutes = 2820
		f.director.rng.seed = continuation_seed(mode != "empty_draw")
		var outcome: Dictionary = f.director.process_night(func(person): return mode != "no_work" or person != student)
		var continued: Array = outcome.started.filter(func(row): return row.source == "continuation")
		var expected: bool = mode in ["a_promoted", "b_promoted", "both_unequal"]
		check(outcome.finished.size() == 1 and outcome.finished[0].instance_id == old.instance_id, "The original Competition ends: " + mode)
		check(continued.size() == int(expected), "Continuation respects the rank reason, cast, conditions and random draw: " + mode)
		if expected and not continued.is_empty():
			var successor: Dictionary = f.director.active_stories()[0]
			check(successor.definition_id == "mentorship" and successor.instance_id == continued[0].instance_id and successor.instance_id != old.instance_id, "Mentorship starts as a new instance in the freed slot")
			check(successor.roles.mentor.instance == mentor.get_instance_id() and successor.roles.student.instance == student.get_instance_id(), "The same original residents are cast by their current ranks")
			check(successor.start_day == outcome.night and successor.duration_days == 10, "The new story receives the standard duration from this night")
		cleanup(f)

func continuation_at_capacity() -> void:
	var f := fixture()
	f.a.profession = Prof.Type.COOK
	f.b.profession = Prof.Type.COOK
	for profession in [Prof.Type.BUILDER, Prof.Type.LUMBERJACK, Prof.Type.MINER, Prof.Type.FARMER]:
		for index in 2:
			var person := Person.new("worker_%d_%d" % [profession, index], "Житель", 25)
			person.profession = profession
			f.registry.register_resident(person)
	launch(f, production_stories(), Night.MAX_STORIES)
	f.a.add_skill_xp(Skill.COOKING, 400)
	f.clock.total_minutes = 2820
	f.director.rng.seed = continuation_seed(true)
	var outcome: Dictionary = f.director.process_night()
	var active: Array = f.director.active_stories()
	var followed: Array = outcome.started.filter(func(row): return row.source == "continuation")
	check(not outcome.finished.is_empty() and followed.size() == 1, "At capacity a finished arc can be replaced without duplicating its continuation")
	check(active.size() <= Night.MAX_STORIES and followed.size() == 1 and active.any(func(story): return story.instance_id == followed[0].instance_id), "The continuation keeps its slot within the five-story limit")
	cleanup(f)
