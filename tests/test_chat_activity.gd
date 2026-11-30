extends SceneTree
const Chat=preload("res://scripts/chat_controller.gd")
const Result=preload("res://scripts/confirmed_game_result.gd")
const Person=preload("res://scripts/resident_data.gd")
const ControlAPI=preload("res://scripts/player_control.gd")
const Mood=preload("res://tests/mood_test_setup.gd")
const Activity=preload("res://scripts/resident_activity.gd").Type
const Processor=preload("res://scripts/day_event_processor.gd")
class Sink extends RefCounted:
	var texts: Array=[]
	var accepted:=true
	var callback: Callable
	func add_message(text: String) -> bool:
		texts.append(text)
		if callback.is_valid():callback.call()
		return accepted
class Registry extends ControlAPI:
	var scans:=0
	func get_residents() -> Array:
		scans+=1
		return super.get_residents()
var checks:=0
var failures:=0
var sequence:=0
func _initialize() -> void:call_deferred("run")
func check(ok: bool,message: String) -> void:
	checks+=1
	if not ok:failures+=1;push_error(message)
func fixture() -> Dictionary:
	var a:=Person.new("a","Тоби",30);var b:=Person.new("b","Брум",30)
	var registry:=Registry.new();registry.setup([a,b],[])
	var chat:=Chat.new();chat.rng.seed=1551
	var sink:=Sink.new();chat.setup(sink,registry)
	return {"a":a,"b":b,"registry":registry,"chat":chat,"sink":sink}
func packet(f: Dictionary,source: String="background",id: String="social.work_business_chat") -> Dictionary:
	sequence+=1
	var fact:=Result.new(f.a,"social.resolved",str(sequence),600,[Result.resident(f.a,"actor")],{})
	var context: Dictionary={"definition_id":id,"source":source,"result_id":fact.snapshot().id,"result_type":"social.resolved","participants":[{"id":f.a.id,"name":f.a.resident_name}],"context":{}}
	return {"context":context,"receipt":fact}
func send(f: Dictionary,source: String="background",id: String="social.work_business_chat") -> bool:
	var item:=packet(f,source,id)
	return f.chat.publish(item.context,item.receipt)
func run() -> void:
	intervals_and_drop()
	bypasses_and_pause()
	thoughts_and_live_data()
	empty_and_failed_output()
	uniform_and_rng()
	reentrant_and_gameplay()
	thought_callbacks()
	await live_main()
	print("Chat activity: %d checks, %d failures" % [checks,failures])
	quit(int(failures!=0))
func intervals_and_drop() -> void:
	var f:=fixture()
	check(f.chat.background_interval_seconds==3.0 and f.chat.thought_min_seconds==15.0 and f.chat.thought_max_seconds==30.0,"Production intervals are configurable 3/15/30 real seconds")
	check(send(f) and f.sink.texts.size()==1,"First background message is allowed")
	var deadline: float=f.chat._next_thought
	f.chat.advance(2.999)
	var dropped:=packet(f)
	check(not f.chat.publish(dropped.context,dropped.receipt) and f.sink.texts.size()==1 and f.chat._next_thought==deadline,"Spam before three seconds is dropped without quiet reset")
	f.chat.advance(0.001)
	check(not f.chat.publish(dropped.context,dropped.receipt),"A dropped receipt is never retried when cooldown expires")
	check(send(f) and f.sink.texts.size()==2,"Exactly three real seconds admits a fresh background message")
	check(f.chat._next_thought-f.chat._elapsed>=15.0 and f.chat._next_thought-f.chat._elapsed<=30.0,"Successful publication schedules the next 15–30 second silence interval")
	f.chat.background_interval_seconds=7.0
	f.chat.advance(6.99)
	check(not send(f),"Configured background interval is honored")
	f.chat.advance(0.01)
	check(send(f),"Configured interval includes its boundary")
func bypasses_and_pause() -> void:
	var f:=fixture();send(f)
	for source in ["story","story"]:check(send(f,source,"competition.barbs"),"Story always publishes immediately")
	check(send(f,"background","personal.skill_progress_advanced"),"Skill rank is an unlimited significant notification")
	for kind in ["building.placed","building.unlocked","shepherd.status"]:
		var ids: Array=[] if kind=="building.placed" else [Result.resident(f.a,"actor")]
		var fact:=Result.new(f.a,kind,kind,600,ids,{"building_type":5,"reason":"interrupted"})
		check(f.chat.publish_result(fact,null if kind=="building.placed" else f.a),"Domain source preserves immediate delivery: "+kind)
	check(not send(f),"Every kind of successful publication suppresses immediate background spam")
	var clock: float=f.chat._elapsed;var deadline: float=f.chat._next_thought;var state: int=f.chat.rng.state
	f.chat.advance(100000.0,true)
	check(f.chat._elapsed==clock and f.chat._next_thought==deadline and f.chat.rng.state==state,"Pause freezes clock, deadlines and autonomous RNG")
	check(send(f,"story","competition.barbs"),"Story delivery is not restricted by paused timer state")
	f.chat.advance(3.0)
	check(send(f),"Frozen paused duration is not needed to reach the fresh three-second interval")
func thoughts_and_live_data() -> void:
	var f:=fixture();f.registry.unregister_resident("b")
	f.chat.thought_min_seconds=15.0;f.chat.thought_max_seconds=15.0;f.chat._schedule_thought()
	for index in 149:f.chat.advance(0.1)
	check(f.registry.scans==0 and f.sink.texts.is_empty(),"Frames before silence deadline never enumerate residents")
	Mood.set_value(f.a,65);f.a.activity=Activity.WORKING
	f.chat.advance(0.1001)
	check(f.registry.scans==1 and f.sink.texts==["Повседневная мысль; Тоби; настроение 65; деятельность WORKING."],"Thought samples current mood/activity and only active identities at the deadline")
	check(not send(f),"Thought publication also starts the background cooldown")
	var count: int=f.sink.texts.size();f.chat.advance(14.99)
	check(f.sink.texts.size()==count,"Successful thought resets quiet time")
	f.chat.advance(0.01)
	check(f.sink.texts.size()==count+1,"Next thought waits the configured interval")
	var original: RefCounted=f.a
	f.registry.unregister_resident("a");f.a=Person.new("a","Новый житель",25);f.registry.register_resident(f.a)
	f.chat.advance(15.0)
	check(f.sink.texts.back().contains("Новый житель") and not f.sink.texts.back().contains(original.resident_name),"A new thought uses the current identity, never a stale cached resident")
	f.chat.advance(10000.0)
	check(f.sink.texts.size()==count+3,"Long frames produce one thought, without a backlog of missed intervals")
func empty_and_failed_output() -> void:
	var f:=fixture();f.chat.thought_min_seconds=1.0;f.chat.thought_max_seconds=1.0;f.chat._schedule_thought()
	f.registry.unregister_resident("a");f.registry.unregister_resident("b")
	f.chat.advance(1.0)
	for index in 100:f.chat.advance(0.001)
	check(f.registry.scans==1 and f.sink.texts.is_empty(),"Empty population schedules another interval instead of per-frame retries")
	f.registry.register_resident(f.a);f.chat.advance(0.900001)
	check(f.sink.texts.size()==1,"A newly available resident participates at the next scheduled deadline")
	f.sink.accepted=false
	var last: float=f.chat._last_publication
	f.chat.advance(1.0)
	check(f.chat._last_publication==last,"Failed output does not reset the last successful publication")
	var scans: int=f.registry.scans
	for index in 100:f.chat.advance(0.001)
	check(f.registry.scans==scans,"Failed thoughts also wait a full new interval")
	var g:=fixture();g.sink.accepted=false
	var due: float=g.chat._next_thought
	check(not send(g) and g.chat._next_thought==due,"Rejected event output does not reset silence")
	g.sink.accepted=true
	check(send(g),"A failed delivery does not consume the background time budget")
func uniform_and_rng() -> void:
	var f:=fixture();var g:=fixture()
	f.chat.thought_min_seconds=1.0;f.chat.thought_max_seconds=1.0;f.chat._schedule_thought()
	g.chat.thought_min_seconds=1.0;g.chat.thought_max_seconds=1.0;g.chat._schedule_thought()
	var rng_before: int=f.a.xp_rng.state
	var counts: Array=[0,0]
	for index in 2000:
		f.chat.advance(1.0);g.chat.advance(1.0)
		counts[int(f.sink.texts.back().contains("Брум"))]+=1
	check(f.sink.texts==g.sink.texts and f.chat.rng.state==g.chat.rng.state,"Fixed chat seed reproduces thought intervals and uniform resident choices")
	check(counts[0]>900 and counts[0]<1100 and counts[1]>900 and counts[1]<1100,"Two equally available residents are selected uniformly: "+str(counts))
	print("Thought selection sample: ",counts)
	check(f.a.xp_rng.state==rng_before,"Thought generation does not consume resident gameplay RNG")
func reentrant_and_gameplay() -> void:
	var f:=fixture();var nested:=packet(f)
	f.sink.callback=func():check(not f.chat.publish(nested.context,nested.receipt),"A nested different background receipt cannot bypass the in-flight publication")
	check(send(f) and f.sink.texts.size()==1,"Reentrant callback preserves background limit")
	f.sink.callback=Callable()
	var clock=preload("res://scripts/game_time.gd").new();clock.total_minutes=600
	for person in [f.a,f.b]:person.bind_result_clock(clock);person.moodlets.bind_clock(clock)
	var processor:=Processor.new();processor.setup(f.registry,clock)
	processor.event_committed.connect(f.chat.publish)
	var effects: Array=[{"op":"moodlet.add","owner":"actor","definition":"irritation","duration_minutes":120,"modifiers":[],"context":{}}]
	var definition: Dictionary={"id":"test.effect","trigger":"social.resolved","weight":1,"conditions":[],"effects":effects}
	var receipt:=Result.new(f.a,"social.resolved","effect",600,[Result.resident(f.a,"actor")],{})
	var count: int=f.sink.texts.size()
	var out: Dictionary=processor.handle(receipt,1.0,[],[definition])
	check(out.status=="completed" and not f.a.moodlets.get_entry("irritation").is_empty() and f.sink.texts.size()==count,"Suppressed chat cannot cancel committed moodlet effects")
	clock.free()
func thought_callbacks() -> void:
	for mode in ["leave","message"]:
		var f:=fixture();f.registry.unregister_resident("b")
		Mood.set_value(f.a,65)
		f.chat.thought_min_seconds=1.0;f.chat.thought_max_seconds=1.0;f.chat._schedule_thought()
		f.a.moodlets.modifiers_changed.connect(func():
			if mode=="leave":f.registry.unregister_resident("a")
			else:send(f,"story","competition.barbs"))
		# Exercise the existing lazy refresh notification at the moment mood is read.
		f.a.moodlets._mood_offset=0.0;f.a.moodlets._numeric_dirty=true
		f.chat.advance(1.0)
		check(f.sink.texts.size()==int(mode=="message") and f.chat._next_thought>f.chat._elapsed,"Thought cannot outlive its actor or an intervening successful message: "+mode)
		for connection in f.a.moodlets.modifiers_changed.get_connections():f.a.moodlets.modifiers_changed.disconnect(connection.callable)

func live_main() -> void:
	var world=preload("res://tests/canonical_ui_fixture.gd").make(self)
	var sink:=Sink.new();var chat: RefCounted=world.chat_controller
	var simulation_states: Array=[world.social_events.rng.state,world.day_events.rng.state,world.story_director.rng.state]
	chat.setup(sink,world.player_control,self)
	check(process_frame.is_connected(chat._frame_callback),"Real Main3D uses the existing frame signal, including paused frames")
	chat.setup(sink,world.player_control,self)
	var current_callback: Callable=chat._frame_callback
	check(process_frame.get_connections().filter(func(c):return c.callable==current_callback).size()==1,"Rebinding does not duplicate the real-time callback")
	chat.thought_min_seconds=0.01;chat.thought_max_seconds=0.01;chat._schedule_thought()
	paused=true
	var before: float=chat._elapsed
	chat.advance(100.0)
	check(chat._elapsed==before,"Manual clock entry also respects an attached paused SceneTree")
	var until: int=Time.get_ticks_usec()+40000
	while Time.get_ticks_usec()<until: await process_frame
	check(chat._elapsed==before and sink.texts.is_empty(),"Actual SceneTree pause freezes clock and autonomous thoughts")
	var receipt:=Result.new(world,"building.placed","paused",600,[],{"building_type":5})
	check(chat.publish_result(receipt) and sink.texts==["Староста; Размещено строительство; Лесопилка."],"Player action still publishes while SceneTree is paused")
	paused=false
	until=Time.get_ticks_usec()+40000
	while Time.get_ticks_usec()<until: await process_frame
	check(sink.texts.size()>1 and sink.texts.back().begins_with("Повседневная мысль;"),"Automatic real-time thought generation resumes in Main3D")
	check(simulation_states==[world.social_events.rng.state,world.day_events.rng.state,world.story_director.rng.state],"Chat scheduling, thoughts and elder publication leave all three narrative/social RNG streams untouched")
	chat.setup(sink,world.player_control) # Manual clock for exact speed comparisons.
	for speed in [1,2,4,20]:
		world.game_time.set_speed(speed)
		before=chat._elapsed
		chat.advance(0.2)
		check(is_equal_approx(chat._elapsed-before,0.2),"Chat seconds ignore game speed x"+str(speed))
	var weak: WeakRef=weakref(chat);chat.setup(sink,world.player_control,self)
	chat=null;world.free()
	check(weak.get_ref()==null,"Frame subscription does not retain a destroyed world's ChatController")
