extends "res://tests/test_free_talk.gd"
const F = preload("res://tests/residents_ui_fixture.gd")
const Seed = preload("res://tests/utility_test_seed.gd")
const Resources = preload("res://scripts/resource_type.gd").Type
const Buildings = preload("res://scripts/building_type.gd").Type

func run() -> void:
	var world := F.create(self)
	world.game_time.total_minutes = 1020
	for actor in world.resident_runtimes: actor.schedule._phase = "Вечер"
	var actor: Node = world.resident_runtimes[0]
	actor.data.get_need(Need.SOCIAL).base_weight = 80
	var place: RefCounted = F.building(world, Buildings.SAWMILL, Vector3(-10,0,16))
	place.resources.add(Resources.LOG, 4)
	check(world.player_control.assign_workplace(actor.data.id, place.id), "Real available sawmill job assigned")
	var rng := RandomNumberGenerator.new()
	rng.seed = 104729
	for values in [[Trait.INDUSTRIOUS], [Trait.CARING,Trait.INDUSTRIOUS], [Trait.SOCIABLE,Trait.INDUSTRIOUS]]:
		traits(actor.data, values)
		actor.data.get_need(Need.SOCIAL).value = 0
		var options: Array = actor.decision.collect_actions(false).filter(func(a):return a.id in ["SOCIAL","OVERTIME_WORK"])
		check(options.size()==2 and row(options,"OVERTIME_WORK").priority==750, "750 overtime remains available with real partners and job")
		var sociable: bool = Trait.SOCIABLE in values
		check(row(options,"SOCIAL").priority==(937.5 if sociable else 750.0), "SOCIABLE applies once; CARING does not alter action utility")
		var evaluated := Selector.evaluate(options)
		check(evaluated.candidates.size()==2, "Neither social nor overtime falls below the existing cutoff")
		var overtime := 0
		for draw in 40000:
			if Selector.pick(evaluated,rng).id=="OVERTIME_WORK": overtime+=1
		var expected := 0.03846153846 if sociable else 0.5
		check(absf(overtime/40000.0-expected)<.012, "Reproducible local probabilities reflect utility and unchanged selector")
		print("Overtime local traits=",values," selected=",overtime,"/40000 expected=",expected)
		actor.data.get_need(Need.SOCIAL).value = 80
		var high: Dictionary = Selector.evaluate(actor.decision.collect_actions(false))
		check(high.discarded.any(func(a):return a.id=="OVERTIME_WORK") and high.candidates.any(func(a):return a.id=="SOCIAL"), "High SOCIAL still takes priority over optional work")
	check(place.production_batches.is_empty() and place.resources.get_reserved_out(Resources.LOG)==0, "Read-only candidate and probability trials claim nothing")
	traits(actor.data,[Trait.INDUSTRIOUS])
	actor.data.get_need(Need.SOCIAL).value=0
	actor.decision.rng.seed=Seed.for_action(actor.decision.collect_actions(false),"OVERTIME_WORK")
	actor.decision._deciding=false
	actor.decision._decide_now()
	actor.decision._deciding=true
	check(actor.intents.current_intent.overtime_work and actor.recipe_work.batch!=null, "Selected overtime actually owns a normal production batch")
	check(not actor.social.try_social(750) and actor.intents.current_intent.overtime_work, "Ordinary social cannot replace the accepted work operation")
	world.free()
	# Ordinary actions and commands keep existing ownership. Night queues behind a
	# committed noninterruptible conversation and begins after its completion.
	var scene = Setup.make_scene(self)
	actor=scene.resident_runtimes[0]
	var other: Node=scene.resident_runtimes[1]
	for person in [actor,other]: person.decision._deciding=true;person.data.get_need(Need.SOCIAL).value=100
	scene.game_time.total_minutes=1379
	for person in scene.resident_runtimes:person.schedule._phase="Вечер"
	check(scene.social_world.arrive(actor.data.id,{"target_id":other.data.id,"group_id":0}), "Real conversation begins before night")
	scene.game_time.debug_skip_minutes(1)
	check(actor.data.activity==Activity.TALKING and actor.intents.pending_intent.reason_id==&"night_home", "Night remains pending during an existing conversation")
	actor.social.cancel_social()
	check(actor.intents.current_intent.reason_id==&"night_home", "Finishing conversation releases the pending normal sleep route")
	scene.free()
	await process_frame
	print("Free-talk overtime: %d checks, %d failures"%[checks,failures])
	quit(int(failures!=0))
