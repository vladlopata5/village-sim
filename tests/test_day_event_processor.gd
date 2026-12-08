extends SceneTree
const Processor=preload("res://scripts/day_event_processor.gd")
const Result=preload("res://scripts/confirmed_game_result.gd")
const Person=preload("res://scripts/resident_data.gd")
const Registry=preload("res://scripts/player_control.gd")
const Clock=preload("res://scripts/game_time.gd")
const Trait=preload("res://scripts/trait_type.gd").Type
const Skill=preload("res://scripts/skill_type.gd").Type
class RejectingStore extends "res://scripts/moodlet_store.gd":
	var calls:=0
	var refuse_at:=0
	var callback: Callable
	func prepare_add(record: Dictionary) -> Dictionary:
		calls+=1
		if callback.is_valid():
			var action:=callback;callback=Callable();action.call()
		return {} if calls>=refuse_at else super.prepare_add(record)
var checks:=0
var failures:=0
var sequence:=0
func check(ok: bool,message: String) -> void:
	checks+=1
	if not ok:failures+=1;push_error(message)
func _initialize() -> void:call_deferred("run")
func fixture() -> Dictionary:
	var f: Dictionary={"registry":Registry.new(),"clock":Clock.new(),"processor":Processor.new(),"a":Person.new("a","Иван",25),"b":Person.new("b","Анна",22),"messages":[]}
	root.add_child(f.clock);f.clock.set_process(false);f.clock.total_minutes=600
	f.b.grammatical_gender=preload("res://scripts/trait_type.gd").GrammaticalGender.FEMININE
	for person in [f.a,f.b]:f.registry.register_resident(person);person.bind_result_clock(f.clock);person.moodlets.bind_clock(f.clock)
	f.processor.setup(f.registry,f.clock);f.processor.rng.seed=42
	f.processor.event_committed.connect(func(context,_receipt):f.messages.append(preload("res://tests/day_effect_test_setup.gd").row(context)))
	return f
func cleanup(f: Dictionary) -> void:
	for person in [f.a,f.b]:
		for store in [person.moodlets]:
			for connection in store.changed.get_connections():store.changed.disconnect(connection.callable)
		for connection in person.skill_raised.get_connections():person.skill_raised.disconnect(connection.callable)
	for connection in f.processor.event_committed.get_connections():f.processor.event_committed.disconnect(connection.callable)
	f.clock.free()
func fact(f: Dictionary,context: Dictionary={"hunger":20}) -> RefCounted:
	sequence+=1
	return Result.new(f.a,"meal.completed","existing:%d"%sequence,f.clock.total_minutes,[Result.resident(f.a,"actor"),Result.resident(f.b,"other")],context)
func definition(id: String="background",weight: float=1.0) -> Dictionary:
	return {"id":id,"trigger":"meal.completed","weight":weight,"conditions":[],"effects":[]}
func mood(owner_role: String="actor",type: String="sample") -> Dictionary:
	return {"op":"moodlet.add","owner":owner_role,"definition":type,"duration_minutes":120,"modifiers":[{"channel":"mood.offset","value":10}],"context":{"display_name":"Тест"}}


func run() -> void:
	admission()
	story_social_admission()
	candidates_and_conditions()
	mandatory_effects()
	failures_are_atomic()
	once_and_recursion()
	real_result_without_engine()
	weighted_statistics()
	await actual_chat()
	print("Day event processor: %d checks, %d failures"%[checks,failures]);quit(1 if failures else 0)
func admission() -> void:
	for chance in [0.0,1.0]:
		var f:=fixture();var input:=fact(f);var control:=RandomNumberGenerator.new();control.seed=42
		control.randf()
		if chance==1.0:control.randf()
		var outcome: Dictionary=f.processor.handle(input,chance,[],[definition()])
		check(outcome.status==("completed" if chance==1 else "not_admitted") and f.messages.size()==int(chance),"Exact zero/100 percent admission")
		check(f.processor.rng.state==control.state,"Exactly one gate plus the actual weighted choice, with no none ticket")
		var state: int=f.processor.rng.state
		check(f.processor.handle(input,1.0,[],[definition()]).status=="duplicate" and f.processor.rng.state==state,"Admission failure and success both consume the input once")
		cleanup(f)
	var empty_fixture:=fixture();var empty_control:=RandomNumberGenerator.new();empty_control.seed=42;empty_control.randf()
	check(empty_fixture.processor.handle(fact(empty_fixture),1.0).status=="no_match" and empty_fixture.messages.is_empty() and empty_fixture.processor.rng.state==empty_control.state,"No candidates is a no-op after a sole admission draw")
	cleanup(empty_fixture)
func candidates_and_conditions() -> void:
	var f:=fixture();f.a.set_traits([Trait.GLUTTON]);f.a.hunger=20
	var background:=definition();var story:=definition("story",0.0001)
	story.conditions=[{"field":"context.hunger","op":"lte","value":20},{"role":"actor","field":"need.hunger","op":"gte","value":20},{"role":"actor","field":"mood","op":"eq","value":50},{"role":"actor","field":"traits","op":"has","value":"GLUTTON"}]
	check(f.processor.handle(fact(f),1.0,[story],[background]).definition_id=="story","Any matching story wins source priority even at tiny relative weight")
	story.conditions[0].value=19
	check(f.processor.handle(fact(f),1.0,[story],[background]).definition_id=="background","No matching story allows the background pool")
	story.conditions=[{"field":"context.missing","op":"eq","value":null}]
	check(f.processor.handle(fact(f),1.0,[story],[background]).source=="background","Missing facts fail closed rather than matching null")
	background.trigger="skill.raised"
	check(f.processor.handle(fact(f),1.0,[story],[background]).status=="no_match","Trigger type must match")
	var first:=definition("first",1);var last:=definition("last",3)
	var probe:=RandomNumberGenerator.new()
	for seed_value in range(6):
		f.processor.rng.seed=seed_value;probe.seed=seed_value;probe.randf();var draw:=probe.randf()
		check(f.processor.handle(fact(f),1.0,[],[first,last]).definition_id==("first" if draw<.25 else "last"),"Weighted selection follows the exact native RNG draw")
	cleanup(f)
func mandatory_effects() -> void:
	var f:=fixture();var event:=definition();event.effects=[mood(),mood("other","second")]
	var order: Array=[]
	f.a.moodlets.changed.connect(func(_id):
		check(f.b.moodlets.size()==1 and f.a.mood==60,"First notice already sees all silent writes")
		order.append("moodlet"))
	f.b.moodlets.changed.connect(func(_id):order.append("second"))
	f.processor.event_committed.connect(func(_context,_receipt):order.append("chat"))
	var result: Dictionary=f.processor.handle(fact(f),1.0,[],[event])
	check(result.status=="completed" and f.a.moodlets.size()==1 and f.b.moodlets.size()==1,"Every selected effect is guaranteed without separate rolls")
	check(order==["moodlet","second","chat"] and f.messages.size()==1 and f.messages[0][3].participants[0].id=="a" and f.messages[0][3].participants[1].id=="b","One committed context follows all store notifications")
	check(f.a.moodlets.get_entry("sample").expires_at_minute==720 and f.b.moodlets.get_entry("second").expires_at_minute==720,"Existing store deadlines and Russian renderer are reused")
	cleanup(f)
	f=fixture();event=definition();event.effects=[mood()]
	f.a.moodlets.changed.connect(func(_id):f.registry.unregister_resident(f.a.id))
	check(f.processor.handle(fact(f),1.0,[],[event]).status=="completed" and f.messages.size()==1,"Post-commit departure cannot erase the already committed mandatory message")
	cleanup(f)
func failures_are_atomic() -> void:
	for mode in ["invalid_second","late_refusal","duplicate_destination","stale_owner","clock","condition","chance","nested_chance","unsupported"]:
		var f:=fixture();var event:=definition();event.effects=[mood(),mood("other","second")]
		if mode=="invalid_second":event.effects[1].modifiers=[{"channel":"need_growth_rate","need":"missing","multiplier":0.5}]
		if mode in ["late_refusal","stale_owner","clock","condition"]:
			f.b.moodlets=RejectingStore.new(f.b.id);f.b.moodlets.bind_clock(f.clock);f.b.moodlets.refuse_at=2 if mode=="late_refusal" else 999
			if mode=="stale_owner":f.b.moodlets.callback=func():f.registry.unregister_resident(f.a.id);f.registry.register_resident(Person.new("a","Замена",20))
			if mode=="clock":f.b.moodlets.callback=func():f.clock.total_minutes+=1
			if mode=="condition":
				event.conditions=[{"role":"actor","field":"need.hunger","op":"lte","value":20}];f.a.hunger=10
				f.b.moodlets.callback=func():f.a.hunger=80
		if mode=="duplicate_destination":event.effects=[mood(),mood()]
		if mode=="chance":event.effects[1]["chance"]=1.0
		if mode=="nested_chance":event.effects[1].context["chance"]=0.5
		if mode=="unsupported":event.effects[1]={"op":"opinion.add","owner":"actor","amount":10}
		var input:=fact(f);var outcome: Dictionary=f.processor.handle(input,1.0,[],[event])
		check(outcome.status!="completed" and f.a.moodlets.size()==0 and f.b.moodlets.size()==0 and f.messages.is_empty(),"All-or-nothing refusal: "+mode)
		var state: int=f.processor.rng.state
		check(f.processor.handle(input,1.0,[],[definition()]).status=="duplicate" and f.processor.rng.state==state,"A refused event cannot reroll/retry the same input: "+mode)
		cleanup(f)
	var fallback_fixture:=fixture();var story:=definition("bad_story");story.effects=[mood()];story.effects[0].modifiers=[{"channel":"need_growth_rate","need":"missing","multiplier":1}]
	check(fallback_fixture.processor.handle(fact(fallback_fixture),1.0,[story],[definition()]).status=="prepare_failed" and fallback_fixture.messages.is_empty(),"An unapplicable selected story does not retry the background pool")
	cleanup(fallback_fixture)
func once_and_recursion() -> void:
	var f:=fixture();var event:=definition();event.effects=[mood()]
	var nested: Array=[];var statuses: Array=[]
	var sibling:=Processor.new();sibling.setup(f.registry,f.clock)
	f.a.skill_raised.connect(func(_id,_skill,_old,_new):
		var nested_input: RefCounted=f.a.skill_result();nested.append(nested_input);statuses.append(sibling.handle(nested_input,1.0,[],[definition()])))
	f.a.moodlets.changed.connect(func(_id):f.a.add_skill_xp(Skill.LOGISTICS,400))
	var input:=fact(f)
	check(f.processor.handle(input,1.0,[],[event]).status=="completed" and f.messages.size()==1,"The outer transaction commits normally")
	check(statuses.size()==1 and statuses[0].status=="reentrant_suppressed","Effect callbacks cannot recursively select another event")
	var other:=Processor.new();other.setup(f.registry,f.clock)
	check(other.handle(input,1.0,[],[definition()]).status=="duplicate" and other.handle(nested[0],1.0,[],[definition()]).status=="duplicate","Shared receipt channel rejects duplicates and suppressed cascades across instances")
	cleanup(f)
func real_result_without_engine() -> void:
	var f:=fixture();var outputs: Array=[];var event:=definition();event.trigger="skill.raised"
	f.a.skill_raised.connect(func(_id,_skill,_old,_new):outputs.append(f.processor.handle(f.a.skill_result(),1.0,[],[event])))
	f.a.add_skill_xp(Skill.LOGISTICS,400)
	check(outputs.size()==1 and outputs[0].status=="completed" and f.messages.size()==1 and f.a.get_skill_xp(Skill.LOGISTICS)==400,"Actual domain rank result works without any GameEventService or catalog")
	cleanup(f)
func weighted_statistics() -> void:
	var f:=fixture();var counts: Dictionary={"first":0,"second":0}
	for index in range(1000):
		var result: Dictionary=f.processor.handle(fact(f),1.0,[],[definition("first",1),definition("second",3)])
		if result.status=="completed":counts[result.definition_id]+=1
	check(counts.first+counts.second==1000 and f.messages.size()==1000,"A successful gate and eligible candidates always execute one event")
	check(counts.first>210 and counts.first<290,"Fixed-seed one-to-three weighted distribution")
	print("DAY_WEIGHTS ",JSON.stringify(counts));cleanup(f)
func actual_chat() -> void:
	var f:=fixture();var feed=preload("res://scripts/social_feed.gd").new();root.add_child(feed)
	var chat=preload("res://scripts/chat_controller.gd").new();chat.setup(feed)
	f.processor.event_committed.connect(chat.publish)
	check(f.processor.handle(fact(f),1.0,[],[definition()]).status=="completed" and feed.messages.size()==1 and feed.messages[0].text=="Реплика для чата; background; Иван, Анна; День 1 · Весна 10:00.","Committed context reaches the existing feed through the passive chat controller")
	feed.free();cleanup(f);await process_frame

func story_social_admission() -> void:
	var f := fixture()
	var story := definition("story")
	var background := definition()
	story.trigger = "social.resolved"
	background.trigger = story.trigger
	var probe := RandomNumberGenerator.new()
	for mode in ["default","full","zero","partial"]:
		var info := {}
		if mode != "default":
			info["social_event_chance"] = {"full":1.0,"zero":0.0,"partial":0.2}[mode]
		var plotted := 0
		for seed_value in range(2000 if mode == "partial" else 4):
			probe.seed = seed_value
			f.processor.rng.seed = seed_value
			var admitted := probe.randf() < 0.5
			var selects_story := false
			if admitted:
				probe.randf() # Story selection precedes the supplemental roll.
				selects_story = mode != "zero"
				if mode == "partial": selects_story = probe.randf() < 0.2
				if not selects_story: probe.randf() # Background choice.
			var outcome: Dictionary = f.processor.handle(social_fact(f),0.5,[story],[background],Callable(),info)
			var expected := "story" if selects_story else "background"
			check(outcome.get("definition_id","") == (expected if admitted else "")
				and f.processor.rng.state == probe.state,"Correct choice and exact draw sequence for " + mode)
			plotted += int(outcome.get("source") == "story")
		if mode == "partial":
			check(plotted > 160 and plotted < 240,"20 percent of admitted matching contacts gives about 10 percent overall")
	check(f.processor.handle(social_fact(f),1.0,[story],[],Callable(),{"social_event_chance":0.0}).status == "no_match",
		"A declined story with no eligible background produces no event")
	var only_meal: Dictionary = f.processor.handle(fact(f),1.0,[definition("personal")],[],Callable(),{"social_event_chance":0.0})
	check(only_meal.get("definition_id","") == "personal","The extra gate applies only to social facts")
	var director := preload("res://scripts/night_story_director.gd").new()
	var row := {"id":"fixture","roles":["hero"],"weight":1,"max_days":1,"events":[],"continuations":[{"story":"","weight":1}]}
	for chance in [0,0.2,1,-0.01,1.01,"0.2",false,INF]:
		row["social_event_chance"] = chance
		check(director.configure([row]) == (chance in [0,0.2,1] and not chance is bool),"Story definition validates the numeric chance range")
	cleanup(f)

func social_fact(f: Dictionary) -> RefCounted:
	sequence += 1
	return Result.new(f.a,"social.resolved","social:%d"%sequence,f.clock.total_minutes,
		[Result.resident(f.a,"actor"),Result.resident(f.b,"other")],{})
