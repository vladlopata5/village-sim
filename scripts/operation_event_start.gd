extends RefCounted
## A once-only receipt lives on the progress owner, not in a global history.
## A replacement worker reads the same receipt from a batch/tree/deposit.
static var _sequence := 0
var id: String
var epoch := 0
var owner: WeakRef
var submitted := false
var outcome: Dictionary = {}

static func carry(previous: Object, next: Object) -> void:
	if is_instance_valid(previous) and is_instance_valid(next) and previous.has_meta(&"event_operation_start"):
		next.set_meta(&"event_operation_start",previous.get_meta(&"event_operation_start"))

static func capture(source: Object, generation: int = 0) -> RefCounted:
	if not is_instance_valid(source) or generation < 0:return null
	if source is Node and (not source.is_inside_tree() or source.is_queued_for_deletion()):return null
	var previous: RefCounted=source.get_meta(&"event_operation_start") if source.has_meta(&"event_operation_start") else null
	if previous!=null:
		if previous.epoch>generation:return null # A stale phase cannot reopen an old receipt.
		if previous.epoch==generation:return previous
	var receipt=load("res://scripts/operation_event_start.gd").new()
	_sequence+=1
	receipt.id="operation:%d"%_sequence
	receipt.epoch=generation
	receipt.owner=weakref(source)
	source.set_meta(&"event_operation_start",receipt)
	return receipt

func is_owner_live() -> bool:
	var source: Object=owner.get_ref()
	return is_instance_valid(source) and (not source is Node or (source.is_inside_tree() and not source.is_queued_for_deletion()))

static func announce(runtime: Node, source: Object, kind: String, generation: int = 0, parameters: Dictionary = {}) -> void:
	if not is_instance_valid(runtime) or not runtime.has_method("begin_operation"):return
	runtime.begin_operation(source,kind,generation,parameters)
