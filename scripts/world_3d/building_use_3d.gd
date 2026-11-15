extends RefCounted
## Local physical occupancy service, never a job/worker scheduler.
const Slot = preload("res://scripts/world_3d/building_slot_3d.gd")
const Layouts = preload("res://scripts/world_3d/building_layouts_3d.gd")
const Entrance = preload("res://scripts/world_3d/building_entrance_3d.gd")
signal slots_changed(building_id: StringName, purpose: int)
signal removed(building_id: StringName)
var navigation: RefCounted
var _views: Dictionary = {}
func register(building: RefCounted, presentation: Node3D) -> void:
	assert(Layouts.validate(presentation.layout,building.definition),"Authored building slots must match gameplay capacity")
	_views[building.id]=presentation
func unregister(id: StringName) -> void:
	_views.erase(id)
	removed.emit(id)
func view(id: StringName) -> Node3D:
	var found = _views.get(id)
	if not is_instance_valid(found):
		_views.erase(id)
		return null
	return found
func entrance(id: StringName) -> Variant:
	var target := view(id)
	if target==null or not target.is_inside_tree(): return null
	var entries: Array = target.get_markers(Entrance)
	if entries.is_empty(): return null
	var marker: Marker3D = entries[0]
	if navigation.is_world_walkable(marker.global_position): return marker.global_position
	return null
func choices(id: StringName, purpose: int, origin: Vector3, sleep_household_id: StringName = &"") -> Array:
	var target := view(id)
	if target==null: return []
	if purpose==Slot.Purpose.CONSTRUCTION:
		if not target.building_data.is_structural_work(): return []
	elif purpose==Slot.Purpose.SLEEP and target.building_data.is_housing_usable():pass
	elif not target.building_data.is_built(): return []
	var household_index := 0
	if purpose==Slot.Purpose.SLEEP and target.building_data.type==preload("res://scripts/building_type.gd").Type.HOME:
		var units: Array=target.building_data.households
		# Compatibility for old HOME I callers only. Multi-unit sleep requires the intent snapshot.
		if sleep_household_id.is_empty() and units.size()==1:sleep_household_id=units[0].id
		var unit: RefCounted=target.building_data.get_household(sleep_household_id)
		if unit==null:return []
		household_index=unit.local_index
	var result: Array = []
	for marker in target.get_markers(Slot):
		if marker.minimum_level>target.building_data.level or marker.purpose!=purpose or not marker.occupant.is_empty() or not marker.reserved_by.is_empty(): continue
		if household_index>0 and marker.household_index!=household_index:continue
		if purpose==Slot.Purpose.CONSTRUCTION and not navigation.is_world_walkable(marker.global_position): continue
		result.append(marker)
	result.sort_custom(func(a,b):
		var da: float = origin.distance_squared_to(a.global_position)
		var db: float = origin.distance_squared_to(b.global_position)
		return String(a.local_id)<String(b.local_id) if is_equal_approx(da,db) else da<db)
	return result
func acquire(id: StringName, purpose: int, resident_id: String, origin: Vector3, preferred: Marker3D = null, sleep_household_id: StringName = &"", visitor_token: int = 0) -> Marker3D:
	if purpose in [Slot.Purpose.ANIMAL_SLEEP,Slot.Purpose.ANIMAL_SERVICE] or resident_id.begins_with("animal:"): return null
	if visitor_token!=0:
		if purpose!=Slot.Purpose.VISITOR:return null
		return _occupy_reserved_visitor(id,resident_id,visitor_token)
	return _acquire(id,purpose,resident_id,origin,preferred,sleep_household_id)
# Reservations share the exact VISITOR markers used by conversations. They do
# not count as residents inside and cannot be acquired by another action.
func reserve_visitor(id: StringName, resident: String, token: int) -> bool:
	if token==0 or resident.is_empty():return false
	for other in _views.values():
		if is_instance_valid(other) and other.get_markers(Slot).any(func(m):return m.reserved_by==resident):return false
	var free:=choices(id,Slot.Purpose.VISITOR,Vector3.ZERO)
	if free.is_empty():return false
	var marker: Marker3D=free[0]
	marker.reserved_by=resident;marker.reservation_token=token
	slots_changed.emit(id,Slot.Purpose.VISITOR)
	return has_visitor_reservation(id,resident,token)
func has_visitor_reservation(id: StringName, resident: String, token: int) -> bool:
	var target:=view(id)
	return target!=null and target.building_data.is_built() and target.get_markers(Slot).any(func(m):return m.purpose==Slot.Purpose.VISITOR and m.reserved_by==resident and m.reservation_token==token)
func release_visitor_reservation(id: StringName, resident: String, token: int) -> void:
	var target:=view(id)
	if target==null:return
	for marker in target.get_markers(Slot):
		if marker.reserved_by==resident and marker.reservation_token==token:
			marker.reserved_by="";marker.reservation_token=0
			slots_changed.emit(id,Slot.Purpose.VISITOR)
			return
func _occupy_reserved_visitor(id: StringName, resident: String, token: int) -> Marker3D:
	if not has_visitor_reservation(id,resident,token):return null
	for other in _views.values():
		if is_instance_valid(other) and other.get_markers(Slot).any(func(m):return m.occupant==resident):return null
	var target:=view(id)
	for marker in target.get_markers(Slot):
		if marker.reserved_by!=resident or marker.reservation_token!=token:continue
		marker.reserved_by="";marker.reservation_token=0;marker.occupant=resident
		target.set_inside_count(inside_count(id))
		slots_changed.emit(id,Slot.Purpose.VISITOR)
		return marker if is_instance_valid(marker) else null
	return null
func acquire_animal(id: StringName, animal_id: StringName, origin: Vector3, purpose: int = Slot.Purpose.ANIMAL_SLEEP) -> Marker3D:
	if purpose not in [Slot.Purpose.ANIMAL_SLEEP,Slot.Purpose.ANIMAL_SERVICE]: return null
	var target := view(id)
	if target==null or target.building_data.animal_housing==null or not target.building_data.animal_housing.has_member(animal_id): return null
	return _acquire(id,purpose,"animal:"+String(animal_id),origin)
func _acquire(id: StringName, purpose: int, resident_id: String, origin: Vector3, preferred: Marker3D = null, sleep_household_id: StringName = &"") -> Marker3D:
	var target := view(id)
	if target==null or resident_id.is_empty(): return null
	for other in _views.values():
		if is_instance_valid(other) and other.get_markers(Slot).any(func(m): return m.occupant==resident_id): return null
	if purpose==Slot.Purpose.CONSTRUCTION and resident_id not in target.building_data.active_builder_ids: return null
	var free := choices(id,purpose,origin,sleep_household_id)
	if free.is_empty(): return null
	if preferred!=null and preferred not in free:return null
	var marker: Marker3D = preferred if preferred!=null else free[0]
	marker.occupant=resident_id
	target.set_inside_count(inside_count(id))
	slots_changed.emit(id,purpose)
	return marker if is_instance_valid(marker) else null
func release(id: StringName, marker: Marker3D, resident_id: String) -> void:
	if not is_instance_valid(marker) or marker.purpose in [Slot.Purpose.ANIMAL_SLEEP,Slot.Purpose.ANIMAL_SERVICE]: return
	_release(id,marker,resident_id)
func release_animal(id: StringName, marker: Marker3D, animal_id: StringName) -> void:
	if not is_instance_valid(marker) or marker.purpose not in [Slot.Purpose.ANIMAL_SLEEP,Slot.Purpose.ANIMAL_SERVICE]: return
	var target := view(id)
	if target!=null and marker not in target.get_markers(Slot): return
	_release(id,marker,"animal:"+String(animal_id))
func _release(id: StringName, marker: Marker3D, resident_id: String) -> void:
	if not is_instance_valid(marker) or marker.occupant!=resident_id: return
	marker.occupant=""
	var target := view(id)
	if target!=null: target.set_inside_count(inside_count(id))
	slots_changed.emit(id,marker.purpose)
func inside_count(id: StringName) -> int:
	var target := view(id)
	if target==null: return 0
	return target.get_markers(Slot).filter(func(m): return m.purpose!=Slot.Purpose.CONSTRUCTION and not m.occupant.is_empty()).size()
func upgrade_blocking_count(id: StringName) -> int:
	var target := view(id)
	if target==null:return 0
	return target.get_markers(Slot).filter(func(m):return not m.occupant.is_empty() and m.purpose!=Slot.Purpose.CONSTRUCTION and not (target.building_data.is_housing_usable() and m.purpose==Slot.Purpose.SLEEP and m.household_index==1)).size()
func occupied_by(id: StringName, resident_id: String, purpose: int) -> bool:
	var target := view(id)
	return target!=null and target.get_markers(Slot).any(func(m): return m.purpose==purpose and m.occupant==resident_id)

var executors: Dictionary = {} # Weak world references, not copied positions.
func resident_position(id: String, fallback: Vector3) -> Vector3:
	var body: Node3D = executors[id].get_ref() if executors.has(id) else null
	return body.global_position if is_instance_valid(body) else fallback

func courier_position(id: StringName) -> Variant:
	var target := view(id)
	if target==null: return null
	for marker in target.get_markers(Slot):
		if marker.purpose==Slot.Purpose.COURIER and target.building_data.is_built(): return entrance(id)
	return null
