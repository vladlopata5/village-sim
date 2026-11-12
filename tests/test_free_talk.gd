extends SceneTree
const Setup=preload("res://tests/behavior_test_setup.gd")
const Need=preload("res://scripts/need_type.gd").Type
const Activity=preload("res://scripts/resident_activity.gd").Type
const Trait=preload("res://scripts/trait_type.gd").Type
const Selector=preload("res://scripts/utility_selector.gd")
const Modifiers=preload("res://scripts/resident_modifiers.gd")
var checks:=0
var failures:=0
func _initialize() -> void:call_deferred("run")
func check(ok: bool,label: String) -> void:
	checks+=1
	if not ok:failures+=1;push_error(label)
func row(actions: Array,id: String) -> Dictionary:
	for a in actions:
		if a.id==id:return a
	return {}
func traits(data: RefCounted,values: Array) -> void:
	for old in data.traits.duplicate():data.remove_trait(old)
	for value in values:check(data.add_trait(value),"Valid test trait")
func run() -> void:
	var scene=Setup.make_scene(self)
	var r=scene.resident_runtimes[0]
	for other in scene.resident_runtimes:
		other.intents.abort_current(other.intents.current_intent)
		other.data.activity=Activity.IDLE
	for phase in [[360,"Утро",750.0],[419,"Утро",750.0],[420,"День",600.0],[1019,"День",600.0],[1020,"Вечер",750.0],[1379,"Вечер",750.0],[1380,"Ночь",0.0],[359,"Ночь",0.0]]:
		scene.game_time.total_minutes=phase[0]
		r.schedule._phase=phase[1]
		for variant in [[[],1.0],[[Trait.SOCIABLE],1.25],[[Trait.INTROVERTED],0.75],[[Trait.SOCIABLE,Trait.RESTLESS],1.25],[[Trait.CARING],1.0]]:
			traits(r.data,variant[0])
			for value in range(13)+[13,24,50,100]:
				r.data.get_need(Need.SOCIAL).value=value
				var phase_actions: Array=r.decision.collect_actions(false)
				var social:=row(phase_actions,"SOCIAL")
				if phase[2]==0:
					check(social.is_empty(),"No SOCIAL in night, even at high deficit")
				else:
					check(not social.is_empty(),"Available SOCIAL includes deficits0..12")
					check(is_equal_approx(social.get("priority",-1),maxf(value*80.0,phase[2])*variant[1]),"Max of old utility and phased base, trait once")
	# Availability checks stay real and do not reserve a partner.
	scene.game_time.total_minutes=420;r.schedule._phase="День"
	traits(r.data,[]);r.data.get_need(Need.SOCIAL).value=0
	for other in scene.resident_runtimes:
		if other!=r:other.data.activity=Activity.WORKING
	check(row(r.decision.collect_actions(false),"SOCIAL").is_empty(),"Busy partners never become available through utility floor")
	for other in scene.resident_runtimes:
		if other!=r:other.data.activity=Activity.IDLE
	var work: Array=r.decision.collect_actions(true)
	check(row(work,"WORK").priority==7000,"Ordinary WORK unchanged")
	var report:=Selector.evaluate(work)
	check(row(report.discarded,"SOCIAL").priority==600,"Free SOCIAL cannot enter cutoff against work")
	check(row(report.candidates,"WORK").priority==7000,"WORK remains real selector candidate")
	traits(r.data,[Trait.LAZY]);r.data.fatigue=20
	var actions: Array=r.decision.collect_actions(true)
	check(row(actions,"WORK").priority==6300,"LAZY WORK unchanged")
	check(row(actions,"REST").priority==3000,"LAZY REST unchanged")
	traits(r.data,[Trait.FOOLISH]);r.data.get_need(Need.LEISURE).value=20
	actions=r.decision.collect_actions(false)
	check(row(actions,"LEISURE").priority==2250,"FOOLISH LEISURE unchanged")
	check(Modifiers.selector_candidate_ratio(r.data)==0.55,"FOOLISH selector unchanged")
	traits(r.data,[Trait.PRUDENT]);check(Modifiers.selector_candidate_ratio(r.data)==0.85,"PRUDENT selector unchanged")
	traits(r.data,[]);r.data.fatigue=100
	var critical=r.intents.current_intent
	r.decision.request_decision()
	check(r.intents.current_intent==critical and r.intents.forced_priority==100 and r.data.activity==Activity.SLEEPING,"Critical fatigue owns action over free SOCIAL")
	scene.free()
	scene=Setup.make_scene(self);r=scene.resident_runtimes[0]
	check(r.needs.has_food_action()==false,"Normal hunger0 is not hungry")
	r.data.hunger=100;critical=r.intents.current_intent
	r.decision.request_decision()
	check(critical.reason_id==&"eat" and r.intents.current_intent==critical and r.intents.forced_priority==200,"Critical hunger owns its real food route over free SOCIAL")
	scene.free()
	scene=Setup.make_scene(self);r=scene.resident_runtimes[0]
	scene.game_time.total_minutes=1380;r.schedule._phase="Ночь"
	var before: int=r.decision.decision_count
	r.decision.request_decision()
	check(r.decision.decision_count==before and r.intents.current_intent.reason_id in [&"night_home",&"night_outdoor"],"Actual night decision uses obligatory sleep without selector")
	scene.free()
	# Controlled selector trials against unchanged WANDER, without a game decision or extra gameplay RNG draw.
	var rng:=RandomNumberGenerator.new();rng.seed=104729
	for scenario in [[600.0,500.0,0.9],[750.0,500.0,1.0],[450.0,500.0,0.26470588235],[562.5,500.0,0.7641509434]]:
		var candidate_report:=Selector.evaluate([{"id":"SOCIAL","priority":scenario[0]},{"id":"WANDER","priority":scenario[1]}])
		var count:=0
		for draw in 20000:
			if Selector.pick(candidate_report,rng).id=="SOCIAL":count+=1
		check(absf(count/20000.0-scenario[2])<0.012,"Existing cutoff gives real SOCIAL wins against WANDER")
	print("Free-talk targeted: ",checks," checks, ",failures," failures")
	quit(int(failures!=0))
