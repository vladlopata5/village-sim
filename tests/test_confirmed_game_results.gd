extends SceneTree
const Result=preload("res://scripts/confirmed_game_result.gd")
const Person=preload("res://scripts/resident_data.gd")
const Registry=preload("res://scripts/player_control.gd")
const Clock=preload("res://scripts/game_time.gd")
const Skill=preload("res://scripts/skill_type.gd").Type
const Site=preload("res://scripts/building_instance.gd")
const Definition=preload("res://scripts/building_definition.gd")
const Types=preload("res://scripts/building_type.gd").Type
const Unlocks=preload("res://scripts/building_unlocks.gd")
const Social=preload("res://scripts/social_event_service.gd")
const Context=preload("res://scripts/social_event.gd").Context
var checks:=0
var failures:=0
class ReactionRolls extends RefCounted:
	var draws:=0
	func randf_range(_a: float,_b: float) -> float:draws+=1;return 100.0
func check(ok: bool,message: String) -> void:
	checks+=1
	if not ok:failures+=1;push_error(message)
func _initialize() -> void:call_deferred("run")
func make_clock(minute: int) -> Node:
	var clock:=Clock.new();root.add_child(clock);clock.set_process(false);clock.total_minutes=minute;return clock
func disconnect_all(source: Object, signals: Array) -> void:
	for name in signals:
		for connection in source.get_signal_connection_list(name):source.disconnect(name,connection.callable)
func run() -> void:
	value_contract()
	skills()
	construction()
	discoveries()
	social_contacts()
	await meals()
	print("Confirmed game results: %d checks, %d failures"%[checks,failures]);quit(1 if failures else 0)
func value_contract() -> void:
	var producer:=RefCounted.new();var reader:=RefCounted.new();var other_reader:=RefCounted.new()
	var context: Dictionary={"nested":{"list":[1,2]}}
	var person:=Person.new("same","Иван",20);var registry:=Registry.new();registry.register_resident(person)
	var fact:=Result.new(producer,"test","existing-id",123,[Result.resident(person,"actor")],context)
	context.nested.list[0]=99
	var view:=fact.snapshot();view.context.nested.list[1]=777;view.participants.clear();view.type="edited"
	check(fact.snapshot().context.nested.list==[1,2] and fact.snapshot().participants.size()==1 and fact.snapshot().type=="test","Input and subscriber mutations cannot edit the canonical fact")
	check(fact._data.is_read_only() and fact._data.context.is_read_only() and fact._data.context.nested.list.is_read_only(),"Internal dictionaries and arrays are recursively read-only")
	check(fact.take_once(reader) and not fact.take_once(reader) and fact.take_once(other_reader),"Receipt deduplicates each consumer before reentrant processing")
	check(fact.active_resident("actor",registry)==person and fact.belongs_to(producer),"Original participant and producer identities resolve")
	registry.unregister_resident(person.id);var replacement:=Person.new(person.id,"Анна",30);registry.register_resident(replacement)
	check(fact.active_resident("actor",registry)==null,"A reused public ID never substitutes the original participant")
	other_reader=null;var next_reader:=RefCounted.new();check(fact.take_once(next_reader) and fact._readers.size()==2,"Consumption retains only weak live consumer references")
	var unbound:=Result.new(producer,"test","unknown-time",-1,[],{})
	check(not unbound.snapshot().time_known and unbound.snapshot().minute==-1,"Missing clock is explicit, never invented as game minute zero")
func skills() -> void:
	var clock:=make_clock(635);var person:=Person.new("rank","Иван",25);person.bind_result_clock(clock)
	var reader:=RefCounted.new();var facts: Array=[]
	person.skill_changed.connect(func(_skill,_gain,_previous):
		if person.get_skill_xp(Skill.LOGISTICS)==400:
			clock.total_minutes=700;person.add_skill_xp(Skill.LOGISTICS,600))
	person.skill_raised.connect(func(id,_skill,_old,_new):
		var fact: RefCounted=person.skill_result()
		check(fact!=null and fact.snapshot().occurrence_id==str(id) and fact.take_once(reader) and not fact.take_once(reader),"Real rank signal exposes its once-only source receipt")
		facts.append(fact))
	person.add_skill_xp(Skill.LOGISTICS,400)
	check(facts.size()==2 and facts[0].snapshot().minute==635 and facts[1].snapshot().minute==700,"Nested ranks keep their original commit times, before skill_changed callbacks")
	check(facts[0].snapshot().context.previous_rank==0 and facts[1].snapshot().context.previous_rank==1,"Rank payload retains old/new ranks rather than later live state")
	check(person.skill_result()==null and person._pending_skill_raises.is_empty(),"No completed-rank journal remains on the resident")
	disconnect_all(person,["skill_changed","skill_raised"])
	var fake: Array=[];person.skill_raised.connect(func(_id,_s,_p,_n):fake.append(person.skill_result()))
	person.skill_raised.emit(999,Skill.LOGISTICS,0,1)
	check(fake==[null],"A synthetic legacy rank callback cannot manufacture a confirmed fact")
	var before:=person.get_skill_xp(Skill.LOGISTICS);var rng_state: int=person.xp_rng.state
	for fact in facts:fact.snapshot();fact.take_once(reader)
	check(person.get_skill_xp(Skill.LOGISTICS)==before and person.xp_rng.state==rng_state and person.memories.size()==0 and person.moodlets.size()==0,"Reading rank facts has no gameplay, memory, moodlet or RNG consequences")
	disconnect_all(person,["skill_raised"]);facts.clear();clock.free()
func make_site(registry: RefCounted,clock: Node) -> RefCounted:
	var definition: RefCounted=Definition.for_type(Types.HOME);definition.construction_requirements={};definition.construction_work_required=1;definition.max_builders=2
	preload("res://tests/construction_recipe_expectations.gd").single_stage(definition)
	var site:=Site.new(&"fact-site",definition,Vector2.ZERO,Site.State.UNDER_CONSTRUCTION)
	site.bind_result_context(clock,registry);return site
func construction() -> void:
	var clock:=make_clock(801);var registry:=Registry.new();var person:=Person.new("builder","Иван",22);registry.register_resident(person)
	var site:=make_site(registry,clock);var reader:=RefCounted.new();var facts: Array=[]
	site.claim_builder_slot(person.id)
	site.construction_changed.connect(func():
		if site.is_built():clock.total_minutes=999;registry.unregister_resident(person.id);registry.register_resident(Person.new(person.id,"Замена",20)))
	site.construction_completed.connect(func(snapshot):snapshot.minute=1;snapshot.assigned_builder_ids.clear())
	site.construction_completed.connect(func(_snapshot):
		var fact: RefCounted=site.construction_result()
		if fact.take_once(reader):facts.append(fact))
	check(site.add_construction_work(1) and site.complete_construction(),"Real first construction completes without EventEngine")
	check(facts.size()==1 and facts[0].snapshot().minute==801 and facts[0].snapshot().context.assigned_builder_ids==[person.id],"Clock and builders are captured before construction_changed or edited signal dictionaries")
	check(facts[0].snapshot().participants[0].instance==person.get_instance_id() and facts[0].active_resident("builder:"+person.id,registry)==null,"Builder identity survives departure; replacement cannot be selected")
	var duplicate: Dictionary=facts[0].snapshot().context;duplicate["minute"]=5
	site.construction_completed.emit(duplicate)
	check(facts.size()==1 and not site.complete_construction(),"Duplicate construction notification does not create another receipt")
	disconnect_all(site,["construction_changed","construction_completed"]);clock.free()
func discoveries() -> void:
	var person:=Person.new("discoverer","Иван",24);var registry:=Registry.new();registry.register_resident(person)
	var state:=Unlocks.new();state.resident_active=registry.is_resident_active
	var reader:=RefCounted.new();var count: Array=[0]
	state.discovered.connect(func(type):
		var fact: RefCounted=state.discovery_result(type)
		if fact.take_once(reader):count[0]+=1
		var copy: Dictionary=fact.snapshot();copy.context.building_type=-100)
	for kind in Unlocks.CONDITIONS:state.observe(kind,"existing-operation-"+kind,person,10,912)
	check(count[0]==8 and state._discovery_results.size()==8,"Exactly eight source receipts, reusing the existing eight discoveries")
	for repeat in 1000:
		for kind in Unlocks.CONDITIONS:state.observe(kind,str(repeat),person,10,999)
	check(count[0]==8 and state._discovery_results.size()==8 and state.snapshot().seen.is_empty(),"Repeated operations do not accumulate a journal or extra facts")
	var farm_fact: RefCounted=state.discovery_result(Types.FARM)
	check(farm_fact.snapshot().minute==912 and farm_fact.snapshot().occurrence_id==state.discovery(Types.FARM).occurrence_id and farm_fact.snapshot().context.building_type==Types.FARM,"Discovery uses the frozen existing occurrence, time and operation")
	var store_before:=person.moodlets.find();var memory_before:=person.memories.find();var xp_state: int=person.xp_rng.state
	for type in Unlocks.CONDITIONS.values():state.discovery_result(type).snapshot();state.discovery_result(type).take_once(reader)
	check(person.moodlets.find()==store_before and person.memories.find()==memory_before and person.xp_rng.state==xp_state,"Fact reads cannot repeat progress_driver or touch memory/XP")
	disconnect_all(state,["discovered"])
func social_contacts() -> void:
	var clock:=make_clock(1000);var registry:=Registry.new();var a:=Person.new("a","Иван",25);var b:=Person.new("b","Анна",22)
	registry.register_resident(a);registry.register_resident(b)
	var social:=Social.new();root.add_child(social);social.clock=clock;social.rng=ReactionRolls.new();social._resident_active=registry.is_resident_active
	var reader:=RefCounted.new();var facts: Array=[]
	social.interaction_committed.connect(func(result):
		var changed: Dictionary=result.confirmed_result().snapshot();changed.context.reaction_1="edited";changed.participants.clear())
	social.interaction_committed.connect(func(result):
		var fact: RefCounted=result.confirmed_result()
		if fact.take_once(reader):facts.append(fact))
	var resolved_contact:=social.resolve(a,b,Context.CONVERSATION)
	check(facts.size()==1 and facts[0].snapshot().minute==1000 and facts[0].snapshot().context.reaction_1=="POSITIVE" and facts[0].snapshot().context.reaction_2=="POSITIVE","Social receipt preserves confirmed reactions despite another reader editing a copy")
	check(a.get_opinion(b.id)==1 and b.get_opinion(a.id)==1 and social.rng.draws==2,"Facts add no RNG or opinion changes to the normal two reactions")
	social.interaction_committed.emit(resolved_contact)
	check(facts.size()==1 and facts[0].active_resident("other",registry)==b,"A repeated confirmed social notification is processed once per reader")
	check(a.memories.size()==0 and a.moodlets.size()==0 and registry.social_links.get_level(a,b)==0,"No narrative or automatic link transitions from facts")
	var unconfirmed:=preload("res://scripts/social_event.gd").new();check(unconfirmed.confirmed_result()==null,"Synthetic/unpublished social result is not a confirmed fact")
	disconnect_all(social,["interaction_committed"])
	var weak_facts: Array=[]
	social.interaction_committed.connect(func(contact):weak_facts.append(weakref(contact.confirmed_result())))
	for index in 32:
		social.resolve(a,b,Context.WORK)
	check(social._committed.is_empty() and social._resolving.is_empty() and weak_facts.all(func(reference):return reference.get_ref()==null),"Social facts do not form a retained operation journal")
	disconnect_all(social,["interaction_committed"]);social.free();clock.free()
func meals() -> void:
	var world: Node=preload("res://tests/need_test_setup.gd").make_scene(self,420,6)
	world.game_events.free();world.game_events=null;world.social_events.enabled=false;world.game_logger.console_enabled=false
	var actor: Node=world.resident_runtimes[0];actor.data.set_traits([]);actor.decision._deciding=true;actor.intents.abort_current(actor.intents.current_intent)
	var reader:=RefCounted.new();var weak_facts: Array=[];var delivered: Array=[]
	actor.needs.meal_completed.connect(func(snapshot):snapshot.hunger=99;snapshot.meal_id="edited")
	actor.needs.meal_completed.connect(func(_snapshot):
		var fact: RefCounted=actor.needs.meal_result()
		if fact!=null and fact.take_once(reader):
			delivered.append(fact.snapshot());weak_facts.append(weakref(fact)))
	actor.data.hunger=80;actor.need_dynamics._fractions[0]=0
	check(actor.needs.try_eat(8000),"Actual paid meal starts without Engine");actor.view._process(100);world.game_time.advance(30)
	check(delivered.size()==1 and delivered[0].minute==450 and delivered[0].context.hunger==20 and delivered[0].occurrence_id!="edited","Meal canonical receipt ignores edited legacy signal payload")
	check(actor.needs.meal_result()==null and weak_facts[0].get_ref()==null,"A completed meal leaves no receipt/history retained by the source")
	actor.needs.meal_completed.emit({"meal_id":"fake","hunger":20})
	check(delivered.size()==1,"Synthetic/late duplicate callback outside real delivery has no confirmed fact")
	check(actor.data.memories.size()==0 and actor.data.moodlets.size()==0 and actor.data.hunger==20,"An ordinary non-GLUTTON meal gains no consequences from reading facts")
	# A second completion may nest inside a legacy listener: preserve the outer receipt.
	actor.needs.meal_completed.connect(func(_snapshot):
		actor.data.hunger=80;actor.need_dynamics._fractions[0]=0
		actor.intents.abort_current(actor.intents.current_intent)
		check(actor.needs.try_eat(8000),"Nested independent meal starts");actor.view._process(100);world.game_time.advance(30),CONNECT_ONE_SHOT)
	actor.data.hunger=80;actor.need_dynamics._fractions[0]=0;check(actor.needs.try_eat(8000),"Next real meal starts");actor.view._process(100);world.game_time.advance(30)
	check(delivered.size()==3 and delivered[1].id!=delivered[2].id and delivered[1].minute==480 and delivered[2].minute==510,"Nested completions retain their own immutable identities and times")
	check(actor.needs.meal_result()==null and weak_facts.all(func(reference):return reference.get_ref()==null),"No completed-meal receipts accumulate after nested delivery")
	world.free();await process_frame
