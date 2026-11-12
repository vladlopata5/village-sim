extends "res://tests/test_event_catalog_content.gd"

const Memory = preload("res://scripts/memory_store.gd")
const Modifiers = preload("res://scripts/resident_modifiers.gd")

class RefusingMemory extends Memory:
	func prepare_add(_record: Dictionary) -> Dictionary:
		return {}

class LateMemory extends Memory:
	var callback: Callable
	var calls := 0
	func prepare_add(record: Dictionary) -> Dictionary:
		calls += 1
		if calls == 2 and callback.is_valid(): callback.call()
		return super.prepare_add(record)

func make(id: String) -> Dictionary:
	var f := fixture()
	only(f, id)
	f.social.rng.rolls = [100, 100] if id == "social.warm_sympathy" else [0, 0]
	f.social._resident_active = f.control.is_resident_active
	f.control.resident_unregistered.connect(func(resident_id):
		f.social.cancel_resident(resident_id)
		f.service.cancel_social_contacts(resident_id))
	return f

func cleanup(f: Dictionary) -> void:
	for connection in f.control.get_signal_connection_list("resident_unregistered"):
		f.control.disconnect("resident_unregistered", connection.callable)
	for person in [f.a, f.b]:
		for connection in person.get_signal_connection_list("relationship_changed"):
			person.disconnect("relationship_changed", connection.callable)
		if person.opinion_rng is SequenceRng: person.opinion_rng.on_draw = Callable()
		if person.memories is LateMemory: person.memories.callback = Callable()
	super.cleanup(f)

func _run() -> void:
	var defaults := Service.new()
	check(defaults.selector._chances["social.resolved"] == .5 and defaults.selector._chances["skill.raised"] == 1.0
		and defaults.selector._chances["construction.completed"] == 1.0 and defaults.selector._chances["meal.completed"] == 1.0,
		"Approved live gate configuration")
	defaults.free()
	outcomes()
	refusals()
	bounds_and_traits()
	notifications()
	probability_checks()
	print("B10+ event checks: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func outcomes() -> void:
	for id in ["social.warm_sympathy", "social.bad_conversation"]:
		var sign_value := 1 if id == "social.warm_sympathy" else -1
		for mask in 4:
			var f := make(id)
			var first := .749999 if mask & 1 else .75
			var second := .749999 if mask & 2 else .75
			f.service.executor.rng.values = [first, second, 0, 0, 1, 1] if sign_value > 0 else [1, 1, 0, 0, first, second]
			var result := fire(f)
			check(result.status == "completed" and f.a.get_opinion("b") == 2*sign_value and f.b.get_opinion("a") == 2*sign_value, "Successful selected story adds one ordinary directed delta per side")
			var bonuses: Array = result.effects.filter(func(e): return e.op == "opinion.add")
			check(bonuses.size() == 2 and bonuses.all(func(e): return e.requested == sign_value and e.applied_delta == sign_value), "Result reports exactly two bonus changes")
			for index in 2:
				var person: RefCounted = [f.a, f.b][index]
				var other: RefCounted = [f.b, f.a][index]
				var records: Array = person.memories.find()
				check(records.size() == int(bool(mask & (1<<index))), "75-percent memory choices are independent and exact boundary fails")
				if not records.is_empty():
					var entry: Dictionary = records[0]
					check(entry.strength == 30 and entry.topic == "social" and entry.target.id == other.id and entry.provenance.kind == "experienced" and not entry.permanent
						and entry.type == ("pleasant_interaction" if sign_value>0 else "unpleasant_interaction")
						and entry.tags == ["social", "positive" if sign_value>0 else "negative"], "Memory metadata and one record per side are preserved")
				if sign_value < 0: check(person.moodlets.size() == records.size(), "Approved negative bundle keeps irritation coupled to memory")
			var token: String = f.service.last_occurrence().occurrence_id
			var before := [f.a.get_opinion("b"), f.b.get_opinion("a"), f.a.memories.find(), f.b.memories.find()]
			var draws: int = f.service.executor.rng.draws
			f.clock.total_minutes += 10
			f.service.replay(token)
			f.service.executor.execute({}, f.service.last_occurrence(), f.clock.total_minutes, f.a)
			f.service.executor.publish(token)
			check(before == [f.a.get_opinion("b"), f.b.get_opinion("a"), f.a.memories.find(), f.b.memories.find()]
				and draws == f.service.executor.rng.draws, "Replay changes neither opinion, records nor probability rolls")
			cleanup(f)
		var none := make(id)
		none.service.selector.set_chance("social.resolved", 0)
		check(fire(none).status == "chance_failed" and none.a.get_opinion("b") == sign_value and none.b.get_opinion("a") == sign_value,
			"Unselected positive/negative story leaves only the ordinary reactions")
		cleanup(none)
	var quarrel := make("social.rough_conversation")
	MoodSetup.set_value(quarrel.a, 20)
	var quarrel_result := fire(quarrel)
	check(quarrel_result.status == "completed" and quarrel.a.get_opinion("b") == -1 and quarrel.b.get_opinion("a") == -1
		and quarrel_result.effects.all(func(e): return e.op != "opinion.add"), "Quarrel gains no opinion bonus")
	cleanup(quarrel)

func refusals() -> void:
	for id in ["social.warm_sympathy", "social.bad_conversation"]:
		var sign_value := 1 if id == "social.warm_sympathy" else -1
		for mode in ["memory", "depart", "late_return", "clock", "rounding"]:
			var f := make(id)
			var completed: Array = []
			f.service.event_completed.connect(func(row): completed.append(row))
			match mode:
				"memory": f.b.memories = RefusingMemory.new("b")
				"depart":
					f.service.executor.rng.on_draw = func(draw):
						if draw == 2: f.control.unregister_resident("b")
				"late_return":
					var store := LateMemory.new("b")
					store.callback = func():
						f.control.unregister_resident("b")
						f.control.register_resident(f.b)
					f.b.memories = store
				"clock":
					var store := LateMemory.new("b")
					store.callback = func(): f.clock.total_minutes += 1
					f.b.memories = store
				"rounding":
					f.a.add_trait(Traits.Type.HOTHEADED)
					var rounding := SequenceRng.new()
					rounding.values = [0, 0]
					rounding.on_draw = func(draw):
						if draw == 2: f.control.unregister_resident("b")
					f.a.opinion_rng = rounding
			var result := fire(f)
			check(result.status != "completed" and completed.is_empty(), "Late failure cancels the whole selected event: "+mode)
			check(f.a.get_opinion("b") == sign_value*(2 if mode=="rounding" else 1) and f.b.get_opinion("a") == sign_value,
				"Cancelled event preserves both ordinary reaction results: "+mode)
			check(f.a.memories.size() == 0 and f.b.memories.size() == 0 and f.a.moodlets.size() == 0 and f.b.moodlets.size() == 0
				and f.service.chronicle.size() == 0 and f.service.cooldown_history().is_empty(), "No partial narrative or mechanical event effects: "+mode)
			cleanup(f)
	var departed := make("social.warm_sympathy")
	departed.control.unregister_resident("b")
	check(departed.social.resolve(departed.a, departed.b, SocialResult.Context.CONVERSATION) == null and departed.a.get_opinion("b") == 0 and departed.b.get_opinion("a") == 0,
		"Late direct resolve cannot change either opinion")
	cleanup(departed)

func bounds_and_traits() -> void:
	for id in ["social.warm_sympathy", "social.bad_conversation"]:
		var sign_value := 1 if id == "social.warm_sympathy" else -1
		var f := make(id)
		f.a.set_opinion("b", 24*sign_value); f.b.set_opinion("a", 24*sign_value)
		var result := fire(f)
		check(result.status == "completed" and f.a.get_opinion("b") == 25*sign_value and f.b.get_opinion("a") == 25*sign_value
			and result.effects.filter(func(e): return e.op == "opinion.add").all(func(e): return e.applied_delta == 0),
			"Level-zero opinion bounds clip extra deltas without changing level")
		check(f.control.social_links.get_level(f.a,f.b)==0,"Story bonus never raises a link")
		cleanup(f)
		for trait_type in [Traits.Type.HOTHEADED, Traits.Type.CALM]:
			f = make(id)
			f.a.add_trait(trait_type)
			var rng := SequenceRng.new(); rng.values = [0,0]; f.a.opinion_rng = rng
			result = fire(f)
			var expected := 4 if trait_type == Traits.Type.HOTHEADED else 2
			check(result.status == "completed" and f.a.get_opinion("b") == expected*sign_value and f.b.get_opinion("a") == 2*sign_value and rng.draws == 2,
				"Existing trait modifier and personal rounding apply once to reaction and once to event delta")
			cleanup(f)

func notifications() -> void:
	var f := make("social.warm_sympathy")
	var seen: Array = []
	f.a.relationship_changed.connect(func(_id):
		if f.a.get_opinion("b") != 2: return
		seen.append([f.a.get_opinion("b"), f.b.get_opinion("a"), f.a.memories.size(), f.b.memories.size(), f.service.completed_events().size(), f.service.chronicle.size()])
		f.service.executor.publish(f.service.last_occurrence().occurrence_id))
	check(fire(f).status == "completed" and seen == [[2,2,1,1,1,1]], "First bonus opinion notification sees the complete event and both directed writes")
	cleanup(f)

func probability_checks() -> void:
	var sample := 30000
	for id in ["social.warm_sympathy", "social.bad_conversation"]:
		var f := make(id)
		var definition := definition_for(f,id)
		var rng := RandomNumberGenerator.new(); rng.seed = 79021
		f.service.executor.rng = rng
		var joint := [0,0,0,0]
		var irritation := [0,0]
		for i in sample:
			var chosen: Dictionary = f.service.executor._choose(definition)
			var a: bool = chosen.items.any(func(item):return item.description.op=="memory.add" and item.description.owner.role=="actor")
			var b: bool = chosen.items.any(func(item):return item.description.op=="memory.add" and item.description.owner.role=="other")
			joint[int(a)+2*int(b)]+=1
			for side in 2:
				irritation[side] += int(chosen.items.any(func(item): return item.description.op=="moodlet.add" and item.description.get("definition")=="irritation" and item.description.owner.role==["actor","other"][side]))
		for i in 4: check(absf(float(joint[i])/sample - [.0625,.1875,.1875,.5625][i]) < .015, "Seeded independent 75-percent memory outcomes")
		if id == "social.bad_conversation":
			for value in irritation: check(absf(float(value)/sample-.75)<.015,"Approved irritation probability is 75 percent")
		print(id," N=",sample," memories=",joint," irritation=",irritation)
		cleanup(f)
	var gate := fixture()
	gate.service.catalog.load_data({"definitions":[]},gate.service.facts)
	gate.service.selector.set_chance("social.resolved",.5)
	var gate_rng := RandomNumberGenerator.new();gate_rng.seed=94033;gate.service.selector.rng=gate_rng
	var passed := 0
	for i in sample:
		var row: Dictionary = gate.service.selector.run({"occurrence_id":"gate/"+str(i),"trigger":"social.resolved","minute":635})
		passed += int(row.chance_passed)
		if i%1000==0:gate.service.selector._seen.clear()
	check(absf(float(passed)/sample-.5)<.015,"Actual selector admits about 50 percent of opportunities")
	print("Gate N=",sample," passed=",passed)
	cleanup(gate)
