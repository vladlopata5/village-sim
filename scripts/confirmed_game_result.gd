extends RefCounted
## Read-only receipt of one existing domain result; no dispatcher or history.
var _data: Dictionary
var _readers: Array[WeakRef] = []

func _init(source: Object, kind: String, occurrence_id: String, minute: int, participants: Array, context: Dictionary) -> void:
	_data={"type":kind,"occurrence_id":occurrence_id,"source_instance":source.get_instance_id(),"minute":minute,"time_known":minute>=0,"participants":participants.duplicate(true),"context":context.duplicate(true)}
	# Qualify the existing ID by its real producer; no new counter or RNG.
	_data["id"]=JSON.stringify([kind,_data.source_instance,occurrence_id])
	_freeze(_data)

static func resident(person: RefCounted, role: String) -> Dictionary:
	return {"role":role,"id":String(person.id),"instance":person.get_instance_id()}

static func _freeze(value: Variant) -> void:
	if value is Dictionary:
		for item in value.values():_freeze(item)
		value.make_read_only()
	elif value is Array:
		for item in value:_freeze(item)
		value.make_read_only()

func snapshot() -> Dictionary:
	return _data.duplicate(true) # Each subscriber receives its own editable copy.

func belongs_to(source: Object) -> bool:
	return is_instance_valid(source) and source.get_instance_id()==_data.source_instance

func active_resident(role: String, registry: RefCounted) -> RefCounted:
	if registry==null:return null
	for person in _data.participants:
		if person.role!=role or person.instance==0:continue
		var current: RefCounted=registry.get_resident(person.id)
		if current!=null and current.get_instance_id()==person.instance and registry.is_resident_active(current):return current
	return null # Never substitute a new resident with the same public ID.

func take_once(reader: Object) -> bool:
	if not is_instance_valid(reader) or (reader is Node and reader.is_queued_for_deletion()):return false
	_readers=_readers.filter(func(reader_ref):return reader_ref.get_ref()!=null)
	for reader_ref in _readers:
		if reader_ref.get_ref()==reader:return false
	_readers.append(weakref(reader)) # Reserve before the consumer can call back into gameplay.
	return true
