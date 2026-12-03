extends SceneTree
const Director = preload("res://scripts/night_story_director.gd")
const Person = preload("res://scripts/resident_data.gd")
const Registry = preload("res://scripts/player_control.gd")
const Clock = preload("res://scripts/game_time.gd")
const Trait = preload("res://scripts/trait_type.gd").Type
class ReentrantRegistry extends "res://scripts/player_control.gd":
	var callback: Callable
	var reads := 0
	func get_residents() -> Array:
		reads += 1
		if callback.is_valid():
			var action := callback
			callback = Callable()
			action.call()
		return super.get_residents()
var checks := 0
var failures := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)

func fixture(count: int) -> Dictionary:
	var registry := Registry.new()
	var clock := Clock.new()
	root.add_child(clock)
	clock.set_process(false)
	clock.total_minutes = 1380
	var people: Array = []
	for index in count:
		var person := Person.new("person_%d" % index, "Иван", 25)
		person.set_traits([])
		people.append(person)
		registry.register_resident(person)
	var director := Director.new()
	director.setup(registry, clock)
	director.rng.seed = 42
	return {"registry": registry, "clock": clock, "people": people, "director": director}

func definition(id: String = "sample", roles: Array = ["actor"]) -> Dictionary:
	return {"id": id, "roles": roles, "weight": 1, "max_days": 3, "start_conditions": [], "finish_conditions": [], "events": ["test.chat"], "state": {"count": 0}, "continuations": [{"story": "", "weight": 1}]}

func condition(role: String, field: String, op: String, value: Variant) -> Dictionary:
	return {"role": role, "field": field, "op": op, "value": value}

func next_night(f: Dictionary, amount: int = 1) -> void:
	f.clock.total_minutes += 1440 * amount

func run() -> void:
	capacity_and_attempts()
	roles_and_no_side_effects()
	weighted_definitions()
	endings()
	continuations()
	continuation_capacity()
	identity_and_readonly()
	calendar_and_reentry()
	reentry()
	validation()
	print("Night story director: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func capacity_and_attempts() -> void:
	var f := fixture(20)
	check(f.director.configure([definition("pair", ["actor", "other"])]), "A small story definition validates")
	var result: Dictionary = f.director.process_night()
	var active: Array = f.director.active_stories()
	check(active.size() == 5 and result.started.size() == 5 and result.attempts.size() == 5, "Five slots maximum, stop retrying a slot after success")
	var casts: Array = []
	var ids: Array = []
	for story in active:
		check(story.roles.size() == 2 and story.start_day == 1 and story.duration_days == 3, "Every story stores its cast and absolute start day")
		check(story.instance_id not in ids, "Runtime instance IDs are unique")
		ids.append(story.instance_id)
		var cast: Array = [story.roles.actor.instance, story.roles.other.instance]
		check(cast[0] != cast[1] and cast not in casts, "Roles have distinct residents and ordered casts cannot repeat")
		casts.append(cast)
	next_night(f)
	check(f.director.process_night().attempts.is_empty() and f.director.active_stories().size() == 5, "A full director does not attempt more starts")
	f.clock.free()
	f = fixture(7)
	var impossible := definition()
	impossible.start_conditions = [condition("actor", "mood", "gte", 101)]
	f.director.configure([impossible])
	result = f.director.process_night()
	check(result.attempts.size() == 10 and result.started.is_empty(), "At most two unsuccessful attempts for each of five free slots")
	for slot in 5:
		check(result.attempts.filter(func(row): return row.slot == slot).size() == 2, "The two-attempt budget belongs to each slot")
	f.clock.free()
	f = fixture(2)
	f.people[1].add_trait(Trait.GLUTTON)
	var specific := definition()
	specific.start_conditions = [condition("actor", "traits", "has", "GLUTTON")]
	f.director.configure([specific])
	var probe := RandomNumberGenerator.new()
	for seed_value in 10000:
		probe.seed = seed_value
		if probe.randi_range(0, 1) == 0 and probe.randi_range(0, 1) == 1:
			f.director.rng.seed = seed_value
			break
	result = f.director.process_night()
	check(result.attempts[0].status == "no_match" and result.attempts[1].status == "started" and result.attempts[1].slot == 0, "A second lead draw can start the same slot after the first lead failed")
	f.clock.free()

func roles_and_no_side_effects() -> void:
	var f := fixture(3)
	f.people[0].add_trait(Trait.GLUTTON)
	f.people[1].add_trait(Trait.SOCIABLE)
	var story := definition("three", ["actor", "any", "special"])
	story.start_conditions = [condition("actor", "traits", "has", "GLUTTON"), condition("special", "traits", "has", "SOCIABLE"), condition("any", "need.hunger", "lte", 100)]
	f.director.configure([story])
	var before: Array = []
	for person in f.people:
		before.append([person.mood, person._skill_xp.duplicate(true), person.moodlets.find(), person._relationships.duplicate()])
	# Pick the only possible lead. The unconstrained second role must not steal special.
	var probe := RandomNumberGenerator.new()
	for value in 100:
		probe.seed = value
		if probe.randi_range(0, 2) == 0:
			f.director.rng.seed = value
			break
	check(f.director.process_night().started.size() == 1, "A feasible three-person cast starts without an EventEngine")
	var active: Dictionary = f.director.active_stories()[0]
	check(active.roles.actor.id == f.people[0].id and active.roles.special.id == f.people[1].id and active.roles.any.id == f.people[2].id, "Random assignments preserve a feasible completion for the remaining roles")
	for index in f.people.size():
		var person: RefCounted = f.people[index]
		check(before[index] == [person.mood, person._skill_xp.duplicate(true), person.moodlets.find(), person._relationships.duplicate()], "Director changes no gameplay data, memory or moodlets")
	check(f.registry.social_links.get_level(f.people[0], f.people[1]) == 0, "No link-level effects")
	f.clock.free()

func weighted_definitions() -> void:
	var f := fixture(12)
	f.people[0].add_trait(Trait.GLUTTON)
	f.people[1].add_trait(Trait.SOCIABLE)
	var rare := definition("one_cast", ["actor", "other"])
	var common := definition("many_casts", ["actor", "other"])
	rare.start_conditions = [condition("actor", "traits", "has", "GLUTTON"), condition("other", "traits", "has", "SOCIABLE")]
	common.start_conditions = [condition("actor", "traits", "has", "GLUTTON")]
	common.weight = 3
	var counts: Array = [0, 0]
	var companions: Dictionary = {}
	var probe := RandomNumberGenerator.new()
	var samples := 0
	for value in 100000:
		probe.seed = value
		if probe.randi_range(0, 11) != 0: continue
		var expected: String = "one_cast" if probe.randf() < 0.25 else "many_casts"
		var director := Director.new()
		director.setup(f.registry, f.clock)
		director.configure([rare, common])
		director.rng.seed = value
		var result: Dictionary = director.process_night()
		check(not result.started.is_empty() and result.started[0].definition_id == expected, "One ticket per feasible definition, with exact author weights, regardless of cast count")
		if expected == "many_casts": companions[director.active_stories()[0].roles.other.id] = true
		counts[int(expected == "many_casts")] += 1
		samples += 1
		if samples == 400: break
	check(samples == 400 and absf(float(counts[0]) / samples - 0.25) < 0.07, "Statistical 1:3 selection is not multiplied by eleven common casts")
	check(companions.size() == 11, "Random casting actually reaches every suitable secondary actor")
	print("NIGHT_STORY_WEIGHTS ", JSON.stringify({"samples": samples, "weights": [1, 3], "cast_counts": [1, 11], "selected": counts}))
	f.clock.free()

func continuation_capacity() -> void:
	# Finish five stories, then keep five continuation slots without sharing actors.
	var f := fixture(10)
	var first := definition("first", ["actor", "other"])
	first.max_days = 1
	first.continuations = [{"story": "follow", "weight": 1}, {"story": "", "weight": 1}]
	var follow := definition("follow", ["actor", "other"])
	follow.weight = 0
	f.director.configure([first, follow])
	f.director.process_night()
	var previous: Array = f.director.active_stories()
	var probe_all := RandomNumberGenerator.new()
	for value in 10000:
		probe_all.seed = value
		var all_continue := true
		for index in 5:
			if probe_all.randf() >= 0.5: all_continue = false
		if all_continue:
			f.director.rng.seed = value
			break
	next_night(f)
	var continued: Dictionary = f.director.process_night()
	check(continued.finished.size() == 5 and continued.started.size() == 5 and continued.attempts.is_empty(), "All five continuation slots are filled before considering ordinary starts")
	var current: Array = f.director.active_stories()
	for index in 5:
		check(current[index].roles == previous[index].roles and current[index].definition_id == "follow", "Each continuation keeps its own actors; no cross-story theft")
	f.clock.free()

func endings() -> void:
	var f := fixture(1)
	var story := definition()
	story.max_days = 2
	story.start_conditions = [condition("actor", "need.hunger", "lte", 50)]
	story.finish_conditions = [condition("actor", "need.hunger", "gte", 80), {"field": "elapsed_days", "op": "gte", "value": 2}]
	f.people[0].hunger = 0
	f.director.configure([story])
	f.director.process_night()
	next_night(f)
	check(f.director.process_night().finished.is_empty(), "A multi-day story remains active before its maximum duration")
	f.people[0].hunger = 90
	next_night(f)
	var result: Dictionary = f.director.process_night()
	check(result.finished.size() == 1 and result.finished[0].reasons == ["duration", "condition:0", "condition:1"], "All simultaneous duration and condition reasons are recorded")
	check(f.director.active_stories().is_empty() and f.director.events_for(f.people[0]).is_empty(), "An ended arc releases its actor and events")
	f.clock.free()

	f = fixture(1)
	story = definition()
	story.start_conditions = [condition("actor", "traits", "has", "GLUTTON")]
	story.finish_conditions = [condition("actor", "need.fatigue", "gte", 70)]
	f.people[0].add_trait(Trait.GLUTTON)
	f.director.configure([story])
	f.director.process_night()
	f.people[0].remove_trait(Trait.GLUTTON)
	f.people[0].fatigue = 70
	next_night(f)
	result = f.director.process_night()
	check(result.finished[0].reasons == ["condition:0"], "Any one finish condition is sufficient before the duration limit")
	f.clock.free()

func continuations() -> void:
	for allow in [false, true]:
		var branch_fixture := fixture(2)
		var branch_first := definition("first", ["actor", "other"])
		var branch_follow := definition("follow", ["actor", "other"])
		branch_first.max_days = 1
		branch_first.start_conditions = [condition("actor", "traits", "has", "GLUTTON")]
		branch_first.continuations = [{"story": "follow", "weight": 1}, {"story": "", "weight": 1}]
		branch_follow.weight = 0 # Continuation-only; never an ordinary start ticket.
		branch_follow.events = ["test.follow"]
		branch_fixture.people[0].add_trait(Trait.GLUTTON)
		branch_first.start_conditions.append(condition("other", "traits", "has", "SOCIABLE"))
		branch_fixture.people[1].add_trait(Trait.SOCIABLE)
		branch_fixture.director.configure([branch_first, branch_follow])
		branch_fixture.director.process_night()
		var old: Dictionary = branch_fixture.director.active_stories()[0]
		for person in branch_fixture.people: person.remove_trait(Trait.GLUTTON)
		var probe := RandomNumberGenerator.new()
		for value in 1000:
			probe.seed = value
			if (probe.randf() < 0.5) == allow:
				branch_fixture.director.rng.seed = value
				break
		next_night(branch_fixture)
		var result: Dictionary = branch_fixture.director.process_night()
		check(result.finished.size() == 1 and result.started.size() == int(allow), "Weighted continuation competes with the mandatory end-of-arc ticket")
		if allow:
			var continued_story: Dictionary = branch_fixture.director.active_stories()[0]
			check(continued_story.definition_id == "follow" and continued_story.instance_id != old.instance_id and continued_story.roles == old.roles and continued_story.start_day == 2, "Continuation occupies the released slot with a new instance and the same fitting actors")
			check(continued_story.events == ["test.follow"] and result.started[0].source == "continuation", "Followup fixes its own event set and is not processed twice this night")
		else: check(branch_fixture.director.active_stories().is_empty(), "Choosing no continuation ends the arc")
		branch_fixture.clock.free()
	# A non-fitting prior actor is released; a feasible new actor fills the missing role.
	var f := fixture(3)
	var first := definition("first", ["actor", "other"])
	first.start_conditions = [condition("actor", "traits", "has", "GLUTTON"), condition("other", "traits", "has", "SOCIABLE")]
	first.max_days = 1
	first.continuations = [{"story": "follow", "weight": 1}, {"story": "", "weight": 1}]
	var follow := definition("follow", ["actor", "other"])
	follow.weight = 0
	follow.start_conditions = [condition("other", "traits", "has", "SOCIABLE")]
	f.people[0].add_trait(Trait.GLUTTON)
	f.people[1].add_trait(Trait.SOCIABLE)
	f.director.configure([first, follow])
	f.director.rng.seed = _first_lead_seed(3)
	f.director.process_night()
	f.people[0].remove_trait(Trait.GLUTTON)
	f.people[1].remove_trait(Trait.SOCIABLE)
	f.people[2].add_trait(Trait.SOCIABLE)
	f.director.rng.seed = _continuation_seed()
	next_night(f)
	f.director.process_night()
	var active: Dictionary = f.director.active_stories()[0]
	check(active.roles.actor.id == f.people[0].id and active.roles.other.id == f.people[2].id and f.director.events_for(f.people[1]).is_empty(), "Keep the fitting role and randomly fill only the missing suitable role")
	f.clock.free()
	f = fixture(1)
	first = definition("first")
	first.start_conditions = [condition("actor", "traits", "has", "GLUTTON")]
	first.max_days = 1
	first.continuations = [{"story": "follow", "weight": 100}, {"story": "", "weight": 1}]
	follow = definition("follow", ["actor", "other"])
	follow.weight = 0
	f.people[0].add_trait(Trait.GLUTTON)
	f.director.configure([first, follow])
	f.director.process_night()
	f.people[0].remove_trait(Trait.GLUTTON)
	next_night(f)
	check(f.director.process_night().started.is_empty(), "An impossible continuation is excluded even at a large weight")
	f.clock.free()

func _first_lead_seed(count: int) -> int:
	var probe := RandomNumberGenerator.new()
	for value in 1000:
		probe.seed = value
		if probe.randi_range(0, count - 1) == 0: return value
	return 0

func _continuation_seed() -> int:
	var probe := RandomNumberGenerator.new()
	for value in 1000:
		probe.seed = value
		if probe.randf() < 0.5: return value
	return 0

func identity_and_readonly() -> void:
	var f := fixture(1)
	var story := definition()
	story.start_conditions = [condition("actor", "traits", "has", "GLUTTON")]
	f.people[0].add_trait(Trait.GLUTTON)
	f.director.configure([story])
	f.director.process_night()
	story.events.append("test.late")
	story.state.count = 99
	var active: Array = f.director.active_stories()
	var offer: Dictionary = f.director.events_for(f.people[0])
	check(active.is_read_only() and active[0].is_read_only() and active[0].roles.actor.is_read_only() and offer.events.is_read_only(), "All public containers are recursively read-only")
	var owned: Array = active.duplicate(true)
	owned[0].events.clear()
	check(f.director.active_stories()[0].events == ["test.chat"] and f.director.active_stories()[0].state.count == 0, "Input changes and caller-owned copies cannot change a running story")
	check(not f.director.configure([]), "Definitions cannot be replaced while stories are active")
	var original: RefCounted = f.people[0]
	f.registry.unregister_resident(original.id, false)
	var replacement := Person.new(original.id, "Иван", 25)
	f.registry.register_resident(replacement)
	check(f.director.events_for(replacement).is_empty() and f.director.events_for(original).is_empty(), "Neither a departed actor nor a replacement with the same ID receives the old story")
	check(f.director.active_stories().size() == 1, "Departure does not run an extra daytime story pass")
	next_night(f)
	var result: Dictionary = f.director.process_night()
	check(result.finished[0].reasons == ["participant_unavailable:actor"] and f.director.active_stories().is_empty(), "Departure ends the story next night, using the stored identity")
	f.clock.free()

func calendar_and_reentry() -> void:
	var f := fixture(8)
	f.director.configure([definition()])
	f.clock.total_minutes = 600
	var state: int = f.director.rng.state
	check(f.director.process_night().status == "not_night" and f.director.rng.state == state, "Daytime calls perform no pass and consume no RNG")
	f.clock.total_minutes = 1380
	f.director.process_night()
	var active: Array = f.director.active_stories()
	state = f.director.rng.state
	for minute in [1380, 1439, 1440, 1799]:
		f.clock.total_minutes = minute
		check(f.director.process_night().status == "already_processed" and f.director.rng.state == state and f.director.active_stories() == active, "Repeated calls and midnight are the same reserved night")
	f.clock.total_minutes = 1800
	check(f.director.process_night().status == "not_night", "06:00 is outside the night")
	f.clock.total_minutes = 1380 + 10 * 1440
	var result: Dictionary = f.director.process_night()
	check(result.finished.size() == 5 and result.night == 11, "A time jump checks elapsed days once against current state, without fabricated past passes")
	f.clock.total_minutes = 1380
	check(f.director.process_night().status == "already_processed", "Rewinding the clock cannot replay an earlier night")
	f.clock.free()

func reentry() -> void:
	var registry := ReentrantRegistry.new()
	var clock := Clock.new()
	root.add_child(clock)
	clock.set_process(false)
	clock.total_minutes = 1380
	registry.register_resident(Person.new("one", "Иван", 25))
	var director := Director.new()
	director.setup(registry, clock)
	director.configure([definition()])
	var nested: Array = []
	registry.callback = func(): nested.append(director.process_night().status)
	director.process_night()
	check(nested == ["busy"] and director.active_stories().size() == 1 and registry.reads == 1, "A reentrant callback cannot start a second nightly pass")
	director.process_night()
	check(registry.reads == 1, "Repeated night processing does not even enumerate residents again")
	clock.free()

func validation() -> void:
	var f := fixture(2)
	for scenario in ["no_none", "zero_none", "missing_target", "roles", "condition", "field_type", "duration", "state", "chance", "nan"]:
		var story := definition()
		match scenario:
			"no_none": story.continuations = []
			"zero_none": story.continuations[0].weight = 0
			"missing_target": story.continuations.append({"story": "missing", "weight": 1})
			"roles": story.roles = ["actor", "actor"]
			"condition": story.start_conditions = [condition("missing", "mood", "gte", 0)]
			"field_type": story.start_conditions = [{"role": "actor", "field": 4, "op": "eq", "value": 1}]
			"duration": story.max_days = 0
			"state": story.state = {"nested": {"not": "small"}}
			"chance": story["chance"] = 0.5
			"nan": story.weight = NAN
		check(not f.director.configure([story]), "Malformed or unsupported story data fails before a night pass: " + scenario)
	check(f.director.configure([]), "An empty catalog is valid and independent of EventEngine")
	check(f.director.process_night().started.is_empty(), "No definitions create no stories")
	f.clock.free()
