extends "res://tests/test_event_catalog_content.gd"
const FILES := ["skill_progress", "social_success_envy", "catalog_expansion", "construction_completed", "meal_completed", "social_work_meal", "building_unlocks"]

func _run() -> void:
	var all: Array = []
	for file in FILES:
		var raw: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/%s.json" % file))
		all.append_array(raw.definitions)
		check(no_memory(raw), "Entire old catalog has no memory effect, fact or obsolete diary parameter: " + file)
		for definition in raw.definitions:
			for group in definition.get("effect_groups", []): check(not group.effects.is_empty(), "No empty probabilistic bundle remains")
			for group in definition.get("exclusive_groups", []): check(not group.options.is_empty(), "No empty weighted group remains")
	check(all.size() == 49 and all.filter(func(d): return d.enabled).size() == 12, "All 49 definitions and 12 enabled definitions remain after completing the WORK/MEAL migration")
	var service := Service.new(preload("res://scripts/settlement_chronicle.gd").new())
	check(service.catalog.definition_count == 49 and service.catalog.errors.is_empty(), "The real loader accepts all production catalogs")
	var requested: Dictionary = service.catalog.requested_facts("social.resolved", {"actor": {"kind": "resident", "id": "a"}, "other": {"kind": "resident", "id": "b"}})
	check(not requested.has("memories"), "Even archived definitions no longer request resident memory projections")
	var moods := {"personal.skill_progress": .3, "social.success_envy": .3, "social.success_admiration": .4, "personal.skill_progress_advanced": 1.0, "personal.construction_finished": .5}
	for id in moods:
		var definition: Dictionary = all.filter(func(d): return d.id == id)[0]
		check(definition.effects.size() == 1 and definition.effects[0].op == "moodlet.add" and definition.effects[0].chance == moods[id], "Existing direct moodlet probability is preserved: " + id)
	for id in ["social.work_kind_word", "social.work_failed_praise", "social.meal_treat", "social.meal_persistent_host"]:
		var definition: Dictionary = all.filter(func(d): return d.id == id)[0]
		check(definition.effects.size() == 1 and definition.effects[0].op == "chat.say" and definition.effects[0].chance == 1.0 and definition.get("effect_groups", []).is_empty(), "The empty memory-only group disappears without changing mandatory chat")
	for id in ["social.work_pleasant_encounter", "social.work_argument", "social.meal_pleasant_company", "social.meal_last_piece"]:
		var definition: Dictionary = all.filter(func(d): return d.id == id)[0]
		check(definition.effect_groups.size() == 2 and definition.effect_groups.all(func(g): return g.chance == .5 and g.effects.size() == 1 and g.effects[0].op == "moodlet.add"), "Independent 50-percent moodlet groups retain their numeric probability")
	var chronicle_only: Array = []
	for definition in all:
		check(not definition.text.chronicle.is_empty(), "Every retained definition still has its observable mandatory chronicle")
		if definition.effects.is_empty() and definition.get("effect_groups", []).is_empty() and definition.get("exclusive_groups", []).is_empty(): chronicle_only.append(definition.id)
	chronicle_only.sort()
	check(chronicle_only == ["social.character_contrast", "social.old_grudge"], "Two chronicle-only definitions are reported, not automatically replaced or enabled")
	var schema: Dictionary=PairFacts.snapshot_schema()
	check(not schema.has("memories"),"Resident projection no longer advertises the retired fact")
	for operation in ["memory.add","memory.reinforce"]:
		for enabled in [false,true]:
			var archived: Dictionary=preload("res://tests/event_test_setup.gd").definition("retired.api","skill.raised")
			archived.enabled=enabled;archived.effects=[{"op":operation,"owner":{"role":"actor"},"chance":0}]
			check(not service.catalog.load_data({"definitions":[archived]},service.facts),"Removed operations cannot be loaded even in the disabled archive")
		var day_definition: Dictionary={"id":"retired.api","trigger":"meal.completed","effects":[{"op":operation,"owner":"actor"}],"chat":{"speaker":"actor","text":"Тест"}}
		check(not preload("res://scripts/day_event_processor.gd").valid_definition(day_definition),"New channel also rejects removed effect types")
		var f:=fixture();var entity: Dictionary={"kind":"resident","id":f.a.id}
		var definition: Dictionary=definition_for(f,"personal.skill_progress");definition.effects.push_front({"op":operation,"owner":{"role":"actor"},"chance":0})
		var input: Dictionary={"status":"selected","selected":definition,"roles":{"actor":entity},"bindings":{},"main":entity}
		var result: Dictionary=f.service.executor.execute(input,{"occurrence_id":"unsupported/"+operation,"actor":entity},635,f.a)
		check(result.status=="unsupported_effect" and f.a.moodlets.size()==0 and f.service.chronicle.size()==0,"Bypassing the loader still cannot partially apply a removed operation")
		cleanup(f)
	var condition: Dictionary=preload("res://tests/event_test_setup.gd").definition("retired.fact","skill.raised")
	condition.when={"exists":{"from":{"fact":[{"role":"actor"},"memories"]},"as":"entry","where":true}}
	check(not service.catalog.load_data({"definitions":[condition]},service.facts),"Removed resident fact cannot be used by a condition")
	service.free()
	print("Catalog without memories: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func no_memory(value: Variant) -> bool:
	if value is Dictionary:
		if value.get("op", "") in ["memory.add", "memory.reinforce"]: return false
		if value.get("fact") is Array and value.fact.size() > 1 and value.fact[1] == "memories": return false
		for key in value:
			if String(key).contains("diary") or String(key).contains("memory"): return false
			if not no_memory(value[key]): return false
	elif value is Array:
		for item in value:
			if not no_memory(item): return false
	return true
