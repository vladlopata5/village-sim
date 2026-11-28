extends "res://tests/simulation_test_base.gd"
const Facts=preload("res://scripts/event_facts.gd")
func _run() -> void:
	typed_values()
	var facts:=Facts.new();var person: Dictionary={"kind":"resident","id":"a"}
	check(facts.register_entity(person) and facts.register_fact("value","resident","array"),"Shared JSON registry remains available")
	var values: Array=range(256)
	check(facts.set_value(person,"value",values) and facts.read(person,"value").known,"256-element ordinary array is allowed")
	values.append(256)
	check(not facts.set_value(person,"value",values) and facts.read(person,"value").value.size()==256,"Oversized array is rejected without replacing prior data")
	var copy: Array=facts.read(person,"value").value;copy.clear()
	check(facts.read(person,"value").value.size()==256,"Shared values return detached copies")
	check(facts.register_fact("rows","resident","collection"),"Shared paged collections remain available")
	var rows: Array=[]
	for index in 513:rows.append({"id":str(index)})
	check(facts.set_collection(person,"rows",rows),"Large collections use bounded pages")
	var collection: RefCounted=facts.read(person,"rows").value
	check(collection.size()==513 and collection.page_count()==3 and collection.page(2).size()==1,"All records survive paged snapshot")
	rows[0].id="changed";var page: Array=collection.page(0);page[0].id="changed"
	check(collection.page(0)[0].id=="0","Neither caller nor subscriber can mutate the shared snapshot")
	var node:=Node.new();check(not Facts.plain([node]),"Live objects are not JSON facts");node.free()
	print("Shared EventFacts: %d checks, %d failures" % [checks,failures]);quit(int(failures!=0))

func typed_values() -> void:
	var facts := Facts.new()
	var a := {"kind": "resident", "id": "a"}
	check(facts.register_entity(a), "Register stable entity")
	check(facts.register_fact("score", "resident", "number", "none", true), "Register typed nullable fact")
	check(not facts.register_fact("score", "resident", "string"), "Duplicate registration rejected")
	check(not facts.read(a, "score").known, "Missing is Unknown")
	check(facts.set_value(a, "score", null), "Known absence accepted by nullable schema")
	check(facts.read(a, "score").known and facts.read(a, "score").value == null, "Known null differs from Unknown")
	check(not facts.set_value(a, "score", false), "Bool is not numeric zero")
	check(facts.set_value(a, "score", 0), "Numeric zero preserved")
	check(facts.register_fact("tags", "resident", "array"), "Tags registered")
	check(facts.set_value(a, "tags", ["calm"]), "Tags snapshot")
	check(not facts.set_value(a, "tags", [RefCounted.new()]), "Objects excluded from snapshots")
	check(not facts.set_value(a, "tags", range(257)), "Oversized collection rejected, not truncated")
	var snapshot := ["calm"]
	facts.set_value(a, "tags", snapshot)
	snapshot.append("angry")
	var read := facts.read(a, "tags")
	read.value.append("changed")
	check(facts.read(a, "tags").value == ["calm"], "Snapshot input and returned arrays cannot mutate registry")
