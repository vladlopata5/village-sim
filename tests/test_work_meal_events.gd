extends "res://tests/test_event_catalog_content.gd"
const Renderer = preload("res://scripts/event_text_renderer.gd")
const PREFIXES := ["social.work_", "social.meal_"]
const SUFFIXES := [
	["pleasant_encounter","kind_word","failed_praise","useful_hint","business_chat","extra_questions","ill_timed_joke","in_the_way","argument"],
	["pleasant_company","treat","persistent_host","funny_story","quiet_lunch","awkward_question","failed_joke","bad_manners","last_piece"]]
const REACTIONS := [[100,100],[100,50],[100,0],[50,100],[50,50],[50,0],[0,100],[0,50],[0,0]]
const SPEAKERS := ["actor","actor","other","other","actor","other","actor","actor","actor"]
const Goods = preload("res://scripts/resource_type.gd").Type
const Professions = preload("res://scripts/resident_profession.gd").Type

func story_id(context_index: int, combination: int) -> String:
	return PREFIXES[context_index]+SUFFIXES[context_index][combination]

func story(context_index: int, combination: int) -> Dictionary:
	var f := fixture([Data.new("a","Анна",25),Data.new("b","Степан",30)])
	f.a.grammatical_gender=Traits.GrammaticalGender.FEMININE
	only(f,story_id(context_index,combination))
	f.social.rng.rolls=REACTIONS[combination].duplicate()
	return f

func fire_story(f: Dictionary, context_index: int, tags_a: Array=["EATING","VISITOR"], tags_b: Array=["EATING","VISITOR"]) -> Dictionary:
	var context: int=SocialResult.Context.WORK if context_index==0 else SocialResult.Context.MEAL
	var result: RefCounted=f.social.resolve(f.a,f.b,context,tags_a,tags_b,&"shared_building")
	check(result!=null,"Active real pair publishes one confirmed social fact")
	return f.service.replay(result.confirmed_context().occurrence_id) if result!=null else {"status":"invalid_fixture"}

func _run() -> void:
	var raw: Array = JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/social_work_meal.json")).definitions
	check(raw.size() == 18 and raw.all(func(d): return not d.enabled), "All eighteen WORK/MEAL definitions remain in archive and cannot execute")
	for context_index in 2:
		for combination in 9:
			for eating in [false, true]:
				var f := story(context_index, combination)
				var messages: Array = []
				f.service.resident_message.connect(func(id, name, text): messages.append([id, name, text]))
				var tags: Array = ["EATING", "VISITOR"] if eating else ["WORKING"]
				var result := fire_story(f, context_index, tags, tags)
				check(result.status == "no_match" and f.service.completed_events().is_empty() and messages.is_empty() and f.service.chronicle.size() == 0, "Even matching production reactions and confirmed tags cannot execute an archived story")
				check(f.a.moodlets.size() + f.b.moodlets.size() == 0 and f.a.get_opinion(f.b.id) == (-1 if REACTIONS[combination][0] == 0 else 1 if REACTIONS[combination][0] == 100 else 0), "Only ordinary directed reactions remain, without archived moodlets or bonuses")
				var draws: int = f.service.executor.rng.draws
				f.service.replay(f.service.last_occurrence().occurrence_id)
				check(f.service.executor.rng.draws == draws and messages.is_empty(), "Duplicate receipt cannot revive an archived definition")
				cleanup(f)
	print("Archived WORK/MEAL: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func live_scene() -> Node:
	var scene=load("res://scenes/main_3d.tscn").instantiate()
	root.add_child(scene)
	scene.game_time.set_process(false);scene.game_logger.console_enabled=false
	scene.game_time.total_minutes=420;scene.social_events.enabled=false
	for actor in scene.resident_runtimes:
		actor.decision._deciding=true;actor.view.set_physics_process(false)
		actor.data.set_traits([])
		actor.intents.abort_current(actor.intents.current_intent)
		actor.schedule._phase="День"
		for need in actor.data.needs.values():need.value=0
		scene.player_control.assign_profession(actor.data.id,Professions.NONE)
	for building in scene.buildings:building.resources.try_take(Goods.FOOD,building.resources.get_available_amount(Goods.FOOD))
	var kitchen=preload("res://scripts/building_instance.gd").new(&"live_kitchen",preload("res://scripts/building_definition.gd").for_type(preload("res://scripts/building_type.gd").Type.FOOD),preload("res://scripts/world_3d/world_coordinates.gd").to_sim(Vector3(-18,0,5)))
	scene.buildings.append(kitchen);scene._show_building(kitchen)
	scene.kitchen_data.resources.add(Goods.FOOD,4)
	var dining=preload("res://scripts/building_instance.gd").new(&"meal_dining",preload("res://scripts/building_definition.gd").for_type(preload("res://scripts/building_type.gd").Type.DINING_HALL),preload("res://scripts/world_3d/world_coordinates.gd").to_sim(Vector3(-10,0,16)))
	scene.buildings.append(dining);scene._show_building(dining)
	return scene

func arrive(actor: Node) -> void:
	for step in range(12000):
		if not actor.view.movement.is_moving() or actor.view._waiting:break
		actor.view._physics_process(.05)
