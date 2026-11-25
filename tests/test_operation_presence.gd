extends "res://tests/test_leisure_places.gd"
const Event=preload("res://scripts/social_event.gd")
class ZeroRng extends RefCounted:
	var draws:=0
	func randf() -> float:draws+=1;return 0.0
class ReactionRng extends ZeroRng:
	func randf_range(_a: float,_b: float) -> float:return 100.0
var rows: Array=[]

func run() -> void:
	for type in [T.BENCH,T.GAZEBO,T.DINING_HALL]:
		for mode in ["leisure_leisure","leisure_meal","leisure_work","work_work","meal_meal","conversation_leisure"]:
			await scenario(type,mode)
	await exclusions()
	await pending_venue_claims()
	await removed_object()
	print("OPERATION_PRESENCE ",JSON.stringify(rows))
	print("Operation presence: %d checks, %d failures"%[checks,failures]);quit(1 if failures else 0)

func configure(world: Node) -> void:
	world.social_events.enabled=true
	world.social_events.rng=ReactionRng.new()
	world.social_contacts.operation_rng=ZeroRng.new()
	world.social_contacts.participant_rng=ZeroRng.new()
	world.game_events.selector.set_chance("social.resolved",0.0)

func scenario(type: int, mode: String) -> void:
	var world=ready_world();configure(world)
	var object=place(world,type,Vector3(-18,0,20))
	world.warehouse_data.resources.add(R.FOOD,20)
	if type==T.DINING_HALL:object.resources.add(R.FOOD,10)
	# Explicitly allow a test rest in the hall; production hall capability stays unchanged.
	if type==T.DINING_HALL:object.definition.allows_leisure=true;object.definition.leisure_bonus=1000
	var first: Node=world.resident_runtimes[1];var second: Node=world.resident_runtimes[2]
	var contacts: Array=[]
	world.social_events.interaction_committed.connect(func(e):contacts.append(e.confirmed_context()))
	if mode=="meal_meal":
		first.data.hunger=80;check(first.needs.try_eat(8000),"First eater acquires a genuine portion");transport_walk(first)
	else:start_at(first,object.id);transport_walk(first)
	check(first.view.is_inside_building(object.id),"First participant really occupies the requested object")
	if mode=="conversation_leisure":
		var partner: Node=world.resident_runtimes[3]
		check(second.social.try_social_at(partner.data.id,5600),"A real intentional conversation starts next to the resting visitor")
		transport_walk(second);transport_walk(partner)
		check(second.data.activity==A.TALKING and partner.data.activity==A.TALKING,"Both actual talkers arrived")
		var group: RefCounted=world.social_world.group_of(second.data.id)
		var talkers_inside: bool=group.venue_id==object.id and second.data.id in group.participants and partner.data.id in group.participants
		var before: int=contacts.size()
		first.intents.abort_current(first.intents.current_intent)
		start_at(first,object.id);transport_walk(first)
		check(contacts.size()==before+(1 if talkers_inside else 0),"New rest sees actual talkers only when their group physically fits the same object")
		rows.append({"object":T.keys()[type],"mode":mode,"contacts":contacts.size(),"talkers_inside":talkers_inside,"contexts":contacts.map(func(c):return c.payload.interaction)})
		world.free();await process_frame
		return
	if mode.ends_with("meal"):
		second.data.hunger=80;check(second.needs.try_eat(8000),"Second eater acquires a genuine portion");transport_walk(second)
	else:
		start_at(second,object.id);transport_walk(second)
	check(second.view.is_inside_building(object.id) and contacts.size()==1,"One physical action-start contact; no legacy meal/work double hook")
	var expected: String="MEAL" if mode.ends_with("meal") else "LEISURE"
	check(contacts[0].payload.interaction==expected,"The trigger retains its real interaction context")
	if mode in ["leisure_work","work_work"]:
		# Pool-level test: real occupied places, explicit activities, no fabricated worker recipes.
		if mode=="work_work":first.data.activity=A.WORKING
		second.data.activity=A.WORKING
		var previous: int=contacts.size()
		second.begin_operation(RefCounted.new(),"RECIPE",0,{"recipe_id":"test-presence-only"})
		check(contacts.size()==previous+1 and contacts.back().payload.interaction=="WORK","Working occupants use exactly the same physical pool as visitors")
	rows.append({"object":T.keys()[type],"mode":mode,"contacts":contacts.size(),"contexts":contacts.map(func(c):return c.payload.interaction)})
	world.free();await process_frame

func exclusions() -> void:
	var world=ready_world();configure(world)
	var object=place(world,T.BENCH,Vector3(-18,0,20))
	var first: Node=world.resident_runtimes[1];var second: Node=world.resident_runtimes[2]
	start_at(first,object.id) # Reservation only; no actual arrival.
	start_at(second,object.id);transport_walk(second)
	check(world.social_contacts.operation_statistics.contacts==0,"A reservation and an approaching resident never count as physical presence")
	transport_walk(first)
	check(world.social_contacts.operation_statistics.contacts==1,"Contact becomes possible only at real arrival")
	first.data.activity=A.SLEEPING
	var previous: int=world.social_contacts.operation_statistics.contacts
	second.begin_operation(RefCounted.new(),"LEISURE")
	check(world.social_contacts.operation_statistics.contacts==previous,"Sleeping occupants are excluded")
	first.data.activity=A.RELAXING
	world.player_control.unregister_resident(first.data.id,false)
	second.begin_operation(RefCounted.new(),"LEISURE")
	check(world.social_contacts.operation_statistics.contacts==previous,"Inactive, still-loaded residents are excluded")
	world.free();await process_frame
	world=ready_world();configure(world)
	first=world.resident_runtimes[1];second=world.resident_runtimes[2]
	check(first.social.try_leisure(4500) and second.social.try_leisure(4500),"Both residents rest on open ground")
	check(world.social_contacts.operation_statistics.contacts==0,"Nearby open-ground action starts do not create random contacts")
	first.intents.abort_current(first.intents.current_intent);second.intents.abort_current(second.intents.current_intent)
	check(first.social.try_social_at(second.data.id,5600),"Intentional street conversation is still available")
	transport_walk(first);transport_walk(second)
	check(first.data.activity==A.TALKING and second.data.activity==A.TALKING and world.social_contacts.operation_statistics.contacts==2,"Two intentional conversation participants enter the same common mechanism once each, including outdoors")
	world.free();await process_frame

func pending_venue_claims() -> void:
	var world=ready_world();configure(world)
	var object=place(world,T.GAZEBO,Vector3(-18,0,20))
	var first: Node=world.resident_runtimes[0];var second: Node=world.resident_runtimes[1]
	var third: Node=world.resident_runtimes[2];var fourth: Node=world.resident_runtimes[3]
	check(first.social.try_social_at(second.data.id,5600),"A venue reserves two ordinary places before either participant arrives")
	start_at(third,object.id);transport_walk(third)
	check(world.social_contacts.operation_statistics.contacts==0,"A venue's pre-arrival occupied claims are not physical participants")
	transport_walk(first)
	check(first.data.activity==A.IDLE and world.social_venues.physical_location_id(first.data.id)==object.id,"An actually arrived waiting participant is physical presence")
	var contacts: Array=[]
	world.social_events.interaction_committed.connect(func(event):contacts.append(event.confirmed_context()))
	start_at(fourth,object.id);transport_walk(fourth)
	var present: Dictionary=world.social_contacts.minimal(fourth,"LEISURE",{})
	check(first.data in present.people and second.data not in present.people,"The physical pool includes the arrived waiting visitor and excludes the travelling partner")
	check(contacts.size()==1 and contacts[0].other.id in [first.data.id,third.data.id],"Exactly one contact selects one of the actual waiting/resting visitors")
	world.free();await process_frame

class RemovingRng extends RefCounted:
	var callback: Callable
	func randf() -> float:
		if callback.is_valid():
			var action:=callback;callback=Callable();action.call()
		return 0.0

func removed_object() -> void:
	var world=ready_world();configure(world)
	var object=place(world,T.BENCH,Vector3(-18,0,20))
	var first: Node=world.resident_runtimes[1];var second: Node=world.resident_runtimes[2]
	world.game_events.enabled=false
	start_at(first,object.id);transport_walk(first)
	start_at(second,object.id);transport_walk(second)
	world.game_events.enabled=true
	var gate:=RemovingRng.new()
	gate.callback=func():world.building_uses.unregister(object.id);world.player_control.unregister_building(object.id)
	world.social_contacts.operation_rng=gate
	var before: int=world.social_contacts.operation_statistics.contacts
	var ordinary_before: int=world.social_contacts.operation_statistics.ordinary_attempts
	var opinions: Array=[first.data.get_opinion(second.data.id),second.data.get_opinion(first.data.id)]
	second.begin_operation(RefCounted.new(),"LEISURE")
	check(world.social_contacts.operation_statistics.contacts==before and world.social_contacts.operation_statistics.ordinary_attempts==ordinary_before,"Removing the object inside a branch callback cancels rather than revives a stale operation")
	check(opinions==[first.data.get_opinion(second.data.id),second.data.get_opinion(first.data.id)],"Removed physical object cannot apply either directed reaction")
	world.free();await process_frame
