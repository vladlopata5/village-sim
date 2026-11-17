extends Node
const Purpose = preload("res://scripts/building_slot_purpose.gd").Type
const EventLog = preload("res://scripts/game_logger.gd")
var logger: EventLog
## One phase-based schedule source; intents and presentation stay separate.
const ResidentIntent = preload("res://scripts/resident_intent.gd")
const IntentController = preload("res://scripts/resident_intent_controller.gd")
const Activity = preload("res://scripts/resident_activity.gd")
const HOME_PRIORITY := 10000
const WORK_PRIORITY := preload("res://scripts/balance_config.gd").WORK_PRIORITY
const MANUAL_PRIORITY := 10
const Balance = preload("res://scripts/balance_config.gd")
var production_continues: Callable # Only the current accepted recipe action.
func keeps_production_action() -> bool:
	return (_intents!=null and _intents.has_current_action() and _intents.current_intent.overtime_work) or (production_continues.is_valid() and production_continues.call())

var before_work: Callable
var work_decision: Callable
var _locations: RefCounted
var _phase: String = ""
const Building = preload("res://scripts/building_instance.gd")
const BuildingType = preload("res://scripts/building_type.gd")
var _buildings: Array = []
var _night_intent: ResidentIntent
var _night_started := false
var _sleep_home_id: StringName = &""
var fallback_housing: RefCounted
var _fallback_id: StringName = &""
var _was_sleeping := false
enum SleepCandidate { HOME, CENTER, OUTDOOR }
var _sleep_candidate := SleepCandidate.HOME
var housing_control: RefCounted # Existing PlayerControl, never another home assignment.
var is_night: bool:
	get: return _phase == "Ночь"
var _intents: IntentController

func setup(game_time: Node, locations: RefCounted, intents: IntentController, buildings: Array = []) -> void:
	_locations = locations
	_intents = intents
	_buildings = buildings
	_intents.intent_changed.connect(_on_intent_changed)
	_intents.forced_interrupt.connect(_on_forced_interrupt)
	_intents.intent_completed.connect(_on_intent_completed)
	_intents.resident_data.activity_changed.connect(_on_activity_changed)
	tree_exiting.connect(_release_fallback)
	if fallback_housing != null:
		fallback_housing.claim_invalidated.connect(_on_fallback_invalidated)
		game_time.minute_changed.connect(_validate_fallback)
	game_time.phase_changed.connect(_on_phase_changed)
	_on_phase_changed(game_time.get_phase())

func request_manual_move(world_target: Vector2) -> bool:
	# Keep work/sleep protected even after their movement intent has completed.
	if _phase not in ["Утро", "Вечер"] or _intents.resident_data.activity in [Activity.Type.EATING, Activity.Type.RESTING, Activity.Type.SLEEPING, Activity.Type.TALKING, Activity.Type.RELAXING]:
		return false
	if _intents.current_intent.reason_id == &"wander": _intents.cancel_current(_intents.current_intent)
	return _intents.submit(ResidentIntent.new(ResidentIntent.Type.MOVE_TO, &"manual_move", world_target, MANUAL_PRIORITY, true))

func _on_phase_changed(phase: String) -> void:
	_release_fallback()
	var changed_phase := phase != _phase
	_phase = phase
	if _intents.player_controlled: return # Track phase, defer AI until command completion.
	if keeps_production_action(): return # Track the new phase without evicting accepted production.
	# A route belonging to the previous phase must not finish in the new phase.
	_intents.clear_reason(&"day_work")
	_intents.clear_reason(&"night_home")
	_intents.clear_reason(&"night_outdoor")
	if _intents.current_intent == _night_intent:
		_intents.cancel_current(_night_intent)
	_night_intent = null
	_night_started = false
	_sleep_candidate = SleepCandidate.HOME
	var data = _intents.resident_data
	if data == null:
		return
	# Eating retains its current intent until the meal is completed.
	if data.activity == Activity.Type.EATING and phase != "Ночь":
		return
	if data.activity in [Activity.Type.WORKING, Activity.Type.SLEEPING] and _intents.current_intent.reason_id != &"critical_sleep":
		data.activity = Activity.Type.IDLE
	if changed_phase and logger != null: logger.sync_activity(data)
	match phase:
		"День":
			if _intents.current_intent.reason_id == &"wander": _intents.cancel_current(_intents.current_intent)
			if work_decision.is_valid():
				_intents.clear_reason(&"manual_move")
				work_decision.call()
				return
			if data.work_location_id.is_empty() or data.profession == preload("res://scripts/resident_profession.gd").Type.NONE:
				_intents.clear_reason(&"manual_move")
			else:
				_move_to_location(data.work_location_id, &"day_work", WORK_PRIORITY)
		"Ночь":
			if work_decision.is_valid(): work_decision.call()
			else: _request_night_sleep()

func _move_to_location(location_id: StringName, reason: StringName, priority: int) -> void:
	if reason == &"day_work" and before_work.is_valid() and not before_work.call():
		return
	var target: Variant = _locations.get_position(location_id)
	# An absent place must not silently become a goal at world origin.
	if target is Vector2:
		var intent := ResidentIntent.new(ResidentIntent.Type.MOVE_TO, reason, target, priority, true)
		if _locations.has_method("configure_intent"): _locations.configure_intent(intent,location_id,Purpose.WORKER,_intents.resident_data.id)
		var accepted := _intents.submit(intent)
		if accepted and logger != null:
			logger.sync_activity(_intents.resident_data)

func _on_intent_completed(intent: ResidentIntent) -> void:
	# Controller only reports accepted arrivals, never cancellations/stale goals.
	var data = _intents.resident_data
	if data == null:
		return
	if _phase == "День" and intent.reason_id == &"day_work":
		data.activity = Activity.Type.WORKING
	elif is_night and intent == _night_intent and intent.reason_id == &"night_home":
		# Quality uses the committed destination, never the newly assigned home.
		var home_available := (_get_home_target(_sleep_home_id) is Vector2) if _fallback_id.is_empty() else (fallback_housing.target(_fallback_id) is Vector2)
		if not home_available:
			if logger!=null:logger.debug(EventLog.SCHEDULE,"%s: место сна стало недоступно, продолжает выбор" % data.resident_name)
			on_sleep_slot_unavailable(intent,true)
			return
		_start_sleep(Balance.HOME_SLEEP_QUALITY if home_available else Balance.OUTDOOR_SLEEP_QUALITY, ("во временном жилье" if not _fallback_id.is_empty() else "дома") if home_available else "снаружи")
	if logger != null: logger.sync_activity(data)

func request_work() -> bool:
	var data = _intents.resident_data
	if _phase != "День" or data.work_location_id.is_empty(): return false
	_move_to_location(data.work_location_id, &"day_work", WORK_PRIORITY)
	return _intents.current_intent.reason_id == &"day_work" or data.activity == Activity.Type.WORKING

func get_phase() -> String:
	return _phase

func resume_current_phase() -> void:
	if is_night:
		_request_night_sleep()
	else:
		_on_phase_changed(_phase)

func _assigned_home_id() -> StringName:
	if housing_control!=null:
		var data = _intents.resident_data
		var home: RefCounted=housing_control.get_household_home(data.household_id)
		if home==null and not data.household_id.is_empty() and housing_control.get_resident(data.id)==data:
			housing_control.clear_household(data.id)
		return home.id if home!=null else &""
	var household_id: StringName=_intents.resident_data.household_id
	for home in _buildings:
		if home.get_household(household_id)!=null: return home.id
	return &""

func _get_home_target(home_id: StringName) -> Variant:
	for building in _buildings:
		if building is Building and building.id == home_id and building.is_housing_usable():
			if _locations.has_method("resolve_sleep_position"): return _locations.resolve_sleep_position(building)
			if _locations.has_method("resolve_action_position"): return _locations.resolve_action_position(building)
			var target: Variant = _locations.get_position(home_id)
			return target if target is Vector2 else building.position
	return null

func _configure_night_intent(intent: ResidentIntent, allocate: bool = true) -> void:
	var home_id: StringName=_assigned_home_id() if _sleep_candidate==SleepCandidate.HOME else &""
	var target: Variant=_get_home_target(home_id) if _sleep_candidate==SleepCandidate.HOME else null
	var chosen: StringName=home_id if target is Vector2 else &""
	if not target is Vector2 and allocate:
		_sleep_candidate=maxi(_sleep_candidate,SleepCandidate.CENTER) as SleepCandidate
		if _sleep_candidate==SleepCandidate.CENTER and fallback_housing!=null:
			_fallback_id=fallback_housing.available_building() if _locations.get("uses")!=null else fallback_housing.claim(_intents.resident_data.id)
			if not _fallback_id.is_empty():target=fallback_housing.target(_fallback_id);chosen=_fallback_id
		if not target is Vector2:_sleep_candidate=SleepCandidate.OUTDOOR
	elif target is Vector2:_release_fallback()
	intent.type=ResidentIntent.Type.MOVE_TO if target is Vector2 else ResidentIntent.Type.NONE
	intent.reason_id=&"night_home" if target is Vector2 else &"night_outdoor"
	# Committed unit identity is only a sleep-action snapshot, ready for R1-E slot filtering.
	intent.sleep_household_id=_intents.resident_data.household_id if chosen==home_id and not chosen.is_empty() else &""
	if target is Vector2:
		intent.target_position=target
		if _locations.has_method("configure_intent"):_locations.configure_intent(intent,chosen,Purpose.SLEEP,_intents.resident_data.id)

func _request_night_sleep() -> void:
	if _intents.player_controlled or _intents.resident_data.activity == Activity.Type.SLEEPING: return
	if _night_intent != null and (_intents.current_intent == _night_intent or _intents.pending_intent == _night_intent): return
	_night_started = false
	_sleep_candidate = SleepCandidate.HOME
	_night_intent = ResidentIntent.new(ResidentIntent.Type.NONE, &"night_outdoor", Vector2.ZERO, HOME_PRIORITY, true)
	_configure_night_intent(_night_intent,false)
	if not _intents.submit(_night_intent): _night_intent = null

func _on_intent_changed(intent: ResidentIntent) -> void:
	if intent != _night_intent:
		if not intent.reason_id.is_empty(): _release_fallback()
		return
	if _night_started: return
	# A queued schedule intent is not a committed trip yet. Resolve housing when
	# it actually activates, before the presentation executor receives it.
	_configure_night_intent(intent)
	_night_started = true
	var data = _intents.resident_data
	_sleep_home_id = _assigned_home_id() if _fallback_id.is_empty() and intent.reason_id == &"night_home" else &""
	if intent.type == ResidentIntent.Type.NONE:
		_start_sleep(Balance.OUTDOOR_SLEEP_QUALITY, "снаружи")
	else:
		data.activity = Activity.Type.MOVING
	if logger != null:
		if intent.reason_id == &"night_home":
			logger.info(EventLog.SCHEDULE, "%s: идёт спать %s — %s" % [data.resident_name,"во временное жильё" if not _fallback_id.is_empty() else "домой", _fallback_id if not _fallback_id.is_empty() else _assigned_home_id()])
		else:
			logger.info(EventLog.SCHEDULE, "%s: спит снаружи — дома нет или он недоступен" % data.resident_name)
			if not _assigned_home_id().is_empty(): logger.debug(EventLog.SCHEDULE, "%s: назначенный дом недоступен, используется outdoor sleep" % data.resident_name)
		logger.sync_activity(data)

func _on_forced_interrupt(_previous: ResidentIntent) -> void:
	_release_fallback()
	_night_intent = null
	_night_started = false
	_sleep_home_id = &""
	_sleep_candidate = SleepCandidate.HOME

func _start_sleep(quality: float, context: String) -> void:
	var attempt := _night_intent
	if not _owns_night_attempt(attempt,true):return
	if not _fallback_id.is_empty() and _locations.get("uses")!=null:
		if not fallback_housing.claim_at(_intents.resident_data.id,_fallback_id):
			on_sleep_slot_unavailable(attempt,true)
			return
	if not _owns_night_attempt(attempt,true):return # claim notification may force a new action.
	_intents.resident_data.start_sleep(quality)
	preload("res://scripts/operation_event_start.gd").announce(_intents.get_parent(),attempt,"SLEEP",0,{"quality":quality,"context":context})
	if logger != null:
		logger.debug(EventLog.SCHEDULE, "%s: начал спать %s, quality=%.2f" % [_intents.resident_data.resident_name, context, quality])

func _release_fallback() -> void:
	_fallback_id = &"" # Clear before release callbacks can start another action.
	if fallback_housing != null and _intents != null and _intents.resident_data != null:
		fallback_housing.release(_intents.resident_data.id)
func _on_activity_changed() -> void:
	var sleeping: bool = _intents.resident_data.activity == Activity.Type.SLEEPING
	if _was_sleeping and not sleeping: _release_fallback()
	_was_sleeping = sleeping
func _validate_fallback(_minute: int) -> void:
	if not _fallback_id.is_empty(): fallback_housing.validate()
func _on_fallback_invalidated(resident_id: String) -> void:
	if _intents.resident_data.id==resident_id:on_sleep_slot_unavailable(_night_intent)

func _owns_night_attempt(intent: ResidentIntent, completed_arrival: bool = false) -> bool:
	if intent==null or intent!=_night_intent or not is_night or not is_inside_tree():return false
	if is_queued_for_deletion() or get_parent().is_queued_for_deletion():return false
	if housing_control!=null and housing_control.get_resident(_intents.resident_data.id)!=_intents.resident_data:return false
	if _intents.player_controlled or _intents.forced_priority>0:return false
	return _intents.current_intent==intent or ((_intents.resident_data.activity==Activity.Type.SLEEPING or completed_arrival) and not _intents.has_current_action())
func uses_night_building(id: StringName) -> bool:
	return _owns_night_attempt(_night_intent) and not id.is_empty() and id==(_fallback_id if not _fallback_id.is_empty() else _sleep_home_id)
func on_sleep_slot_unavailable(intent: ResidentIntent, completed_arrival: bool = false) -> bool:
	if not _owns_night_attempt(intent,completed_arrival) or intent.reason_id!=&"night_home" or _sleep_candidate==SleepCandidate.OUTDOOR:return false
	var was_current: bool=_intents.current_intent==intent
	var next_candidate: int=mini(_sleep_candidate+1,SleepCandidate.OUTDOOR)
	_release_fallback()
	# Releasing a claim can synchronously hand ownership to a critical/player action.
	if not _owns_night_attempt(intent,completed_arrival):return true
	var next := ResidentIntent.new(ResidentIntent.Type.NONE,&"night_outdoor",Vector2.ZERO,HOME_PRIORITY,true)
	preload("res://scripts/operation_event_start.gd").carry(intent,next)
	_sleep_candidate=next_candidate as SleepCandidate
	_night_intent=next
	_night_started=false
	_configure_night_intent(next,false)
	# Planning is performed by the executor's next physical advance, not in this callback.
	var accepted: bool=_intents.continue_intent(intent,next) if was_current else _intents.submit(next)
	if not accepted and _night_intent==next:
		_night_intent=null
		_night_started=false
	return true
