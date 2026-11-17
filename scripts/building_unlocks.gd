extends RefCounted
## Settlement-owned discovery state. Only confirmed operation results enter here.
const T = preload("res://scripts/building_type.gd").Type
signal ready(type: int)
@warning_ignore("unused_signal") # Published by the event executor after its transaction.
signal unlocked(type: int)
const INITIAL = [T.HOME,T.FOOD,T.STORAGE,T.WELL,T.GATHERER_HUT,T.LUMBERJACK_HUT,T.QUARRY,T.CLAY_HUT,T.GAZEBO,T.FLOWERBED,T.DINING_HALL,T.BENCH]
const CONDITIONS = {"grain":T.FARM,"log":T.SAWMILL,"clay":T.POTTERY_WORKSHOP,"stone":T.STONEMASON_WORKSHOP,"sheaf":T.WINDMILL,"sheep":T.SHEPHERD_HUT,"wool":T.WEAVER_WORKSHOP,"cloth":T.TAILOR_WORKSHOP}
const LIMITS = {"log":10,"clay":5,"stone":5}
var _opened: Dictionary = {}
var _totals: Dictionary = {}
var _seen: Dictionary = {}
var _pending: Dictionary = {}
func is_unlocked(type: int) -> bool: return type in INITIAL or _opened.has(type)
static func identity(person: RefCounted) -> Dictionary:
	return {"actor":{"kind":"resident","id":person.id},"identity":person.event_text_projection(),"instance":person.get_instance_id()}
func observe(kind: String, operation: String, person: RefCounted, amount: int, minute: int, actor_snapshot: Dictionary = {}) -> void:
	if not CONDITIONS.has(kind) or operation.is_empty() or person==null or amount<=0 or minute<0:return
	var type: int=CONDITIONS[kind]
	if is_unlocked(type) or _pending.has(type):return
	var receipts: Dictionary=_seen.get(kind,{})
	if receipts.has(operation):return
	receipts[operation]=true;_seen[kind]=receipts
	var limit: int=LIMITS.get(kind,1)
	var previous: int=_totals.get(kind,0)
	var total: int=previous+mini(amount,limit-previous)
	_totals[kind]=total
	if total<int(LIMITS.get(kind,1)):return
	var proof: Dictionary=identity(person) if actor_snapshot.is_empty() else actor_snapshot.duplicate(true)
	_pending[type]={"type":type,"operation":operation,"minute":minute,"actor":proof.actor,"identity":proof.identity,"instance":proof.instance,"occurrence_id":"building.unlock:%d"%type}
	ready.emit(type)
func pending(type: int) -> Dictionary:return _pending.get(type,{}).duplicate(true)
func prepare_unlock(type: int, occurrence: String) -> Dictionary:
	var proof:=pending(type)
	return proof if not is_unlocked(type) and proof.get("occurrence_id")==occurrence else {}
func commit_unlock(proof: Dictionary) -> bool:
	if proof.is_empty() or prepare_unlock(proof.type,proof.occurrence_id)!=proof:return false
	_opened[proof.type]=proof.duplicate(true);_pending.erase(proof.type)
	for kind in CONDITIONS:
		if CONDITIONS[kind]==proof.type:_seen.erase(kind);_totals.erase(kind)
	return true # Caller publishes unlocked only after the whole event commits.
func snapshot() -> Dictionary:
	return {"schema_version":1,"opened":_opened.duplicate(true),"totals":_totals.duplicate(true),"seen":_seen.duplicate(true),"pending":_pending.duplicate(true)}
