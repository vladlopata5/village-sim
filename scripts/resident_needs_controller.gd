extends Node
const Purpose = preload("res://scripts/building_slot_purpose.gd").Type
const EventLog = preload("res://scripts/game_logger.gd")
var logger: EventLog
## Concrete ways to satisfy needs. Selection/comparison lives in DecisionController.
const Modifiers = preload("res://scripts/resident_modifiers.gd")
const Balance = preload("res://scripts/balance_config.gd")
const Data = preload("res://scripts/resident_data.gd")
const Intent = preload("res://scripts/resident_intent.gd")
const Activity = preload("res://scripts/resident_activity.gd")
const BuildingType = preload("res://scripts/building_type.gd")
const ResourceType = preload("res://scripts/resource_type.gd")
const Catalog = preload("res://scripts/resource_catalog.gd")
const MealSelection = preload("res://scripts/meal_selection.gd")
const Source = preload("res://scripts/resource_source_ref.gd")
const FoodAvailability = preload("res://scripts/food_availability.gd")
var food_availability: RefCounted
var _owns_food_availability := false
var sources: RefCounted
var position_provider: Callable
var ground_position_provider: Callable # Actual center, distinct from walkable portal route origin.
var exit_building_provider: Callable
var standing_target_provider: Callable # Same world target picker as WANDER, after food pickup/exit.
var _standing_rng := RandomNumberGenerator.new()
const Coordinates = preload("res://scripts/world_3d/world_coordinates.gd")
var _meal_place: StringName = &""
var _meal_has_started := false
var _choosing_place := false
var _tried_places: Dictionary = {}
var _place_attempts_left := 0
var _standing_attempted := false
var _food_received := false # Paid action guard, not inventory/quantity.
var _meal_selection: MealSelection
var _food_source: Source:
	get: return _meal_selection.source_ref if _meal_selection != null else null
var _claiming_food := false
var _food_epoch := 0
var _probe_key: Array = []
var _probe_target: MealSelection
var food_probe_count := 0
var food_route_checks := 0
var food_reservation_failures := 0
const MEAL_MINUTES := 30
const REST_MINUTES := 10
const SLEEP_RECOVERY_TARGET := 20
const ConfirmedResult=preload("res://scripts/confirmed_game_result.gd")
var _publishing_meal_result: RefCounted
func meal_result() -> RefCounted:
	return _publishing_meal_result # Current delivery, not the caller-editable legacy snapshot.
signal meal_begun(building_id: StringName)
signal meal_completed(snapshot: Dictionary)
signal eat_started(intent: Intent)
signal eat_outcome(intent: Intent, outcome: StringName, target_id: StringName)
signal action_unavailable
signal food_available
signal developer_message(message: String)
var resident_active: Callable # Gameplay identity/liveness, independent of narrative listeners.
var decision: Node
var _data: Data
var _clock: Node
var _buildings: Array
var _locations: RefCounted
var _intents: Node
var _food_building: RefCounted
var _active_intent: Intent
var _reserved_food := false
var _meal_active := false
var _started_at := 0
var _minutes_left := 0
var _food_unavailable := false
var _available_food_amount := 0
var food_search_count := 0
var _exiting := false

func setup(clock: Node, data: Data, buildings: Array, locations: RefCounted, intents: Node, _schedule: Node) -> void:
	_clock = clock
	_data = data
	_standing_rng.seed = data.id.hash() ^ 0x4d45414c
	_buildings = buildings
	_locations = locations
	_intents = intents
	clock.minute_changed.connect(_on_minute_changed)
	intents.intent_changed.connect(_on_intent_changed)
	intents.intent_arrived.connect(_on_arrival)
	if food_availability == null:
		food_availability = FoodAvailability.new()
		food_availability.setup(buildings, locations)
		_owns_food_availability = true
	for building in buildings: register_food_building(building)
	_available_food_amount = _count_available_food()

func try_eat(priority: int, critical_priority: int = 0) -> bool:
	if _intents.player_controlled or _claiming_food: return false
	if critical_priority == 0 and _data.hunger < Modifiers.eat_threshold(_data): return false
	if _intents.forced_priority > critical_priority: return false
	if critical_priority > 0: return _try_critical_eat(priority, critical_priority)
	if _active_intent != null and _active_intent.reason_id == &"eat": return true
	if _food_unavailable and _search_key(false) == _probe_key: return false
	food_search_count += 1
	var target := _select_meal(false)
	return _begin_meal(target,priority,0) if target != null else _eat_unavailable(0)

func _try_critical_eat(priority: int, critical_priority: int) -> bool:
	# Paid meals survive disappearance of the consumed Ground object too.
	if _food_received and _active_intent == _intents.current_intent:
		return _merge_critical_eat(critical_priority)
	food_search_count += 1
	var target := _select_meal(true)
	if target == null: return _eat_unavailable(critical_priority)
	if target.matches(_meal_selection) and _reserved_food and _food_target_valid():
		return _merge_critical_eat(critical_priority)
	return _begin_meal(target,priority,critical_priority)

func _select_critical_eat_target() -> RefCounted:
	var target := _select_meal(true)
	return get_food_target(target.source_ref.id) if target != null and target.source_ref.kind == Source.Kind.CONTAINER else null

func is_current_eat_compatible(building: RefCounted) -> bool:
	if building == null or _food_building != building or _active_intent == null: return false
	if _active_intent != _intents.current_intent or _active_intent.reason_id != &"eat": return false
	return _food_received or (_reserved_food and _food_target_valid())

func _merge_critical_eat(critical_priority: int) -> bool:
	if not _intents.retain_current_as_critical(_active_intent, critical_priority): return false
	if logger != null:
		logger.info(EventLog.NEED, "%s: critical hunger совпал с текущим EAT (%s) — действие продолжается" % [_data.resident_name, _source_label()])
	return true

func _eat_unavailable(critical_priority: int) -> bool:
	_food_unavailable = true
	var message := "%s не удалось поесть: нет доступной еды." % _data.resident_name
	developer_message.emit(message)
	if logger != null: logger.info(EventLog.NEED, message + " Не удалось зарезервировать готовую еду.")
	if critical_priority > 0:
		_cancel_own_action()
		_intents.force_set_intent(Intent.new(), critical_priority)
		if logger != null: logger.sync_activity(_data)
	return false

func has_target_food_action(target_id: StringName) -> bool:
	if _data.hunger < Balance.EAT_MIN_HUNGER: return false
	var building = get_food_target(target_id)
	return building != null and _building_meal(building,false,true) != null and _food_reachable(_locations.get_position(target_id))

func _built_building(target_id: StringName):
	for building in _buildings:
		if building.id == target_id and building.is_built(): return building
	return null

func get_food_target(target_id: StringName):
	# Queued assignments ask about capability, not temporary access or stock.
	var building = _built_building(target_id)
	if building != null:
		for resource in building.resources.get_supported_resource_types():
			if food_availability.is_ready_food(resource): return building
	return null

func try_eat_at(target_id: StringName, priority: int) -> bool:
	if _intents.player_controlled or _intents.has_current_action() or not has_target_food_action(target_id): return false
	return _begin_meal(_building_meal(get_food_target(target_id),false,true),priority,0,true)

func cancel_eat(intent: Intent) -> bool:
	if intent == null or intent != _active_intent: return false
	_cancel_own_action()
	_intents.cancel_current(intent)
	action_unavailable.emit()
	return true

func try_rest(priority: int, critical_priority: int = 0) -> bool:
	if _intents.player_controlled: return false
	if _intents.forced_priority > critical_priority:
		return false
	_cancel_own_action()
	var reason: StringName = &"critical_sleep" if critical_priority > 0 else &"rest"
	_active_intent = Intent.new(Intent.Type.NONE, reason, Vector2.ZERO, priority, true)
	var accepted: bool = _intents.force_set_intent(_active_intent, critical_priority) if critical_priority > 0 else _intents.submit(_active_intent)
	if not accepted:
		_cancel_own_action()
		return false
	_started_at = _clock.total_minutes
	_minutes_left = REST_MINUTES
	if critical_priority > 0:
		_data.start_sleep(Balance.OUTDOOR_SLEEP_QUALITY)
		if logger != null: logger.debug(EventLog.NEED, "%s: критическая усталость — уснул на месте, quality=%.2f" % [_data.resident_name, _data.current_sleep_quality])
	else:
		_data.activity = Activity.Type.RESTING
	preload("res://scripts/operation_event_start.gd").announce(_intents.get_parent(),_active_intent,"SLEEP" if critical_priority>0 else "REST",0,{})
	if logger != null: logger.sync_activity(_data)
	return true

func _on_arrival(intent: Intent) -> void:
	if intent != _active_intent or intent.reason_id != &"eat" or _choosing_place: return
	if _food_received:
		# A repeated pickup callback is not arrival at the next movement stage.
		var uses: RefCounted=_locations.get("uses")
		if not _meal_place.is_empty():
			if uses==null or not uses.occupied_by(_meal_place,_data.id,Purpose.VISITOR):return
		else:
			var origin: Variant=_food_origin()
			if origin is Vector2 and not origin.is_equal_approx(intent.target_position):return
		_start_eating(intent)
		return
	if not _reserved_food or not _food_target_valid():
		_abort_unavailable()
		return
	intent.interruptible = false
	_food_received = true # Guard synchronous pickup/exit/critical signals.
	_reserved_food = false
	_choosing_place = true
	var consumed := _consume_food()
	_choosing_place = false
	if _active_intent != intent or _intents.current_intent != intent:return
	if not consumed:
		_abort_unavailable()
		return
	_place_attempts_left = _buildings.size()+1
	_move_to_meal_place(intent)

func _start_eating(intent: Intent) -> void:
	if _meal_active or not _food_received or _active_intent != intent or _intents.current_intent != intent: return
	if not _meal_place.is_empty():
		var uses: RefCounted=_locations.get("uses")
		if uses==null or not uses.occupied_by(_meal_place,_data.id,Purpose.VISITOR):
			return
	_meal_active = true
	_started_at = _clock.total_minutes
	if not _meal_has_started:_minutes_left = MEAL_MINUTES
	_meal_has_started = true
	_data.activity = Activity.Type.EATING
	if _active_intent != intent or _intents.current_intent != intent: return
	preload("res://scripts/operation_event_start.gd").announce(_intents.get_parent(),intent,"MEAL",0,{"duration_minutes":MEAL_MINUTES,"source_id":String(_food_source.id),"resource_type":ResourceType.Type.keys()[_meal_selection.concrete_type].to_lower()})
	if _active_intent != intent or _intents.current_intent != intent:return
	meal_begun.emit(meal_location_id())
	if _active_intent != intent or _intents.current_intent != intent: return
	if logger != null:
		logger.sync_activity(_data)
		logger.info(EventLog.NEED, "%s: начал есть (HUNGER=%d, utility=%.0f)" % [_data.resident_name, _data.hunger, float(intent.priority)])

func _release_meal_place(intent: Intent) -> void:
	var previous:=_meal_place
	_meal_place=&""
	var uses: RefCounted=_locations.get("uses")
	if uses!=null and intent!=null and not previous.is_empty():
		uses.release_visitor_reservation(previous,_data.id,intent.get_instance_id())

# An unavailable place is a stage failure, not a second meal. The paid portion,
# elapsed eating minutes, pending intent and assignment identity all survive.
func on_eat_unavailable(intent: Intent) -> bool:
	if intent==null or intent!=_active_intent or intent.reason_id!=&"eat":return false
	if _choosing_place:return true
	if not _food_received:
		_abort_unavailable()
		return true
	_meal_active=false
	_move_to_meal_place(intent)
	return true

func _meal_path_cost(target: Vector2) -> float:
	var origin: Variant=_food_origin()
	if not origin is Vector2 or not target.is_finite():return INF
	var navigation: RefCounted=_locations.get("navigation")
	if navigation==null:return origin.distance_to(target) if _food_reachable(target) else INF
	var path: PackedVector3Array=navigation.find_raw_path(Coordinates.to_world(origin),Coordinates.to_world(target))
	return navigation.raw_path_travel_cost(path) if navigation.is_raw_path_walkable(path) else INF

func _move_to_meal_place(intent: Intent) -> void:
	if _choosing_place or intent!=_active_intent or intent!=_intents.current_intent:return
	_choosing_place=true
	_release_meal_place(intent)
	# Use the existing exit portal before searching from the actual walking origin.
	var uses: RefCounted=_locations.get("uses")
	var exited: bool=exit_building_provider.call(intent) if exit_building_provider.is_valid() else uses==null
	if intent!=_active_intent or intent!=_intents.current_intent:
		_choosing_place=false
		return
	if not exited:
		_choosing_place=false
		_abort_unavailable()
		return
	var candidates: Array=[]
	if uses!=null:
		for building in _buildings:
			if not building.is_built() or not building.definition.allows_eating or _tried_places.has(building.id):continue
			if uses.choices(building.id,Purpose.VISITOR,Vector3.ZERO).is_empty():continue
			var point: Variant=_locations.get_position(building.id)
			if not point is Vector2:continue
			var cost:=_meal_path_cost(point)
			if is_finite(cost):candidates.append({"id":building.id,"point":point,"cost":cost})
	candidates.sort_custom(func(a,b):return String(a.id)<String(b.id) if a.cost==b.cost else a.cost<b.cost)
	for candidate in candidates:
		if _place_attempts_left<=0:break
		_place_attempts_left-=1
		_tried_places[candidate.id]=true
		_meal_place=candidate.id
		var reserved: bool=uses.reserve_visitor(candidate.id,_data.id,intent.get_instance_id())
		if intent!=_active_intent or intent!=_intents.current_intent:
			uses.release_visitor_reservation(candidate.id,_data.id,intent.get_instance_id())
			_choosing_place=false
			return
		if not reserved:
			_meal_place=&""
			continue
		intent.target_position=candidate.point
		_locations.configure_intent(intent,candidate.id,Purpose.VISITOR,_data.id)
		intent.visitor_reservation=intent.get_instance_id()
		_choosing_place=false
		_intents.continue_intent(intent,intent)
		return
	_meal_place=&""
	intent.building_id=&"";intent.slot_purpose=-1;intent.visitor_reservation=0
	if _standing_attempted:
		_choosing_place=false
		_abort_unavailable()
		return
	_standing_attempted=true
	# Reuse WANDER's bounded random search and navigation rules, not its action/RNG.
	var target: Variant=standing_target_provider.call(_standing_rng) if standing_target_provider.is_valid() else null
	if target!=null and is_finite(_meal_path_cost(target.position)):
		intent.target_position=target.position
		_choosing_place=false
		_intents.continue_intent(intent,intent)
		return
	_choosing_place=false
	_start_eating(intent)

func _on_minute_changed(minute: int) -> void:
	if _active_intent == null:
		return
	if _active_intent.reason_id == &"eat" and not _meal_active:
		if not _food_received and not _food_target_valid():
			_abort_unavailable()
		return
	if minute <= _started_at:
		return
	if _active_intent.reason_id == &"critical_sleep":
		if _data.fatigue <= SLEEP_RECOVERY_TARGET: _finish()
	else:
		_minutes_left -= 1
		if _minutes_left <= 0: _finish()

func _finish() -> void:
	if _active_intent == null: return
	var completed := _active_intent
	var was_eating := _meal_active
	var completed_source: StringName = _food_source.id if completed.reason_id == &"eat" else &""
	var successful_meal := completed.reason_id == &"eat" and _meal_active and _food_received and _minutes_left <= 0
	var completed_minute: int = _clock.total_minutes
	var snapshot: Dictionary = {}
	if successful_meal:
		snapshot = {
			"resident_id": _data.id,
			"meal_id": "meal/%s/%d/%d" % [_data.id, get_instance_id(), completed.get_instance_id()],
			"minute": completed_minute, "hunger": _data.hunger,
			"resource_type": ResourceType.Type.keys()[_meal_selection.concrete_type].to_lower(),
			"source_id": String(_food_source.id),
		}
	var fact: RefCounted=ConfirmedResult.new(self,"meal.completed",snapshot.meal_id,completed_minute,[ConfirmedResult.resident(_data,"actor")],{"hunger":snapshot.hunger,"resource_type":snapshot.resource_type,"source_id":snapshot.source_id}) if successful_meal else null
	_active_intent = null
	_meal_active = false
	_food_received = false
	_minutes_left = 0
	_meal_has_started=false
	_tried_places.clear()
	_standing_attempted=false
	if completed.reason_id == &"eat":
		_meal_selection = null
		_food_building = null
	# The finished meal owns this award. Release callbacks see committed gameplay,
	# but no callback may reuse the old meal or erase a newly started selection.
	var bonus_store: RefCounted=_commit_well_fed(snapshot)
	_release_meal_place(completed)
	if bonus_store!=null:bonus_store.changed.emit("well_fed")
	# Logger also emits callbacks. Release ALL old ownership before publishing anything.
	if was_eating and logger != null: logger.info(EventLog.NEED, "%s: закончил есть" % _data.resident_name)
	if completed.reason_id == &"eat":
		if not snapshot.is_empty():
			var previous: RefCounted=_publishing_meal_result
			_publishing_meal_result=fact
			meal_completed.emit(snapshot)
			_publishing_meal_result=previous
		eat_outcome.emit(completed, &"completed", completed_source)
	_intents.clear_completed(completed)
	if logger != null: logger.sync_activity(_data)

func _commit_well_fed(snapshot: Dictionary) -> RefCounted:
	if snapshot.is_empty() or snapshot.hunger>20 or not _data.has_trait(preload("res://scripts/trait_type.gd").Type.GLUTTON):return null
	if not resident_active.is_valid() or not resident_active.call(_data):return null
	var record: Dictionary={"id":"well_fed","type":"well_fed","created_minute":snapshot.minute,"expires_at_minute":snapshot.minute+120,"source_occurrence_id":snapshot.meal_id,"tags":["positive"],"context":{"display_name":"Вкусно поел"},"modifiers":[{"channel":"need_growth_rate","need":"hunger","multiplier":0.5}]}
	var store: RefCounted=_data.moodlets
	var prepared: Dictionary=store.prepare_add(record)
	# A custom store/guard can synchronously remove the original resident.
	if prepared.is_empty() or _data.moodlets!=store or not resident_active.is_valid() or not resident_active.call(_data):return null
	store._apply_event_add(prepared)
	return store

func _on_intent_changed(intent: Intent) -> void:
	if _active_intent != null and intent != _active_intent:
		_cancel_own_action()

func _cancel_own_action() -> void:
	if _meal_active and logger != null: logger.info(EventLog.NEED, "%s: приём пищи прерван" % _data.resident_name)
	var previous_intent := _active_intent
	var release_food := _reserved_food
	var previous_building := _food_building
	var previous_source := _food_source
	var previous_type: int = _meal_selection.concrete_type if _meal_selection != null else -1
	# Clear ownership before resource callbacks can wake another hungry resident.
	_reserved_food = false
	_active_intent = null
	_meal_active = false
	_food_received = false
	_minutes_left = 0
	_meal_selection = null
	_food_building = null
	_meal_has_started=false
	_tried_places.clear()
	_standing_attempted=false
	_release_meal_place(previous_intent)
	if previous_intent != null and previous_intent.reason_id == &"eat": eat_outcome.emit(previous_intent, &"interrupted", previous_source.id)
	if release_food:
		if previous_source.kind == Source.Kind.GROUND: sources.release(previous_source,previous_type,_food_owner())
		elif previous_building != null: previous_building.resources.release_out(previous_type,1)

func _abort_unavailable() -> void:
	if logger != null: logger.info(EventLog.NEED, "%s: действие еды стало недоступно — новая decision point" % _data.resident_name)
	var old := _active_intent
	var id: StringName = _food_source.id
	var exists: bool = sources.resolve(_food_source) != null if _food_source.kind == Source.Kind.GROUND else _buildings.has(_food_building)
	eat_outcome.emit(old, &"unavailable" if exists else &"removed", id)
	_cancel_own_action()
	_intents.cancel_current(old)
	action_unavailable.emit()

func _count_available_food() -> int:
	return food_availability.total()

func can_try_eat() -> bool:
	return _data.hunger >= Modifiers.eat_threshold(_data) and (not _food_unavailable or _search_key(false) != _probe_key)

func has_food_action() -> bool:
	return _data.hunger >= Modifiers.eat_threshold(_data) and _select_meal(false) != null

func _on_food_availability_changed(resource: ResourceType.Type, _amount: int) -> void:
	if _exiting or not food_availability.is_ready_food(resource): return
	var previous := _available_food_amount
	_available_food_amount = _count_available_food()
	if _available_food_amount != previous: _food_epoch += 1
	if logger != null: logger.debug(EventLog.RESOURCE, "%s: FOOD availability %d → %d" % [_data.resident_name, previous, _available_food_amount])
	if _available_food_amount > previous:
		_food_unavailable = false
		food_available.emit()

func evaluate(at_action_boundary: bool = false) -> void:
	if is_instance_valid(decision):
		if at_action_boundary: decision.request_decision("action_boundary")
		else: decision.check_critical()

func prepare_for_work() -> bool:
	return decision.prepare_for_work() if is_instance_valid(decision) else true

func _exit_tree() -> void:
	_exiting = true
	_cancel_own_action()
	if sources != null: sources.changed.disconnect(_food_world_changed)
	if _owns_food_availability: food_availability.dispose()

func _food_target_valid() -> bool:
	if _food_source == null or _active_intent == null: return false
	var target: Variant
	if _food_source.kind == Source.Kind.GROUND:
		if sources == null or not sources.reserved(_food_source,_meal_selection.concrete_type,_food_owner()): return false
		target = sources.point(_food_source)
	else:
		if not _buildings.has(_food_building) or not _food_building.is_built() or _food_building.resources.get_reserved_out(_meal_selection.concrete_type)<1: return false
		target = _locations.get_position(_food_source.id)
	return target is Vector2 and target.is_equal_approx(_active_intent.target_position)

func has_location(location_id: StringName) -> bool:
	return _locations.get_position(location_id) is Vector2

func register_food_building(building: RefCounted) -> void:
	food_availability.register_building(building)
	if not building.resources.availability_changed.is_connected(_on_food_availability_changed): building.resources.availability_changed.connect(_on_food_availability_changed)
	_food_world_changed()

func meal_location_id() -> StringName:
	return _meal_place if _meal_active else &""

func get_hunger_eating_rate() -> int:
	# NeedDynamics owns fixed-point rounding/clamping; this active action supplies its rate.
	if not _meal_active: return 0
	return -120

func _has_visitor_room() -> bool:
	return _select_meal(false) != null

func bind_sources(provider: RefCounted) -> void:
	if sources != null and sources != provider: sources.changed.disconnect(_food_world_changed)
	sources = provider
	food_availability.bind_sources(provider)
	if not sources.changed.is_connected(_food_world_changed): sources.changed.connect(_food_world_changed)
	var uses: RefCounted = _locations.get("uses")
	if uses != null:
		if not uses.slots_changed.is_connected(_food_slots_changed): uses.slots_changed.connect(_food_slots_changed)
		if not uses.removed.is_connected(_food_building_removed): uses.removed.connect(_food_building_removed)
	_food_world_changed()
func _food_slots_changed(_id: StringName, purpose: int) -> void:
	if purpose == Purpose.VISITOR: _food_epoch += 1
	# Availability at the next boundary reflects current marker occupancy.
func _food_world_changed() -> void:
	if _exiting: return
	# A deferred notification may describe changes already observed by a probe.
	# Do not invalidate it again solely because the notification arrived later.
	var previous := _available_food_amount
	_available_food_amount = _count_available_food()
	if _available_food_amount != previous: _food_epoch += 1
	if _available_food_amount > previous:
		_food_unavailable = false
		food_available.emit()
	if _active_intent != null and _active_intent.reason_id == &"eat" and not _meal_active and _reserved_food and not _food_target_valid(): _abort_unavailable()
func _food_owner() -> StringName: return StringName("meal:" + _data.id)
func _source_label() -> String:
	return _food_building.display_name if _food_building != null else Catalog.get_display_name(_meal_selection.concrete_type) + " на земле"
func _food_origin() -> Variant:
	return position_provider.call(_data.id) if position_provider.is_valid() else null
func _ground_origin() -> Variant:
	return ground_position_provider.call(_data.id) if ground_position_provider.is_valid() else _food_origin()
func _search_key(critical: bool) -> Array:
	var navigation: RefCounted = _locations.get("navigation")
	food_availability.total() # Refresh the same lazy summary, including composition.
	return [food_availability.content_revision,_food_epoch,sources.revision if sources != null else 0,navigation.revision if navigation != null else 0,_food_origin() if _available_food_amount > 0 or _probe_target != null else null,_ground_origin(),critical]
func _food_reachable(target: Vector2) -> bool:
	if not target.is_finite(): return false
	var origin: Variant = _food_origin()
	if not origin is Vector2 or sources == null: return true # Isolated controller fixtures without a bound source registry.
	if not origin.is_finite(): return false
	food_route_checks += 1
	return sources.reachable(origin,target)
func _building_food_access(building: RefCounted, _allow_busy_visitor: bool) -> bool:
	if not building.is_built() or not _locations.get_position(building.id) is Vector2: return false
	var uses: RefCounted = _locations.get("uses")
	if uses == null: return true
	# Busy COURIER waits through the existing executor; no occupancy snapshot is cached.
	return uses.courier_position(building.id) is Vector3
func _building_meal(building: RefCounted, critical: bool, explicit_target: bool = false) -> MealSelection:
	if building == null: return null
	var compatible := critical and is_current_eat_compatible(building)
	if not _building_food_access(building,compatible or explicit_target): return null
	if compatible: return _meal_selection
	for resource in building.resources.get_available_resource_types():
		if food_availability.is_ready_food(resource):
			return MealSelection.new(Source.new(Source.Kind.CONTAINER,building.id),resource)
	return null

func _meal_available(meal: MealSelection, critical: bool, explicit_target: bool = false) -> bool:
	if meal == null or not food_availability.is_ready_food(meal.concrete_type): return false
	var ref := meal.source_ref
	var resource := meal.concrete_type
	if ref.kind == Source.Kind.GROUND:
		return sources != null and ((critical and meal.matches(_meal_selection) and sources.reserved(ref,resource,_food_owner())) or (sources.ground_allowed(ref,_ground_origin()) and sources.available(ref,resource)))
	var building = _built_building(ref.id)
	var compatible: bool = critical and meal.matches(_meal_selection) and is_current_eat_compatible(building)
	return building != null and building.resources.allows_resource(resource) and _building_food_access(building,compatible or explicit_target) and (building.resources.get_available_amount(resource)>0 or compatible)

func _select_meal(critical: bool) -> MealSelection:
	var key := _search_key(critical)
	if key == _probe_key and (_probe_target == null or _meal_available(_probe_target,critical)):
		if _probe_target != null: _food_unavailable = false
		return _probe_target
	_probe_key = key
	_probe_target = null
	food_probe_count += 1
	for source_tier in [0,1,2]:
		for building in _buildings:
			if source_tier==0:
				if building.type!=BuildingType.Type.DINING_HALL:continue
				var uses: RefCounted=_locations.get("uses")
				if uses==null or uses.choices(building.id,Purpose.VISITOR,Vector3.ZERO).is_empty():continue
			elif (building.type==BuildingType.Type.FOOD)!=(source_tier==1):continue
			var meal := _building_meal(building,critical)
			# One route probe per physical source, not one per dish.
			if meal != null and _food_reachable(_locations.get_position(building.id)):
				_probe_target = meal
				_probe_key = _search_key(critical)
				_food_unavailable = false
				return meal
	if sources == null or not is_instance_valid(sources.ground): return null
	var candidates: Array = []
	if critical and _food_source != null and _food_source.kind == Source.Kind.GROUND and _meal_available(_meal_selection,true): candidates.append(_food_source)
	for ref in sources.ground_candidates(-1,_ground_origin(),null,null,food_availability.is_ready_food):
		var drop = sources.resolve(ref)
		if drop != null: candidates.append(ref)
	var origin: Variant = _food_origin()
	if origin is Vector2:
		candidates.sort_custom(func(a,b):
			var da: float = origin.distance_squared_to(sources.point(a))
			var db: float = origin.distance_squared_to(sources.point(b))
			return String(a.id)<String(b.id) if da==db else da<db)
	for ref in candidates:
		var drop = sources.resolve(ref)
		if drop == null: continue
		var meal := MealSelection.new(ref,drop.resource_type)
		if _meal_available(meal,critical) and _food_reachable(sources.point(ref)):
			_probe_target = meal
			_probe_key = _search_key(critical)
			_food_unavailable = false
			return meal
	return null

func _begin_meal(meal: MealSelection, priority: int, critical_priority: int, explicit_target: bool = false) -> bool:
	if _claiming_food or not _meal_available(meal,critical_priority>0,explicit_target): return false
	var ref := meal.source_ref
	var resource := meal.concrete_type
	var building = _built_building(ref.id) if ref.kind == Source.Kind.CONTAINER else null
	var target: Vector2 = _locations.get_position(ref.id) if building != null else sources.point(ref)
	_claiming_food = true
	var reserved: bool = building.resources.reserve_out(resource,1) if building != null else sources.reserve(ref,resource,_food_owner())
	if not reserved:
		_claiming_food = false
		food_reservation_failures += 1
		return _eat_unavailable(critical_priority)
	# Resource callbacks can remove a source or force a command during reservation.
	var still_valid: bool = _buildings.has(building) and building.is_built() and building.resources.get_reserved_out(resource)>0 and _locations.get_position(building.id) is Vector2 if building != null else sources.reserved(ref,resource,_food_owner()) and sources.ground_allowed(ref,_ground_origin())
	still_valid = still_valid and not _intents.player_controlled and _intents.forced_priority <= critical_priority
	if not still_valid:
		if building != null: building.resources.release_out(resource,1)
		else: sources.release(ref,resource,_food_owner())
		_claiming_food = false
		if _intents.player_controlled or _intents.forced_priority > critical_priority: return false
		return _eat_unavailable(critical_priority)
	_cancel_own_action()
	if _intents.player_controlled or _intents.forced_priority > critical_priority:
		if building != null: building.resources.release_out(resource,1)
		else: sources.release(ref,resource,_food_owner())
		_claiming_food = false
		return false
	_meal_selection = meal
	_food_building = building
	_claiming_food = false
	return _start_food_intent(target,priority,critical_priority)

func _start_food_intent(target: Vector2, priority: int, critical_priority: int) -> bool:
	_reserved_food = true
	_active_intent = Intent.new(Intent.Type.MOVE_TO,&"eat",target,priority,true)
	_active_intent.meal_concrete_type = _meal_selection.concrete_type
	if _food_building != null and _locations.has_method("configure_intent"):
		_locations.configure_intent(_active_intent,_food_source.id,Purpose.COURIER,_data.id)
	var started := _active_intent
	eat_started.emit(started)
	if _active_intent != started: return false
	if not _food_target_valid():
		_cancel_own_action()
		return false
	var accepted: bool = _intents.force_set_intent(started,critical_priority) if critical_priority>0 else _intents.submit(started)
	if not accepted and _active_intent == started: _cancel_own_action()
	if logger != null: logger.sync_activity(_data)
	return accepted
func _consume_food() -> bool:
	return _food_building.resources.take_reserved(_meal_selection.concrete_type,1) if _food_building != null else sources.pickup(_food_source,_meal_selection.concrete_type,_food_owner())

func _food_building_removed(_id: StringName) -> void:
	_food_world_changed()

func unregister_food_building(building: RefCounted) -> void:
	if building.resources.availability_changed.is_connected(_on_food_availability_changed): building.resources.availability_changed.disconnect(_on_food_availability_changed)
