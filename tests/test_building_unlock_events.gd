extends SceneTree
const Setup=preload("res://tests/behavior_test_setup.gd")
const U=preload("res://scripts/building_unlocks.gd")
const T=preload("res://scripts/building_type.gd").Type
const Skill=preload("res://scripts/skill_type.gd").Type
class DepartureRng extends RefCounted:
	var leave: Callable
	func randf() -> float:
		var callback:=leave;leave=Callable()
		if callback.is_valid():callback.call()
		return 0.0
class InvalidRng extends RefCounted:
	func randf() -> float:return -1.0
var failures:=0
func check(ok: bool, message: String) -> void:
	if not ok:failures+=1;push_error(message)
func _initialize() -> void:call_deferred("run")
func run() -> void:
	for kind in U.CONDITIONS:
		var case_w=Setup.make_scene(self,false);var case_a=case_w.residents[0]
		var case_messages: Array=[];case_w.game_events.resident_message.connect(func(id,_name,text):case_messages.append([id,text]))
		var type: int=U.CONDITIONS[kind]
		var history_before: int=case_w.game_events.chronicle.size()
		var mood_before: float=case_a.mood
		var case_snapshot:=U.identity(case_a)
		case_a.add_skill_xp(Skill.LOGISTICS,3)
		case_w.building_unlocks.observe(kind,"operation",case_a,10,case_w.game_time.total_minutes,case_snapshot)
		check(case_w.building_unlocks.is_unlocked(type),"Opens "+kind)
		check(case_w.game_events.chronicle.size()==history_before+1 and case_messages.size()==1 and case_messages[0][0]==case_a.id,"One chronicle and concrete speaker "+kind)
		check(case_a.get_skill_xp(Skill.LOGISTICS)==3,"Opening operation not doubled")
		check(case_a.moodlets.is_active("progress_driver",case_w.game_time.total_minutes)==(type!=T.SHEPHERD_HUT),"Universal moodlet exception "+kind)
		if type!=T.SHEPHERD_HUT:check(case_a.mood==minf(100,mood_before+10) and case_a.moodlets.get_entry("progress_driver").expires_at_minute==case_w.game_time.total_minutes+1440,"Mood and duration "+kind)
		case_w.building_unlocks.observe(kind,"operation",case_a,10,case_w.game_time.total_minutes+10,case_snapshot)
		case_w.building_unlocks.observe(kind,"other operation",case_a,10,case_w.game_time.total_minutes+10,case_snapshot)
		case_w.game_events.replay("building.unlock:%d"%type)
		check(case_w.game_events.chronicle.size()==history_before+1 and case_messages.size()==1,"Idempotent "+kind)
		case_w.free()
	# Departure and renamed/reused identity cannot substitute another resident.
	var w=Setup.make_scene(self,false);var a=w.residents[0];var snapshot:=U.identity(a)
	var name: String=a.resident_name;var messages: Array=[]
	w.game_events.resident_message.connect(func(_id,_name,text):messages.append(text))
	w.player_control.unregister_resident(a.id)
	w.building_unlocks.observe("grain","departed result",a,1,w.game_time.total_minutes,snapshot)
	check(w.building_unlocks.is_unlocked(T.FARM) and messages.is_empty() and a.moodlets.get_entry("progress_driver").is_empty(),"Departure opens without chat or moodlet")
	check(w.game_events.chronicle.entries()[-1].text.contains(name),"Archived frozen name")
	w.free()
	# Mechanical listeners run first; story notifications keep their own atomic packet.
	w=Setup.make_scene(self,false);a=w.residents[0]
	var order: Array=[]
	w.building_unlocks.unlocked.connect(func(type):
		check(w.building_unlocks.is_unlocked(type),"UI sees committed gameplay")
		order.append("unlocked")
		w.building_unlocks.observe("grain","nested",a,1,w.game_time.total_minutes))
	a.moodlets.changed.connect(func(_id):
		check(w.game_events.chronicle.size()==0,"Gameplay bonus notification precedes independent narrative stores")
		order.append("moodlet"))
	w.game_events.chronicle.changed.connect(func(_id):order.append("chronicle"))
	w.game_events.resident_message.connect(func(_id,_name,_text):order.append("chat"))
	w.building_unlocks.observe("grain","first",a,1,w.game_time.total_minutes)
	check(order==["unlocked","moodlet","chronicle","chat"],"Gameplay notification precedes narrative notices and chat")
	w.free()
	# A real event callback queues discovery and removes the actor before draining it.
	w=Setup.make_scene(self,false);a=w.residents[0];snapshot=U.identity(a);name=a.resident_name
	w.game_events.event_completed.connect(func(_result):
		w.building_unlocks.observe("grain","queued result",a,1,w.game_time.total_minutes,snapshot)
		w.player_control.unregister_resident(a.id),CONNECT_ONE_SHOT)
	a.add_skill_xp(Skill.LOGISTICS,400)
	check(w.building_unlocks.is_unlocked(T.FARM) and w.game_events.chronicle.entries()[-1].text.contains(name) and not a.moodlets.get_entry("progress_driver").is_empty(),"Queued departure preserves a reward already committed for the original resident")
	w.free()
	w=Setup.make_scene(self,false);a=w.residents[0]
	var departure=DepartureRng.new();departure.leave=func():w.player_control.unregister_resident(a.id)
	w.game_events.executor.rng=departure
	w.building_unlocks.observe("grain","departure during preparation",a,1,w.game_time.total_minutes)
	check(w.building_unlocks.is_unlocked(T.FARM) and not a.moodlets.get_entry("progress_driver").is_empty() and w.game_events.chronicle.size()==1,"Departure during narrative preparation cannot undo the gameplay bonus")
	w.free()
	# A bad presentation cannot veto gameplay or partially apply narrative effects.
	w=Setup.make_scene(self,false);a=w.residents[0]
	for definition in w.game_events.catalog._by_trigger["building.unlocked"]:
		if definition.params.building_type==T.FARM:definition.text.chronicle="{actor.invalid}"
	w.building_unlocks.observe("grain","invalid text",a,1,w.game_time.total_minutes)
	check(w.building_unlocks.is_unlocked(T.FARM) and w.game_events.chronicle.size()==0 and not a.moodlets.get_entry("progress_driver").is_empty(),"Text failure leaves the confirmed opening and gameplay reward intact")
	w.building_unlocks.observe("grain","after failed text",a,1,w.game_time.total_minutes+1)
	check(w.game_events.replay("building.unlock:%d"%T.FARM).duplicate and w.game_events.chronicle.size()==0,"Failed narrative is not retried by another result")
	w.free()
	# Missing catalogs, disabled service, failed RNG and an entirely removed service.
	for mode in ["empty","disabled","removed","bad_rng"]:
		w=Setup.make_scene(self,false);a=w.residents[0]
		if mode=="empty":check(w.game_events.catalog.load_data({"definitions":[]},w.game_events.facts),"Empty narrative catalog is valid")
		elif mode=="disabled":w.game_events.enabled=false
		elif mode=="removed":w.game_events.free()
		else:w.game_events.executor.rng=InvalidRng.new()
		for kind in U.CONDITIONS:
			w.building_unlocks.observe(kind,mode+kind,a,10,w.game_time.total_minutes)
			check(w.building_unlocks.is_unlocked(U.CONDITIONS[kind]),"Independent opening "+mode+":"+kind)
		if mode in ["empty","bad_rng"]:check(w.game_events.chronicle.size()==0 and a.moodlets.get_entry("progress_driver").size()>0,"Unavailable narration cannot veto the guaranteed reward "+mode)
		w.free()
	# Reject old mechanical effect and avoid catching up missed stories on later bind.
	w=Setup.make_scene(self,false);a=w.residents[0]
	var state=U.new();state.observe("grain","offline",a,1,w.game_time.total_minutes)
	var shared_history_size: int=w.chronicle.size()
	var service=load("res://scripts/game_event_service.gd").new(w.chronicle);w.add_child(service)
	service.setup(w.player_control,w.game_time,func(_person):return true)
	service.bind_unlocks(state);service.bind_unlocks(state)
	check(service.chronicle==w.chronicle and service.chronicle.size()==shared_history_size,"Binding shares the world chronicle without replaying old gameplay")
	state.observe("clay","new after bind",a,5,w.game_time.total_minutes)
	check(service.chronicle.size()==shared_history_size+1,"Idempotent binding has one narrative listener")
	var obsolete=preload("res://tests/event_test_setup.gd").definition("obsolete","building.unlocked")
	obsolete.effects=[{"op":"building.unlock"}]
	check(not service.catalog.load_data({"definitions":[obsolete]},service.facts),"Obsolete opening effect is rejected")
	w.free()
	print("Unlock event failures: ",failures);quit(1 if failures else 0)
