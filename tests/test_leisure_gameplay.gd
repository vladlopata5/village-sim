extends "res://tests/test_leisure_places.gd"
var observer: Callable
var cycles: Array=[]
func run() -> void:
	await gameplay()
	print("LEISURE_GAMEPLAY ",JSON.stringify(cycles))
	print("Leisure gameplay: %d checks, %d failures"%[checks,failures]);quit(1 if failures else 0)
func gameplay() -> void:
	var world=ready_world()
	var actors: Array=[world.resident_runtimes[1],world.resident_runtimes[2]]
	var bench=place(world,T.BENCH,Vector3(-18,0,20));var gaze=place(world,T.GAZEBO,Vector3(-11,0,20))
	var seen: Dictionary={}
	actors[0].social.leisure_rng.seed=42;actors[1].social.leisure_rng.seed=77
	for cycle in range(12):
		var actor: Node=actors[cycle%actors.size()]
		for need in actor.data.needs.values():need.value=0
		actor.data.get_need(Need.LEISURE).value=60
		actor.decision._deciding=false
		actor.decision.request_decision("leisure_gameplay")
		for frame in range(10):
			await process_frame
			if actor.social._active!=null:break
		actor.decision._deciding=true # Observe this chosen action without selecting its successor yet.
		check(actor.intents.current_intent.reason_id==&"leisure" and actor.social._active!=null,"Normal AI selects LEISURE through its unchanged utility")
		var intent=actor.intents.current_intent
		var target: StringName=intent.building_id
		seen[target]=true
		var start: Vector3=actor.view.global_position
		var chosen_minute: int=world.game_time.total_minutes
		if observer.is_valid():await observer.call(world,actor,target,cycle,"approach")
		for step in range(6000):
			if actor.data.activity==A.RELAXING or actor.social._active==null:break
			actor.view._physics_process(.05)
			world.game_time.advance(.05)
		check(actor.data.activity==A.RELAXING and actor.social._active==intent,"Resident physically reaches the selected object before resting")
		if not target.is_empty():
			check(actor.view.global_position.distance_to(start)>.1 and actor.view.is_inside_building(target) and world.building_uses.occupied_by(target,actor.data.id,2),"Gameplay observes actual body travel and retained visitor marker")
		else:check(actor.view.global_position==start and actor.view._marker==null,"On-the-spot choice adds no fictional journey or occupancy")
		var arrived: int=world.game_time.total_minutes
		var arrived_position: Vector3=actor.view.global_position
		check(actor.social._started_at==arrived,"Gameplay timer begins at arrival minute")
		actor.data.fatigue=30
		actor.need_dynamics._fractions[preload("res://scripts/need_type.gd").Type.FATIGUE]=0
		if observer.is_valid():await observer.call(world,actor,target,cycle,"resting")
		world.game_time.debug_skip_minutes(29)
		check(actor.social._active==intent,"Visit holds through twenty-nine active minutes")
		world.game_time.debug_skip_minutes(1)
		check(actor.social._active==null and actor.view._marker==null,"Thirty-minute completion physically exits and releases the place")
		check(actor.data.get_need(Need.LEISURE).value==0 and actor.data.fatigue*60+actor.need_dynamics._fractions[preload("res://scripts/need_type.gd").Type.FATIGUE]==30*60+30,"Normal LEISURE recovery and fatigue growth, without a sitting bonus")
		cycles.append({"cycle":cycle,"resident":actor.data.id,"target":String(target),"label":"bench" if target==bench.id else "gazebo" if target==gaze.id else "here","chosen_minute":chosen_minute,"arrival_minute":arrived,"end_minute":world.game_time.total_minutes,"start":[start.x,start.z],"arrival":[arrived_position.x,arrived_position.z]})
	check(seen.has(bench.id) and seen.has(gaze.id) and seen.has(&""),"Several natural seeded cycles cover bench, gazebo and rest here")
	world.free();await process_frame
