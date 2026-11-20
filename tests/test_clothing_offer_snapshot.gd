extends SceneTree
const F=preload("res://tests/residents_ui_fixture.gd")
const Source=preload("res://scripts/resource_source_ref.gd")
const Catalog=preload("res://scripts/resource_catalog.gd")
const Equipment=preload("res://scripts/resident_equipment.gd")
const R=preload("res://scripts/resource_type.gd").Type
const T=preload("res://scripts/building_type.gd").Type
const C=preload("res://scripts/resource_category.gd").Type
var checks:=0
var failures:=0
func check(ok: bool,text: String) -> void:
	checks+=1
	if not ok:failures+=1;push_error(text)
func _initialize() -> void:call_deferred("run")
func reference(actor: Node) -> Dictionary:
	var rows: Array=[]
	for building in actor.clothing.sources.buildings.values():
		for resource in Catalog.equipment_types(&"clothing"):
			if Equipment.allowed(resource):rows.append({"source":Source.new(Source.Kind.CONTAINER,building.id),"resource":resource})
	return actor.clothing._first(rows,actor.clothing._origin())
func verify(actor: Node,label: String) -> void:
	var expected:=reference(actor);var actual: Dictionary=actor.clothing.offer()
	check(actual.is_empty()==expected.is_empty(),label+": existence")
	if not expected.is_empty():check(actual.resource==expected.resource and actual.source.stable_key()==expected.source.stable_key(),label+": legacy ordered selection")
func run() -> void:
	var world=F.create(self);var actor=world.resident_runtimes[0]
	var place=F.building(world,T.TAILOR_WORKSHOP,Vector3(-10,0,16))
	verify(actor,"empty initial source")
	place.resources.add(R.WOOL_CLOTHING,2);verify(actor,"new stock invalidates negative offer")
	place.resources.reserve_out(R.WOOL_CLOTHING,2);verify(actor,"fully reserved stock unavailable")
	place.resources.release_out(R.WOOL_CLOTHING,2);verify(actor,"released stock visible")
	place.definition.logistics_flow[R.WOOL_CLOTHING]["export"]=false
	actor.clothing._probe_stamp=[];verify(actor,"live export restriction")
	place.definition.logistics_flow[R.WOOL_CLOTHING]["export"]=true
	actor.clothing._probe_stamp=[];verify(actor,"restored policy")
	var saved: Dictionary=Catalog._definitions
	var revised: Dictionary=saved.duplicate();var row: Dictionary=saved[R.WOOL_CLOTHING].duplicate();row.erase("equipment_slot");row.make_read_only();revised[R.WOOL_CLOTHING]=row;revised.make_read_only()
	Catalog._definitions=revised
	verify(actor,"catalog membership invalidates positive cache without a resource edit")
	Catalog._definitions=saved
	verify(actor,"catalog restore invalidates negative cache")
	var old=place;world.logistics.remove_building(place.id,false)
	verify(actor,"removed registered source")
	world.logistics.register_building(old);verify(actor,"re-registered source")
	world.navigation.add_blocker(&"offer_wall",Rect2(-64,10,128,1));verify(actor,"changed navigation")
	world.navigation.remove_blocker(&"offer_wall");verify(actor,"restored navigation")
	place.resources.try_take(R.WOOL_CLOTHING,2);verify(actor,"depleted stock")
	world.free()
	print("Clothing offer snapshots: %d checks, %d failures"%[checks,failures]);quit(1 if failures else 0)
