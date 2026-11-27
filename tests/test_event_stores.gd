extends SceneTree
const MoodletStore = preload("res://scripts/moodlet_store.gd")
const Resident = preload("res://scripts/resident_data.gd")
const Modifiers = preload("res://scripts/resident_modifiers.gd")
const Skill = preload("res://scripts/skill_type.gd")
var checks := 0
var failures := 0

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)


func moodlet(entry_id: String = "t1") -> Dictionary:
	return {"id": entry_id, "type": entry_id, "target": {"kind": "resident", "id": "other"}, "tags": ["negative"], "created_minute": 10, "expires_at_minute": 30, "source_occurrence_id": "event/1", "modifiers": [{"channel": "future_channel", "value": -3}], "context": {"topic": "clothing"}}

func _initialize() -> void:
	moodlets()
	moodlet_validation()
	references_and_isolation()
	notifications()
	print("Event stores: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)


func moodlets() -> void:
	var store := MoodletStore.new("owner")
	var input := moodlet()
	check(store.add(input) and store.size() == 1, "Add standalone timed state")
	check(not store.is_active("t1", 9) and store.is_active("t1", 10) and store.is_active("t1", 29) and not store.is_active("t1", 30), "Active on [created, expiry), exact expiry excluded")
	check(store.active(29).size() == 1 and store.active(30).is_empty() and store.size() == 1, "Read-only active query excludes expired entries without deleting them")
	input.modifiers[0].value = 99
	var snapshot := store.get_entry("t1"); snapshot.modifiers[0].value = 100
	var results := store.active(20); results[0].context.topic = "changed"
	check(store.get_entry("t1").modifiers[0].value == -3 and store.get_entry("t1").context.topic == "clothing", "Moodlet input and read views are detached")
	check(not store.add(moodlet()) and store.get_entry("t1").expires_at_minute == 30, "Same source cannot refresh the same type twice")
	var second := moodlet("t2")
	check(store.add(second) and store.active(20).size() == 2, "Distinct types coexist independently")
	var indefinite := moodlet("indefinite"); indefinite.erase("expires_at_minute"); indefinite.erase("modifiers")
	check(store.add(indefinite) and store.is_active("indefinite", 10000000) and store.get_entry("indefinite").modifiers.is_empty(), "No deadline is allowed without implied effects")
	check(store.expire(29) == 0 and store.size() == 3, "Expiration before deadline is a no-op")
	check(store.expire(30) == 2 and store.size() == 1 and store.is_active("indefinite", 30), "Explicit expiry removes timed states, preserves indefinite state")
	check(store.expire(30) == 0 and store.expire(-1) == 0 and not store.is_active("indefinite", -1), "Repeated/invalid expiry and activity checks are safe")
	check(store.remove("indefinite") and not store.remove("indefinite") and store.get_entry("indefinite").is_empty(), "Explicit removal is idempotent")
	var instant := moodlet("instant"); instant.expires_at_minute = instant.created_minute
	check(store.add(instant) and not store.is_active("instant", 10) and store.expire(10) == 1, "Zero duration is consistently inactive and removable")

func moodlet_validation() -> void:
	var store := MoodletStore.new("owner")
	for delta in [{"id": ""}, {"type": ""}, {"source_occurrence_id": ""}, {"created_minute": -1}, {"expires_at_minute": 9}, {"expires_at_minute": 30.5}, {"expires_at_minute": true}, {"modifiers": [3]}, {"modifiers": {}}, {"target": "other"}, {"owner": {"kind": "resident", "id": "foreign"}}, {"tags": ["a", "a"]}, {"context": []}, {"unexpected": 1}]:
		var entry := moodlet(); entry.merge(delta, true)
		check(not store.add(entry) and store.size() == 0, "Invalid moodlet rejected atomically: " + str(delta))
	check(not MoodletStore.new("").add(moodlet()), "Moodlet requires resident owner")
	check(not store.is_active("unknown", 20) and store.find({"no_such_field": 1}).is_empty(), "Missing state is not active")

func references_and_isolation() -> void:
	var resident:=Resident.new("owner","Owner",25)
	var target:=Resident.new("other","Other",30);var removed: WeakRef=weakref(target)
	var node:=Node.new();root.add_child(node)
	for payload in [node,func():return 1,Resident.new("hidden","Hidden",20)]:
		var bad:=moodlet();bad.context={"hidden":payload}
		check(not resident.moodlets.add(bad),"Live objects cannot be retained as timed-state metadata")
	var cycle: Array=[];cycle.append(cycle)
	var recursive:=moodlet();recursive.context={"cycle":cycle}
	check(not resident.moodlets.add(recursive),"Cyclic metadata rejected by finite validation");cycle.clear()
	var original: Array=[resident.mood,resident.get_opinion(&"other"),resident.get_skill_xp(Skill.Type.GATHERING),Modifiers.movement_speed(resident,10.0)]
	check(resident.moodlets.add(moodlet()),"Resident owns its timed state")
	node.free();target=null
	check(removed.get_ref()==null and resident.moodlets.get_entry("t1").target.id=="other","Stable target references do not retain removed residents")
	check(resident.moodlets.expire(30)==1,"Explicit expiry with removed target")
	check(original==[resident.mood,resident.get_opinion(&"other"),resident.get_skill_xp(Skill.Type.GATHERING),Modifiers.movement_speed(resident,10.0)],"Inert modifiers create no implicit XP, mood or opinion")
	check(Resident.new("fresh","Fresh",30).moodlets.size()==0,"No state shared across residents")

func notifications() -> void:
	var timed := MoodletStore.new("owner")
	timed.add(moodlet("a")); timed.add(moodlet("b"))
	var seen: Array = []
	var expiry_callback := func(entry_id: String):
		seen.append([entry_id, timed.size()])
		if entry_id == "a":
			var replacement := moodlet("b"); replacement.expires_at_minute = 50
			timed.add(replacement)
	timed.changed.connect(expiry_callback)
	check(timed.expire(30) == 2 and timed.size() == 1 and timed.is_active("b", 40), "Expiry commits removals before callbacks; reentrant replacement survives")
	check(seen[0] == ["a", 0], "Expiry observer sees completed local removal pass")
	timed.changed.disconnect(expiry_callback)
