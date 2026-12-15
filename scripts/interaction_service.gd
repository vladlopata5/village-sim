extends RefCounted
## Capability registry. No visual nodes and no simulation rules inside menu UI.
const Assignment = preload("res://scripts/resident_assignment.gd")
const Option = preload("res://scripts/interaction_option.gd")
const BuildingType = preload("res://scripts/building_type.gd")
const Profession = preload("res://scripts/resident_profession.gd")
var control: RefCounted
var plan_group_move: Callable
var _targets: Dictionary = {}
func register_target(id: StringName, label: String, data: RefCounted, position: Callable, capabilities: Array = [], profession: int = -1) -> void:
	_targets[id] = {"label": label, "data": data, "position": position, "capabilities": capabilities, "profession": profession}
func register_building(building: RefCounted, position: Callable) -> void:
	if not building.is_built(): return
	var capabilities: Array = []
	var profession := -1
	if building.definition.is_storage:
		capabilities.append(&"employment")
		profession = Profession.Type.PORTER
	match building.type:
		BuildingType.Type.HOME: capabilities.append(&"housing")
		BuildingType.Type.FOOD:
			capabilities.append_array([&"food",&"employment"])
			profession = Profession.Type.COOK
		BuildingType.Type.LUMBERJACK_HUT:
			capabilities.append(&"employment")
			profession = Profession.Type.LUMBERJACK
		BuildingType.Type.QUARRY:
			capabilities.append(&"employment")
			profession = Profession.Type.MINER
		BuildingType.Type.SAWMILL:
			capabilities.append(&"employment")
			profession = Profession.Type.SAWYER
		BuildingType.Type.WEAVER_WORKSHOP, BuildingType.Type.TAILOR_WORKSHOP, BuildingType.Type.FARM, BuildingType.Type.WINDMILL, BuildingType.Type.CLAY_HUT, BuildingType.Type.POTTERY_WORKSHOP, BuildingType.Type.STONEMASON_WORKSHOP:
			capabilities.append(&"employment")
			profession = building.definition.worker_profession
		BuildingType.Type.SHEPHERD_HUT:
			capabilities.append(&"employment")
			profession = Profession.Type.SHEPHERD
		BuildingType.Type.GATHERER_HUT:
			capabilities.append(&"employment")
			profession = Profession.Type.GATHERER
	if building.definition.porter_capacity > 0 and profession != Profession.Type.PORTER: capabilities.append(&"porter_employment")
	register_target(building.id, building.display_name, building, position, capabilities, profession)
func remove_target(id: StringName) -> void: _targets.erase(id)
func get_interactions(resident_ids: Array, target_id: StringName) -> Array:
	if resident_ids.is_empty() or not _targets.has(target_id): return []
	if resident_ids.size() == 1: return _for_resident(resident_ids[0],target_id)
	return _group_options(resident_ids,target_id,true)

func _group_options(ids: Array, target_id: StringName, check_move: bool) -> Array:
	var target: Dictionary = _targets[target_id]
	var options := _for_resident(ids[0],target_id)
	if &"resident" in target.capabilities:
		_ensure_option(options,Option.new(&"talk","Поговорить с %s" % target.label,Option.Kind.RESIDENT_ASSIGNMENT,target_id))
	if &"animal" in target.capabilities:
		_ensure_option(options,Option.new(&"capture_sheep","Поймать овцу",Option.Kind.RESIDENT_ASSIGNMENT,target_id))
	if &"housing" in target.capabilities and control.is_housing_target(target.data):
		_ensure_option(options,Option.new(&"assign_home","Назначить дом",Option.Kind.MANAGEMENT_ACTION,target_id))
		_ensure_option(options,Option.new(&"clear_home","Выселиться",Option.Kind.MANAGEMENT_ACTION,target_id))
	for option in options:
		var error := _group_error(ids,option,check_move)
		option.enabled = error.is_empty()
		option.disabled_reason = error
	return options

func _ensure_option(options: Array, option: Option) -> void:
	if not options.any(func(row): return row.id == option.id): options.append(option)

func _group_error(ids: Array, option: Option, check_move: bool) -> String:
	match option.id:
		&"go_to":
			if check_move and _group_destinations(ids,option.target_id).is_empty():
				return "Нет достижимых мест для всей группы"
			return ""
		&"eat", &"talk":
			var type := Assignment.EAT_AT_TARGET if option.id == &"eat" else Assignment.TALK_TO
			for id: String in ids:
				if type == Assignment.TALK_TO and String(option.target_id) == id: return "Собеседник входит в выделенную группу"
				var error: String = control.assignment_error(id,Assignment.new(&"",id,type,option.target_id))
				if not error.is_empty(): return error
			return ""
		&"employment", &"porter_employment":
			var role := Profession.Type.PORTER if option.id == &"porter_employment" else -1
			return control.group_workplace_error(ids,option.target_id,role)
		&"assign_home", &"clear_home": return control.group_home_error(ids,option.target_id,option.id == &"clear_home")
		&"capture_sheep": return "Одну овцу может вести только один пастух"
	return option.disabled_reason if not option.disabled_reason.is_empty() else "Действие недоступно для группы"

func _group_destinations(ids: Array, target_id: StringName) -> Dictionary:
	var point: Variant = _targets[target_id].position.call()
	if not point is Vector2 or not plan_group_move.is_valid(): return {}
	return plan_group_move.call(ids,point)

func _for_resident(resident_id: String, target_id: StringName) -> Array:
	var data = control.get_resident(resident_id)
	if data == null: return []
	var target: Dictionary = _targets[target_id]
	var point: Variant = target.position.call()
	var options: Array = [Option.new(&"go_to", "Идти к", Option.Kind.PLAYER_COMMAND, target_id, point is Vector2, "Место недоступно" if not point is Vector2 else "")]
	for capability in target.capabilities:
		match capability:
			&"animal":
				if data.profession==Profession.Type.SHEPHERD:
					var wild: bool=target.data.status==preload("res://scripts/animal_data.gd").Status.WILD
					var free: bool=target.data.operation_id.is_empty()
					options.append(Option.new(&"capture_sheep","Поймать овцу",Option.Kind.RESIDENT_ASSIGNMENT,target_id,wild and free,"Овца домашняя" if not wild else ("Овца уже закреплена" if not free else "")))
			&"resident":
				if String(target_id) != resident_id:
					options.append(Option.new(&"talk", "Поговорить с %s" % target.label, Option.Kind.RESIDENT_ASSIGNMENT, target_id))
			&"food":
				options.append(Option.new(&"eat", "Поесть здесь", Option.Kind.RESIDENT_ASSIGNMENT, target_id))
			&"housing":
				if not control.is_housing_target(target.data): continue
				if control.get_household_home(data.household_id) == target.data:
					options.append(Option.new(&"clear_home", "Выселиться", Option.Kind.MANAGEMENT_ACTION, target_id))
				else:
					var full: bool = control.get_home_occupants(target_id).size() >= target.data.definition.housing_capacity
					options.append(Option.new(&"assign_home", "Назначить дом", Option.Kind.MANAGEMENT_ACTION, target_id, not full, "Дом заполнен" if full else ""))
			&"employment", &"porter_employment":
				var role: int = Profession.Type.PORTER if capability == &"porter_employment" else target.profession
				var error: String = control.workplace_assignment_error(resident_id,target_id,role)
				var label := "Назначить носильщиком здесь" if role == Profession.Type.PORTER else "Работать: " + Profession.display_name(role)
				options.append(Option.new(capability,label,Option.Kind.MANAGEMENT_ACTION,target_id,error.is_empty(),error))
			&"ground_resource":
				for action in [[&"pick_up", "Поднять"], [&"haul", "Отнести на склад"]]:
					options.append(Option.new(action[0], action[1], Option.Kind.RESIDENT_ASSIGNMENT, target_id, false, "Поручения будут добавлены следующим этапом"))
	return options
func execute(resident_ids: Array, option: Option) -> bool:
	if resident_ids.size() > 1:
		return _execute_group(resident_ids,option)
	# Capture validates its live animal/workplace in the assignment controller and
	# reports a stale menu refusal through the character feed, rather than silently hiding it.
	if option.id==&"capture_sheep":
		if resident_ids.is_empty(): return false
		for resident_id in resident_ids:
			if not control.add_assignment(resident_id,Assignment.new(&"",resident_id,Assignment.CAPTURE_SHEEP,option.target_id)): return false
		return true
	# Revalidate at click time: a drop/place or availability may have changed.
	var actual := get_interactions(resident_ids, option.target_id)
	if not actual.any(func(row): return row.id == option.id and row.enabled): return false
	for resident_id in resident_ids:
		match option.id:
			&"go_to":
				var point: Variant = _targets[option.target_id].position.call()
				if not point is Vector2 or not control.move_to(resident_id, point): return false
			&"talk":
				var assignment := Assignment.new(&"", resident_id, Assignment.TALK_TO, option.target_id)
				if not control.add_assignment(resident_id, assignment): return false
			&"eat":
				var assignment := Assignment.new(&"", resident_id, Assignment.EAT_AT_TARGET, option.target_id)
				if not control.add_assignment(resident_id, assignment): return false
			&"assign_home":
				if not control.assign_home(resident_id, option.target_id): return false
			&"clear_home":
				if not control.clear_home(resident_id): return false
			&"employment":
				if not control.assign_workplace(resident_id, option.target_id): return false
			&"porter_employment":
				if not control.assign_workplace(resident_id,option.target_id,Profession.Type.PORTER): return false
			_: return false
	return true

func _execute_group(ids: Array, option: Option) -> bool:
	if not _targets.has(option.target_id): return false
	if option.id == &"go_to":
		var destinations := _group_destinations(ids,option.target_id)
		return destinations.size() == ids.size() and control.move_group(destinations)
	var live := _group_options(ids,option.target_id,false)
	if not live.any(func(row): return row.id == option.id and row.enabled): return false
	match option.id:
		&"eat", &"talk":
			var type := Assignment.EAT_AT_TARGET if option.id == &"eat" else Assignment.TALK_TO
			return control.add_group_assignments(ids,type,option.target_id)
		&"employment", &"porter_employment":
			var role := Profession.Type.PORTER if option.id == &"porter_employment" else -1
			return control.assign_group_workplace(ids,option.target_id,role)
		&"assign_home", &"clear_home": return control.assign_group_home(ids,option.target_id,option.id == &"clear_home")
	return false
