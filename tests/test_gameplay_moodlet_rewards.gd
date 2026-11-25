extends "res://tests/test_trait_glutton.gd"
const Unlocks=preload("res://scripts/building_unlocks.gd")
const Types=preload("res://scripts/building_type.gd").Type
const Person=preload("res://scripts/resident_data.gd")
const Registry=preload("res://scripts/player_control.gd")
const Skills=preload("res://scripts/skill_type.gd").Type
class XpRoll extends RefCounted:
	var draws:=0
	func randf() -> float:draws+=1;return 0.0
class InvalidNarrative extends RefCounted:
	func randf() -> float:return -1.0
class DepartingStore extends "res://scripts/moodlet_store.gd":
	var callback: Callable
	func prepare_add(record: Dictionary) -> Dictionary:
		var prepared:=super.prepare_add(record)
		if callback.is_valid():
			var action:=callback;callback=Callable();action.call()
		return prepared
func run() -> void:
	standalone_discoveries()
	identity_changes()
	nested_discoveries()
	meals_without_narration()
	meal_departures()
	nested_new_meal()
	print("Gameplay moodlet rewards: %d checks, %d failures"%[checks,failures]);quit(1 if failures else 0)
func standalone_discoveries() -> void:
	for kind in Unlocks.CONDITIONS:
		var control:=Registry.new();var person:=Person.new("discoverer","Иван",30);control.register_resident(person)
		var state:=Unlocks.new();state.resident_active=control.is_resident_active
		var type: int=Unlocks.CONDITIONS[kind];var limit: int=Unlocks.LIMITS.get(kind,1)
		var before: float=person.mood;var notices: Array=[]
		person.moodlets.changed.connect(func(id):notices.append(id))
		if limit>1:
			state.observe(kind,"partial",person,limit-1,360)
			state.observe(kind,"partial",person,limit-1,360)
			check(not state.is_unlocked(type) and person.moodlets.size()==0,"No award before cumulative threshold: "+kind)
		state.observe(kind,"completion",person,1,360)
		var reward: bool=type!=Types.SHEPHERD_HUT
		check(state.is_unlocked(type) and person.moodlets.size()==int(reward) and notices.size()==int(reward),"Standalone opening and exactly one gameplay award: "+kind)
		if reward:
			var entry: Dictionary=person.moodlets.get_entry("progress_driver")
			check(entry.created_minute==360 and entry.expires_at_minute==1800 and person.mood==before,"Future record respects activation minute without a bound clock")
			person.moodlets.advance(360)
			check(person.mood==before+10 and entry.context=={"display_name":"Двигатель прогресса"},"Universal bonus has no building-specific state: "+kind)
			person.xp_rng=XpRoll.new();person.add_skill_xp(Skills.LOGISTICS,3)
			check(person.get_skill_xp(Skills.LOGISTICS)==6 and person.xp_rng.draws==1,"Opening reward uses the existing personal XP channel: "+kind)
			person.moodlets.advance(1800);person.add_skill_xp(Skills.LOGISTICS,3)
			check(person.mood==before and person.get_skill_xp(Skills.LOGISTICS)==9 and person.xp_rng.draws==1,"Exact1440 expiry removes mood/XP without extra RNG: "+kind)
		state.observe(kind,"completion",person,limit,2000);state.observe(kind,"different",person,limit,2000)
		check(notices.size()==int(reward)*2 and person.moodlets.size()==0 if reward else notices.is_empty(),"Already opened type cannot recreate an expired reward: "+kind)
	var refresh_control:=Registry.new();var refresh_person:=Person.new("refresh","Анна",30);refresh_control.register_resident(refresh_person)
	var refresh_state:=Unlocks.new();refresh_state.resident_active=refresh_control.is_resident_active
	refresh_state.observe("grain","one",refresh_person,1,10);refresh_person.moodlets.advance(20);refresh_state.observe("wool","two",refresh_person,1,20)
	check(refresh_person.moodlets.size()==1 and refresh_person.mood==60 and refresh_person.moodlets.get_entry("progress_driver").expires_at_minute==1460,"Different discoveries refresh one universal bonus without stacking")
func identity_changes() -> void:
	for mode in ["departed","substituted_snapshot","prepare","notification"]:
		var control:=Registry.new();var old:=Person.new("reused","Иван",30);var replacement:=Person.new("reused","Анна",20)
		control.register_resident(old);var proof:=Unlocks.identity(old)
		var state:=Unlocks.new();state.resident_active=control.is_resident_active
		if mode in ["departed","substituted_snapshot"]:
			control.unregister_resident(old.id);control.register_resident(replacement)
		elif mode=="prepare":
			old.moodlets=DepartingStore.new(old.id)
			old.moodlets.callback=func():control.unregister_resident(old.id);control.register_resident(replacement)
		else:
			state.unlocked.connect(func(_type):control.unregister_resident(old.id);control.register_resident(replacement))
		state.observe("grain","identity",replacement if mode=="substituted_snapshot" else old,1,0,proof)
		check(state.is_unlocked(Types.FARM) and replacement.moodlets.size()==0,"Discovery never gives a reward to a replacement ID: "+mode)
		check(old.moodlets.size()==int(mode=="notification"),"Liveness is checked at gameplay commit; later departure cannot redirect or roll back a reward: "+mode)
		for signal_value in [state.unlocked,state.discovered]:
			for connection in signal_value.get_connections():signal_value.disconnect(connection.callable)
func nested_discoveries() -> void:
	var control:=Registry.new();var person:=Person.new("nested","Иван",30);control.register_resident(person)
	var state:=Unlocks.new();var once: Array=[false];var order: Array=[]
	state.resident_active=func(actor):
		if not once[0]:once[0]=true;state.observe("clay","nested",actor,5,0)
		return control.is_resident_active(actor)
	state.unlocked.connect(func(type):
		check(person.moodlets.size()==1 and person.mood==60,"UI notification observes already committed gameplay bonus")
		order.append(["unlocked",type]))
	person.moodlets.changed.connect(func(_id):order.append(["moodlet",-1]))
	state.discovered.connect(func(type):order.append(["discovered",type]))
	state.observe("grain","outer",person,1,0)
	check(order==[["unlocked",Types.FARM],["moodlet",-1],["discovered",Types.FARM],["unlocked",Types.POTTERY_WORKSHOP],["moodlet",-1],["discovered",Types.POTTERY_WORKSHOP]],"Nested preparation keeps FIFO and one bonus per independent opening")
	for signal_value in [state.unlocked,state.discovered,person.moodlets.changed]:
		for connection in signal_value.get_connections():signal_value.disconnect(connection.callable)
	state.resident_active=Callable()
func meals_without_narration() -> void:
	for mode in ["removed","disabled","empty","text_failure","bad_rng"]:
		var world:=fixture();var actor: Node=world.resident_runtimes[0]
		if mode=="removed":world.game_events.free();world.game_events=null
		elif mode=="disabled":world.game_events.enabled=false
		elif mode=="empty":check(world.game_events.catalog.load_data({"definitions":[]},world.game_events.facts),"Empty narrative catalog")
		elif mode=="bad_rng":world.game_events.executor.rng=InvalidNarrative.new()
		else:world.game_events.catalog._by_trigger["meal.completed"][0].text.chronicle="{actor.invalid}"
		var notices: Array=[];actor.data.moodlets.changed.connect(func(id):notices.append(id))
		begin(world,80);world.game_time.advance(30)
		var entry: Dictionary=actor.data.moodlets.get_entry("well_fed")
		check(entry.created_minute==450 and entry.expires_at_minute==570 and not entry.context.has("_event") and notices==["well_fed"],"Actual successful meal guarantees one bonus independent of narration: "+mode)
		check(actor.data.memories.size()==0 and actor.data.moodlets.need_growth_factors(450)[0]==0.5,"Failed/absent narration cannot veto hunger modifier: "+mode)
		actor.needs._finish();check(actor.data.moodlets.get_entry("well_fed")==entry and notices==["well_fed"],"Repeated finish cannot refresh the same completion: "+mode)
		world.free()
func meal_departures() -> void:
	for mode in ["before","prepare","after"]:
		var world:=fixture();var actor: Node=world.resident_runtimes[0];var old: RefCounted=actor.data
		var replacement:=Person.new(old.id,"Новый житель",20)
		begin(world,80);world.game_time.advance(29)
		if mode=="before":world.player_control.unregister_resident(old.id);world.player_control.register_resident(replacement)
		elif mode=="prepare":
			old.moodlets=DepartingStore.new(old.id);old.moodlets.bind_clock(world.game_time)
			old.moodlets.callback=func():world.player_control.unregister_resident(old.id);world.player_control.register_resident(replacement)
		else:
			old.moodlets.changed.connect(func(_id):world.player_control.unregister_resident(old.id);world.player_control.register_resident(replacement),CONNECT_ONE_SHOT)
		world.game_time.advance(1);actor.needs._finish()
		check(replacement.moodlets.size()==0 and old.moodlets.size()==int(mode=="after"),"Meal reward cannot be given to a replacement or inactive original: "+mode)
		world.free()
func nested_new_meal() -> void:
	var world:=fixture();var actor: Node=world.resident_runtimes[0];var next: Array=[]
	actor.data.moodlets.changed.connect(func(_id):next.append(begin(world,80)),CONNECT_ONE_SHOT)
	begin(world,80);world.game_time.advance(30)
	check(next.size()==1 and actor.needs._active_intent==next[0] and actor.needs._meal_selection!=null and actor.needs._food_received,"Old completion cannot clear a new meal started from its bonus notification")
	world.game_time.advance(30)
	check(actor.needs._active_intent==null and actor.data.moodlets.get_entry("well_fed").expires_at_minute==600,"The nested independent meal completes and refreshes the same bonus")
	world.free()
