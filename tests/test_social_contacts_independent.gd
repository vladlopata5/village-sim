extends SceneTree
## The fixture never creates GameEventService, a catalog or a narrative executor.
const Data=preload("res://scripts/resident_data.gd")
const Registry=preload("res://scripts/player_control.gd")
const Clock=preload("res://scripts/game_time.gd")
const Social=preload("res://scripts/social_event_service.gd")
const Contacts=preload("res://scripts/social_contact_controller.gd")
const Receipt=preload("res://scripts/operation_event_start.gd")
const Context=preload("res://scripts/social_event.gd").Context
const Activity=preload("res://scripts/resident_activity.gd").Type
class Conversation extends RefCounted:
	@warning_ignore("unused_private_class_variable") # Read by SocialContactController, matching ResidentSocialController.
	var _active: RefCounted=RefCounted.new()
class Actor extends Node:
	var data: RefCounted
	var social=Conversation.new()
	var intents=preload("res://scripts/resident_intent_controller.gd").new()
	var operation_start_provider: Callable
	func begin_operation(progress_owner: Object, kind: String, epoch: int=0, parameters: Dictionary={}) -> void:
		operation_start_provider.call(self,progress_owner,kind,epoch,parameters)
class Gate extends RefCounted:
	var value:=0.0
	var draws:=0
	var callback: Callable
	func randf() -> float:
		draws+=1
		if callback.is_valid():callback.call(draws)
		return value
class Reactions extends RefCounted:
	var value:=100.0
	func randf_range(_a: float,_b: float) -> float:return value
var checks:=0
var failures:=0
func check(ok: bool, message: String) -> void:
	checks+=1
	if not ok:failures+=1;push_error(message)
func _initialize() -> void:call_deferred("run")
func fixture() -> Dictionary:
	var f: Dictionary={"control":Registry.new(),"clock":Clock.new(),"world":preload("res://scripts/social_world.gd").new(),"social":Social.new(),"contacts":Contacts.new(),"actors":[],"published":[]}
	for node in [f.clock,f.world,f.social,f.contacts]:root.add_child(node)
	f.clock.set_process(false)
	f.clock.total_minutes=635
	var active:=func(person):return f.control.get_resident(person.id)==person
	f.world.resident_active=active
	f.social.setup(f.world,f.clock,[],active,f.control.social_links)
	f.contacts.setup(f.control,f.clock,active,f.social)
	f.contacts.operation_rng=Gate.new();f.contacts.participant_rng=Gate.new();f.social.rng=Reactions.new()
	for index in 3:
		var actor:=Actor.new();actor.data=Data.new("independent_%d"%index,"Иван",30)
		f.control.register_resident(actor.data);root.add_child(actor);actor.add_child(actor.intents);actor.intents.setup(actor.data)
		actor.operation_start_provider=f.contacts.submit_operation
		f.actors.append(actor);f.world.register(actor)
	f.contacts.presence_provider=func(_runtime):return {"people":f.actors.map(func(actor):return actor.data)}
	f.social.interaction_committed.connect(func(result):f.published.append(result.confirmed_context()))
	f.control.resident_unregistered.connect(func(id):f.social.cancel_resident(id))
	return f
func cleanup(f: Dictionary) -> void:
	f.contacts.operation_rng.callback=Callable()
	f.contacts.ordinary_attempt=Callable()
	for connection in f.control.resident_unregistered.get_connections():f.control.resident_unregistered.disconnect(connection.callable)
	for actor in f.actors:
		for connection in actor.data.relationship_changed.get_connections():actor.data.relationship_changed.disconnect(connection.callable)
	for actor in f.actors:actor.free()
	for node in [f.contacts,f.social,f.world,f.clock]:node.free()
func run() -> void:
	without_narrative()
	ordinary_branches()
	departures_and_cancellation()
	reentrant()
	provider_invalidation()
	intentional_groups()
	print("Independent social contacts: %d checks, %d failures"%[checks,failures]);quit(1 if failures else 0)
func without_narrative() -> void:
	var f:=fixture();var a: Node=f.actors[0];var b: Node=f.actors[1]
	f.contacts.presence_provider=func(_runtime):return {"people":[a.data,b.data]}
	var owner:=RefCounted.new()
	a.begin_operation(owner,"LEISURE")
	var record: Dictionary=Receipt.capture(owner).outcome
	check(record.status=="contact" and f.published.size()==1,"Contact is committed and published with no narrative subscriber or service")
	check(a.data.get_opinion(b.data.id)==1 and b.data.get_opinion(a.data.id)==1,"Both directed opinions change without EventEngine")
	check(f.published[0].payload.operation.id==Receipt.capture(owner).id and f.published[0].payload.interaction=="LEISURE","Confirmed result retains the existing operation/social.resolved contract")
	a.begin_operation(owner,"LEISURE")
	check(f.published.size()==1 and f.contacts.operation_rng.draws==1,"Duplicate start cannot repeat contact or consume RNG without a narrative ledger")
	f.social.rng.value=0.0
	a.begin_operation(owner,"RECIPE",1,{"recipe_id":"same-test"})
	check(a.data.get_opinion(b.data.id)==0 and b.data.get_opinion(a.data.id)==0,"Negative reactions also use ordinary directed opinion changes")
	for epoch in range(2,82):a.begin_operation(owner,"RECIPE",epoch)
	check(a.data.get_opinion(b.data.id)==-80 and b.data.get_opinion(a.data.id)==-80,"Repeated negative contacts retain the original directed deltas")
	check(f.control.social_links.get_level(a.data,b.data)==-3,"Distinct confirmed operations at the same minute develop links without narrative or a cooldown")
	cleanup(f)
func ordinary_branches() -> void:
	for partner in [true,false]:
		for value in [0.0,0.5,1.0]:
			var f:=fixture();var a: Node=f.actors[0]
			f.contacts.presence_provider=func(_actor):return {"people":[f.actors[1].data] if partner else []}
			f.contacts.operation_rng.value=value
			var calls: Array=[]
			f.contacts.ordinary_attempt=func(_item,guard):calls.append(guard.call());return {"status":"no_match"}
			a.begin_operation(RefCounted.new(),"REST")
			var contact: bool=partner and value<.5
			var ordinary: bool=not contact and value<.5
			check(f.published.size()==int(contact) and calls.size()==int(ordinary),"Boundary gates choose exactly one branch, with or without an observer")
			check(f.contacts.operation_rng.draws==(2 if partner and not contact else 1),"Admission draw counts retain the two exclusive 50% gates")
			cleanup(f)
func departures_and_cancellation() -> void:
	for moment in ["gate","reaction","notice","owner","intent"]:
		var f:=fixture();var a: Node=f.actors[0];var b: Node=f.actors[1]
		f.contacts.presence_provider=func(_actor):return {"people":[a.data,b.data]}
		var owner: Node=Node.new();root.add_child(owner)
		var calls: Array=[]
		f.contacts.ordinary_attempt=func(_item,_guard):calls.append(true);return {"status":"no_match"}
		if moment=="gate":f.contacts.participant_rng.callback=func(_draw):f.control.unregister_resident(b.data.id)
		if moment=="owner":f.contacts.operation_rng.callback=func(_draw):owner.queue_free()
		if moment=="intent":f.contacts.operation_rng.callback=func(_draw):a.intents.current_intent=preload("res://scripts/resident_intent.gd").new()
		if moment in ["notice","reaction"]:
			if moment=="reaction":
				f.contacts.presence_provider=func(_actor):return {"people":[a.data,b.data] if f.contacts.operation_rng.draws==0 else []}
			else:
				a.data.relationship_changed.connect(func(_id):
					check(b.data.get_opinion(a.data.id)==1,"Both opinions are installed before departure callbacks")
					f.control.unregister_resident(b.data.id))
		a.begin_operation(owner,"LEISURE")
		var committed: bool=moment=="notice"
		check(a.data.get_opinion(b.data.id)==int(committed) and b.data.get_opinion(a.data.id)==int(committed),"Participant/owner/intent invalidation never leaves a half contact: "+moment)
		check(f.published.is_empty(),"Invalid contacts are not published: "+moment)
		check(calls.size()==int(moment in ["gate","reaction"]),"Only an uncommitted contact with a live source may take ordinary fallback: "+moment)
		f.contacts.participant_rng.callback=Callable()
		if not owner.is_queued_for_deletion():owner.free()
		cleanup(f)
func reentrant() -> void:
	var f:=fixture();var a: Node=f.actors[0];var b: Node=f.actors[1]
	f.contacts.presence_provider=func(_actor):return {"people":[a.data,b.data]}
	var first:=RefCounted.new();var next:=RefCounted.new();var once: Array=[false]
	f.contacts.presence_provider=func(_actor):
		a.begin_operation(first,"LEISURE")
		return {"people":[a.data,b.data]}
	a.data.relationship_changed.connect(func(_id):
		if once[0]:return
		once[0]=true
		a.begin_operation(first,"LEISURE")
		a.begin_operation(next,"REST"))
	a.begin_operation(first,"LEISURE")
	check(f.published.size()==2 and f.contacts.operation_statistics.contacts==2,"Nested providers and notifications preserve one receipt per operation and drain the social FIFO")
	check(a.data.get_opinion(b.data.id)==2 and b.data.get_opinion(a.data.id)==2,"Nested contacts preserve both installed directions")
	check(f.published[0].payload.operation.id!=f.published[1].payload.operation.id,"Independent nested operations retain unique identity")
	cleanup(f)
func intentional_groups() -> void:
	var f:=fixture();var a: Node=f.actors[0];var b: Node=f.actors[1];var outsider: Node=f.actors[2]
	f.contacts.presence_provider=Callable()
	var group=preload("res://scripts/conversation_group.gd").new(1)
	group.add_participant(a.data.id);group.add_participant(b.data.id);f.world.groups[1]=group
	for actor in f.actors:actor.data.activity=Activity.TALKING
	f.world.conversation_joined.emit(a.data.id)
	check(f.published.size()==1 and f.published[0].other.id==b.data.id,"Outdoor intentional conversation uses its own real group without GameEventService")
	check(a.data.get_opinion(outsider.data.id)==0,"An unrelated outdoor talker is never selected")
	f.world.conversation_joined.emit(a.data.id)
	check(f.published.size()==1,"Repeated joined notification shares the original conversation intent receipt")
	cleanup(f)

func provider_invalidation() -> void:
	for scenario in ["free_runtime","replace_intent","unregister_source","unregister_partner"]:
		var f:=fixture();var a: Node=f.actors[0];var b: Node=f.actors[1]
		var owner:=RefCounted.new();var reads: Array=[0]
		f.contacts.presence_provider=func(_runtime):
			reads[0]+=1
			if reads[0]==1:
				if scenario=="free_runtime":a.free()
				if scenario=="replace_intent":a.intents.current_intent=preload("res://scripts/resident_intent.gd").new()
				if scenario=="unregister_source":f.control.unregister_resident(a.data.id)
			if reads[0]==3 and scenario=="unregister_partner":f.control.unregister_resident(b.data.id)
			return {"people":[f.control.get_resident("independent_0"),b.data]}
		var first: RefCounted=a.data
		f.contacts.submit_operation(a,owner,"LEISURE")
		check(first.get_opinion(b.data.id)==0 and b.data.get_opinion(first.id)==0 and f.published.is_empty(),"A reentrant presence provider cannot revive a removed participant or changed intent: "+scenario)
		check(Receipt.capture(owner).submitted,"Provider invalidation retains the spent receipt: "+scenario)
		if scenario=="free_runtime":f.actors.erase(a)
		cleanup(f)
