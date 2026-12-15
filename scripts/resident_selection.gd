extends Node
## One object or a temporary selection of resident IDs.
## Only simulation data is stored; visual nodes are never selected entities.
const ResidentData = preload("res://scripts/resident_data.gd")
const BuildingInstance = preload("res://scripts/building_instance.gd")
const WorkArea = preload("res://scripts/work_area.gd")
signal selection_changed
var change_guard: Callable
var group_change_guard: Callable
var find_resident: Callable
var _resident_ids := {}
var resident_ids: Array:
	get: return _resident_ids.keys()
var has_group: bool:
	get: return _resident_ids.size() > 1

func contains_resident(id: String) -> bool: return _resident_ids.has(id)

func toggle_resident(data: ResidentData) -> void:
	if data == null or data.is_visitor: return
	var ids := resident_ids
	if not ids.has(data.id):
		if ids.is_empty():
			select(data)
			return
		ids.append(data.id)
	else: ids.erase(data.id)
	set_residents(ids)

func set_residents(ids: Array, additive := false) -> void:
	if not find_resident.is_valid(): return
	if additive and ids.is_empty(): return
	var members := {}
	var candidates := resident_ids + ids if additive else ids
	for key in candidates:
		var id := String(key)
		var person: ResidentData = find_resident.call(id)
		if person != null and not person.is_visitor: members[id] = true
	if members.size() < 2:
		_select_entity(find_resident.call(members.keys()[0]) if members.size() == 1 else null)
		return
	if members == _resident_ids: return
	if group_change_guard.is_valid() and not group_change_guard.call(members.keys()): return
	_apply_selection(null,members)

func remove_resident(id: String) -> void:
	if not _resident_ids.has(id): return
	var members := _resident_ids.duplicate()
	members.erase(id)
	var remaining: ResidentData = find_resident.call(members.keys()[0]) if members.size() == 1 and find_resident.is_valid() else null
	_apply_selection(remaining,members if members.size() > 1 or remaining != null else {})

var _selected_entity: RefCounted
var selected_entity: RefCounted:
	get: return _selected_entity
var selected_resident: ResidentData:
	get: return _selected_entity as ResidentData
var selected_building: BuildingInstance:
	get: return _selected_entity as BuildingInstance
var selected_work_area: WorkArea:
	get: return _selected_entity as WorkArea
func select(data: ResidentData) -> void: _select_entity(data)
func select_building(data: BuildingInstance) -> void: _select_entity(data)
func select_work_area(data: WorkArea) -> void: _select_entity(data)
func clear() -> void: _select_entity(null)
func _select_entity(data: RefCounted) -> void:
	if _selected_entity == data and not has_group: return
	if change_guard.is_valid() and not change_guard.call(data): return
	_apply_selection(data,{data.id:true} if data is ResidentData else {})

func _apply_selection(data: RefCounted, members: Dictionary) -> void:
	if _selected_entity == data and members == _resident_ids: return
	_selected_entity = data
	_resident_ids = members
	selection_changed.emit()
