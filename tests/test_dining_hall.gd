extends "res://tests/test_outdoor_meal.gd"
const Profession = preload("res://scripts/resident_profession.gd").Type
const Unlocks = preload("res://scripts/building_unlocks.gd")
const Layouts = preload("res://scripts/world_3d/building_layouts_3d.gd")
const Slot = preload("res://scripts/world_3d/building_slot_3d.gd")

func place(world: Node, type: int, point: Vector3) -> RefCounted:
	var data=B.new(StringName("dining_%d"%world.buildings.size()),Def.for_type(type),C.to_sim(point))
	world.buildings.append(data);world._show_building(data)
	return data
func pickup(actor: Node) -> void:
	for step in range(12000):
		if actor.needs._food_received or actor.view._waiting or not actor.view.movement.is_moving():break
		actor.view._physics_process(.05)
func run() -> void:
	var definition=Def.for_type(T.DINING_HALL)
	check(definition.construction_requirements=={R.LOG:6,R.STONE:2,R.STRAW:4} and definition.construction_work_required==240 and definition.validate_construction_stages(),"Dining costs and stages")
	check(definition.visitor_capacity==6 and definition.porter_capacity==1 and definition.worker_capacity==0 and definition.production_recipes.is_empty(),"Six ordinary seats, one porter, no production")
	check(Unlocks.new().is_unlocked(T.DINING_HALL) and not Def.for_type(T.FOOD).allows_eating and Def.for_type(T.GAZEBO).allows_eating,"Initial availability and explicit eating capability")
	var layout=Layouts.create(definition)
	check(Layouts.validate(layout,definition),"Dining layout matches gameplay capacities");layout.free()
	var stock=B.new(&"capacity",definition,Vector2.ZERO).resources
	check(stock.add(R.FOOD,8) and stock.add(R.BREAD,8) and stock.reserve_in(R.FRIED_MUSHROOM,4),"Different ready foods share current tier capacity")
	check(not stock.add(R.FOOD,1) and not stock.reserve_in(R.BREAD,1) and not stock.add(R.MUSHROOM,1),"Incoming promises fill twenty shared places; raw food rejected")
	for kind in [T.DINING_HALL,T.GAZEBO]:
		var world=fixture();var actor: Node=world.resident_runtimes[1]
		var dining=place(world,T.DINING_HALL,Vector3(-10,0,16))
		var gazebo: RefCounted=place(world,T.GAZEBO,Vector3(-17,0,16)) if kind==T.GAZEBO else null
		dining.resources.add(R.FOOD,2)
		if gazebo!=null:
			for index in range(6):world.building_uses.acquire(dining.id,2,"hold_%d"%index,Vector3.ZERO)
		check(actor.needs.try_eat(8000),"Real ready food is reserved")
		var intent=actor.intents.current_intent
		check(world.building_uses.view(dining.id).get_markers(Slot).all(func(m):return m.reserved_by.is_empty()),"No visitor reservation before pickup")
		pickup(actor)
		var target: RefCounted=gazebo if gazebo!=null else dining
		check(actor.needs._food_received and dining.resources.get_amount(R.FOOD)==1 and not actor.needs._meal_active,"Pickup pays once; walking to a seat is not eating")
		check(actor.intents.current_intent==intent and actor.needs._meal_place==target.id and world.building_uses.has_visitor_reservation(target.id,actor.data.id,intent.get_instance_id()),"Same action owns one seat only after pickup")
		check(not world.building_uses.occupied_by(target.id,actor.data.id,2),"Approaching visitor is not inside")
		actor.needs._on_arrival(intent)
		check(not actor.needs._meal_active and actor.needs._meal_place==target.id,"Repeated pickup notification does not advance the destination stage")
		walk(actor)
		check(actor.needs._meal_active and actor.needs._minutes_left==30 and actor.needs.meal_location_id()==target.id and world.building_uses.occupied_by(target.id,actor.data.id,2),"Arrival promotes reservation to real shared occupancy")
		world.resident_selection.select_building(dining)
		var stocks: String = preload("res://tests/residents_ui_fixture.gd").widget_text(world.building_card_view().get_node("%Buffers"))
		check(stocks.contains("Готовая еда  1") and world.building_card_view()._meters[&"storage"].caption.text.contains("1 / 20") and not stocks.contains("1 / 20"),"Actual info tab shows shared tier capacity, not a separate quota for every dish")
		world.game_time.debug_skip_minutes(7)
		var remaining: int=actor.needs._minutes_left
		remove(world,target)
		walk(actor)
		check(actor.needs._meal_active and actor.needs._minutes_left==remaining and actor.needs._food_received and actor.intents.current_intent==intent,"Demolition relocates paid meal without resetting elapsed minutes")
		world.game_time.debug_skip_minutes(remaining)
		check(actor.needs._active_intent==null and actor.view._marker==null,"Completion releases all occupancy")
		world.free();await process_frame
	await cancellations_and_competition()
	await nearest_and_fallback()
	await porter_and_social()
	await reentrant_place_loss()
	print("Dining hall: %d checks, %d failures"%[checks,failures]);quit(1 if failures else 0)

func cancellations_and_competition() -> void:
	var world=fixture();var dining=place(world,T.DINING_HALL,Vector3(-10,0,16))
	dining.resources.add(R.FOOD,3)
	var actor: Node=world.resident_runtimes[1]
	var other: Node=world.resident_runtimes[2]
	for index in range(5):world.building_uses.acquire(dining.id,2,"hold_%d"%index,Vector3.ZERO)
	check(actor.needs.try_eat(8000),"First competitor starts")
	pickup(actor)
	var old=actor.intents.current_intent
	check(world.building_uses.choices(dining.id,2,Vector3.ZERO).is_empty() and world.building_uses.acquire(dining.id,2,"social",Vector3.ZERO)==null,"Meal reservation excludes another visitor/social action")
	check(other.needs.try_eat(8000),"Full seats do not prevent fallback food acquisition")
	walk(other)
	check(other.needs._meal_active and other.needs.meal_location_id().is_empty(),"Second diner eats standing, never waits for a seat")
	check(actor.needs.cancel_eat(old),"Cancel after payment before eating")
	check(dining.resources.get_amount(R.FOOD)==1 and world.building_uses.choices(dining.id,2,Vector3.ZERO).size()==1,"Cancellation frees only own seat and never refunds paid food")
	check(actor.needs.try_eat(8000),"New meal can use released seat")
	var fresh=actor.intents.current_intent
	pickup(actor)
	world.building_uses.release_visitor_reservation(dining.id,actor.data.id,old.get_instance_id())
	check(world.building_uses.has_visitor_reservation(dining.id,actor.data.id,fresh.get_instance_id()),"Stale cancellation cannot release next meal's reservation")
	actor.intents.abort_current(fresh)
	check(world.building_uses.choices(dining.id,2,Vector3.ZERO).size()==1,"Forced interruption frees reservation")
	world.free();await process_frame

func nearest_and_fallback() -> void:
	var world=fixture();var actor: Node=world.resident_runtimes[1]
	var source=place(world,T.FOOD,Vector3(-10,0,16));source.resources.add(R.FOOD,2)
	var near=place(world,T.GAZEBO,Vector3(-16,0,16))
	var far=place(world,T.GAZEBO,Vector3(-23,0,16))
	check(actor.needs.try_eat_at(source.id,8000),"Player meal target remains food source")
	pickup(actor)
	check(actor.needs._meal_place==near.id,"Nearest reachable seat selected using navigation route cost")
	var original=actor.intents.current_intent
	remove(world,source)
	check(actor.needs._active_intent==original and actor.needs._food_received,"Source removal after payment does not cancel meal")
	remove(world,near);walk(actor)
	check(actor.needs.meal_location_id()==far.id and actor.needs._meal_active,"Lost first place uses next available place")
	actor.needs.cancel_eat(original)
	check(actor.view._marker==null and world.building_uses.choices(far.id,2,Vector3.ZERO).size()==4,"Cancellation exits seat through existing portal")
	world.free();await process_frame

func porter_and_social() -> void:
	var world=fixture();var dining=place(world,T.DINING_HALL,Vector3(-10,0,16))
	var actor: Node=world.resident_runtimes[1]
	world.warehouse_data.resources.add(R.FOOD,1)
	check(world.player_control.assign_workplace(actor.data.id,dining.id,Profession.PORTER),"Dining exposes exactly the existing porter role")
	check(world.player_control.get_workplace_roles(dining.id)==[Profession.PORTER],"No separate producer slot or profession")
	var job=world.logistics.claim_best_job(actor.data.id)
	check(job!=null and job.destination_location_id==dining.id,"Dining porter claims a real import from existing warehouse")
	if job!=null:
		check(world.logistics._executors[actor.data.id].start(job),"Existing haul executor starts")
		for step in range(12000):
			if not job.is_active():break
			preload("res://tests/handling_test_step.gd").move_3d(actor,.05)
		check(job.state==preload("res://scripts/haul_job.gd").State.COMPLETED and dining.resources.get_amount(R.FOOD)==1,"Physical loading, travel and unloading replenish dining stock")
	world.player_control.assign_profession(actor.data.id,Profession.NONE)
	dining.resources.add(R.FOOD,2)
	var second: Node=world.resident_runtimes[2]
	var starts: Array=[]
	world.social_events.enabled=true
	actor.needs.meal_begun.connect(func(id):starts.append(id))
	check(actor.needs.try_eat(8000),"First diner starts");walk(actor)
	check(second.needs.try_eat(8000),"Second diner starts");walk(second)
	check(starts==[dining.id] and world.social_events.presence(actor).building_id==dining.id and actor in world.social_events.participant_pool(second,preload("res://scripts/social_event.gd").Context.MEAL,dining.id),"Existing social hook and MEAL pool use actual shared dining place")
	var token=second.intents.current_intent
	var snapshots: Array=[]
	second.needs.meal_completed.connect(func(s):snapshots.append(s))
	world.game_time.debug_skip_minutes(30)
	second.needs._on_arrival(token);second.needs._finish()
	check(snapshots.size()==1 and snapshots[0].source_id==String(dining.id),"Successful meal emits exactly one completion after thirty minutes")
	world.free();await process_frame

func reentrant_place_loss() -> void:
	for stage in ["reserve","occupy","exit_command"]:
		var world=fixture();var actor: Node=world.resident_runtimes[1]
		var dining=place(world,T.DINING_HALL,Vector3(-10,0,16))
		dining.resources.add(R.FOOD,1)
		var done: Array=[]
		var callback:=func(id,purpose):
			if id!=dining.id or purpose!=2 or not done.is_empty():return
			var reserved: bool=world.building_uses.has_visitor_reservation(id,actor.data.id,actor.intents.current_intent.get_instance_id())
			var occupied: bool=world.building_uses.occupied_by(id,actor.data.id,2)
			if (stage=="reserve" and reserved) or (stage=="occupy" and occupied):
				done.append(true);remove(world,dining)
			elif stage=="exit_command" and not reserved and not occupied and actor.needs._meal_has_started:
				done.append(true);actor.commands.move_to(C.to_sim(Vector3(0,0,20)))
		world.building_uses.slots_changed.connect(callback)
		check(actor.needs.try_eat(8000),"Reentrant place fixture starts")
		walk(actor)
		if stage=="exit_command":
			remove(world,dining)
			check(not done.is_empty() and actor.commands.active_command!=null and actor.view.movement.is_moving(),"A forced command from exit callback keeps its own route")
			transport_walk(actor)
			check(actor.commands.active_command==null and actor.needs._active_intent==null,"Old place invalidation does not stop or complete a new command")
		else:
			check(not done.is_empty() and actor.needs._meal_active and actor.needs.meal_location_id().is_empty() and actor.view._marker==null,"Nested place deletion safely falls back without retaining removed marker")
			world.game_time.debug_skip_minutes(30)
			check(actor.needs._active_intent==null and dining.resources.get_amount(R.FOOD)==0,"Nested place deletion neither duplicates nor refunds the portion")
		world.free();await process_frame
