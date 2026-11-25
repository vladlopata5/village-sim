extends "res://tests/test_leisure_places.gd"
## Controlled cadence on real occupied places, not an autonomous AI benchmark.
var population:=4
var company_size:=2
var simulation_seed:=42
var days:=2
var daily: Array=[]
var contact_pairs: Dictionary={}
var day_contacts:=0
var day_personal:=0
var day_social:=0
var day_applied:=0
var timings: Array[int]=[]

func run() -> void:
	var world=ready_world()
	world.game_events.enabled=false;world.social_events.enabled=false
	if population>world.resident_runtimes.size():
		var spawner=preload("res://scripts/debug_spawn_service.gd").new();spawner.world=world
		var extra: Dictionary=spawner.spawn_residents(Vector3(-16,0,24),population-world.resident_runtimes.size(),Profession.NONE)
		check(extra.created==population-4,"Requested population is registered through ordinary resident creation")
	var actors: Array=world.resident_runtimes.duplicate()
	check(actors.size()==population,"Exact controlled population")
	for actor in actors:
		actor.decision._deciding=true;actor.data.set_traits([])
		world.player_control.assign_profession(actor.data.id,Profession.NONE)
		for need in actor.data.needs.values():need.value=30
		actor.view.set_physics_process(false)
	for index in range(0,population,company_size):
		var ordinal: int=floori(float(index)/company_size)
		var point:=Vector3(-43+(ordinal%5)*7,0,9+floori(float(ordinal)/5)*6)
		var object=place(world,T.BENCH if company_size==2 else T.GAZEBO,point)
		for offset in range(mini(company_size,population-index)):
			var actor: Node=actors[index+offset]
			actor.view.global_position=point+Vector3(0,0,3)
			start_at(actor,object.id);transport_walk(actor)
			check(actor.view.physical_building_id()==object.id,"Each controlled participant occupies a real ordinary visitor place")
	for index in actors.size():actors[index].data.activity=A.WORKING if index%2==0 else A.RELAXING
	world.game_events.enabled=true
	world.social_events.enabled=true;world.social_events.set_seed(simulation_seed+789)
	world.social_contacts.operation_rng.seed=simulation_seed
	world.social_contacts.participant_rng.seed=simulation_seed+123
	world.game_events.selector.rng.seed=simulation_seed+456
	world.game_events.executor.rng.seed=simulation_seed+654
	var definitions: Array=[]
	for trigger in ["social.resolved","skill.raised","construction.completed","meal.completed","building.unlocked"]:definitions.append_array(world.game_events.catalog.definitions_for(trigger))
	var test_story: Dictionary=preload("res://tests/event_test_setup.gd").definition("test.operation.simulation","operation.started")
	test_story.text={"chronicle":"{actor.name} начинает {payload.operation.kind}."}
	test_story.when={"lt":[{"fact":[{"role":"actor"},"need.value","hunger"]},100]}
	definitions.append(test_story)
	check(world.game_events.catalog.load_data({"definitions":definitions},world.game_events.facts),"Temporary ordinary story shares the existing catalog and executor")
	world.social_events.interaction_committed.connect(func(event):
		var context: Dictionary=event.confirmed_context()
		var pair: Array=[context.actor.id,context.other.id];pair.sort()
		var key: String=JSON.stringify(pair)
		contact_pairs[key]=contact_pairs.get(key,0)+1
		day_contacts+=1
		day_applied+=context.payload.applied_delta_1+context.payload.applied_delta_2)
	world.game_events.event_completed.connect(func(outcome):
		if outcome.definition_id=="test.operation.simulation":day_personal+=1
		else:day_social+=1)
	var owners: Array=[]
	for actor in actors:owners.append(RefCounted.new())
	var initial_starts: int=world.social_contacts.operation_statistics.started
	var before_opinions:=opinions(actors)
	var before_links:=links(world,actors)
	for day in days:
		day_contacts=0;day_personal=0;day_social=0;day_applied=0
		var operations:=0
		var old_possible: int=world.social_contacts.operation_statistics.social_possible
		for step in 60:
			world.game_time.total_minutes=day*1440+420+step*10
			for index in actors.size():
				if index%2!=0 and step%3!=0:continue
				var actor: Node=actors[index]
				var begin: int=Time.get_ticks_usec()
				actor.begin_operation(owners[index],"RECIPE" if index%2==0 else "LEISURE",day*60+step,{"cadence":"controlled"})
				timings.append(Time.get_ticks_usec()-begin)
				operations+=1
		var after:=opinions(actors)
		var net:=0;var absolute:=0
		for key in after:
			var change: int=after[key]-before_opinions.get(key,0)
			net+=change;absolute+=absi(change)
		before_opinions=after
		var current_links:=links(world,actors)
		var transitions:=0;var levels: Dictionary={}
		for pair in current_links:
			if current_links[pair]!=before_links[pair]:transitions+=1
			var level: String=str(current_links[pair]);levels[level]=levels.get(level,0)+1
		before_links=current_links
		daily.append({"day":day+1,"operations":operations,"possible_contacts":world.social_contacts.operation_statistics.social_possible-old_possible,"contacts":day_contacts,"personal_stories":day_personal,"social_stories":day_social,"initiated_per_resident":float(day_contacts)/population,"participations_per_resident":2.0*day_contacts/population,"mechanical_applied_sum":day_applied,"net_opinion_change":net,"absolute_opinion_change":absolute,"changed_link_pairs":transitions,"link_levels":levels})
		world.game_time.total_minutes=day*1440+1380
		preload("res://scripts/memory_store.gd").advance_all(actors.map(func(actor):return actor.data.memories),world.game_time.total_minutes)
	check(world.social_contacts.operation_statistics.started-initial_starts==timings.size(),"Every controlled operation enters exactly once")
	check(world.game_events.context_builder.full_snapshots<=world.social_contacts.operation_statistics.ordinary_attempts+world.social_contacts.operation_statistics.contacts,"No full snapshots on rejected branch gates")
	var pair_histogram: Dictionary={}
	for count in contact_pairs.values():pair_histogram[str(count)]=pair_histogram.get(str(count),0)+1
	var sorted:=timings.duplicate();sorted.sort()
	var result: Dictionary={"population":population,"company_size":company_size,"seed":simulation_seed,"days":days,"daily":daily,"statistics":world.social_contacts.operation_statistics.duplicate(),"unique_pairs":contact_pairs.size(),"pair_contacts_histogram":pair_histogram,"full_snapshots":world.game_events.context_builder.full_snapshots,"performance":{"calls":timings.size(),"total_us":timings.reduce(func(a,b):return a+b,0),"p95_us":sorted[int(sorted.size()*.95)],"max_us":sorted.back()},"ledgers":{"service":world.game_events._outcomes.size(),"completed":world.game_events.completed_events().size(),"selector":world.game_events.selector._seen.size(),"executor":world.game_events.executor._outcomes.size(),"chronicle":world.game_events.chronicle.size()}}
	print("OPERATION_SIMULATION ",JSON.stringify(result))
	world.free();await process_frame
	print("Operation simulation: %d checks, %d failures"%[checks,failures]);quit(1 if failures else 0)

func opinions(actors: Array) -> Dictionary:
	var result: Dictionary={}
	for actor in actors:
		for other in actors:
			if actor!=other:result[actor.data.id+":"+other.data.id]=actor.data.get_opinion(other.data.id)
	return result

func links(world: Node, actors: Array) -> Dictionary:
	var result: Dictionary={}
	for first in actors.size():
		for second in range(first+1,actors.size()):
			result[actors[first].data.id+":"+actors[second].data.id]=world.player_control.social_links.get_level(actors[first].data,actors[second].data)
	return result
