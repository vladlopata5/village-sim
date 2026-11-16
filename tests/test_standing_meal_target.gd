extends "res://tests/test_dining_hall.gd"
const WanderTarget = preload("res://scripts/wander_target.gd")
var distribution: Array=[]

func run() -> void:
	for seed_value in [42,77,2026,901,1103]:
		var world=fixture()
		check(world.warehouse_data.resources.add(R.FOOD,20),"Distribution fixture supplies real ready food")
		var targets: Array=[]
		var origins: Array=[]
		var snapshots: Array=[]
		var stock_before: int=world.warehouse_data.resources.get_amount(R.FOOD)
		var actors: Array=world.resident_runtimes.duplicate()
		for index in actors.size():
			var actor: Node=actors[index]
			var normal_rng: int=actor.wander.rng.state
			var provider: Callable=actor.needs.standing_target_provider
			check(provider.is_valid(),"World wires existing walk picker into meal controller")
			actor.needs._standing_rng.seed=seed_value ^ actor.data.id.hash()
			actor.needs.standing_target_provider=func(rng):
				var origin: Vector2=actor.needs._food_origin()
				origins.append(origin)
				check(actor.needs._food_received and actor.view._marker==null,"Random target chosen only after pickup and normal portal exit")
				check(C.to_world(origin).is_equal_approx(world.building_uses.entrance(world.warehouse_data.id)),"Picker origin is current source exit, not the resident's earlier starting point")
				var comparison:=RandomNumberGenerator.new();comparison.state=rng.state
				var expected=world._wander_target_2d(comparison,actor.data.id)
				var selected=provider.call(rng)
				check(expected!=null and selected!=null and expected.position==selected.position and rng.state==comparison.state,"Meal uses exactly the existing WANDER sampler and attempt rules")
				return selected
			actor.needs.meal_completed.connect(func(s):snapshots.append(s))
			var started: bool=actor.needs.try_eat(8000)
			check(started,"Ordinary food source is available")
			if not started:continue
			var intent=actor.intents.current_intent
			pickup(actor)
			if origins.is_empty():
				actor.intents.abort_current(intent)
				continue
			var target: Vector2=intent.target_position
			targets.append(target)
			check(world.field.FIELD.has_point(target) and world.navigation.has_walkable_path(C.to_world(origins.back()),C.to_world(target)),"Selected target obeys map bounds and actual navigation")
			check(actor.wander.rng.state==normal_rng and actor.wander._active==null and intent.reason_id==&"eat","Meal never starts WANDER or spends its RNG stream")
			check(not actor.needs._meal_active,"Walking to standing place gives no premature satiety")
			walk(actor)
			check(actor.needs._meal_active and actor.needs._minutes_left==30 and actor.needs.get_hunger_eating_rate()==-120 and actor.needs.meal_location_id().is_empty(),"Real arrival starts the unchanged thirty-minute standing meal")
		var unique: Dictionary={}
		for point in targets:unique[point]=true
		check(unique.size()==actors.size(),"Residents leaving the same source do not systematically converge on one target")
		check(origins.all(func(point):return point.is_equal_approx(origins[0])),"Distribution scenario compares identical pickup origins")
		check(world.warehouse_data.resources.get_amount(R.FOOD)==stock_before-actors.size() and world.warehouse_data.resources.get_reserved_out(R.FOOD)==0,"One paid portion per diner; no reservation changes")
		world.game_time.debug_skip_minutes(30)
		check(snapshots.size()==actors.size() and actors.all(func(actor):return actor.needs._active_intent==null and actor.data.hunger==20),"Meals complete once with unchanged hunger recovery")
		distribution.append({"seed":seed_value,"residents":actors.size(),"distinct_targets":unique.size(),"origins":origins.map(func(p):return [p.x,p.y]),"targets":targets.map(func(p):return [p.x,p.y])})
		world.free();await process_frame
	await fallback_cases()
	await preferred_places()
	print("STANDING_DISTRIBUTION ",JSON.stringify(distribution))
	print("Standing meal target: %d checks, %d failures"%[checks,failures])
	quit(1 if failures else 0)

func fallback_cases() -> void:
	for kind in ["no_candidate","unreachable_candidate"]:
		var world=fixture();var actor: Node=world.resident_runtimes[1]
		world.warehouse_data.resources.add(R.FOOD,1)
		var attempts: Array=[]
		if kind=="no_candidate":
			actor.needs.standing_target_provider=func(rng):
				return WanderTarget.nearby(actor.needs._food_origin(),rng,world.field.FIELD,func(_origin,_target):attempts.append(true);return false)
		else:
			actor.needs.standing_target_provider=func(_rng):
				attempts.append(true)
				return WanderTarget.new(&"blocked",C.to_sim(world.world_locations.get_view(world.warehouse_data.id).global_position))
		check(actor.needs.try_eat(8000),"Fallback meal starts")
		walk(actor)
		check(attempts.size()==(WanderTarget.MAX_ATTEMPTS if kind=="no_candidate" else 1),"Candidate failure is bounded by existing picker, without extra retry loop")
		check(actor.needs._meal_active and actor.needs._minutes_left==30 and not actor.view.movement.is_moving() and world.navigation.is_world_walkable(actor.view.global_position),"No usable target leaves the diner safely eating at the current exit")
		world.game_time.debug_skip_minutes(30)
		check(actor.data.hunger==20 and actor.needs._active_intent==null,"Safe fallback completes normally without hanging")
		world.free();await process_frame

func preferred_places() -> void:
	for type in [T.DINING_HALL,T.GAZEBO]:
		var world=fixture();var actor: Node=world.resident_runtimes[1]
		var destination=place(world,type,Vector3(-10,0,16))
		if type==T.DINING_HALL:destination.resources.add(R.FOOD,1)
		else:world.warehouse_data.resources.add(R.FOOD,1)
		var called: Array=[]
		actor.needs.standing_target_provider=func(_rng):called.append(true);return null
		var previous: int=actor.needs._standing_rng.state
		check(actor.needs.try_eat(8000),"Preferred-place meal starts")
		walk(actor)
		check(actor.needs._meal_active and actor.needs.meal_location_id()==destination.id and world.building_uses.occupied_by(destination.id,actor.data.id,2),"Dining hall/gazebo keep priority and normal shared visitor occupancy")
		check(called.is_empty() and actor.needs._standing_rng.state==previous,"Available special place bypasses the standing picker completely")
		actor.needs.cancel_eat(actor.intents.current_intent)
		check(world.building_uses.choices(destination.id,2,Vector3.ZERO).size()==destination.definition.visitor_capacity,"Cancellation still releases the shared visitor place")
		world.free();await process_frame
