extends "res://tests/test_event_effects.gd"
const Receipt=preload("res://scripts/operation_event_start.gd")
const Social=preload("res://scripts/social_event_service.gd")
const SocialResult=preload("res://scripts/social_event.gd")
class Actor extends Node:
	var data: RefCounted
	var intents=preload("res://scripts/resident_intent_controller.gd").new()
class ContactProbe extends Social:
	var selected: Dictionary={}
	func resolve(a: RefCounted,b: RefCounted,_context: SocialResult.Context,_tags_a: Array=[],_tags_b: Array=[],_location: StringName=&"",operation: Dictionary={}) -> SocialResult:
		operation["committed"]=true
		selected[b.id]=selected.get(b.id,0)+1
		var result:=SocialResult.new()
		result._confirmed_context={"occurrence_id":"probe","actor":{"kind":"resident","id":a.id},"other":{"kind":"resident","id":b.id}}
		return result
class PositiveRng extends RefCounted:
	func randf_range(_a: float,_b: float) -> float:return 100.0
var measurements: Array=[]

func fixture(people: Array = []) -> Dictionary:
	var f:=super.fixture(people)
	f.contacts=preload("res://scripts/social_contact_controller.gd").new()
	root.add_child(f.contacts)
	f.contacts.setup(f.control,f.clock,func(person):return f.control.get_resident(person.id)==person,null)
	f.service.attach_operations(f.contacts)
	return f

func cleanup(f: Dictionary) -> void:
	f.contacts.free()
	super.cleanup(f)

func _run() -> void:
	deterministic()
	projection()
	contact_transactions()
	independent_result()
	deferred_ordinary()
	probabilities()
	print("OPERATION_BRANCHES ",JSON.stringify(measurements))
	print("Operation events: %d checks, %d failures"%[checks,failures])
	quit(1 if failures else 0)

func actor_for(f: Dictionary) -> Actor:
	var actor:=Actor.new();actor.data=f.a
	root.add_child(actor);actor.add_child(actor.intents);actor.intents.setup(f.a)
	return actor

func deterministic() -> void:
	var f:=fixture();var actor:=actor_for(f)
	var definition: Dictionary=preload("res://tests/event_test_setup.gd").definition("test.operation","operation.started")
	definition.when={"all":[{"eq":[{"ctx":"payload.operation.kind"},"LEISURE"]},{"eq":[{"fact":[{"role":"actor"},"need.value","hunger"]},f.a.hunger]},{"eq":[{"fact":[{"role":"actor"},"skill.xp","construction"]},0]}]}
	definition.text={"chronicle":"{actor.name}: operation"}
	check(f.service.catalog.load_data({"definitions":[definition]},f.service.facts),"A normal definition uses the common context and selector")
	var rolls:=SequenceRng.new();rolls.values=[0.0]
	f.contacts.operation_rng=rolls
	f.service.selector.rng=CountingRng.new()
	var owner:=RefCounted.new()
	f.contacts.submit_operation(actor,owner,"LEISURE")
	var stamp: RefCounted=Receipt.capture(owner)
	check(stamp.outcome=={"status":"ordinary","story":"completed"} and f.service.chronicle.entries().size()==1,"The admitted ordinary branch uses the existing atomic executor")
	check(rolls.draws==1 and f.service.selector.rng.draws==1,"One 50% gate, then weighted selection only: no second ordinary gate")
	check(f.service.context_builder.full_snapshots==1,"Full facts are built only for admitted content")
	f.contacts.submit_operation(actor,owner,"LEISURE")
	check(rolls.draws==1 and f.service.chronicle.entries().size()==1,"Repeated callback and resume cannot reroll or append")
	var next: RefCounted=Receipt.capture(owner,1)
	check(next!=stamp and Receipt.capture(owner,0)==null,"A new owner epoch advances; stale epochs never reopen")
	actor.free();cleanup(f)
	f=fixture();actor=actor_for(f);rolls=SequenceRng.new();rolls.values=[0.9]
	f.contacts.operation_rng=rolls
	f.contacts.submit_operation(actor,RefCounted.new(),"LEISURE")
	check(f.contacts.operation_statistics.nothing==1 and f.service.context_builder.full_snapshots==0,"A failed ordinary gate copies no journal, skills or full context")
	actor.free();cleanup(f)

func probabilities() -> void:
	for available in [true,false]:
		for seed_value in [42,77,2026,901,1103]:
			var f:=fixture();var actor:=actor_for(f)
			var third:=Data.new("c","Иван",30);f.control.register_resident(third)
			var social:=ContactProbe.new();root.add_child(social);f.service.attach_social(social);f.contacts.setup(f.control,f.clock,func(person):return f.control.get_resident(person.id)==person,social)
			f.service.catalog.load_data({"definitions":[]},f.service.facts)
			f.contacts.presence_provider=func(_actor):return {"people":[f.a,f.b,third] if available else []}
			f.contacts.operation_rng.seed=seed_value;f.contacts.participant_rng.seed=seed_value+123
			var outcomes: Dictionary={"contact":0,"ordinary":0,"nothing":0}
			f.contacts.operation_observed=func(_context,result):outcomes[result.status]+=1
			var owner:=RefCounted.new()
			for epoch in range(4000):f.contacts.submit_operation(actor,owner,"LEISURE",epoch)
			check(outcomes.values().reduce(func(a,b):return a+b,0)==4000,"One and only one branch per operation")
			for key in outcomes:
				var expected: float=(0.5 if key=="contact" else .25) if available else (0.0 if key=="contact" else .5)
				check(absf(float(outcomes[key])/4000-expected)<.04,"Seeded 50/25/25 or 50/50 branches: "+key)
			if available:check(absf(float(social.selected.get("b",0))/outcomes.contact-.5)<.05,"Partners are equiprobable without opinion or trait weighting")
			check(f.service.context_builder.full_snapshots==0 and f.service._outcomes.is_empty() and f.service.selector._seen.is_empty(),"Empty ordinary bucket copies no facts; completed operation receipts do not accumulate global failure ledgers")
			measurements.append({"seed":seed_value,"participants_available":available,"operations":4000,"branches":outcomes,"partners":social.selected.duplicate(),"microseconds":f.contacts.operation_statistics.microseconds})
			social.free();actor.free();cleanup(f)

func contact_transactions() -> void:
	for outcome in ["completed","chance_failed","no_match","vanished_partner","cancel_after_opinions"]:
		var f:=fixture();var actor:=actor_for(f)
		var social:=Social.new();social.clock=f.clock;social.rng=PositiveRng.new();root.add_child(social);f.service.attach_social(social);f.contacts.setup(f.control,f.clock,func(person):return f.control.get_resident(person.id)==person,social)
		var ordinary: Dictionary=preload("res://tests/event_test_setup.gd").definition("test.ordinary","operation.started")
		var story: Dictionary=preload("res://tests/event_test_setup.gd").definition("test.social","social.resolved")
		story.when=outcome!="no_match"
		check(f.service.catalog.load_data({"definitions":[ordinary,story]},f.service.facts),"Both narrative branches share one catalog")
		f.service.selector.set_chance("social.resolved",.5)
		var selection:=CountingRng.new();selection.value=.5 if outcome=="chance_failed" else .0
		f.service.selector.rng=selection
		var rolls:=SequenceRng.new();rolls.values=[0.0,0.0];f.contacts.operation_rng=rolls
		f.contacts.participant_rng=CountingRng.new()
		var reads: Array=[0]
		f.contacts.presence_provider=func(_runtime):
			reads[0]+=1
			return {"people":[] if outcome=="vanished_partner" and reads[0]>1 else [f.b]}
		var callback:=func(_id):actor.intents.current_intent=preload("res://scripts/resident_intent.gd").new()
		if outcome=="cancel_after_opinions":f.a.relationship_changed.connect(callback)
		var owner:=RefCounted.new();f.contacts.submit_operation(actor,owner,"LEISURE")
		var result: Dictionary=Receipt.capture(owner).outcome
		if outcome=="vanished_partner":
			check(result.status=="ordinary" and result.story=="completed" and rolls.draws==2,"No mechanical contact: exactly one ordinary fallback, without reselecting a partner")
			check(f.a.get_opinion(f.b.id)==0 and f.b.get_opinion(f.a.id)==0,"A stale uncommitted contact changes neither opinion")
		else:
			check(result.status=="contact" and rolls.draws==1 and f.contacts.operation_statistics.ordinary_attempts==0,"An installed contact excludes ordinary fallback even without a social story")
			check(f.a.get_opinion(f.b.id)==1 and f.b.get_opinion(f.a.id)==1,"Both mechanical reactions exist independently of story selection")
			check(f.service.chronicle.size()==int(outcome=="completed"),"Completed, failed gate, no-match and cancelled narrative have correct atomic history")
			if outcome=="chance_failed":check(f.service.context_builder.full_snapshots==0,"The 50 percent social follow-up rejection copies no full facts")
		f.contacts.submit_operation(actor,owner,"LEISURE")
		check(rolls.draws==(2 if outcome=="vanished_partner" else 1),"Repeated contact callbacks never consume another branch gate")
		if outcome=="cancel_after_opinions":f.a.relationship_changed.disconnect(callback)
		social.free();actor.free();cleanup(f)

func independent_result() -> void:
	var f:=fixture();var actor:=actor_for(f)
	var definitions: Array=f.service.catalog.definitions_for("skill.raised")
	definitions.append(preload("res://tests/event_test_setup.gd").definition("test.start","operation.started"))
	check(f.service.catalog.load_data({"definitions":definitions},f.service.facts),"Result and start definitions coexist")
	var rolls:=SequenceRng.new();rolls.values=[0.0]
	rolls.on_draw=func(draw):
		if draw==1:f.a.add_skill_xp(Skill.Type.CONSTRUCTION,400)
	f.contacts.operation_rng=rolls
	f.contacts.submit_operation(actor,RefCounted.new(),"LEISURE")
	check(f.a.get_skill_xp(Skill.Type.CONSTRUCTION)==400 and f.service.completed_events().size()==2 and f.service.chronicle.size()==2,"Nested rank result is queued and committed independently of the operation-start lottery")
	check(f.a.memories.find({"type":"skill_progress"}).is_empty(),"Rank chronicle survives without a retired personal record")
	actor.free();cleanup(f)

func projection() -> void:
	var f:=fixture()
	var definition: Dictionary=preload("res://tests/event_test_setup.gd").definition("test.projection","operation.started")
	definition.roles["place"]={"type":"building","from":"ctx.object"}
	definition.roles["other"]={"type":"resident","from":"ctx.other"}
	definition.when={"all":[{"eq":[{"fact":[{"role":"place"},"building.type"]},"BENCH"]},{"eq":[{"fact":[{"role":"place"},"building.built"]},true]},{"exists":{"from":{"fact":[{"role":"actor"},"presence"]},"as":"candidate","where":{"eq":[{"field":[{"local":"candidate"},"id"]},f.b.id]}}},{"eq":[{"fact":[{"role":"other"},"need.value","social"]},f.b.get_need(preload("res://scripts/need_type.gd").Type.SOCIAL).value]}]}
	check(f.service.catalog.load_data({"definitions":[definition]},f.service.facts),"Common definitions can request place and concrete participant needs")
	var context: Dictionary={"trigger":"operation.started","occurrence_id":"projection","minute":100,"actor":{"kind":"resident","id":f.a.id},"other":{"kind":"resident","id":f.b.id},"object":{"kind":"building","id":"bench"},"payload":{"place":{"type":"BENCH","built":true,"state":"BUILT"}}}
	var snapshot: RefCounted=f.service.context_builder.build(context,f.a,[f.a,f.b],f.service.catalog,100,f.control.social_links)
	f.service.selector.facts=snapshot
	check(f.service.selector.run(context,{},false,true,false).status=="selected","Demand-built presence, participant needs and building facts are executable through the existing selector")
	cleanup(f)

func deferred_ordinary() -> void:
	for cancelled in [false,true]:
		var f:=fixture();var actor:=actor_for(f)
		var definitions: Array=f.service.catalog.definitions_for("skill.raised")
		definitions.append(preload("res://tests/event_test_setup.gd").definition("test.deferred","operation.started"))
		check(f.service.catalog.load_data({"definitions":definitions},f.service.facts),"A deferred ordinary attempt shares the real narrative queue")
		f.contacts.operation_rng=CountingRng.new()
		var owner:=RefCounted.new();var once: Array=[false]
		f.service.executor.rng.on_draw=func(_draw):
			if once[0]:return
			once[0]=true
			f.contacts.submit_operation(actor,owner,"LEISURE")
			check(Receipt.capture(owner).outcome=={"status":"ordinary","story":"queued"},"Mechanical branch completes independently while Engine is busy")
			if cancelled:
				f.service.cancel_social_contacts(f.a.id)
				actor.intents.current_intent=preload("res://scripts/resident_intent.gd").new()
		f.a.add_skill_xp(Skill.Type.CONSTRUCTION,400)
		check(f.service.chronicle.size()==(1 if cancelled else 2),"Deferred execution revalidates cancellation before consequences")
		f.contacts.submit_operation(actor,owner,"LEISURE")
		check(f.contacts.operation_statistics.started==1,"Queued narrative never reopens the mechanical receipt")
		f.service.executor.rng.on_draw=Callable()
		actor.free();cleanup(f)
