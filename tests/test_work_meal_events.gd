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

func legacy_combinations(context_index: int) -> Array:
	# Five simple chat-only definitions now belong to DayEventProcessor.
	var migrated: Array = [3, 4, 5] if context_index == 0 else [3, 4]
	return range(9).filter(func(index): return index not in migrated)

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

func owners_for(combination: int) -> Array:
	return ["actor","other"] if combination in [0,8] else ["actor"] if combination==1 else ["other"] if combination==2 else []

func _run() -> void:
	catalog_and_scope()
	outcomes_and_replay()
	atomic_records()
	competition_with_existing()
	await live_work()
	await live_meal()
	print("WORK/MEAL events: %d checks, %d failures"%[checks,failures])
	quit(int(failures!=0))

func catalog_and_scope() -> void:
	var service:=Service.new()
	var definitions: Array=service.catalog.definitions_for("social.resolved")
	check(definitions.filter(func(d):return d.id.begins_with(PREFIXES[0]) or d.id.begins_with(PREFIXES[1])).size()==18,"Exactly nine definitions per context are loaded by the production service")
	check(service.selector._chances["social.resolved"]==.5,"The production gate remains 50 percent")
	service.free()
	var new_definitions: Array=JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/social_work_meal.json")).definitions
	for context_index in 2:
		for combination in legacy_combinations(context_index):
			var matrix_fixture:=fixture()
			matrix_fixture.social.rng.rolls=REACTIONS[combination].duplicate()
			check(matrix_fixture.service.catalog.load_data({"definitions":new_definitions},matrix_fixture.service.facts),"The entire new catalog validates together")
			check(fire_story(matrix_fixture,context_index).definition_id==story_id(context_index,combination),"Each ordered reaction pair matches its unique WORK or MEAL story")
			check(matrix_fixture.service.selector.run(matrix_fixture.service.last_occurrence()).eligible==[story_id(context_index,combination)],"No two new stories overlap on one context/reaction combination")
			cleanup(matrix_fixture)
	for context_index in 2:
		for combination in legacy_combinations(context_index):
			var f:=story(context_index,combination)
			var definition:=definition_for(f,story_id(context_index,combination))
			check(definition.weight==1 and not definition.has("cooldown") and not definition.has("limits"),"One ordinary ticket; no new cooldown or frequency limits")
			check(definition.params.chat_text.size()==5 and definition.text.chronicle.size()==5,"Five chat and five chronicle variants")
			check(definition.effects.size()==1 and definition.effects[0].op=="chat.say" and definition.effects[0].owner.role==SPEAKERS[combination] and definition.effects[0].chance==1,"One resident's first-person message, with the incident's actual perspective")
			check(definition.params.get("memory_text",[]).size()==(5 if combination in [0,1,2,8] else 0),"Only the eight requested stories have five memory variants")
			cleanup(f)
			for other_context in SocialResult.Context.values():
				if other_context==(SocialResult.Context.WORK if context_index==0 else SocialResult.Context.MEAL):continue
				f=story(context_index,combination)
				var result: RefCounted=f.social.resolve(f.a,f.b,other_context,["EATING"],["EATING"])
				check(f.service.replay(result.confirmed_context().occurrence_id).status=="no_match" and f.service.chronicle.size()==0,"Context mismatch has no event, chat or chronicle")
				cleanup(f)
			f=story(context_index,combination)
			f.social.rng.rolls=REACTIONS[(combination+1)%9].duplicate()
			check(fire_story(f,context_index).status=="no_match","Another ordered reaction combination cannot select this story")
			cleanup(f)
	# Neither an eating worker nor a non-eating visitor is sufficient by itself.
	for side in 2:
		for combination in legacy_combinations(1):
			var f:=story(1,combination)
			var a: Array=["EATING","VISITOR"] if side==1 else ["WORKING","WORKER"]
			var b: Array=["EATING","VISITOR"] if side==0 else ["TALKING","VISITOR"]
			check(fire_story(f,1,a,b).status=="no_match" and f.service.chronicle.size()==0,"New MEAL stories require both original EATING tags, not just presence in the building")
			cleanup(f)
	# WORK explicitly permits worker + visitor, rather than assuming colleagues.
	for combination in legacy_combinations(0):
		var f:=story(0,combination)
		check(fire_story(f,0,["WORKING","WORKER"],["EATING","VISITOR"]).status=="completed","A working actor can meet a non-colleague visitor")
		cleanup(f)

func outcomes_and_replay() -> void:
	for context_index in 2:
		for combination in legacy_combinations(context_index):
			var owners:=owners_for(combination)
			for mask in (1<<owners.size()):
				var f:=story(context_index,combination)
				var rolls: Array=[0.0]
				for index in owners.size():rolls.append(.499999 if mask&(1<<index) else .5)
				f.service.executor.rng.values=rolls
				var messages: Array=[]
				f.service.resident_message.connect(func(id,name,text):messages.append([id,name,text]))
				var xp_a: Dictionary=f.a._skill_xp.duplicate(true);var xp_b: Dictionary=f.b._skill_xp.duplicate(true)
				var result:=fire_story(f,context_index)
				check(result.status=="completed" and result.definition_id==story_id(context_index,combination) and f.service.chronicle.size()==1,"One mandatory world record in every outcome, including no private effects")
				var sender: RefCounted=f.a if SPEAKERS[combination]=="actor" else f.b
				check(messages.size()==1 and messages[0][0]==sender.id and messages[0][1]==sender.resident_name and not messages[0][2].is_empty(),"One correctly attributed resident message")
				for index in 2:
					var person: RefCounted=f.a if index==0 else f.b
					var target: RefCounted=f.b if index==0 else f.a
					var owner: String="actor" if index==0 else "other"
					var slot: int=owners.find(owner)
					var remembered: bool=slot>=0 and bool(mask&(1<<slot))
					var records: Array=person.memories.find()
					check(records.size()==int(remembered),"Independent exact 50-percent memory result per eligible side")
					if remembered:
						var record: Dictionary=records[0]
						check(record.target.id==target.id and record.strength==30 and record.topic=="social" and record.provenance.kind=="experienced" and not record.permanent and record.context.interaction==["WORK","MEAL"][context_index],"Standard owned memory retains target, context, strength and provenance")
						check(record.tags==["social","positive" if combination in [0,1] else "negative"] and record.type==("pleasant_interaction" if combination in [0,1] else "unpleasant_interaction"),"General memory conditions can use the existing positive/negative tags")
					var has_moodlet: bool=remembered and combination in [0,8]
					check(person.moodlets.size()==int(has_moodlet),"Moodlet exists exactly when that side received its paired memory")
					if has_moodlet:
						var entry: Dictionary=person.moodlets.find()[0]
						check(entry.type==("pleasant_company" if combination==0 else "irritation") and entry.target.id==target.id and entry.expires_at_minute==755 and entry.modifiers==[{"channel":"mood.offset","value":10.0 if combination==0 else -10.0}],"Unchanged existing moodlet: signed ten and 120 minutes, never angry")
					var reaction: int=REACTIONS[combination][index]
					check(person.get_opinion(target.id)==(-1 if reaction==0 else 1 if reaction==100 else 0),"Only the ordinary directed reaction changes opinion")
				check(f.a._skill_xp==xp_a and f.b._skill_xp==xp_b and result.effects.all(func(e):return e.op in ["chat.say","memory.add","moodlet.add"]),"Narrative adds neither XP, opinion effects nor productive work")
				var token: String=f.service.last_occurrence().occurrence_id
				var before: Array=[f.a.memories.find(),f.b.memories.find(),f.a.moodlets.find(),f.b.moodlets.find(),f.service.chronicle.entries()]
				var draws: int=f.service.executor.rng.draws
				f.clock.total_minutes+=10;f.service.replay(token);f.service.executor.publish(token)
				check(draws==f.service.executor.rng.draws and messages.size()==1 and before==[f.a.memories.find(),f.b.memories.find(),f.a.moodlets.find(),f.b.moodlets.find(),f.service.chronicle.entries()],"Replay cannot repeat chat, refresh moodlets or append records")
				cleanup(f)

func atomic_records() -> void:
	for context_index in 2:
		for combination in [0,8]:
			for late in [false,true]:
				var failed_fixture:=story(context_index,combination)
				var refusing:=RejectingStore.new("b");refusing.reject_after=1 if late else 0;failed_fixture.b.moodlets=refusing
				var notices: Array=[];var messages: Array=[]
				for store in [failed_fixture.a.memories,failed_fixture.b.memories,failed_fixture.a.moodlets,failed_fixture.b.moodlets]:store.changed.connect(func(id):notices.append(id))
				failed_fixture.service.resident_message.connect(func(id,name,text):messages.append([id,name,text]))
				check(fire_story(failed_fixture,context_index).status=="prepare_failed" and notices.is_empty() and messages.is_empty() and failed_fixture.service.chronicle.size()==0,"Early/late store refusal prevents chat, world history and every private effect")
				check(failed_fixture.a.memories.size()+failed_fixture.b.memories.size()+failed_fixture.a.moodlets.size()+failed_fixture.b.moodlets.size()==0,"A failed paired moodlet never leaves an orphan memory on either side")
				cleanup(failed_fixture)
			var f:=story(context_index,combination)
			var observations: Array=[]
			f.a.memories.changed.connect(func(_id):
				observations.append([f.a.memories.size(),f.b.memories.size(),f.a.moodlets.size(),f.b.moodlets.size(),f.service.chronicle.size(),f.service.completed_events().size()]))
			check(fire_story(f,context_index).status=="completed" and observations==[[1,1,1,1,1,1]],"Callbacks observe the entire transaction, including both sides")
			var first_minute: int=f.clock.total_minutes
			f.clock.total_minutes+=1
			f.service.executor.rng=SequenceRng.new()
			check(fire_story(f,context_index).status=="completed" and f.service.chronicle.size()==2 and f.a.moodlets.size()==1 and f.a.moodlets.find()[0].expires_at_minute==first_minute+121,"Distinct new fact has no cooldown and refreshes the existing singleton")
			cleanup(f)

func competition_with_existing() -> void:
	for context_index in 2:
		var f:=fixture()
		f.social.rng.rolls=[100,100]
		f.rng.value=0
		var result:=fire_story(f,context_index,["EATING","VISITOR"],["EATING","VISITOR"])
		var selection: Dictionary=f.service.selector.run(f.service.last_occurrence())
		var expected: Array=["social.warm_sympathy",story_id(context_index,0)]
		expected.sort()
		check(selection.eligible==expected,"The new weight-one story competes with the unchanged old weight-one sympathy")
		check(result.definition_id==expected[0] and f.service.completed_events().size()==1,"Low weighted draw chooses the first stable ticket, not a second followup")
		cleanup(f)
		f=fixture();f.social.rng.rolls=[100,100];f.rng.value=1.0
		result=fire_story(f,context_index)
		check(result.definition_id==expected[-1] and f.service.completed_events().size()==1,"High weighted draw chooses the other equal-weight ticket once")
		cleanup(f)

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

func live_social_count(scene: Node) -> int:
	return scene.game_events.completed_events().values().filter(func(event):return event.definition_id.begins_with("social.")).size()

func enable_live(scene: Node, id: String) -> void:
	var definition: Dictionary=scene.game_events.catalog.definitions_for("social.resolved").filter(func(d):return d.id==id)[0]
	check(scene.game_events.catalog.load_data({"definitions":[definition]},scene.game_events.facts),"Real scene uses the production JSON definition")
	scene.game_events.selector.set_chance("social.resolved",1)
	scene.game_events.selector.rng=CountingRng.new();scene.game_events.executor.rng=SequenceRng.new()
	scene.social_contacts.operation_rng=CountingRng.new();scene.social_contacts.participant_rng=CountingRng.new()
	scene.social_events.enabled=true;scene.social_events.rng=SocialRng.new();scene.social_events.rng.rolls=[100,100]

func live_work() -> void:
	var scene:=live_scene()
	var worker: Node=scene.resident_runtimes[0];var visitor: Node=scene.resident_runtimes[1]
	visitor.data.hunger=80
	check(visitor.needs.try_eat(8000),"Visitor starts a real reserved meal")
	arrive(visitor)
	check(visitor.data.activity==Activity.Type.EATING,"Visitor eats at a separate allowed dining place")
	scene.kitchen_data.resources.add(Goods.MUSHROOM,1)
	check(scene.kitchen_data.consumable_receivers[&"fuel"].reserve_in(Goods.LOG,1) and scene.kitchen_data.consumable_receivers[&"fuel"].add_reserved(Goods.LOG,1),"Real fuel receiver supplies the normal recipe")
	check(scene.player_control.assign_workplace(worker.data.id,scene.kitchen_data.id,Professions.COOK),"Native assignment makes one cook, not a fictional WORKING state")
	enable_live(scene,story_id(0,0))
	check(worker.recipe_work.request_work(),"Normal recipe controller accepts and reserves a real batch")
	arrive(worker)
	check(worker.recipe_work.phase==worker.recipe_work.Phase.WORKING and live_social_count(scene)==0,"Cook starts normally; a diner at another building is not a WORK partner")
	check(visitor.needs.meal_location_id()==&"meal_dining" and worker.recipe_work.batch.progress==0,"Food source does not create fictional shared social presence")

	scene.game_time.debug_skip_minutes(30)
	check(scene.kitchen_data.resources.get_amount(Goods.FRIED_MUSHROOM)==2 and worker.data.get_skill_xp(Skill.Type.COOKING)==4 and worker.data.get_skill_xp(Skill.Type.CRAFTING)==0,"Ordinary 30-minute production and existing XP complete unchanged")
	scene.free();await process_frame

func live_meal() -> void:
	var scene:=live_scene()
	var first: Node=scene.resident_runtimes[0];var second: Node=scene.resident_runtimes[1]
	for actor in [first,second]:actor.data.hunger=80
	check(first.needs.try_eat(8000),"First diner reserves a normal meal")
	arrive(first)
	enable_live(scene,story_id(1,0))
	var chronicle_before: int=scene.game_events.chronicle.size()
	var messages_before: int=scene.social_feed.messages.size()
	check(second.needs.try_eat(8000),"Second diner reserves a separate actual meal")
	arrive(second)
	check(first.data.activity==Activity.Type.EATING and second.data.activity==Activity.Type.EATING and live_social_count(scene)==1,"The actual eating hook selects one new MEAL story for two real diners")
	check(scene.kitchen_data.resources.get_amount(Goods.FOOD)==2 and first.needs._minutes_left==30 and second.needs._minutes_left==30,"Only two real meal purchases; event does not transfer food or shorten eating")
	check(scene.game_events.chronicle.size()==chronicle_before+1 and scene.social_feed.messages.size()==messages_before+1,"The live scene displays one chronicle and one resident message")
	# Real runtime already connects need recovery before meal completion.
	scene.game_time.debug_skip_minutes(30)
	check(first.data.hunger==20 and second.data.hunger==20 and scene.kitchen_data.resources.get_amount(Goods.FOOD)==2,"Both ordinary meals finish without narrative resource changes")
	scene.free();await process_frame
