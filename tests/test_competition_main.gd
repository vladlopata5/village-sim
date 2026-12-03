extends "res://tests/test_day_work_business_chat.gd"
const ProfessionType = preload("res://scripts/resident_profession.gd").Type
const Skills = preload("res://scripts/skill_type.gd").Type
const Type = preload("res://scripts/building_type.gd").Type
const Coordinates = preload("res://scripts/world_3d/world_coordinates.gd")
const Building = preload("res://scripts/building_instance.gd")

func _run() -> void:
	await work_context()
	await actual_competition()
	await departure_and_replacement()
	print("Main3D competition: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func prepare_competition_world() -> Node:
	var world := prepare_main()
	var kitchen := Building.new(&"rival_kitchen",Definition.for_type(Type.FOOD),Coordinates.to_sim(Vector3(-28,0,14)))
	world.buildings.append(kitchen)
	world._show_building(kitchen)
	return world

func start_competition(xp_a: int = 0, xp_b: int = 0) -> Node:
	var world := prepare_competition_world()
	var kitchens: Array = world.buildings.filter(func(b): return b.type == Type.FOOD and b.is_built())
	for index in 2:
		check(world.player_control.assign_workplace(world.residents[index].id,kitchens[index].id,ProfessionType.COOK),"Each cook has a registered kitchen")
		var xp: int = xp_a if index == 0 else xp_b
		if xp > 0: world.residents[index].add_skill_xp(Skills.COOKING, xp)
	world.story_director.rng.seed = single_competition_seed(world.residents.size())
	world.game_time.debug_skip_minutes(960)
	check(world.story_director.active_stories().size() == 1 and world.story_director.active_stories()[0].definition_id == "competition", "Main3D loads and launches the real production story at 23:00")
	world.game_time.debug_skip_minutes(480)
	return world

func single_competition_seed(count: int) -> int:
	var probe := RandomNumberGenerator.new()
	for value in 10000:
		probe.seed = value
		if probe.randi_range(0, count - 1) != 0: continue
		probe.randf() # Pick the definition for the first lead.
		probe.randi_range(0, 0) # The only eligible partner is resident 1.
		var starts_reversed := false
		for attempt in 8:
			if probe.randi_range(0, count - 1) == 1: starts_reversed = true
		if not starts_reversed: return value
	return -1

func work_context() -> void:
	for mode in ["no_profession", "master", "missing_workplace", "no_sites", "free_work_area", "open_site"]:
		var world := prepare_competition_world()
		var a: RefCounted = world.residents[0]
		var b: RefCounted = world.residents[1]
		if mode in ["no_sites", "open_site"]:
			for person in [a,b]: world.player_control.assign_profession(person.id,ProfessionType.BUILDER)
			if mode=="open_site":
				var site := Building.new(&"rival_site",Definition.for_type(Type.HOME),Coordinates.to_sim(Vector3(-30,0,-20)),Building.State.UNDER_CONSTRUCTION)
				world.buildings.append(site)
				world._show_building(site)
				check(site.is_structural_work() and site.work_remaining()>0,"An open project provides a construction work context")
		elif mode=="free_work_area":
			var area: RefCounted = world.work_areas.create(Coordinates.to_sim(Vector3(-30,0,-8)),Coordinates.length_to_sim(18.0))
			for person in [a,b]:
				world.player_control.assign_profession(person.id,ProfessionType.LUMBERJACK)
				check(world.player_control.assign_work_area(person.id,area.id),"Free foresters have a registered area without a workplace")
		else:
			var kitchens: Array = world.buildings.filter(func(building): return building.type==Type.FOOD and building.is_built())
			check(world.player_control.assign_workplace(a.id,kitchens[0].id,ProfessionType.COOK),"First cook has a workplace")
			check(world.player_control.assign_workplace(b.id,kitchens[1].id,ProfessionType.COOK),"Second cook has a workplace")
			if mode=="no_profession": world.player_control.assign_profession(b.id,ProfessionType.NONE)
			if mode=="missing_workplace": world.player_control.clear_work_assignment(b.id)
			if mode=="master":
				a.add_skill_xp(Skills.COOKING,3000)
				b.add_skill_xp(Skills.COOKING,3000)
		world.game_time.total_minutes=1380
		a.activity=preload("res://scripts/resident_activity.gd").Type.SLEEPING
		b.activity=preload("res://scripts/resident_activity.gd").Type.EATING
		world.story_director.rng.seed = single_competition_seed(world.residents.size())
		world._on_story_phase_changed("Ночь")
		check(world.story_director.active_stories().size()==int(mode in ["free_work_area", "open_site"]),"The real night handles work context without requiring current work activity: "+mode)
		world.free()
		await process_frame

func resolve_pair(world: Node, actor: RefCounted, other: RefCounted, rolls: Array) -> RefCounted:
	world.day_events.rng.seed = gate_seed(true)
	world.social_events.rng.rolls = rolls.duplicate()
	world.social_events.rng.cursor = 0
	world.social_events.rng.neutral_participants = [actor, other]
	return world.social_events.resolve(actor, other, SocialResult.Context.WORK)

func actual_competition() -> void:
	var world := start_competition(401, 999)
	var a: RefCounted = world.residents[0]
	var b: RefCounted = world.residents[1]
	var messages: Array = []
	world.day_events.event_committed.connect(func(context,_receipt):messages.append(preload("res://tests/day_effect_test_setup.gd").row(context)))
	var original: Dictionary = world.story_director.active_stories()[0]
	check(original.state.rank_rival_a == 1 and original.state.rank_rival_b == 1, "Actual residents can have different XP inside the shared initial rank")
	var history: int = world.chronicle.size()
	var receipts: Array = []
	var observe_rank := func(transition, skill, previous, current):
		if skill != Skills.COOKING: return
		receipts.append(b.skill_result())
		world._on_day_skill_raised(transition, skill, previous, current, weakref(b))
	b.skill_raised.connect(observe_rank)
	var expected_rng := RandomNumberGenerator.new()
	expected_rng.seed = 42
	expected_rng.randf()
	expected_rng.randf()
	world.day_events.rng.seed = 42
	check(b.add_skill_xp(Skills.COOKING, 1), "A real XP award crosses the professional rank threshold")
	check(messages.size() == 1 and messages[0][0] == b.id and messages[0][2].contains("Хвастовство"), "The confirmed skill.raised fact creates guaranteed boasting from the resident who improved")
	check(messages[0][3].story == {"definition_id":"competition","instance_id":original.instance_id} and messages[0][3].source == "story" and messages[0][3].result_type == "skill.raised" and messages[0][3].context.new_rank == 2,"Real Main3D passes the active story identity and confirmed skill details to chat")
	check(world.day_events.rng.state == expected_rng.state, "The 100-percent rank gate and one choice consume no extra or duplicate draws")
	var pride: Dictionary = b.moodlets.get_entry("pride")
	check(pride.modifiers.is_empty() and pride.expires_at_minute == world.game_time.total_minutes + 120 and pride.context.skill == "cooking" and pride.context.new_rank == 2, "New guaranteed pride preserves the existing numerical effect and context required by old stories")
	check(b.get_skill_xp(Skills.COOKING) == 1000 and b.get_skill_rank(Skills.COOKING) == 2 and world.story_director.active_stories().size() == 1, "The day bonus does not recalculate XP or immediately close the story")
	check(world.chronicle.size() == history,"Professional boasting no longer runs a second legacy event or writes chronicle")
	var prepared: Dictionary = world.story_event_catalog.prepare(receipts[0], world.story_director, world.player_control)
	check(world.day_events.handle(receipts[0], 1.0, prepared.definitions, [], prepared.guard).status == "duplicate" and messages.size() == 1, "A repeated original rank receipt cannot refresh pride or repeat the chat")
	a.add_skill_xp(Skills.LOGISTICS, 400)
	check(messages.size() == 1, "A real auxiliary rank increase never triggers the competition bonus")
	var cases: Array = [[0, 0], [100, 100], [0, 100], [100, 0], [50, 50]]
	for reverse in [false, true]:
		var actor: RefCounted = b if reverse else a
		var other: RefCounted = a if reverse else b
		for rolls in cases:
			var prior_messages: int = messages.size()
			var result := resolve_pair(world, actor, other, rolls)
			check(result != null and messages.size() == prior_messages + 1, "Every production social event works from either real actor orientation before the next night")
			check(actor.get_opinion(other.id) == result.confirmed_context().payload.opinion_after_1 and other.get_opinion(actor.id) == result.confirmed_context().payload.opinion_after_2, "Story effects do not modify the two mechanically committed opinions")
	var outsider: RefCounted = world.residents[2]
	var before: int = messages.size()
	resolve_pair(world, a, outsider, [0, 0])
	resolve_pair(world, outsider, a, [0, 0])
	check(messages.size() == before, "A real outsider contact cannot receive the pair's story in either direction")
	world.story_director.rng.seed = gate_seed(false)
	world.game_time.debug_skip_minutes(960)
	var successor: Dictionary = world.story_director.events_for(b)
	check(successor.get("definition_id") == "mentorship" and successor.instance_id != original.instance_id, "Main3D starts the production continuation at the next real night")
	check(successor.get("roles", {}).get("mentor", {}).get("instance") == b.get_instance_id() and successor.get("roles", {}).get("student", {}).get("instance") == a.get_instance_id(), "The promoted resident becomes mentor and the original rival becomes student")
	before = messages.size()
	resolve_pair(world, a, b, [50, 50])
	check(messages.back()[3].story.is_empty() and messages.back()[3].source == "background","Finished stories do not leak their identity into later backgrounds")
	check(messages.size() == before + 1 and messages.back()[3].definition_id == "social.work_business_chat", "After the story ends, the unchanged work business background is available again")
	b.skill_raised.disconnect(observe_rank)
	world.free()
	await process_frame

func departure_and_replacement() -> void:
	var world := start_competition()
	var original: RefCounted = world.residents[0]
	var messages: Array = []
	world.day_events.event_committed.connect(func(context,_receipt):messages.append(preload("res://scripts/chat_controller.gd").new().format_context(context)))
	world.player_control.unregister_resident(original.id, false)
	check(original.get_signal_connection_list("skill_raised").all(func(row): return row.callable.get_object() != world), "Departure disconnects the weak source registration immediately")
	var replacement := Data.new(original.id, "Иван", 25)
	replacement.profession = ProfessionType.COOK
	world.player_control.register_resident(replacement)
	original.add_skill_xp(Skills.COOKING, 400)
	replacement.add_skill_xp(Skills.COOKING, 400)
	check(messages.is_empty() and replacement.moodlets.get_entry("pride").is_empty(), "Neither the departed source nor a reused ID can receive the old story's skill bonus")
	world.game_time.debug_skip_minutes(960)
	check(world.story_director.active_stories().is_empty(), "The next real night terminates the original departed identity")
	world.free()
	await process_frame
