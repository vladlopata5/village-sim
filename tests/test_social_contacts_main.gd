extends "res://tests/test_operation_presence.gd"
## Real Main3D movement, slots and intentional conversations, with narrative absent.
func run() -> void:
	for mode in ["removed_service","empty_catalog","disabled_service"]:
		var world=ready_world();configure(world)
		if mode=="removed_service":
			world.game_events.free();world.game_events=null
			check(not world.social_contacts.ordinary_attempt.is_valid(),"Removing the narrative service detaches only the optional ordinary sink")
		elif mode=="empty_catalog":
			check(world.game_events.catalog.load_data({"definitions":[]},world.game_events.facts),"No loaded definitions or narrative content")
		else:world.game_events.enabled=false
		var object=place(world,T.GAZEBO,Vector3(-18,0,20))
		var a: Node=world.resident_runtimes[1];var b: Node=world.resident_runtimes[2]
		var contacts: Array=[]
		world.social_events.interaction_committed.connect(func(result):contacts.append(result.confirmed_context()))
		start_at(a,object.id);transport_walk(a)
		start_at(b,object.id);transport_walk(b)
		check(a.view.is_inside_building(object.id) and b.view.is_inside_building(object.id),"Both real resters physically occupy the same gazebo: "+mode)
		check(contacts.size()==1 and a.data.get_opinion(b.data.id)==1 and b.data.get_opinion(a.data.id)==1,"Real arrival produces both opinions and publishes a contact: "+mode)
		var owner:=RefCounted.new()
		b.begin_operation(owner,"RECIPE")
		b.begin_operation(owner,"RECIPE")
		check(contacts.size()==2 and contacts.back().payload.interaction=="WORK","Repeated callback creates just one work-context contact: "+mode)
		check(world.player_control.social_links.get_level(a.data,b.data)==0,"Independent contacts do not change link level: "+mode)
		world.player_control.unregister_resident(a.data.id,false)
		b.begin_operation(RefCounted.new(),"LEISURE")
		check(contacts.size()==2,"Departure is safe and does not contact the still-loaded inactive visitor: "+mode)
		world.free();await process_frame
	await conversations_without_service()
	print("Main3D independent social contacts: %d checks, %d failures"%[checks,failures]);quit(1 if failures else 0)

func conversations_without_service() -> void:
	for indoors in [true,false]:
		var world=ready_world();configure(world)
		world.game_events.free();world.game_events=null
		var a: Node=world.resident_runtimes[1];var b: Node=world.resident_runtimes[2]
		var visitor: Node=world.resident_runtimes[3]
		var contacts: Array=[]
		if indoors:
			var object=place(world,T.GAZEBO,Vector3(-18,0,20))
			start_at(visitor,object.id);transport_walk(visitor)
		else:
			check(visitor.social.try_leisure(4500),"Unrelated resident rests outdoors")
		world.social_contacts.participant_rng=LastPartner.new()
		world.social_events.interaction_committed.connect(func(result):contacts.append(result.confirmed_context()))
		check(a.social.try_social_at(b.data.id,5600),"Actual intentional conversation is accepted without a narrative service")
		transport_walk(a);transport_walk(b)
		check(a.data.activity==A.TALKING and b.data.activity==A.TALKING and contacts.size()==2,"Both conversation starts resolve once without EventEngine")
		if indoors:
			var pool: Array=world.social_contacts.minimal(a,"CONVERSATION",{}).people.filter(func(person):return person!=a.data)
			check(visitor.data in pool,"The indoor conversation shares its real physical pool with the resting visitor")
			var choose:=SelectedPartner.new();choose.value=float(pool.find(visitor.data))/maxi(1,pool.size())
			world.social_contacts.participant_rng=choose
			a.begin_operation(RefCounted.new(),"CONVERSATION")
			check(contacts.back().other.id==visitor.data.id,"An indoor intentional conversation can select the present resting visitor")
		else:check(contacts.all(func(c):return c.other.id in [a.data.id,b.data.id]),"Outdoor conversation selects only its own group, excluding a nearby rester")
		world.free();await process_frame
class LastPartner extends RefCounted:
	func randf() -> float:return 1.0

class SelectedPartner extends RefCounted:
	var value:=0.0
	func randf() -> float:return value
