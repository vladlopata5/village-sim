extends "res://tests/test_story_day_link.gd"
const Prof = preload("res://scripts/resident_profession.gd")
class RefuseMemoryWrites extends "res://scripts/memory_store.gd":
	var blocked := false
	var attempts := 0
	func prepare_add(record: Dictionary) -> Dictionary:
		if blocked:
			attempts += 1
			return {}
		return super.prepare_add(record)

func competition_definitions() -> Array:
	return JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/competition.json"))

func competition_events() -> Array:
	return JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/story_competition.json"))

func competing(xp_a: int = 0, xp_b: int = 0) -> Dictionary:
	var f := fixture()
	f.a.profession = Prof.Type.COOK
	f.b.profession = Prof.Type.COOK
	if xp_a > 0: f.a.add_skill_xp(Skill.COOKING, xp_a)
	if xp_b > 0: f.b.add_skill_xp(Skill.COOKING, xp_b)
	launch(f, competition_definitions())
	check(f.catalog.configure(competition_events()), "All six production definitions configure from real JSON")
	return f

func run() -> void:
	professions_and_casts()
	social_matrix()
	repeats_and_atomicity()
	memories_untouched()
	rank_results()
	nightly_endings()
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
		launch(f, competition_definitions())
		check(f.director.active_stories().size() == 1, "All fifteen existing professions can form a same-rank pair")
		cleanup(f)
	for mode in ["different_profession", "different_rank", "no_profession"]:
		var f := fixture()
		f.a.profession = Prof.Type.COOK if mode != "no_profession" else Prof.Type.NONE
		f.b.profession = Prof.Type.MINER if mode == "different_profession" else f.a.profession
		if mode == "different_rank": f.a.add_skill_xp(Skill.COOKING, 400)
		launch(f, competition_definitions(), 0)
		check(f.director.active_stories().is_empty(), "An invalid professional pair is rejected: " + mode)
		cleanup(f)
	var shared_skill := fixture()
	shared_skill.a.profession = Prof.Type.MINER
	shared_skill.b.profession = Prof.Type.CLAY_DIGGER
	launch(shared_skill, competition_definitions(), 0)
	check(shared_skill.director.active_stories().is_empty(), "A shared MINING skill does not make different professions equal")
	cleanup(shared_skill)
	var shared := competing(401, 999)
	var active: Dictionary = shared.director.active_stories()[0]
	check(active.duration_days == 10 and active.state.profession == Prof.Type.COOK and active.state.professional_skill == "cooking", "The production story snapshots its profession and original skill for ten days")
	check(active.state.rank_rival_a == 1 and active.state.rank_rival_b == 1 and shared.a.get_skill_xp(Skill.COOKING) != shared.b.get_skill_xp(Skill.COOKING), "Unequal XP inside the same rank does not prevent a story")
	check(active.events.size() == 6 and competition_events().size() == 6, "Five semantic events use six fixed definitions for the asymmetric case")
	cleanup(shared)
	var fractional_story: Dictionary = competition_definitions()[0]
	fractional_story.max_days = 10.5
	check(not Night.new().configure([fractional_story]), "Fractional JSON day durations are rejected rather than rounded")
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
					var selected: String = expected if expected != "" else fallback
					check(result.get("definition_id", "") == selected and result.status == ("completed" if selected != "" else "no_match"), "Competition keeps priority in both orientations; its unmatched reactions allow the actual production background")
					if expected == "": cleanup(f); continue
					var asymmetric: bool = expected.begins_with("competition.awkward_")
					var negative: RefCounted = actor if first == "NEGATIVE" else other
					var sender: RefCounted = negative if asymmetric else actor
					check(f.messages.size() == 1 and f.messages[0][0] == sender.id and not "{" in f.messages[0][2], "One guaranteed first-person chat has the correct speaker and rendered names")
					for person in [actor, other]:
						var effects_expected: bool = expected != "competition.silent_rivalry" and (not asymmetric or person == negative)
						var target: RefCounted = other if person == actor else actor
						check(person.moodlets.size() == int(effects_expected) and person.memories.size() == 0, "Only the specified people receive mandatory moodlets; nobody receives memories")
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
		check(handle_link(f, input).status == "no_match" and f.messages.is_empty() and outsider.memories.size() == 0 and f.a.memories.size() == 0, "A same-profession outsider never receives the rivals' effects in either direction")
	var original: Dictionary = f.director.events_for(f.a)
	for pair in [["NEUTRAL", "NEUTRAL"], ["NEGATIVE", "NEGATIVE"], ["POSITIVE", "POSITIVE"], ["NEGATIVE", "NEGATIVE"]]:
		check(handle_link(f, social_fact(f, f.a, f.b, {"reaction_1": pair[0], "reaction_2": pair[1]})).source == "story", "Semantic events repeat in arbitrary order without required stages")
	check(f.messages.size() == 4 and f.a.memories.size() == 0 and f.b.memories.size() == 0 and f.director.events_for(f.a) == original, "Repeated moodlets/chat create no memories and do not consume story IDs or modify its state")
	cleanup(f)
	f = competing()
	f.b.moodlets = RejectingStore.new("b")
	var outcome := handle_link(f, social_fact(f, f.a, f.b, {"reaction_1": "NEGATIVE", "reaction_2": "NEGATIVE"}))
	check(outcome.status == "prepare_failed" and f.messages.is_empty() and f.a.moodlets.size() + f.a.memories.size() + f.b.moodlets.size() + f.b.memories.size() == 0, "Refusal of one mandatory effect cancels every rival's writes and chat, without a retry")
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
	launch(dual, competition_definitions())
	dual.catalog.configure(competition_events())
	var ranks: Array = []
	dual.a.skill_raised.connect(func(_id, _skill, _previous, _new): ranks.append(handle_link(dual, dual.a.skill_result())))
	check(dual.a.award_skill_xp(preload("res://scripts/work_operation_skills.gd").for_operation(&"sawmill_plank")), "A normal dual-skill recipe reward is accepted")
	check(ranks.size() == 2 and ranks.filter(func(row): return row.get("definition_id", "") == "competition.boasting").size() == 1 and dual.messages.size() == 1, "A simultaneous auxiliary Crafting rank creates no second boasting event")
	check(dual.a.get_skill_xp(Skill.WOODWORKING) == 402 and dual.a.get_skill_xp(Skill.CRAFTING) == 400, "The story does not change primary or secondary operation XP")
	cleanup(dual)

func memories_untouched() -> void:
	var f := competing()
	var notices: Array = []
	for person in [f.a, f.b]:
		person.memories = RefuseMemoryWrites.new(person.id)
		person.memories.bind_clock(f.clock)
		check(person.memories.add({"id": "before", "type": "old_record", "topic": "test", "text": "Прежняя запись", "strength": 30, "permanent": true, "tags": [], "created_minute": f.clock.total_minutes, "source_occurrence_id": "earlier", "provenance": {"kind": "experienced"}}), "An earlier diary entry remains available during migration")
		person.memories.blocked = true
		person.memories.changed.connect(func(id): notices.append(id))
	var previous: Array = [f.a.memories.find(), f.b.memories.find()]
	var level: int = f.registry.social_links.get_level(f.a, f.b)
	for pair in [["NEGATIVE", "NEGATIVE"], ["POSITIVE", "POSITIVE"], ["NEGATIVE", "POSITIVE"], ["POSITIVE", "NEGATIVE"], ["NEUTRAL", "NEUTRAL"]]:
		check(handle_link(f, social_fact(f, f.a, f.b, {"reaction_1": pair[0], "reaction_2": pair[1]})).status == "completed", "Every social competition event succeeds even when memory writes would refuse")
	var raised: Array = []
	f.b.skill_raised.connect(func(_id, _skill, _previous, _new): raised.append(handle_link(f, f.b.skill_result())))
	f.b.add_skill_xp(Skill.COOKING, 400)
	check(raised.size() == 1 and raised[0].status == "completed" and f.messages.size() == 6 and f.b.moodlets.get_entry("pride").modifiers.is_empty(), "Professional boasting also guarantees its existing inert pride and chat without memory")
	check(f.a.memories.attempts == 0 and f.b.memories.attempts == 0 and notices.is_empty() and [f.a.memories.find(), f.b.memories.find()] == previous, "No story event attempts a memory write, sends a memory notification or changes an existing entry")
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
			check(outcome.started.all(func(row): return row.source == "new"), "The production arc has no continuation; any eligible restart is a separate new instance")
		cleanup(f)
