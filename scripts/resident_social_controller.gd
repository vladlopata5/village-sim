extends Node
const EventLog = preload("res://scripts/game_logger.gd")
var logger: EventLog
## Concrete SOCIAL and LEISURE actions, separate from selection of a need.
const Activity = preload("res://scripts/resident_activity.gd")
const NeedType = preload("res://scripts/need_type.gd")
const Intent = preload("res://scripts/resident_intent.gd")
const Choice = preload("res://scripts/weighted_choice.gd")
const Balance = preload("res://scripts/balance_config.gd")
const Result = preload("res://scripts/confirmed_game_result.gd")
signal social_started(intent: Intent)
signal social_ended
signal leisure_completed(fact: RefCounted)
signal conversation_position_requested(position: Vector2)
var world: Node
var runtime: Node
var clock: Node
var rng := RandomNumberGenerator.new()
var leisure_options_provider: Callable
var exit_building_provider: Callable
var locations: RefCounted
var leisure_rng:=RandomNumberGenerator.new()
var _leisure_place: StringName=&""
var _leisure_started:=false
var _leisure_planning:=false
const Purpose=preload("res://scripts/building_slot_purpose.gd").Type
var _active: Intent
var _option: Dictionary = {}
var _planning: Dictionary = {}
var _started_at := 0
var _next_conversation_recheck := 0
func setup(owner_runtime: Node, game_clock: Node) -> void:
	runtime = owner_runtime
	clock = game_clock
	rng.seed = runtime.data.id.hash()
	leisure_rng.seed=runtime.data.id.hash() ^ 0x4c454953
	clock.minute_changed.connect(_on_minute)
	runtime.intents.intent_arrived.connect(_on_arrival)
	runtime.intents.intent_changed.connect(_on_intent_changed)
func position_in_conversation(position: Vector2) -> void:
	conversation_position_requested.emit(position)
func has_caring_partner() -> bool:
	return is_instance_valid(world) and world.has_caring_partner(runtime.data.id)
func has_social_action() -> bool:
	return is_instance_valid(world) and world.get_runtime(runtime.data.id) == runtime and not world.options_for(runtime.data.id).is_empty()
func try_social(priority: int) -> bool:
	if not is_instance_valid(world) or world.get_runtime(runtime.data.id) != runtime: return false
	var option = Choice.pick(world.options_for(runtime.data.id), rng)
	if option == null: return false
	return _start_social(option, priority)
func has_target_action(target_id: StringName) -> bool:
	return is_instance_valid(world) and not world.target_option(runtime.data.id, String(target_id)).is_empty()
func try_social_at(target_id: StringName, priority: int) -> bool:
	if not has_target_action(target_id): return false
	return _start_social(world.target_option(runtime.data.id, String(target_id)), priority)
func cancel_social() -> void:
	_finish()
func cancel_departed_contact(id: String) -> void:
	var own_id: String = runtime.data.id
	if own_id==id and _active!=null and _active.reason_id==&"leisure":
		var previous:=_active
		if not runtime.intents.abort_current(previous):_finish()
		return
	if not _planning.is_empty() and (own_id == id or _planning.target_id == id):
		_planning.cancelled = true
	if _active == null or _active.reason_id != &"social": return
	var group = world.group_of(own_id)
	var group_id: int = _option.get("group_id", 0)
	var lost_group: bool = group_id != 0 and not world.groups.has(group_id)
	if own_id == id or (group == null and (_option.get("target_id") == id or lost_group or runtime.data.activity == Activity.Type.TALKING or _option.is_empty())):
		_finish()

func _start_social(option: Dictionary, priority: int) -> bool:
	if world.get_runtime(runtime.data.id) != runtime or not world.valid_option(option): return false
	if world.venues != null:
		if not _planning.is_empty(): return false
		_planning = {"target_id": option.target_id, "cancelled": false}
		option = world.venues.plan(runtime.data.id, option)
		var cancelled: bool = _planning.cancelled
		_planning = {}
		if cancelled:
			if option.has("venue_group"): world.leave(runtime.data.id)
			return false
		if option.is_empty(): return false
	_option = option
	var intent := Intent.new(Intent.Type.MOVE_TO, &"social", world.option_position(option), priority, true)
	_active = intent
	social_started.emit(intent)
	if _active != intent: return false
	if world.get_runtime(runtime.data.id) != runtime or not world.valid_option(option):
		_finish()
		return false
	if not runtime.intents.submit(intent):
		_active = null
		_option = {}
		if option.has("venue_group"):world.leave(runtime.data.id)
		return false
	if _active != intent: return false
	if option.has("venue_group") and runtime.intents.current_intent!=_active:
		if runtime.intents.pending_intent==_active:runtime.intents.pending_intent=Intent.new()
		_finish()
		return false
	if logger != null: logger.sync_activity(runtime.data)
	return true
func try_leisure(priority: int) -> bool:
	if _leisure_planning:return false
	if is_instance_valid(world) and world.get_runtime(runtime.data.id)!=runtime:return false
	_leisure_planning=true
	var options: Array=leisure_options_provider.call() if leisure_options_provider.is_valid() else []
	var option: Dictionary=Choice.pick(options,leisure_rng) if options.size()>1 else (options[0] if not options.is_empty() else {"id":&""})
	var intent:=Intent.new(Intent.Type.NONE,&"leisure",Vector2.ZERO,priority,false)
	_active=intent
	_leisure_place=option.id
	_leisure_started=false
	if not _leisure_place.is_empty():
		intent.type=Intent.Type.MOVE_TO
		intent.target_position=option.point
		intent.prepared_path=option.get("prepared",{})
		intent.building_id=_leisure_place
		intent.slot_purpose=Purpose.VISITOR
		intent.visitor_reservation=intent.get_instance_id()
		var uses: RefCounted=locations.get("uses")
		var reserved: bool=uses!=null and uses.reserve_visitor(_leisure_place,runtime.data.id,intent.visitor_reservation)
		if _active!=intent:
			if uses!=null:uses.release_visitor_reservation(option.id,runtime.data.id,intent.get_instance_id())
			_leisure_planning=false
			return false
		if not reserved:
			_release_leisure_place(intent)
			_stationary_leisure_intent(intent)
	_leisure_planning=false
	if not runtime.intents.submit(intent) or runtime.intents.current_intent!=intent:
		if runtime.intents.pending_intent==intent:runtime.intents.pending_intent=Intent.new()
		if _active==intent:
			_active=null
			_release_leisure_place(intent)
		return false
	if intent.type==Intent.Type.NONE:_begin_relaxing(intent)
	return _active==intent

func leisure_location_id() -> StringName:
	return _leisure_place if _leisure_started else &""
func _stationary_leisure_intent(intent: Intent) -> void:
	intent.type=Intent.Type.NONE;intent.target_position=Vector2.ZERO
	intent.building_id=&"";intent.slot_purpose=-1;intent.visitor_reservation=0
	intent.prepared_path={}
func _release_leisure_place(intent: Intent) -> void:
	var id:=_leisure_place
	_leisure_place=&""
	if intent==null or id.is_empty():return
	var uses: RefCounted=locations.get("uses") if locations!=null else null
	if uses!=null:uses.release_visitor_reservation(id,runtime.data.id,intent.get_instance_id())
func _begin_relaxing(intent: Intent) -> void:
	if intent!=_active or intent!=runtime.intents.current_intent or _leisure_started:return
	_leisure_started=true
	_started_at=clock.total_minutes
	runtime.data.activity=Activity.Type.RELAXING
	preload("res://scripts/operation_event_start.gd").announce(runtime,intent,"LEISURE",0,{"duration_minutes":Balance.RELAX_DURATION_MINUTES})
	if intent!=_active:return
	if logger!=null:
		logger.sync_activity(runtime.data)
		logger.info(EventLog.LEISURE, "%s: начал отдыхать (LEISURE=%d, priority=%d)" % [runtime.data.resident_name,runtime.data.get_need(NeedType.Type.LEISURE).value,runtime.data.get_need(NeedType.Type.LEISURE).get_priority()])
func on_leisure_unavailable(intent: Intent) -> bool:
	if intent==null or intent!=_active or intent.reason_id!=&"leisure":return false
	if intent!=runtime.intents.current_intent:return false
	if _leisure_started:
		runtime.intents.abort_current(intent) # Demolition interrupts an already begun visit.
		return true
	var exited: bool=exit_building_provider.call(intent) if exit_building_provider.is_valid() else locations.get("uses")==null
	if intent!=_active or intent!=runtime.intents.current_intent:return true
	_release_leisure_place(intent)
	if intent!=_active or intent!=runtime.intents.current_intent:return true
	if not exited:
		runtime.intents.abort_current(intent)
		return true
	_stationary_leisure_intent(intent)
	if runtime.intents.continue_intent(intent,intent):_begin_relaxing(intent)
	return true

func begin_talking() -> void:
	# The waiting IDLE participant also owns an independent current action.
	if _active == null:
		_active = Intent.new(Intent.Type.NONE, &"social", Vector2.ZERO,
			runtime.data.get_need(NeedType.Type.SOCIAL).get_priority(), false)
		var intent := _active
		if not runtime.intents.submit(intent) or _active != intent: return
	_active.interruptible = false
	_started_at = clock.total_minutes
	_next_conversation_recheck = _started_at + Balance.MIN_CONVERSATION_MINUTES
	runtime.data.activity = Activity.Type.TALKING
	if logger != null:
		logger.sync_activity(runtime.data)
		logger.info(EventLog.SOCIAL, "%s: начал разговор (SOCIAL=%d, priority=%d)" % [runtime.data.resident_name, runtime.data.get_need(NeedType.Type.SOCIAL).value, runtime.data.get_need(NeedType.Type.SOCIAL).get_priority()])
func _on_arrival(intent: Intent) -> void:
	if intent==_active and intent.reason_id==&"leisure":
		var uses: RefCounted=locations.get("uses")
		if not _leisure_place.is_empty() and uses!=null and uses.occupied_by(_leisure_place,runtime.data.id,Purpose.VISITOR):_begin_relaxing(intent)
		else:on_leisure_unavailable(intent)
		return
	if intent != _active or intent.reason_id != &"social": return
	if _option.has("venue_group"):intent.interruptible=false
	if not world.arrive(runtime.data.id, _option) and _active == intent: _finish()
func _on_minute(minute: int) -> void:
	if _active == null: return
	var activity = runtime.data.activity
	if _active.reason_id==&"leisure":
		if activity==Activity.Type.RELAXING and _leisure_started and minute-_started_at>=Balance.RELAX_DURATION_MINUTES:
			var fact := Result.new(self, "leisure.completed", str(_active.get_instance_id()), minute,
				[Result.resident(runtime.data, "actor")], {"mood": runtime.data.mood})
			_finish()
			leisure_completed.emit(fact)
		return
	if activity == Activity.Type.MOVING:
		if not world.valid_option(_option): _finish()
	elif activity == Activity.Type.TALKING:
		_recheck_conversation(minute)
	elif activity == Activity.Type.RELAXING:
		if minute - _started_at >= Balance.RELAX_DURATION_MINUTES: _finish()
func _on_intent_changed(intent: Intent) -> void:
	if _active != null and intent != _active:
		var previous:=_active
		_active = null
		_leisure_started=false
		_option = {}
		_release_leisure_place(previous)
		_log_relax_end(previous,true)
		if world != null and previous.reason_id==&"social": world.leave(runtime.data.id)
		social_ended.emit()
func _finish() -> void:
	var previous := _active
	if previous==null:return
	_active = null
	_leisure_started=false
	_option = {}
	_release_leisure_place(previous)
	_log_relax_end(previous, false)
	if previous != null and runtime.intents.pending_intent == previous: runtime.intents.pending_intent = Intent.new()
	if world != null and previous.reason_id==&"social": world.leave(runtime.data.id)
	social_ended.emit()
	if previous != null: runtime.intents.clear_completed(previous)
func _log_relax_end(intent: Intent, interrupted: bool) -> void:
	if intent != null and intent.reason_id == &"leisure" and logger != null:
		logger.info(EventLog.LEISURE, "%s: закончил отдыхать%s" % [runtime.data.resident_name, " (прервано)" if interrupted else ""])
func group_dissolved() -> void:
	if runtime.data.activity == Activity.Type.TALKING and world.group_of(runtime.data.id) == null: _finish()
func _exit_tree() -> void:
	var previous:=_active
	_active=null
	_release_leisure_place(previous)
	if is_instance_valid(world): world.leave(runtime.data.id)

func _recheck_conversation(minute: int) -> void:
	var elapsed := minute - _started_at
	if elapsed >= Balance.MAX_CONVERSATION_MINUTES:
		if logger != null: logger.debug(EventLog.SOCIAL, "%s: выходит — максимальная длительность" % runtime.data.resident_name)
		_finish()
		return
	if minute < _next_conversation_recheck: return
	_next_conversation_recheck = minute + Balance.CONVERSATION_RECHECK_MINUTES
	var current_priority: int = runtime.data.get_need(NeedType.Type.SOCIAL).get_priority()
	var important: bool = not runtime.data.is_visitor and runtime.decision.has_more_important_action(current_priority)
	var satisfied := current_priority < Balance.NEED_ACTION_THRESHOLD
	var voluntary := satisfied and rng.randf() < Balance.CONVERSATION_EXIT_CHANCE
	if logger != null:
		logger.debug(EventLog.SOCIAL, "%s: %s разговор (%d мин); более важное действие=%s; случайный выход=%s" % [runtime.data.resident_name, "завершает" if important or voluntary else "продолжает", elapsed, important, voluntary])
	if important or voluntary: _finish()
