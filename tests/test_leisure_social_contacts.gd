extends "res://tests/test_leisure_places.gd"
const SocialResult=preload("res://scripts/social_event.gd")
class PassingSocialRng extends RefCounted:
	func randf() -> float:return 0.0
	func randi_range(low: int,_high: int) -> int:return low
	func randf_range(_low: float,_high: float) -> float:return 100.0
var audit: Array=[]
func run() -> void:
	for type in [T.BENCH,T.GAZEBO]:
		for mode in ["relax_relax","relax_eat","relax_talk","eat_eat","talk_talk"]:
			var world=ready_world();var object=place(world,type,Vector3(-18,0,20))
			world.warehouse_data.resources.add(R.FOOD,20)
			var actors: Array=world.resident_runtimes
			var first: Node=actors[0];var second: Node=actors[1]
			world.social_events.enabled=true;world.social_events.rng=PassingSocialRng.new()
			world.social_contacts.operation_rng=PassingSocialRng.new();world.social_contacts.participant_rng=PassingSocialRng.new()
			var contacts: Array=[]
			world.social_events.interaction_committed.connect(func(result):contacts.append(result.confirmed_context()))
			var talk_group: RefCounted
			if mode.begins_with("relax"):
				start_at(first,object.id);transport_walk(first)
				check(first.data.activity==A.RELAXING and first.view.is_inside_building(object.id),"Audit relaxer is really inside a shared visitor place")
			if mode=="relax_relax":start_at(second,object.id);transport_walk(second)
			elif mode=="relax_eat" or mode=="eat_eat":
				var eaters: Array=[second] if mode=="relax_eat" else [first,second]
				for eater in eaters:
					eater.data.hunger=80
					check(eater.needs.try_eat(8000),"Audit obtains an actual reserved portion")
					transport_walk(eater)
					check(eater.data.activity==A.EATING and eater.needs.meal_location_id()==object.id and eater.view.is_inside_building(object.id),"Audit eater uses the same real object's visitor slots")
			else:
				var talker: Node=second if mode=="relax_talk" else first
				var partner: Node=actors[2] if mode=="relax_talk" else second
				check(talker.social.try_social_at(partner.data.id,5600),"Existing ordinary conversation, without new triggers")
				transport_walk(talker);transport_walk(partner)
				check(talker.data.activity==A.TALKING and partner.data.activity==A.TALKING,"Both conversation participants really arrived")
				talk_group=world.social_world.group_of(talker.data.id)
				if mode=="relax_talk" and type==T.BENCH:
					check(talk_group!=null and talk_group.venue_id.is_empty() and world.building_uses.inside_count(object.id)==1,"A two-place bench cannot host an extra relaxer plus two talkers; original street fallback remains")
				else:check(talk_group!=null and talk_group.venue_id==object.id,"Existing social venue supports gazebo and two-person bench")
			var pair_contacts:=0
			for contact in contacts:
				if (contact.actor.id==first.data.id and contact.other.id==second.data.id) or (contact.actor.id==second.data.id and contact.other.id==first.data.id):pair_contacts+=1
			check(pair_contacts==(1 if mode in ["eat_eat","relax_relax","relax_eat"] or (mode=="relax_talk" and type==T.GAZEBO) else 2 if mode=="talk_talk" else 0),"Common operation starts create one contact for this physical pair")
			audit.append({"type":"bench" if type==T.BENCH else "gazebo","mode":mode,"pair_contacts":pair_contacts,"all_contacts":contacts.size(),"venue":String(talk_group.venue_id) if talk_group!=null else "","occupied":world.building_uses.inside_count(object.id),"contexts":contacts.map(func(c):return c.payload.interaction)})
			world.free();await process_frame
	print("LEISURE_SOCIAL_AUDIT ",JSON.stringify(audit))
	print("Leisure social audit: %d checks, %d failures"%[checks,failures]);quit(1 if failures else 0)
