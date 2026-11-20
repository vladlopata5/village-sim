extends SceneTree
const Activity=preload("res://scripts/resident_activity.gd").Type
class Clock extends Node:
	var phase: String="День"
	func get_phase() -> String: return phase
class IntentState extends RefCounted:
	var busy := false
	func has_current_action() -> bool: return busy
class State extends RefCounted:
	var activity := 0
class Decisions extends Node:
	var requests: Array[String]=[]
	func request_decision(reason: String) -> void: requests.append(reason)
class Actor extends Node:
	var intents=IntentState.new()
	var data=State.new()
	var decision=Decisions.new()
class Counted extends "res://scripts/resident_recipe_controller.gd":
	var probes:=0
	var available:=true
	func has_work() -> bool:
		probes+=1
		return available
var checks:=0
var failures:=0
func check(ok: bool,text: String) -> void:
	checks+=1
	if not ok:failures+=1;push_error(text)
func _initialize() -> void:call_deferred("run")
func run() -> void:
	var clock:=Clock.new();var actor:=Actor.new();var controller:=Counted.new()
	root.add_child(clock);root.add_child(actor);root.add_child(actor.decision);root.add_child(controller)
	controller._clock=clock;controller._runtime=actor
	actor.data.activity=Activity.IDLE
	for phase in ["Утро","Вечер","Ночь"]:
		clock.phase=phase;controller._refresh_availability()
	check(controller.probes==0 and actor.decision.requests.is_empty(),"Non-work phases never probe or wake recipe AI")
	clock.phase="День";actor.intents.busy=true;controller._refresh_availability()
	check(controller.probes==0 and actor.decision.requests.is_empty(),"Accepted intent guards expensive read")
	actor.intents.busy=false
	for activity in [Activity.WORKING,Activity.MOVING,Activity.EATING,Activity.SLEEPING,Activity.RELAXING]:
		actor.data.activity=activity;controller._refresh_availability()
	check(controller.probes==0 and actor.decision.requests.is_empty(),"Non-idle activities guard read")
	actor.data.activity=Activity.IDLE;controller.available=false;controller._refresh_availability()
	check(controller.probes==1 and actor.decision.requests.is_empty(),"Available idle resident still checks current work")
	controller.available=true;controller._queue_availability();controller._queue_availability()
	await process_frame;await process_frame
	check(controller.probes==2 and actor.decision.requests==["recipe_available"],"Existing deferred coalescing wakes once when work appears")
	actor.intents.busy=true;controller._queue_availability();await process_frame;await process_frame
	check(controller.probes==2 and not controller._availability_queued,"Busy deferred notification clears without work probe")
	actor.intents.busy=false;controller._queue_availability();await process_frame;await process_frame
	check(controller.probes==3 and actor.decision.requests.size()==2,"Later eligible notification is not lost")
	controller.free();actor.decision.free();actor.free();clock.free()
	print("Recipe availability guards: %d checks, %d failures"%[checks,failures]);quit(1 if failures else 0)
