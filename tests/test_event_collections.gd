extends SceneTree
const Expr=preload("res://scripts/event_expression.gd")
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
		var source: Dictionary={"fact":[{"role":"actor"},"records"]}
		var query: Dictionary={"from":source,"as":"candidate","where":{"has_tag":[{"local":"candidate"},"negative"]},"take":1,"order_by":"id"}
		var env: Dictionary={"ctx":{},"role":{"actor":{"kind":"resident","id":"a"}},"binding":{},"param":{},"catalog":{},"local":{}}
		var expression:=Expr.new();var found:=expression.select_one(query,env,facts)
		check(found.known and found.value.id=="record/%05d"%(count-1),"Select reaches beyond old limit: "+str(count))
		check(expression.evaluate({"exists":query},env,facts).value,"Exists reaches full immutable collection")
		records.clear()
		check(expression.select_one(query,env,facts).value.id==found.value.id,"Fact source remains an immutable snapshot")
		check(not Facts.plain(range(257)),"Ordinary JSON collection bound remains 256")
