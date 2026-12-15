extends RefCounted
## Player management API: assignment is data, never a forced action.
const Profession = preload("res://scripts/resident_profession.gd")
const BuildingInstance = preload("res://scripts/building_instance.gd")
const BuildingType = preload("res://scripts/building_type.gd")
const EventLog = preload("res://scripts/game_logger.gd")
const Categories = preload("res://scripts/resource_category.gd")
const BuildingArea = preload("res://scripts/building_work_area.gd")
const ALREADY_ASSIGNED := "Уже назначен"
var logger: EventLog
signal building_unregistered(building_id: StringName)
signal building_name_changed(building_id: StringName)
signal building_registered(building_id: StringName) # Registry observation; no AI wake-up.
signal resident_unregistered(resident_id: String)
signal residents_changed
signal profession_changed(resident_id: String)
signal work_assignment_changed(resident_id: String)
signal building_work_area_changed(building_id: StringName)
var work_areas: RefCounted
signal home_changed(resident_id: String, previous: StringName, current: StringName) # Compatibility: building IDs.
signal household_changed(resident_id: String, previous: StringName, current: StringName)
var _buildings: Array = [] # Shared world collection, not a separate housing registry.
var _residents: Dictionary = {}
var _visitors: Dictionary = {}
var social_links := preload("res://scripts/social_link_store.gd").new()
var family := preload("res://scripts/resident_family.gd").new(self)
var _intents: Dictionary = {}
var _commands: Dictionary = {}
var _assignments: Dictionary = {}
var _unregistering_buildings: Dictionary = {}
var _unregistering_residents: Dictionary = {}
var _workplace_professions: Dictionary = {}
const Assignment = preload("res://scripts/resident_assignment.gd")

func rename_building(building_id: StringName, name: String) -> bool:
	var building := get_building(building_id)
	if building == null: return false
	var comparison := name.strip_edges().to_lower()
	for other in _buildings:
		if other != building and not other.proper_name.is_empty() and other.proper_name.to_lower() == comparison:
			return false
	return building.set_proper_name(name)

func set_warehouse_category_quota(building_id: StringName, category: Variant, quota: Variant) -> Dictionary:
	var building := get_building(building_id)
	if building == null or not building.is_built() or not building.definition.is_storage or not building.resources.is_warehouse():
		return {"ok":false,"error":"Настройки доступны только у действующего склада или Городского центра."}
	if typeof(category) != TYPE_INT or category not in Categories.Type.values() or not building.resources.supports_category(category):
		return {"ok":false,"error":"Эта категория не поддерживается складом."}
	if typeof(quota) != TYPE_INT or quota < 0:
		return {"ok":false,"error":"Введите целое неотрицательное число."}
	if not building.resources.set_category_quota(category,quota):
		return {"ok":false,"error":"Сумма максимумов не должна превышать %d." % building.resources.shared_capacity}
	return {"ok":true,"error":""}

func set_production_recipe(building_id: StringName, recipe_id: Variant, mode: Variant, amount: Variant = 0) -> Dictionary:
	var building := get_building(building_id)
	if building==null or not building.is_built() or building.production_removed:
		return {"ok":false,"error":"Производство доступно только в действующем здании."}
	if typeof(recipe_id) not in [TYPE_STRING,TYPE_STRING_NAME] or building.definition.get_production_recipe(StringName(recipe_id))==null:
		return {"ok":false,"error":"Рецепт не найден в этом здании."}
	if typeof(mode)!=TYPE_INT or mode not in BuildingInstance.ProductionMode.values():
		return {"ok":false,"error":"Неизвестный режим производства."}
	if typeof(amount)!=TYPE_INT or amount<0:
		return {"ok":false,"error":"Введите целое неотрицательное число."}
	var applied: bool
	match mode:
		BuildingInstance.ProductionMode.MAINTAIN: applied = building.set_maintain_target(recipe_id,amount)
		BuildingInstance.ProductionMode.ORDER: applied = building.set_production_order(recipe_id,amount)
		_: applied = building.set_recipe_mode(recipe_id,mode,amount)
	if not applied:
		return {"ok":false,"error":"Настройка недоступна: количественный режим требует одного вида результата с положительным целым количеством; для остальных режимов количество должно быть нулевым."}
	return {"ok":true,"error":""}

func register_assignments(resident_id: String, controller: Node) -> void:
	_assignments[resident_id] = controller

func add_assignment(resident_id: String, assignment: Assignment) -> bool:
	var controller: Node = _assignments.get(resident_id)
	return is_instance_valid(controller) and controller.add(assignment)

func cancel_assignment(resident_id: String, assignment_id: StringName) -> bool:
	var controller: Node = _assignments.get(resident_id)
	return is_instance_valid(controller) and controller.cancel(assignment_id)

func describe_assignment(resident_id: String, assignment_id: StringName) -> String:
	var controller: Node = _assignments.get(resident_id)
	return controller.describe_assignment(assignment_id) if is_instance_valid(controller) else ""

func setup(population: Array, buildings: Array) -> void:
	_buildings = buildings
	var population_changed := false
	var removed_opinions: Array = []
	for resident in population:
		population_changed = population_changed or _residents.get(resident.id) != resident
		removed_opinions.append_array(_track_relationship_identity(resident))
		_residents[resident.id] = resident
		var callback := _on_resident_household_changed.bind(resident.id)
		if not resident.household_changed.is_connected(callback): resident.household_changed.connect(callback)
	for building in buildings: register_building(building)
	normalize_porter_assignments()
	if population_changed: residents_changed.emit()
	_publish_removed_opinions(removed_opinions)

func register_building(building: RefCounted) -> void:
	if building not in _buildings: _buildings.append(building)
	building_registered.emit(building.id)
	if not building.is_built(): return
	var primary := _default_profession(building)
	if primary != Profession.Type.NONE:
		_workplace_professions[building.id] = primary # Registered primary role, never personnel membership.

func _default_profession(building: RefCounted) -> int:
	if building == null: return Profession.Type.NONE
	if building.definition.worker_profession != Profession.Type.NONE: return building.definition.worker_profession
	return Profession.Type.PORTER if building.definition.porter_capacity > 0 else Profession.Type.NONE

func unregister_building(building_id: StringName) -> void:
	if _unregistering_buildings.has(building_id): return
	var building := get_building(building_id)
	if building == null and not _workplace_professions.has(building_id): return
	_unregistering_buildings[building_id]=true
	if building != null:
		for tenant in get_home_occupants(building_id): clear_household(tenant.id)
		building.dispose_production()
		_buildings.erase(building)
	_workplace_professions.erase(building_id)
	# Assignment invalidation is management, not a second haul cancellation path.
	for resident in _residents.values():
		if resident.work_location_id == building_id: clear_work_assignment(resident.id)
	_unregistering_buildings.erase(building_id)
	building_unregistered.emit(building_id)

func register_commands(resident_id: String, controller: Node) -> void:
	_commands[resident_id] = controller

# Identity lookup includes visitors for contacts and opinion. The roster remains permanent.
func get_resident(resident_id: String):
	var resident: RefCounted = _residents.get(resident_id)
	return resident if resident != null else _visitors.get(resident_id)

func register_visitor(person: RefCounted) -> bool:
	if get_resident(person.id) != null or _unregistering_residents.has(person.id): return false
	person.is_visitor = true
	var removed := _track_relationship_identity(person)
	_visitors[person.id] = person
	_publish_removed_opinions(removed)
	return true

func promote_visitor(person: RefCounted) -> bool:
	if _visitors.get(person.id) != person: return false
	_visitors.erase(person.id)
	person.is_visitor = false
	register_resident(person)
	return get_resident(person.id) == person

func unregister_visitor(person: RefCounted) -> void:
	if _visitors.get(person.id) != person: return
	_unregistering_residents[person.id] = true
	_visitors.erase(person.id)
	var removed := _forget_relationship_identity(person.id)
	resident_unregistered.emit(person.id)
	_unregistering_residents.erase(person.id)
	_publish_removed_opinions(removed)
func is_resident_active(resident: RefCounted) -> bool:
	return resident != null and not _unregistering_residents.has(resident.id) and get_resident(resident.id) == resident
func get_residents() -> Array: return _residents.values()

func move_to(resident_id: String, destination: Vector2) -> bool:
	var controller: Node = _commands.get(resident_id)
	return is_instance_valid(controller) and controller.move_to(destination)

func assign_workplace(resident_id: String, location_id: StringName, profession: int = -1) -> bool:
	var role := _default_profession(get_building(location_id)) if profession == -1 else profession
	var error := workplace_assignment_error(resident_id,location_id,role)
	if error == ALREADY_ASSIGNED: return true # Preserve idempotent domain calls; the UI disables the action.
	if not error.is_empty(): return false
	return _assign(resident_id,role,location_id)

func register_intents(resident_id: String, controller: Node) -> void:
	_intents[resident_id] = controller

func current_intent(resident_id: String):
	var controller: Node = _intents.get(resident_id)
	return controller.current_intent if is_instance_valid(controller) else null

func assign_profession(resident_id: String, profession: Profession.Type) -> bool:
	var resident: RefCounted = _residents.get(resident_id)
	if not profession_eligibility_error(resident_id,profession).is_empty(): return false
	if profession in [Profession.Type.LUMBERJACK,Profession.Type.MINER,Profession.Type.CLAY_DIGGER,Profession.Type.FARMER] and resident.profession == profession and not resident.work_area_id.is_empty(): return true
	# Preserve only the explicit current workplace if its new role remains valid.
	var current: StringName = resident.work_location_id
	if not current.is_empty():
		var error := workplace_assignment_error(resident_id,current,profession)
		if error.is_empty() or error == ALREADY_ASSIGNED:
			return _assign(resident_id,profession,current)
	return _assign(resident_id,profession,&"")

func _assign(resident_id: String, profession: Profession.Type, location_id: StringName) -> bool:
	var resident: RefCounted = _residents.get(resident_id)
	if resident == null: return false
	if resident.profession == profession and resident.work_location_id == location_id and resident.work_area_id.is_empty(): return true
	resident.profession = profession
	resident.work_location_id = location_id
	resident.work_area_id = &""
	# No intent replacement or decision request: finish the committed operation first.
	if logger != null: logger.info(EventLog.AI, "%s: назначение профессии — %s" % [resident.resident_name, Profession.display_name(profession)])
	profession_changed.emit(resident_id)
	work_assignment_changed.emit(resident_id)
	return true


func get_building(building_id: StringName) -> RefCounted:
	for building in _buildings:
		if building.id == building_id: return building
	return null
func get_buildings() -> Array: return _buildings.duplicate() # Same instances, caller-owned array.

func _is_housing_definition(building: RefCounted) -> bool:
	return building is BuildingInstance and building.type == BuildingType.Type.HOME and building.definition.housing_capacity > 0
func is_housing_target(building: RefCounted) -> bool:
	return _is_housing_definition(building) and building.is_housing_usable()
func has_housing_role(building_id: StringName) -> bool:
	return _is_housing_definition(get_building(building_id))
func get_workplace_roles(building_id: StringName) -> Array[int]:
	var building := get_building(building_id)
	var roles: Array[int] = []
	if building == null: return roles
	if building.definition.worker_profession != Profession.Type.NONE: roles.append(building.definition.worker_profession)
	if building.definition.porter_capacity > 0: roles.append(Profession.Type.PORTER)
	return roles # Applicability is known even while construction blocks admission.
func profession_eligibility_error(resident_id: String, profession: int) -> String:
	if _unregistering_residents.has(resident_id): return "Житель удаляется"
	if _visitors.has(resident_id): return "Сначала пригласите посетителя в поселение"
	if not _residents.has(resident_id): return "Житель не найден"
	if profession not in Profession.Type.values(): return "Профессия недоступна"
	return "" # No age/skill/building/vacancy requirement exists for eligibility.
func home_assignment_error(resident_id: String, building_id: StringName) -> String:
	var resident = _residents.get(resident_id)
	var building := get_building(building_id)
	if resident == null: return "Житель не найден"
	if _unregistering_residents.has(resident_id): return "Житель удаляется"
	if building == null or _unregistering_buildings.has(building_id): return "Здание недоступно"
	if building.is_upgrading(): return "В доме идёт улучшение; новые назначения недоступны"
	if not building.is_built(): return "Здание ещё строится"
	if not is_housing_target(building): return "Здание не предназначено для заселения"
	if get_household_home(resident.household_id)==building: return "Житель уже живёт здесь"
	if building.households.size()!=1: return "Выберите конкретное хозяйство"
	if get_home_occupants(building_id).size() >= building.housing_capacity(): return "В доме нет свободных мест"
	return ""

func get_household_home(household_id: StringName) -> RefCounted:
	if household_id.is_empty(): return null
	for building in _buildings:
		if building.get_household(household_id)!=null: return building
	return null
func get_household(household_id: StringName) -> RefCounted:
	var home := get_household_home(household_id)
	return home.get_household(household_id) if home!=null else null
func get_household_occupants(household_id: StringName) -> Array:
	if get_household(household_id)==null: return []
	return _residents.values().filter(func(resident): return resident.household_id==household_id)
func household_assignment_error(resident_id: String, household_id: StringName) -> String:
	var resident = _residents.get(resident_id)
	var household := get_household(household_id)
	var home := get_household_home(household_id)
	if resident==null: return "Житель не найден"
	if _unregistering_residents.has(resident_id): return "Житель удаляется"
	if household==null or home==null: return "Хозяйство недоступно"
	if _unregistering_buildings.has(home.id): return "Дом удаляется"
	if not is_housing_target(home) or home.removal_started: return "Дом недоступен для заселения"
	if resident.household_id==household_id: return ""
	if home.is_upgrading(): return "В доме идёт улучшение; новые назначения недоступны"
	if get_household_occupants(household_id).size()>=household.capacity: return "В хозяйстве нет свободных мест"
	return ""
func assign_household(resident_id: String, household_id: StringName) -> bool:
	if not household_assignment_error(resident_id,household_id).is_empty(): return false
	var resident = get_resident(resident_id)
	if resident.household_id==household_id: return true # Idempotent; no extra place or notification.
	var old_home := get_household_home(resident.household_id)
	var home := get_household_home(household_id)
	var previous: StringName=old_home.id if old_home!=null else &""
	resident.household_id=household_id
	if logger!=null:
		var message := "%s: назначен дом — %s" % [resident.resident_name,home.id] if previous.is_empty() else "%s: сменил дом %s → %s" % [resident.resident_name,previous,home.id]
		logger.info(EventLog.PLAYER,message)
	return true
func clear_household(resident_id: String) -> bool:
	var resident = get_resident(resident_id)
	if resident==null or resident.household_id.is_empty(): return false
	resident.household_id=&""
	if logger!=null: logger.info(EventLog.PLAYER,"%s: больше не имеет назначенного дома" % resident.resident_name)
	return true
func get_home(resident_id: String) -> RefCounted:
	var resident = get_resident(resident_id)
	var home := get_household_home(resident.household_id) if resident!=null else null
	return home if is_housing_target(home) else null
func get_home_occupants(building_id: StringName) -> Array:
	var home := get_building(building_id)
	if home==null: return []
	var ids: Array=home.households.map(func(household):return household.id)
	return _residents.values().filter(func(resident):return resident.household_id in ids)
func assign_home(resident_id: String, building_id: StringName) -> bool:
	if not home_assignment_error(resident_id,building_id).is_empty(): return false
	return assign_household(resident_id,get_building(building_id).households[0].id)
func clear_home(resident_id: String) -> bool: return clear_household(resident_id)
func _on_resident_household_changed(previous: StringName, current: StringName, resident_id: String) -> void:
	var resident = get_resident(resident_id)
	if resident==null or resident.household_id!=current: return
	var old_home := get_household_home(previous)
	var new_home := get_household_home(current)
	var old_id: StringName=old_home.id if old_home!=null else &""
	var new_id: StringName=new_home.id if new_home!=null else &""
	household_changed.emit(resident_id,previous,current)
	# A listener may already have moved/unregistered this resident again.
	if get_resident(resident_id)==resident and resident.household_id==current:
		home_changed.emit(resident_id,old_id,new_id)

func get_production_workers(location_id: StringName) -> Array:
	var building := get_building(location_id)
	if building == null or building.definition.worker_profession == Profession.Type.NONE: return []
	return _residents.values().filter(func(resident): return resident.work_location_id == location_id and resident.profession == building.definition.worker_profession)

func get_porters(location_id: StringName) -> Array:
	return _residents.values().filter(func(resident): return not location_id.is_empty() and resident.work_location_id == location_id and resident.profession == Profession.Type.PORTER)

func get_workplace_workers(location_id: StringName) -> Array:
	# Compatibility: primary production role at huts; Porter at non-production buildings.
	var building := get_building(location_id)
	return get_production_workers(location_id) if building != null and building.definition.worker_profession != Profession.Type.NONE else get_porters(location_id)

func get_staff_capacity(location_id: StringName, profession: int) -> int:
	var building := get_building(location_id)
	if building == null: return 0
	if profession == Profession.Type.PORTER: return building.definition.porter_capacity
	return building.definition.worker_capacity if profession != Profession.Type.NONE and building.definition.worker_profession == profession else 0

func get_free_staff_places(location_id: StringName, profession: int) -> int:
	var capacity := get_staff_capacity(location_id,profession)
	var workers := get_porters(location_id) if profession == Profession.Type.PORTER else get_production_workers(location_id)
	if profession != Profession.Type.PORTER and capacity == 0:
		var building := get_building(location_id)
		if building != null and profession != Profession.Type.NONE and building.definition.worker_profession == profession: return -1 # Existing unlimited production capacity.
	return maxi(0,capacity-workers.size())

func workplace_assignment_error(resident_id: String, location_id: StringName, profession: int = -1) -> String:
	var building := get_building(location_id)
	if building == null or _unregistering_buildings.has(location_id): return "Здание недоступно"
	if not building.is_built(): return "Здание ещё строится"
	var role := _default_profession(building) if profession == -1 else profession
	var eligibility := profession_eligibility_error(resident_id,role)
	if not eligibility.is_empty(): return eligibility
	var resident = _residents[resident_id]
	if role == Profession.Type.PORTER:
		if building.definition.porter_capacity <= 0: return "Здание не поддерживает назначение носильщиков"
	elif role == Profession.Type.NONE or role != building.definition.worker_profession:
		return "Здание не поддерживает эту профессию"
	if resident.work_location_id == location_id and resident.profession == role: return ALREADY_ASSIGNED
	var capacity := get_staff_capacity(location_id,role)
	var workers := get_porters(location_id) if role == Profession.Type.PORTER else get_production_workers(location_id)
	if (role == Profession.Type.PORTER or capacity > 0) and workers.size() >= capacity:
		return ("Места носильщиков заняты: %d/%d" if role == Profession.Type.PORTER else "Рабочие места заняты: %d/%d") % [workers.size(),capacity]
	return ""

func can_assign_workplace(resident_id: String, location_id: StringName, profession: int = -1) -> bool:
	return workplace_assignment_error(resident_id,location_id,profession).is_empty()

func normalize_porter_assignments() -> Array[String]:
	# Admission of pre-existing data only. New assignment attempts never evict anyone.
	var unassigned: Array[String] = []
	var changed_ids: Array[String] = []
	var used: Dictionary = {}
	var ids: Array = _residents.keys()
	ids.sort()
	for id in ids:
		var resident = _residents[id]
		if resident.profession != Profession.Type.PORTER: continue
		var building := get_building(resident.work_location_id)
		var count: int = used.get(resident.work_location_id,0)
		var invalid: bool = not resident.work_location_id.is_empty() and (building == null or not building.is_built() or count >= building.definition.porter_capacity)
		if invalid:
			resident.work_location_id = &""
			unassigned.append(id)
		elif building != null: used[building.id] = count+1
		if invalid or not resident.work_area_id.is_empty():
			resident.work_area_id = &""
			changed_ids.append(id)
	# Publish only after every normalized relationship is consistent, including callbacks.
	for id in changed_ids:
		var resident = _residents.get(id)
		if resident == null: continue
		var label: String = resident.resident_name
		work_assignment_changed.emit(id)
		if id in unassigned and logger != null: logger.info(EventLog.PLAYER,"%s: носильщик без рабочего места — нормализация назначения" % label)
	return unassigned

func register_resident(resident: RefCounted) -> void:
	if get_resident(resident.id) != null or _unregistering_residents.has(resident.id): return
	var removed_opinions := _track_relationship_identity(resident)
	_residents[resident.id] = resident
	resident.bind_family(family)
	normalize_porter_assignments()
	resident.household_changed.connect(_on_resident_household_changed.bind(resident.id))
	residents_changed.emit()
	_publish_removed_opinions(removed_opinions)

func unregister_resident(resident_id: String, permanent: bool = false) -> void:
	if _unregistering_residents.has(resident_id): return
	if _visitors.has(resident_id):
		unregister_visitor(_visitors[resident_id])
		return
	var resident: RefCounted = _residents.get(resident_id)
	if resident == null:
		if permanent: _publish_removed_opinions(_forget_relationship_identity(resident_id))
		return
	_unregistering_residents[resident_id]=true
	clear_household(resident_id)
	clear_work_assignment(resident_id)
	resident.household_changed.disconnect(_on_resident_household_changed.bind(resident_id))
	_residents.erase(resident_id)
	for registry in [_intents,_commands,_assignments]: registry.erase(resident_id)
	var removed_opinions := _forget_relationship_identity(resident_id) if permanent else []
	resident_unregistered.emit(resident_id)
	_unregistering_residents.erase(resident_id)
	residents_changed.emit()
	_publish_removed_opinions(removed_opinions)

func _track_relationship_identity(resident: RefCounted) -> Array:
	var removed: Array = []
	if social_links.knows_id(resident.id) and social_links.resident_for(resident.id) != resident:
		removed = _forget_relationship_identity(resident.id)
	social_links.register_resident(resident)
	return removed

func _forget_relationship_identity(resident_id: String) -> Array:
	var removed: Array = []
	if not social_links.knows_id(resident_id): return removed
	family._forget_resident(resident_id)
	var old: RefCounted = social_links.resident_for(resident_id)
	for person in social_links.known_residents():
		if person != old and person._erase_opinion(StringName(resident_id)):
			removed.append([person, StringName(resident_id)])
	if old != null:
		for other_id in old.relationships: old._erase_opinion(other_id)
	social_links.forget_resident(resident_id)
	return removed

func _publish_removed_opinions(removed: Array) -> void:
	for entry in removed: entry[0].relationship_changed.emit(entry[1])

func can_assign_work_area(resident_id: String) -> bool:
	var resident: RefCounted = get_resident(resident_id)
	return resident != null and resident.profession in [Profession.Type.LUMBERJACK,Profession.Type.MINER,Profession.Type.CLAY_DIGGER,Profession.Type.FARMER] and work_areas != null
func assign_work_area(resident_id: String, area_id: StringName) -> bool:
	var resident: RefCounted = get_resident(resident_id)
	if not can_assign_work_area(resident_id) or work_areas.get_area(area_id) == null: return false
	resident.work_location_id = &""
	resident.work_area_id = area_id
	work_assignment_changed.emit(resident_id)
	return true
func clear_work_assignment(resident_id: String) -> bool:
	var resident: RefCounted = get_resident(resident_id)
	if resident == null: return false
	resident.work_location_id = &""
	resident.work_area_id = &""
	work_assignment_changed.emit(resident_id)
	return true

func get_work_area_residents(area_id: StringName) -> Array:
	return get_residents().filter(func(resident): return not area_id.is_empty() and resident.work_area_id == area_id)
func get_work_area_buildings(area_id: StringName) -> Array:
	return _buildings.filter(func(building): return not area_id.is_empty() and BuildingArea.supports(building) and building.work_area_override_id == area_id)
func get_building_work_area(building_id: StringName) -> RefCounted:
	return BuildingArea.resolve(get_building(building_id),work_areas)
func assign_building_work_area(building_id: StringName, area_id: StringName) -> bool:
	if area_id.is_empty() or work_areas == null or work_areas.get_area(area_id) == null: return false
	return _set_building_work_area(building_id,area_id)
func reset_building_work_area(building_id: StringName) -> bool:
	return _set_building_work_area(building_id,&"")
func _set_building_work_area(building_id: StringName, area_id: StringName) -> bool:
	var building := get_building(building_id)
	if not BuildingArea.supports(building) or _unregistering_buildings.has(building_id): return false
	if building.removal_started and not area_id.is_empty(): return false
	if building.work_area_override_id == area_id: return true
	building.work_area_override_id = area_id
	building_work_area_changed.emit(building_id)
	return true
func rename_work_area(area_id: StringName, label: String) -> bool:
	var area = work_areas.get_area(area_id) if work_areas != null else null
	return area != null and area.rename(label)
func edit_work_area(area_id: StringName, region: RefCounted) -> bool:
	return work_areas != null and work_areas.update_area(area_id,region)
func remove_work_area(area_id: StringName) -> bool:
	if work_areas == null or not work_areas.remove(area_id): return false
	# Remove first: callbacks cannot reassign anyone to the deleted ID.
	# This is assignment cleanup, not cancellation of committed CHOP/MINE/PLANT.
	for resident in get_work_area_residents(area_id): clear_work_assignment(resident.id)
	for building in get_work_area_buildings(area_id):
		if building.work_area_override_id == area_id: reset_building_work_area(building.id)
	return true

var upgrade_command: Callable
var upgrade_cancel_command: Callable
func start_building_upgrade(building_id: StringName) -> Dictionary:
	var building:=get_building(building_id)
	if building==null or not building.is_built() or building.next_upgrade()==null or not upgrade_command.is_valid():return {"ok":false,"error":"Улучшение недоступно для этого здания."}
	var ok: bool=upgrade_command.call(building_id)
	return {"ok":ok,"error":"" if ok else "Состояние здания изменилось. Улучшение не начато."}
func cancel_building_upgrade(building_id: StringName) -> bool:
	return upgrade_cancel_command.is_valid() and upgrade_cancel_command.call(building_id)
var construction_command: Callable
func change_construction_direction(building_id: StringName, demolish: bool) -> bool:
	return get_building(building_id) != null and construction_command.is_valid() and construction_command.call(building_id,demolish)

func set_production_stock_target(building_id: StringName, resource: Variant, quantity: Variant) -> Dictionary:
	var target:=get_building(building_id)
	if target==null or not target.is_built() or typeof(resource)!=TYPE_INT or not target.stock_targets().has(resource):return {"ok":false,"error":"Настройка запаса недоступна для этого здания."}
	if typeof(quantity)!=TYPE_INT or quantity<0 or quantity>target.resources.get_capacity(resource):return {"ok":false,"error":"Введите целое число от 0 до %d."%target.resources.get_capacity(resource)}
	return {"ok":target.set_stock_target(resource,quantity),"error":""}
