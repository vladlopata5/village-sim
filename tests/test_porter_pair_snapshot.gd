extends SceneTree
const Service=preload("res://scripts/logistics_controller.gd")
const B=preload("res://scripts/building_data.gd")
const T=preload("res://scripts/building_type.gd").Type
const R=preload("res://scripts/resource_type.gd").Type
var checks:=0
var failures:=0
func check(ok: bool,text: String) -> void:
	checks+=1
	if not ok:failures+=1;push_error(text)
func _initialize() -> void:call_deferred("run")
func verify(service: RefCounted,base: RefCounted,label: String) -> void:
	# Independent exhaustive oracle: public compatibility, no optimized helper.
	var expected: Array=[]
	for source in service._buildings.values():
		for destination in service._buildings.values():
			if source!=base and destination!=base:continue
			for resource in R.values():
				if service.allows_external_delivery(source,destination,resource):
					for endpoint in destination.import_receivers(resource,false):
						expected.append({"source":source,"destination":destination,"resource":resource,"receiver":endpoint,"export":not source.definition.is_storage})
	check(service._pairs_for_workplace(base)==expected,label+": exact ordered sources/destinations/resources/receivers")
func run() -> void:
	var service:=Service.new();service.setup(null,null,null);var buildings: Array=[]
	for type in T.values():
		var b=B.new(StringName("type_%d"%type),"Fixture",type)
		b.position=Vector2(type*100,200);service.register_building(b);buildings.append(b)
	for base in buildings:verify(service,base,"all native building definitions")
	var kitchen=buildings[T.FOOD];var mill=buildings[T.WINDMILL]
	kitchen.definition.logistics_flow[R.LOG]["import"]=false
	for base in [kitchen,mill,buildings[T.STORAGE]]:verify(service,base,"live policy edit")
	kitchen.definition.logistics_flow[R.LOG]["import"]=true
	mill.resources.set_capacity(R.FLOUR,0);verify(service,mill,"live capacity edit")
	mill.resources.set_capacity(R.FLOUR,20);mill.resources.add(R.FLOUR,2);mill.resources.reserve_out(R.FLOUR,1)
	verify(service,mill,"amount and reserve remain live outside structural enumeration")
	mill.resources.release_out(R.FLOUR,1)
	check(kitchen.begin_upgrade(),"Native kitchen upgrade starts")
	verify(service,kitchen,"offline while upgrading")
	kitchen.work_paused=false
	for stage in kitchen.construction_definition().construction_stages:
		for resource in stage.materials:check(kitchen.add_delivered_material(resource,stage.materials[resource]),"Upgrade material")
		check(kitchen.add_construction_work(stage.work_minutes),"Upgrade work")
	check(kitchen.complete_construction(),"Native upgrade completes")
	verify(service,kitchen,"upgraded definition and receivers visible")
	var old=buildings[T.STONEMASON_WORKSHOP];var id: StringName=old.id
	service.remove_building(id,false);verify(service,old,"removed old identity")
	var replacement=B.new(id,"Replacement",T.STONEMASON_WORKSHOP);service.register_building(replacement)
	verify(service,old,"stale base identity after replacement")
	verify(service,replacement,"replacement under same ID")
	verify(service,buildings[T.STORAGE],"fresh sources after replacement")
	print("Porter pair snapshots: %d checks, %d failures"%[checks,failures]);quit(1 if failures else 0)
