extends "res://tests/test_dining_hall.gd"
const Places=preload("res://scripts/world_3d/leisure_places_3d.gd")
const Pick=preload("res://scripts/weighted_choice.gd")
const Need=preload("res://scripts/need_type.gd").Type
var statistics: Array=[]
const SAMPLES_PER_SEED:=2000
func ready_world() -> Node:
	var world=fixture()
	for actor in world.resident_runtimes:
		actor.data.set_traits([])
		actor.data.get_need(Need.LEISURE).base_weight=75
		actor.schedule._phase=world.game_time.get_phase()
		world.player_control.assign_profession(actor.data.id,Profession.NONE)
		actor.view.global_position=Vector3(-16,0,24)
	return world
func option_seed(actor: Node,id: StringName) -> int:
	var offers: Array=actor.social.leisure_options_provider.call()
	var probe:=RandomNumberGenerator.new()
	for value in range(10000):
		probe.seed=value
		var selected: Dictionary=Pick.pick(offers,probe)
		if selected.id==id:return value
	check(false,"Expected object is a real selectable option")
	return 0
func start_at(actor: Node,id: StringName) -> RefCounted:
	actor.social.leisure_rng.seed=option_seed(actor,id)
	check(actor.social.try_leisure(4500),"Existing LEISURE executor accepts selected option")
	return actor.intents.current_intent
func options(actor: Node) -> Array:return actor.social.leisure_options_provider.call()
func run() -> void:
	for row in [[1000,0,1500],[1000,5,1000],[1000,14,100],[1000,15,0],[1000,20,0],[1200,0,1700],[1200,16,100],[1200,17,0]]:
		check(Places.weight(row[0],row[1])==row[2],"Exact agreed weight and zero boundary")
	check(Places.weight(1000,INF)==0 and Places.weight(1000,-1)==0,"Invalid distances never become attractive")
	var def=Def.for_type(T.BENCH)
	check(def.construction_requirements=={R.LOG:1,R.PLANK:1} and def.construction_work_required==30 and def.validate_construction_stages(),"Bench construction is one ordinary thirty-minute assembly")
	check(def.visitor_capacity==2 and def.porter_capacity==0 and def.worker_capacity==0 and def.production_recipes.is_empty() and Unlocks.new().is_unlocked(T.BENCH),"Two initial shared places; no jobs or recipes")
	check(def.allows_eating and def.allows_leisure and def.leisure_bonus==1000 and Def.for_type(T.GAZEBO).leisure_bonus==1200,"Explicit generic capabilities and bonuses")
	await lifecycle()
	await routing()
	await cancellations()
	await stale_competition()
	await frequencies()
	print("LEISURE_FREQUENCIES ",JSON.stringify(statistics))
	print("Leisure places: %d checks, %d failures"%[checks,failures]);quit(1 if failures else 0)

func lifecycle() -> void:
	var world=ready_world();var actor: Node=world.resident_runtimes[1]
	var bench=place(world,T.BENCH,Vector3(-18,0,20))
	var gaze=place(world,T.GAZEBO,Vector3(-11,0,20))
	var opts:=options(actor)
	check(opts.size()==3 and opts[0].option_weight==500 and opts.filter(func(o):return o.id==bench.id).size()==1 and opts.filter(func(o):return o.id==gaze.id).size()==1,"Exactly one default and one option per object, independent of capacity")
	for option in opts:
		if option.id.is_empty():continue
		var path: PackedVector3Array=world.navigation.smooth_path(option.prepared.raw)
		var length:=0.0
		for i in range(1,path.size()):length+=path[i-1].distance_to(path[i])
		check(is_equal_approx(length,option.distance) and is_equal_approx(option.option_weight,500+world.player_control.get_building(option.id).definition.leisure_bonus-100*length),"Weight uses length of the actual prepared/smoothed route in world metres")
	actor.data.get_need(Need.LEISURE).value=60
	var global_before: Array=actor.decision.collect_actions(false)
	var social_state: int=actor.social.rng.state
	var intent=start_at(actor,bench.id)
	check(actor.data.activity==A.MOVING and not actor.social._leisure_started and world.building_uses.has_visitor_reservation(bench.id,actor.data.id,intent.get_instance_id()),"Reserve before walking without starting the relax timer")
	check(not world.building_uses.occupied_by(bench.id,actor.data.id,2) and actor.social.rng.state==social_state,"Reservation is not physical presence and never consumes social RNG")
	world.game_time.debug_skip_minutes(3)
	check(actor.social._active==intent and actor.data.get_need(Need.LEISURE).value>=60,"Travel neither ends LEISURE nor restores its deficit")
	transport_walk(actor)
	check(actor.data.activity==A.RELAXING and actor.view.is_inside_building(bench.id) and world.building_uses.occupied_by(bench.id,actor.data.id,2),"Real physical arrival retains ordinary VISITOR place during RELAXING")
	var arrived: int=world.game_time.total_minutes
	world.game_time.debug_skip_minutes(29)
	check(actor.social._active==intent and actor.social._started_at==arrived,"Thirty-minute timer starts on arrival, not selection")
	world.game_time.debug_skip_minutes(1)
	check(actor.social._active==null and actor.view._marker==null and world.building_uses.choices(bench.id,2,Vector3.ZERO).size()==2,"Completion releases occupancy after the full duration")
	actor.data.get_need(Need.LEISURE).value=60
	check(actor.decision.collect_actions(false).filter(func(o):return o.id=="LEISURE")==global_before.filter(func(o):return o.id=="LEISURE"),"Object choice never changes global LEISURE utility")
	# Both occupied slots exclude all three other actions.
	start_at(actor,bench.id);transport_walk(actor)
	var other: Node=world.resident_runtimes[2]
	start_at(other,bench.id)
	check(world.building_uses.choices(bench.id,2,Vector3.ZERO).is_empty() and world.building_uses.acquire(bench.id,2,"third",Vector3.ZERO)==null,"Occupied and reserved seats jointly exclude a third user")
	var third: Node=world.resident_runtimes[3]
	check(options(third).all(func(o):return o.id!=bench.id),"Full bench is absent, without waiting or reservation theft")
	actor.intents.abort_current(actor.intents.current_intent);other.intents.abort_current(other.intents.current_intent)
	check(world.building_uses.choices(bench.id,2,Vector3.ZERO).size()==2,"Both approach and resting cancellation release ownership")
	world.free();await process_frame
	world=ready_world();actor=world.resident_runtimes[1]
	var before: int=actor.social.leisure_rng.state
	check(actor.social.try_leisure(4500),"On-the-spot rest starts without objects")
	var no_place=actor.intents.current_intent
	check(actor.data.activity==A.RELAXING and actor.social.leisure_rng.state==before,"Without objects old immediate rest and RNG state are preserved")
	world.game_time.debug_skip_minutes(30)
	check(actor.social._active==null and actor.intents.current_intent!=no_place,"Ordinary on-the-spot leisure still completes")
	world.free();await process_frame

func routing() -> void:
	var world=ready_world();var actor: Node=world.resident_runtimes[1]
	var bench=place(world,T.BENCH,Vector3(-18,0,20))
	actor.view.global_position=Vector3(-18,0,28)
	var direct: Dictionary=options(actor).filter(func(o):return o.id==bench.id)[0]
	world.navigation.add_blocker(&"detour",Rect2(-20,24,4,.5))
	var detour: Dictionary=options(actor).filter(func(o):return o.id==bench.id)[0]
	check(detour.distance>direct.distance and detour.option_weight<direct.option_weight,"An obstacle increases real route length and reduces attractiveness")
	world.navigation.set_traversal_modifier(&"slow",Rect2(-22,18,10,12),.5)
	var slow: Dictionary=options(actor).filter(func(o):return o.id==bench.id)[0]
	check(world.navigation.path_travel_cost(world.navigation.smooth_path(slow.prepared.raw))>slow.distance,"Weights measure metres, not terrain-weighted travel cost")
	world.navigation.remove_traversal_modifier(&"slow")
	world.navigation.add_blocker(&"wall0",Rect2(-20,19,4,.5));world.navigation.add_blocker(&"wall1",Rect2(-20,23,4,.5))
	world.navigation.add_blocker(&"wall2",Rect2(-20,19,.5,4.5));world.navigation.add_blocker(&"wall3",Rect2(-16,19,.5,4.5))
	check(options(actor).all(func(o):return o.id!=bench.id),"Unreachable object is excluded even when its geometric distance is attractive")
	world.free();await process_frame

func cancellations() -> void:
	for mode in ["removed_approach","removed_rest","resident","unregister_approach","unregister_rest","command_approach","command_rest","failed_path","reservation_callback","occupancy_callback"]:
		var world=ready_world();var actor: Node=world.resident_runtimes[1]
		var bench=place(world,T.BENCH,Vector3(-18,0,20))
		var once: Array=[]
		var callback:=func(id,purpose):
			if id!=bench.id or purpose!=2 or not once.is_empty():return
			if mode=="reservation_callback" or (mode=="occupancy_callback" and world.building_uses.occupied_by(id,actor.data.id,2)):
				once.append(true);remove(world,bench)
		if mode.ends_with("callback"):world.building_uses.slots_changed.connect(callback)
		var intent=start_at(actor,bench.id)
		if mode.ends_with("rest") or mode=="occupancy_callback":transport_walk(actor)
		if mode in ["removed_approach","removed_rest"]:remove(world,bench)
		if mode=="resident":
			world.resident_runtimes.erase(actor);actor.view.free();actor.free()
			check(world.building_uses.choices(bench.id,2,Vector3.ZERO).size()==2,"Resident removal releases approach reservation")
		elif mode.begins_with("unregister"):
			world.player_control.unregister_resident(actor.data.id,false)
			check(actor.is_inside_tree() and actor.social._active==null and actor.view._marker==null and world.building_uses.choices(bench.id,2,Vector3.ZERO).size()==2,"Departure releases places even when the inactive resident node stays loaded")
			check(not actor.social.try_leisure(4500),"Inactive resident cannot acquire a new rest place")
		elif mode.begins_with("command"):
			actor.commands.move_to(C.to_sim(Vector3(-15,0,27)))
			check(actor.social._active==null and actor.view._marker==null and world.building_uses.choices(bench.id,2,Vector3.ZERO).size()==2,"Forced command releases both occupied and approaching places")
			transport_walk(actor)
			check(actor.commands.active_command==null,"Cancelled leisure does not stop or complete the new movement")
		elif mode=="failed_path":
			var entry: Vector3=world.building_uses.entrance(bench.id)
			world.navigation.add_blocker(&"lost_path",Rect2(Vector2(entry.x,entry.z)-Vector2.ONE*.25,Vector2.ONE*.5))
			transport_walk(actor)
			check(actor.social._active==intent and actor.data.activity==A.RELAXING and actor.social.leisure_location_id().is_empty() and world.navigation.is_world_walkable(actor.view.global_position),"Changed navigation fails into safe on-the-spot rest without new resource/slot claims")
		elif mode=="removed_rest":check(actor.social._active==null and actor.view._marker==null,"Demolition interrupts begun rest and frees the actual marker")
		else:
			check(actor.social._active==intent and actor.data.activity==A.RELAXING and actor.social.leisure_location_id().is_empty(),"Lost object before rest falls back safely to on-the-spot leisure")
			check(actor.view._marker==null,"No stale physical marker after nested removal")
		world.free();await process_frame

func frequencies() -> void:
	var world=ready_world();var actor: Node=world.resident_runtimes[1]
	var bench=place(world,T.BENCH,Vector3(-18,0,20));var gaze=place(world,T.GAZEBO,Vector3(-11,0,20))
	var expected:=options(actor)
	var total:=0.0
	for option in expected:total+=option.option_weight
	for seed_value in [42,77,2026,901,1103]:
		actor.social.leisure_rng.seed=seed_value
		var counts: Dictionary={&"":0,bench.id:0,gaze.id:0}
		for sample in range(SAMPLES_PER_SEED):
			check(actor.social.try_leisure(4500),"Real seeded selection accepts a rest option")
			counts[actor.intents.current_intent.building_id]+=1
			actor.intents.abort_current(actor.intents.current_intent)
		var values: Array=[]
		for option in expected:
			var probability: float=option.option_weight/total
			var actual: float=float(counts[option.id])/SAMPLES_PER_SEED
			check(absf(actual-probability)<maxf(.035,4*sqrt(probability*(1-probability)/SAMPLES_PER_SEED)),"Seeded observed frequencies agree with calculated proportional weights")
			values.append({"id":String(option.id),"distance":option.get("distance",0.0),"weight":option.option_weight,"expected":probability,"observed":actual,"count":counts[option.id]})
		statistics.append({"seed":seed_value,"samples":SAMPLES_PER_SEED,"options":values})
	world.free();await process_frame

func stale_competition() -> void:
	var world=ready_world();var bench=place(world,T.BENCH,Vector3(-18,0,20))
	var initial: Array=options(world.resident_runtimes[0])
	for index in range(3):
		var actor: Node=world.resident_runtimes[index]
		actor.social.leisure_options_provider=func():return initial.duplicate(true)
		start_at(actor,bench.id)
		if index<2:
			check(world.building_uses.has_visitor_reservation(bench.id,actor.data.id,actor.intents.current_intent.get_instance_id()),"Two same-frame decisions reserve distinct existing markers")
		else:check(actor.data.activity==A.RELAXING and actor.intents.current_intent.building_id.is_empty(),"Stale third decision falls back here without waiting or stealing a claim")
	for index in range(2):
		var actor: Node=world.resident_runtimes[index]
		check(world.building_uses.has_visitor_reservation(bench.id,actor.data.id,actor.intents.current_intent.get_instance_id()),"Rejected competing visitor cannot release another action's reservation")
	world.free();await process_frame
	world=ready_world()
	var future=place(world,T.DINING_HALL,Vector3(-18,0,20))
	future.definition.allows_leisure=true;future.definition.leisure_bonus=321
	var candidate: Array=options(world.resident_runtimes[0]).filter(func(o):return o.id==future.id)
	check(candidate.size()==1 and is_equal_approx(candidate[0].option_weight,821-100*candidate[0].distance),"A future object uses only generic capability/bonus, without a type-specific algorithm")
	world.free();await process_frame
