extends "res://tests/test_leisure_places.gd"
const Receipt=preload("res://scripts/operation_event_start.gd")
class SkipRng extends RefCounted:
	func randf() -> float:return .9

func run() -> void:
	var world=ready_world();world.social_contacts.operation_rng=SkipRng.new()
	var workshop=place(world,T.SAWMILL,Vector3(-18,0,20))
	workshop.resources.add(R.LOG,3)
	var first: Node=world.resident_runtimes[1];var second: Node=world.resident_runtimes[2]
	world.player_control.assign_profession(first.data.id,Profession.SAWYER)
	check(world.player_control.assign_workplace(first.data.id,workshop.id,Profession.SAWYER),"Assign the first real recipe worker")
	var before: int=world.social_contacts.operation_statistics.started
	check(first.recipe_work.request_work(),"A real workshop-owned batch is claimed")
	check(world.social_contacts.operation_statistics.started==before,"Moving to a batch is not its active start")
	transport_walk(first)
	var batch: RefCounted=first.recipe_work.batch
	check(batch!=null and batch.state==batch.State.RUNNING and world.social_contacts.operation_statistics.started==before+1,"First active begin creates exactly one operation receipt")
	world.game_time.debug_skip_minutes(10)
	var progress: float=batch.progress
	check(progress>0 and progress<batch.work_required,"Real partial work precedes interruption")
	first.recipe_work.abort()
	world.player_control.assign_profession(first.data.id,Profession.NONE)
	check(batch.state==batch.State.PAUSED and batch.progress==progress,"Pause retains workshop-owned work and its receipt")
	world.player_control.assign_profession(second.data.id,Profession.SAWYER)
	check(world.player_control.assign_workplace(second.data.id,workshop.id,Profession.SAWYER) and second.recipe_work.request_work(),"A different worker claims the paused batch")
	transport_walk(second)
	check(second.recipe_work.batch==batch and batch.progress==progress and world.social_contacts.operation_statistics.started==before+1,"Worker handoff resumes without a second event opportunity")
	second.recipe_work._on_arrival(second.intents.current_intent)
	check(world.social_contacts.operation_statistics.started==before+1,"Repeated arrival callback also cannot create another opportunity")
	world.game_time.debug_skip_minutes(ceili(batch.work_required-progress))
	check(batch.state==batch.State.COMPLETED and workshop.resources.get_amount(R.PLANK)>0,"Existing production completes normally after handoff")
	check(second.data.get_skill_xp(preload("res://scripts/skill_type.gd").Type.WOODWORKING)>0 and first.data.get_skill_xp(preload("res://scripts/skill_type.gd").Type.WOODWORKING)==0,"XP still belongs to the completing worker")
	world.free();await process_frame
	await sleep_continuation()
	print("Operation lifecycle: %d checks, %d failures"%[checks,failures]);quit(1 if failures else 0)

func sleep_continuation() -> void:
	var world=ready_world();world.social_contacts.operation_rng=SkipRng.new()
	var actor: Node=world.resident_runtimes[1]
	var home=place(world,T.HOME,Vector3(-18,0,20))
	world.player_control.assign_household(actor.data.id,home.households[0].id)
	world.game_time.total_minutes=1380
	actor.schedule.work_decision=Callable()
	actor.schedule._on_phase_changed("Ночь");transport_walk(actor)
	check(actor.data.activity==A.SLEEPING,"The real resident begins indoor night sleep")
	var old: RefCounted=actor.schedule._night_intent
	var receipt: RefCounted=Receipt.capture(old)
	var starts: int=world.social_contacts.operation_statistics.started
	check(receipt.submitted,"Actual sleep starts through the common input")
	check(actor.schedule.on_sleep_slot_unavailable(old,true),"Existing fallback continues already begun sleep")
	transport_walk(actor)
	check(actor.data.activity==A.SLEEPING and actor.schedule._night_intent!=old,"Sleep resumes at an existing fallback destination")
	check(Receipt.capture(actor.schedule._night_intent)==receipt and world.social_contacts.operation_statistics.started==starts,"Moving the same night's sleep retains its receipt and never rerolls")
	world.free();await process_frame
