extends Node
## One active player command per resident. Reuses forced_interrupt cleanup.
const Command = preload("res://scripts/player_command.gd")
const Intent = preload("res://scripts/resident_intent.gd")
const Activity = preload("res://scripts/resident_activity.gd")
const EventLog = preload("res://scripts/game_logger.gd")
var logger: EventLog
var active_command: Command
var _data: RefCounted
var _intents: Node
var _intent: Intent
var _next_id := 1
func setup(data: RefCounted, intents: Node) -> void:
	_data = data
	_intents = intents
	intents.intent_completed.connect(_on_completed)
func move_to(destination: Vector2) -> bool:
	if not destination.is_finite(): return false
	return publish_move(stage_move(destination))

func stage_move(destination: Vector2, initial_route_budget: RefCounted = null) -> Dictionary:
	var replaced := active_command != null
	if replaced: active_command.state = Command.State.CANCELLED
	active_command = Command.new(StringName("%s_command_%d" % [_data.id, _next_id]), _data.id, destination)
	_next_id += 1
	_intent = Intent.new(Intent.Type.MOVE_TO, &"player_move", destination, 0, true)
	_intent.initial_route_budget = initial_route_budget
	return {"intent":_intent,"previous":_intents.stage_player_intent(_intent),"replaced":replaced}

func publish_move(order: Dictionary) -> bool:
	var intent: Intent = order.intent
	if _intent != intent: return false
	if logger != null:
		if order.replaced: logger.info(EventLog.PLAYER, "%s: приказ MOVE_TO отменён — заменён новым приказом" % _data.resident_name)
		logger.info(EventLog.PLAYER, "%s: приказ MOVE_TO → %s" % [_data.resident_name, intent.target_position])
		logger.debug(EventLog.PLAYER, "%s: прервано %s из-за PlayerCommand" % [_data.resident_name, Activity.Type.keys()[_data.activity]])
	# Listener ownership is established before a synchronous arrival at the same point.
	var accepted: bool = _intents.publish_player_intent(intent,order.previous)
	if accepted and _intent==intent: preload("res://scripts/operation_event_start.gd").announce(_intents.get_parent(),intent,"PLAYER_MOVE")
	if logger != null: logger.sync_activity(_data)
	return accepted
func _on_completed(intent: Intent) -> void:
	if intent != _intent or active_command == null: return
	active_command.state = Command.State.COMPLETED
	active_command = null
	_intent = null
	if logger != null: logger.info(EventLog.PLAYER, "%s: приказ MOVE_TO выполнен" % _data.resident_name)

func cancel_current() -> void:
	if active_command == null: return
	var previous = _intent
	active_command.state = Command.State.CANCELLED
	active_command = null
	_intent = null
	_intents.cancel_player_intent(previous)
	if logger != null: logger.info(EventLog.PLAYER, "%s: MOVE_TO отменён — цель недоступна" % _data.resident_name)
