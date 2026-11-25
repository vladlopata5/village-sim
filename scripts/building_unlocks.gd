extends RefCounted
## Settlement-owned discovery state. Only confirmed operation results enter here.
const T = preload("res://scripts/building_type.gd").Type
signal unlocked(type: int)
## Optional presentation observes a completed discovery, after gameplay listeners.
signal discovered(type: int)
const INITIAL = [T.HOME,T.FOOD,T.STORAGE,T.WELL,T.GATHERER_HUT,T.LUMBERJACK_HUT,T.QUARRY,T.CLAY_HUT,T.GAZEBO,T.FLOWERBED,T.DINING_HALL,T.BENCH]
const CONDITIONS = {"grain":T.FARM,"log":T.SAWMILL,"clay":T.POTTERY_WORKSHOP,"stone":T.STONEMASON_WORKSHOP,"sheaf":T.WINDMILL,"sheep":T.SHEPHERD_HUT,"wool":T.WEAVER_WORKSHOP,"cloth":T.TAILOR_WORKSHOP}
const PROGRESS_DRIVER_TYPES = [T.FARM,T.SAWMILL,T.POTTERY_WORKSHOP,T.STONEMASON_WORKSHOP,T.WINDMILL,T.WEAVER_WORKSHOP,T.TAILOR_WORKSHOP]
const LIMITS = {"log":10,"clay":5,"stone":5}
const ConfirmedResult=preload("res://scripts/confirmed_game_result.gd")
var _discovery_results: Dictionary={} # At most the eight existing unlocks.
var _opened: Dictionary = {}
var _totals: Dictionary = {}
var _seen: Dictionary = {}
var resident_active: Callable # Must confirm the exact resident instance in the current settlement.
var _commit_depth := 0
var _notifications: Array[Dictionary] = []
var _publishing := false
func is_unlocked(type: int) -> bool: return type in INITIAL or _opened.has(type)
static func identity(person: RefCounted) -> Dictionary:
	return {"actor":{"kind":"resident","id":person.id},"identity":person.event_text_projection(),"instance":person.get_instance_id()}
func observe(kind: String, operation: String, person: RefCounted, amount: int, minute: int, actor_snapshot: Dictionary = {}) -> void:
	if not CONDITIONS.has(kind) or operation.is_empty() or person==null or amount<=0 or minute<0:return
	var type: int=CONDITIONS[kind]
	if is_unlocked(type):return
	var receipts: Dictionary=_seen.get(kind,{})
	if receipts.has(operation):return
	receipts[operation]=true;_seen[kind]=receipts
	var limit: int=LIMITS.get(kind,1)
	var previous: int=_totals.get(kind,0)
	var total: int=previous+mini(amount,limit-previous)
	_totals[kind]=total
	if total<int(LIMITS.get(kind,1)):return
	var proof: Dictionary=identity(person) if actor_snapshot.is_empty() else actor_snapshot.duplicate(true)
	_commit_depth+=1
	# Commit gameplay before any callback, including optional storytelling.
	_opened[type]={"type":type,"operation":operation,"minute":minute,"actor":proof.actor,"identity":proof.identity,"instance":proof.instance,"occurrence_id":"building.unlock:%d"%type}
	_discovery_results[type]=ConfirmedResult.new(self,"building.unlocked",_opened[type].occurrence_id,minute,[{"role":"actor","id":proof.actor.id,"instance":proof.instance}],{"building_type":type,"operation":operation})
	_seen.erase(kind)
	_totals.erase(kind)
	var notice: Dictionary={"type":type,"reward_store":null}
	_notifications.append(notice)
	notice.reward_store=_commit_progress_driver(person,_opened[type])
	_commit_depth-=1
	_publish()

func _reward_actor_current(person: RefCounted, record: Dictionary) -> bool:
	return person!=null and person.id==record.actor.id and person.get_instance_id()==record.instance and resident_active.is_valid() and resident_active.call(person)

func _commit_progress_driver(person: RefCounted, record: Dictionary) -> RefCounted:
	if record.type not in PROGRESS_DRIVER_TYPES or not _reward_actor_current(person,record):return null
	var minute: int=record.minute
	var moodlet: Dictionary={"id":"progress_driver","type":"progress_driver","created_minute":minute,"expires_at_minute":minute+1440,"source_occurrence_id":"discovery:"+record.occurrence_id.sha256_text(),"context":{"display_name":"Двигатель прогресса"},"modifiers":[{"channel":"mood.offset","value":10},{"channel":"xp_double_chance","chance":0.5}]}
	var store: RefCounted=person.moodlets
	var prepared: Dictionary=store.prepare_add(moodlet)
	if prepared.is_empty() or person.moodlets!=store or not _reward_actor_current(person,record):return null
	store._apply_event_add(prepared)
	return store

func discovery_result(type: int) -> RefCounted:
	return _discovery_results.get(type)

func discovery(type: int) -> Dictionary:
	return _opened.get(type,{}).duplicate(true)

func _publish() -> void:
	if _publishing or _commit_depth>0:return
	_publishing=true
	# Nested results commit immediately, but notifications retain commit order.
	while not _notifications.is_empty():
		var notice: Dictionary=_notifications.pop_front()
		var type: int=notice.type
		unlocked.emit(type)
		if notice.reward_store!=null:notice.reward_store.changed.emit("progress_driver")
		discovered.emit(type)
	_publishing=false

func snapshot() -> Dictionary:
	return {"schema_version":2,"opened":_opened.duplicate(true),"totals":_totals.duplicate(true),"seen":_seen.duplicate(true)}
