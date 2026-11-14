extends SceneTree
const Discovery=preload("res://scripts/sheep_discovery.gd")
const U=preload("res://scripts/building_unlocks.gd")
const Data=preload("res://scripts/resident_data.gd")
const Animal=preload("res://scripts/animal_data.gd")
class Trace extends RefCounted:
	@warning_ignore("unused_signal") # Stub movement reports are emitted by scenario.
	signal traversed(start: Vector3,end: Vector3,finished: bool)
	var trace_enabled:=false
class Body extends Node3D:
	var movement=Trace.new()
	var resident_data: RefCounted
	var data: RefCounted
class Registry extends RefCounted:
	@warning_ignore("unused_signal") # Registry signal contract.
	signal residents_changed
	var people: Dictionary={}
	func get_resident(id: String) -> RefCounted:return people.get(id)
class World extends Node:
	var building_unlocks=U.new()
	var player_control=Registry.new()
	var resident_runtimes: Array=[]
	var animal_executors: Array=[]
	var authors: Array=[]
	func _observe_work_result(kind: String,op: String,person: RefCounted,amount: int,snapshot: Dictionary) -> void:
		authors.append(person.id);building_unlocks.observe(kind,op,person,amount,360,snapshot)
	func ready(type: int) -> void:
		building_unlocks.commit_unlock(building_unlocks.pending(type));building_unlocks.unlocked.emit(type)
var failures:=0
func check(ok: bool,message: String) -> void:
	if not ok:failures+=1;push_error(message)
func _initialize() -> void:call_deferred("run")
func run() -> void:
	for mode in ["initial","pass","boundary","outside","domestic","animal_pass","removed","portal"]:
		var case_w=World.new();root.add_child(case_w);case_w.building_unlocks.ready.connect(case_w.ready)
		var person=Body.new();case_w.add_child(person);person.resident_data=Data.new("walker","Анна",20)
		person.global_position=Vector3(-10,0,0)
		var sheep=Body.new();case_w.add_child(sheep);sheep.data=Animal.new(&"wild",Vector3.ZERO,Vector3.ZERO)
		case_w.player_control.people["walker"]=person.resident_data
		case_w.resident_runtimes=[{"view":person,"data":person.resident_data}];case_w.animal_executors=[sheep]
		if mode=="initial":person.global_position=Vector3(1,0,0)
		if mode=="boundary":person.global_position=Vector3(2.5,0,0)
		if mode=="outside":person.global_position=Vector3(2.5001,0,0)
		if mode=="domestic":sheep.data.status=Animal.Status.DOMESTIC
		if mode=="removed":case_w.remove_child(sheep)
		var case_observer=Discovery.new();case_observer.setup(case_w)
		if mode=="portal":
			person.global_position=Vector3(1,0,0);person.resident_data.activity=preload("res://scripts/resident_activity.gd").Type.WORKING
		if mode in ["pass","domestic"]:
			person.global_position=Vector3(10,0,0);person.movement.traversed.emit(Vector3(-10,0,0),person.global_position,true)
		if mode=="animal_pass":
			sheep.global_position=Vector3(-20,0,0);sheep.movement.traversed.emit(Vector3.ZERO,sheep.global_position,true)
		var expected: bool=mode not in ["outside","domestic","removed"]
		check(case_w.building_unlocks.is_unlocked(U.T.SHEPHERD_HUT)==expected,"Five-cell discovery "+mode)
		if expected:
			check(case_w.authors==["walker"] and not case_observer.observing and case_observer._rows.is_empty(),"Concrete discoverer and full disconnection")
			person.movement.traversed.emit(Vector3(-10,0,0),Vector3(10,0,0),true)
			check(case_w.authors.size()==1,"No repeated observation")
		print(mode,": distance checks=",case_observer.distance_checks)
		case_observer.stop();case_w.free()
		if mode=="removed":sheep.free()
	var w=World.new();root.add_child(w);w.building_unlocks.ready.connect(w.ready)
	for i in 100:
		var body=Body.new();w.add_child(body);body.resident_data=Data.new(str(i),"Иван",20);body.global_position=Vector3(i*10,0,0)
		w.player_control.people[str(i)]=body.resident_data;w.resident_runtimes.append({"view":body,"data":body.resident_data})
		var sheep=Body.new();w.add_child(sheep);sheep.data=Animal.new(StringName("sheep%d"%i),Vector3.ZERO,Vector3.ZERO);sheep.global_position=Vector3(i*10,0,100)
		w.animal_executors.append(sheep)
	var observer=Discovery.new();observer.setup(w)
	var start:=Time.get_ticks_usec()
	for i in 10000:
		var body: Node3D=w.resident_runtimes[i%100].view
		body.movement.traversed.emit(body.global_position,body.global_position+Vector3(0.01,0,0),false)
	var elapsed:=Time.get_ticks_usec()-start
	check(observer.distance_checks==0 and observer.observing,"Sparse spatial queries never scan far animals")
	print("100 residents + 100 sheep, 10000 traces: ",elapsed," us; distance checks=",observer.distance_checks)
	observer.stop();w.free()
	print("Sheep discovery failures: ",failures);quit(1 if failures else 0)
