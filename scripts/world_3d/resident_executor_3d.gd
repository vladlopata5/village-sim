extends Node3D
## Sole physical position owner in 3D. The child view has no independent movement.
const Coordinates = preload("res://scripts/world_3d/world_coordinates.gd")
const Intent = preload("res://scripts/resident_intent.gd")
const Modifiers = preload("res://scripts/resident_modifiers.gd")
signal intent_completed(intent: Intent)
signal intent_failed(intent: Intent)
var resident_data: RefCounted
var view = preload("res://scripts/world_3d/resident_view_3d.gd").new()
var movement = preload("res://scripts/world_3d/grid_movement_3d.gd").new()
var navigation: RefCounted
var _active: Intent
var _time_speed := 1
var movement_owner: Node
var _replacing_movement := false
var _resume_after_frame := -1
var _visual_position := Vector3.ZERO
func setup(data: RefCounted) -> void:
	resident_data = data
	view.setup(data)
	view.name = "ResidentView3D"
	add_child(view)
	movement.body = self
	movement.navigation = navigation
	movement.name = "NavigationMovement"
	add_child(movement)
	movement.set_physics_process(false)
	movement.arrived.connect(_arrived)
	movement.failed.connect(_failed)
func get_world_position() -> Vector3: return global_position
func get_sim_position() -> Vector2: return Coordinates.to_sim(get_world_position())
# Interrupted cargo cannot be left inside a hard-blocked interior.
func get_drop_sim_position() -> Vector2: return Coordinates.to_sim(get_exit_world_position())

func get_exit_world_position() -> Vector3:
	if not is_instance_valid(_marker):
		return _entry_position if not _building.is_empty() else get_world_position()
	return _entry_position if _marker.purpose != Slot.Purpose.CONSTRUCTION else get_world_position()
func set_selected(value: bool) -> void: view.set_selected(value)
func set_time_speed(multiplier: int) -> void: _time_speed = multiplier
func move_to(target: Vector2, prepared: Dictionary = {}, initial_route_budget: RefCounted = null) -> void:
	_interrupt_escort()
	_exit_building()
	_active = null
	movement.set_target(Coordinates.to_world(target),prepared,initial_route_budget)
func apply_intent(intent: Intent) -> void:
	_interrupt_escort()
	if intent.courier_outside and is_instance_valid(_marker) and _marker.purpose == Slot.Purpose.COURIER and _building == intent.building_id:
		movement.stop()
		global_position = _entry_position
		_active = intent
		_finish_arrival()
		return
	if intent.type == Intent.Type.NONE:
		_active = null
		movement.stop()
		if not _reporting_arrival or intent.reason_id==&"night_outdoor": _exit_building()
		return
	move_to(intent.target_position,intent.prepared_path,intent.initial_route_budget)
	intent.initial_route_budget = null
	intent.prepared_path = {}
	_active = intent
func _physics_process(delta: float) -> void:
	if movement_owner != null:
		# Escort may hold a leader without calling advance_owned. Observe actual motion.
		_update_visual(_visual_position)
		_visual_position=global_position
		return
	if _resume_after_frame >= 0:
		if Engine.get_physics_frames()==_resume_after_frame: return
		_resume_after_frame=-1
	movement.speed = get_base_movement_speed() * _time_speed
	var previous := global_position
	movement.advance(delta)
	_update_visual(previous)
	_visual_position=global_position
func _update_visual(previous: Vector3) -> void:
	if is_instance_valid(view):
		var displacement := global_position-previous
		view.face_movement(displacement)
		view.model.set_walking(movement.is_moving() and not movement.paused and Vector2(displacement.x,displacement.z).length_squared()>0.0000001)
func get_base_movement_speed() -> float:
	return Coordinates.length_to_world(Modifiers.movement_speed(resident_data,120.0))
func claim_movement(requester: Node) -> bool:
	if movement_owner != null or _waiting or not _building.is_empty() or (_active != null and not _active.building_id.is_empty()): return false
	movement_owner = requester
	_visual_position=global_position
	return true
func advance_owned(requester: Node, delta: float, cap: float, distance_limit: float) -> void:
	if movement_owner != requester: return
	movement.speed = minf(get_base_movement_speed(),cap)*_time_speed
	var previous := global_position
	movement.advance(delta,distance_limit)
	_update_visual(previous)
func release_movement(requester: Node, successful: bool) -> void:
	if movement_owner != requester: return
	movement.stop()
	movement_owner = null
	_update_visual(global_position)
	if Engine.is_in_physics_frame(): _resume_after_frame=Engine.get_physics_frames()
	if successful: _arrived()
	elif _replacing_movement: _active = null
	else: _failed()
func _interrupt_escort() -> void:
	if not is_instance_valid(movement_owner): return
	_replacing_movement = true
	movement_owner.cancel("leader_replaced")
	_replacing_movement = false
func _arrived() -> void:
	if movement_owner != null: return
	if uses!=null and _active!=null and not _active.building_id.is_empty():
		_enter_or_wait()
		return
	_finish_arrival()
func _finish_arrival() -> void:
	var completed = _active
	_active = null
	if completed != null:
		_reporting_arrival=true
		intent_completed.emit(completed)
		_reporting_arrival=false
		_release_finished()
func _failed() -> void:
	if movement_owner != null: return
	var failed_intent = _active
	_active = null
	if failed_intent != null: intent_failed.emit(failed_intent)

const Slot = preload("res://scripts/world_3d/building_slot_3d.gd")
signal building_use_unavailable(intent: Intent)
var uses: RefCounted
var _intents: Node
var _building: StringName = &""
var _marker: Marker3D
var _waiting := false
var _reporting_arrival := false
var _sleep_intent: Intent # Physical sleep use survives movement completion until exit.
var _entry_position := Vector3.ZERO
func bind_building_use(service: RefCounted, intents: Node) -> void:
	uses=service
	uses.executors[resident_data.id]=weakref(self)
	_intents=intents
	uses.slots_changed.connect(_slot_changed)
	uses.removed.connect(_building_removed)
	intents.forced_interrupt.connect(_forced_exit)
	resident_data.activity_changed.connect(_check_activity)
func _exit_building() -> void:
	_sleep_intent=null
	_waiting=false
	if not is_instance_valid(_marker):
		if not _building.is_empty() and is_inside_tree(): global_position=_entry_position
		_marker=null
		_building=&""
		return
	var marker := _marker
	var id := _building
	_marker=null
	_building=&""
	if marker.purpose!=Slot.Purpose.CONSTRUCTION and is_inside_tree():
		global_position=_entry_position
	uses.release(id,marker,resident_data.id)
func exit_for_action(intent: Intent) -> bool:
	# Reuse the normal portal; the action stays committed across synchronous release callbacks.
	if _intents == null or _intents.current_intent != intent or movement.is_moving() or _waiting: return false
	_exit_building()
	return _intents.current_intent == intent and _marker == null and _building.is_empty() and not _waiting and navigation.is_world_walkable(global_position)

func _forced_exit(_intent: Intent) -> void:
	_interrupt_escort()
	_exit_building()
func _check_activity() -> void:
	if not _reporting_arrival: _release_finished()
func _release_finished() -> void:
	if _intents!=null and resident_data.activity==preload("res://scripts/resident_activity.gd").Type.RELAXING and _intents.current_intent.reason_id==&"leisure" and _intents.current_intent.building_id==_building and is_instance_valid(_marker) and _marker.purpose==Slot.Purpose.VISITOR:return
	if _intents!=null and not _intents.current_intent.resource_handling.is_empty(): return
	if resident_data.activity not in [preload("res://scripts/resident_activity.gd").Type.WORKING,preload("res://scripts/resident_activity.gd").Type.EATING,preload("res://scripts/resident_activity.gd").Type.SLEEPING] and (_active==null or _active.type==Intent.Type.NONE): _exit_building()
func _enter_or_wait() -> void:
	if _active==null or _marker!=null or _active.building_id.is_empty() or movement.is_moving(): return
	if _active.slot_purpose==Slot.Purpose.COURIER and not uses.courier_position(_active.building_id) is Vector3:
		_failed()
		return
	if _active.slot_purpose==Slot.Purpose.CONSTRUCTION:
		var free: Array = uses.choices(_active.building_id,_active.slot_purpose,global_position)
		if not free.is_empty() and global_position.distance_to(free[0].global_position)>0.1:
			movement.set_target(free[0].global_position)
			return
	var arriving := _active
	var arrival_building := arriving.building_id
	var marker: Marker3D = uses.acquire(arriving.building_id,arriving.slot_purpose,resident_data.id,global_position,null,arriving.sleep_household_id,arriving.visitor_reservation)
	# Occupancy signals can synchronously interrupt this action.
	if _active!=arriving or arriving.building_id!=arrival_building:
		if marker!=null: uses.release(arrival_building,marker,resident_data.id)
		return
	if marker==null:
		if _active.slot_purpose in [Slot.Purpose.WORKER,Slot.Purpose.COURIER]:
			_waiting=true
			return
		var unavailable := _active
		_active=null
		building_use_unavailable.emit(unavailable)
		return
	_waiting=false
	_building=_active.building_id
	_marker=marker
	_sleep_intent=arriving if marker.purpose==Slot.Purpose.SLEEP else null
	_entry_position=global_position
	# This transition can later animate/internal-navigate without changing actions.
	if marker.purpose!=Slot.Purpose.CONSTRUCTION and not _active.courier_outside: global_position=marker.global_position
	_finish_arrival()
func _slot_changed(id: StringName, purpose: int) -> void:
	if _waiting and _active!=null and _active.building_id==id and _active.slot_purpose==purpose: call_deferred("_enter_or_wait")
func _building_removed(id: StringName) -> void:
	if _invalidate_night_use(id) or _invalidate_visitor_action(id):return
	if _building==id or (_active!=null and _active.building_id==id):
		_exit_building()
		if _intents!=null: _intents.abort_current(_intents.current_intent)
		_failed()
func _exit_tree() -> void:
	_interrupt_escort()
	_exit_building()
	if uses!=null: uses.executors.erase(resident_data.id)

func physical_building_id() -> StringName:
	if _building.is_empty() or not is_inside_building(_building):return &""
	if _intents!=null and _intents.current_intent.courier_outside:return &""
	return _building
func is_inside_building(id: StringName) -> bool:
	return _building == id and is_instance_valid(_marker) and _marker.purpose != Slot.Purpose.CONSTRUCTION
func _invalidate_night_use(id: StringName) -> bool:
	var unavailable: Intent=_active if _active!=null else _sleep_intent
	if unavailable==null or unavailable.building_id!=id or unavailable.reason_id!=&"night_home" or unavailable.slot_purpose!=Slot.Purpose.SLEEP:return false
	_exit_building()
	if _active==unavailable:_active=null
	building_use_unavailable.emit(unavailable)
	return true
func _invalidate_visitor_action(id: StringName) -> bool:
	var unavailable: Intent=_intents.current_intent if _intents!=null else null
	if unavailable==null or unavailable.reason_id not in [&"eat",&"leisure"] or unavailable.building_id!=id:return false
	_exit_building()
	if _intents.current_intent!=unavailable or unavailable.building_id!=id:return true
	if _active==unavailable:_active=null
	movement.stop()
	building_use_unavailable.emit(unavailable)
	return true
func interrupt_building_use(id: StringName) -> void:
	if _invalidate_night_use(id) or _invalidate_visitor_action(id):return
	if _building == id or (_active != null and _active.building_id == id) or (_intents != null and _intents.current_intent.building_id == id):
		if _intents != null: _intents.abort_current(_intents.current_intent)
		_exit_building() # Existing portal semantics; a future exit may retain inside membership.
