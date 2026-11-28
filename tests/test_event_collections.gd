extends SceneTree
const Facts=preload("res://scripts/event_facts.gd")
var checks:=0
var failures:=0
func check(ok: bool,message: String) -> void:
	checks+=1
	if not ok:failures+=1;push_error(message)
func _initialize() -> void:
	collections()
	print("Event collections: %d checks, %d failures"%[checks,failures]);quit(1 if failures else 0)
func collections() -> void:
	for count in [257,3000]:
		var facts:=Facts.new();var owner: Dictionary={"kind":"resident","id":"a"}
		facts.register_entity(owner);facts.register_fact("records","resident","collection")
		var records: Array=[]
		for index in count:
			records.append({"id":"record/%05d"%index,"tags":["positive"] if index<count-1 else ["negative"]})
		check(facts.set_collection(owner,"records",records),"Large collection registered")
		var collection: RefCounted=facts.read(owner,"records").value
		var found: Array=[]
		for index in collection.page_count():
			for row in collection.page(index):
				if "negative" in row.tags:found.append(row.id)
		check(found==["record/%05d"%(count-1)] and collection.size()==count,"Shared paged snapshot retains final record beyond256")
		records.clear();var page: Array=collection.page(0);page[0].id="tampered"
		check(collection.page(0)[0].id=="record/00000" and collection.size()==count,"Input and returned pages cannot mutate collection")
		check(not Facts.plain(range(257)),"Ordinary JSON collection bound remains 256")
