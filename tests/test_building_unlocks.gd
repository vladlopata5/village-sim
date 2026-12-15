extends SceneTree
const U=preload("res://scripts/building_unlocks.gd")
const T=preload("res://scripts/building_type.gd").Type
const D=preload("res://scripts/resident_data.gd")
var failures:=0
func check(ok: bool, message: String) -> void:
	if not ok:failures+=1;push_error(message)
func _initialize() -> void:call_deferred("run")
func disconnect_observers(state: RefCounted) -> void:
	for notice in [state.unlocked,state.discovered]:
		for connection in notice.get_connections():notice.disconnect(connection.callable)
func run() -> void:
	var a=D.new("discoverer","Анна",25)
	for kind in U.CONDITIONS:
		var state=U.new()
		var type: int=U.CONDITIONS[kind]
		var notices: Array=[]
		state.unlocked.connect(func(opened):
			check(state.is_unlocked(opened) and not state.discovery(opened).is_empty(),"Gameplay is committed before listeners")
			notices.append("unlocked"))
		state.discovered.connect(func(_opened):notices.append("discovered"))
		check(not state.is_unlocked(type),"Initially closed "+kind)
		var limit: int=U.LIMITS.get(kind,1)
		state.observe(kind,"invalid",a,0,360)
		state.observe(kind,"",a,limit,360)
		state.observe(kind,"invalid",a,limit,-1)
		check(not state.is_unlocked(type),"Invalid results cannot open "+kind)
		if limit>1:
			state.observe(kind,"partial",a,limit-1,360)
			state.observe(kind,"partial",a,limit-1,360)
			check(not state.is_unlocked(type) and state.snapshot().totals[kind]==limit-1,"Cumulative threshold and duplicate "+kind)
		state.observe(kind,"final",a,1,361)
		check(state.is_unlocked(type) and notices==["unlocked","discovered"],"Standalone opening without any EventEngine "+kind)
		var record: Dictionary=state.discovery(type)
		check(record.actor.id==a.id and record.minute==361 and record.operation=="final","Frozen completion identity "+kind)
		record.identity.name="changed"
		check(state.discovery(type).identity.name=="Анна","Read projection cannot mutate proof")
		state.observe(kind,"final",a,limit,400)
		state.observe(kind,"another",a,limit,400)
		check(notices.size()==2 and not state.snapshot().totals.has(kind) and not state.snapshot().seen.has(kind),"No repeat or tracking after opening "+kind)
		disconnect_observers(state)
	var u=U.new()
	check(U.INITIAL.size()==12 and U.CONDITIONS.size()==8,"Twelve initial and eight discoveries")
	for type in U.INITIAL:check(u.is_unlocked(type),"Initial type")
	check(not u.is_unlocked(T.TOWN_CENTER),"Town center never buildable")
	var order: Array=[]
	u.unlocked.connect(func(type):
		order.append(["unlocked",type])
		u.observe("grain","same nested",a,1,362)
		if type==T.FARM:u.observe("clay","other nested",a,5,362))
	u.discovered.connect(func(type):order.append(["discovered",type]))
	u.observe("grain","outer",a,1,362)
	check(order==[["unlocked",T.FARM],["discovered",T.FARM],["unlocked",T.POTTERY_WORKSHOP],["discovered",T.POTTERY_WORKSHOP]],"Nested notifications keep commit order")
	var placement=preload("res://scripts/building_placement.gd").new()
	placement.setup([]);placement.select(preload("res://scripts/building_definition.gd").for_type(T.SAWMILL))
	check(not placement.can_place() and placement.confirm()==null,"Domain placement cannot bypass lock")
	var catalog=preload("res://scripts/ui/construction_catalog.gd").new()
	root.add_child(catalog);catalog.bind_unlocks(u);catalog.select_category(&"production")
	check(not catalog.tile_for_type(T.SAWMILL).visible and not catalog.tile_for_type(T.FARM).visible,"Production hides locked sawmill and keeps farm in agriculture")
	catalog.select_category(&"agriculture")
	check(catalog.tile_for_type(T.FARM).visible,"Unlocked farm appears in agriculture")
	catalog.select_category(&"production")
	u.observe("log","ui",a,10,362)
	check(catalog.tile_for_type(T.SAWMILL).visible,"Gameplay notification refreshes UI without narrative")
	placement.unlocks=u
	check(placement.can_place(),"Selected definition usable after opening")
	check(not U.new().is_unlocked(T.FARM),"World state independent")
	check(JSON.parse_string(JSON.stringify(u.snapshot())) is Dictionary and not u.snapshot().has("pending"),"Only committed gameplay state is exported")
	catalog.free();disconnect_observers(u);print("Building unlocks failures: ",failures);quit(1 if failures else 0)
