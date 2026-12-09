extends RefCounted
## Explicitly called daytime channel. World subscriptions belong to its caller.
const Result=preload("res://scripts/confirmed_game_result.gd")
const Data=preload("res://scripts/event_store_data.gd")
const Facts=preload("res://scripts/event_facts.gd")
const Choice=preload("res://scripts/weighted_choice.gd")
const Needs=preload("res://scripts/need_type.gd").Type
const Traits=preload("res://scripts/trait_type.gd").Type
const Activity=preload("res://scripts/resident_activity.gd").Type
const Clock=preload("res://scripts/game_time.gd")
const Family=preload("res://scripts/resident_family.gd")
signal event_committed(context: Dictionary,receipt: Result)
signal processing_finished
# One receipt-consumer identity for this channel, even across processor instances.
# No facts/IDs are retained here: receipts hold only a weak reference to the token.
static var _consumer:=RefCounted.new()
static var _busy:=false
var rng:=RandomNumberGenerator.new()
var _registry_ref: WeakRef
var _registry: RefCounted:
	get:return _registry_ref.get_ref() if _registry_ref!=null else null
var _clock: WeakRef
var _director: RefCounted

func _init() -> void:rng.randomize()
func setup(registry: RefCounted,clock: Node,director: RefCounted = null) -> void:
	assert(_registry==null or _registry==registry,"One world per processor")
	_registry_ref=weakref(registry);_clock=weakref(clock)
	_director = director
func _minute() -> int:
	var clock: Node=_clock.get_ref() if _clock!=null else null
	return clock.total_minutes if is_instance_valid(clock) else -1
func is_processing() -> bool: return _busy
func handle(fact: Result,admission: float,story: Array=[],background: Array=[],story_guard: Callable=Callable(),story_info: Dictionary={}) -> Dictionary:
	if fact==null or _registry==null or _minute()<0 or not is_finite(admission) or admission<0 or admission>1:return {"status":"invalid_input"}
	if not fact.take_once(_consumer):return {"status":"duplicate"}
	if _busy:return {"status":"reentrant_suppressed"} # Consume, never queue effect-generated results.
	_busy=true
	var result:=_run(fact,admission,story,background,story_guard,story_info)
	_busy=false
	processing_finished.emit()
	return result
func _run(fact: Result,admission: float,story: Array,background: Array,story_guard: Callable,story_info: Dictionary) -> Dictionary:
	var snapshot:=fact.snapshot();var minute:=_minute()
	if not snapshot.time_known or snapshot.minute>minute:return {"status":"invalid_fact_time"}
	var roll:=rng.randf() # Exactly one gate, including 0% and 100%.
	if admission==0 or (admission<1 and roll>=admission):return {"status":"not_admitted"}
	if not Data.json_value(story) or not Data.json_value(background):return {"status":"invalid_definition"}
	var stories:=story.duplicate(true);var backgrounds:=background.duplicate(true);var ids: Dictionary={}
	for definition in stories+backgrounds:
		if not valid_definition(definition) or ids.has(definition.id):return {"status":"invalid_definition"}
		ids[definition.id]=true
	var options := _eligible(fact,snapshot,stories)
	var selected: Dictionary = {}
	var source := "story"
	if not options.is_empty():
		selected = _pick_event(options)
		if snapshot.type == "social.resolved":
			var chance: float = story_info.get("social_event_chance", 1.0)
			if chance <= 0.0 or (chance < 1.0 and rng.randf() >= chance): selected = {}
	if selected.is_empty():
		options = _eligible(fact,snapshot,backgrounds)
		if options.is_empty(): return {"status":"no_match"}
		source = "background"
		selected = _pick_event(options)
		var chance: float = selected.get("chance", 1.0)
		if chance <= 0.0 or (chance < 1.0 and rng.randf() >= chance): return {"status":"no_match"}
	var outcome:=_commit(fact,snapshot,selected,minute,source,story_info,story_guard if source=="story" else Callable())
	outcome["source"]=source
	return outcome

func _pick_event(options: Array) -> Dictionary:
	# Reuse the ordinary positive-weight picker; there is no empty/none ticket.
	var maximum := 0.0
	for option in options: maximum = maxf(maximum,option.option_weight)
	for option in options: option.option_weight /= maximum
	return Choice.pick(options,rng).definition

func _eligible(fact: Result,snapshot: Dictionary,definitions: Array) -> Array:
	var result: Array=[]
	for definition in definitions:
		if definition.trigger==snapshot.type and definition.get("weight",1)>0 and _matches(fact,snapshot,definition.get("conditions",[])):
			result.append({"option_weight":float(definition.get("weight",1)),"definition":definition})
	return result

static func valid_definition(value: Variant) -> bool:
	if not value is Dictionary or not Data.only_keys(value,["id","trigger","weight","conditions","effects","title","chance","speaker"]):return false
	if not Data.text(value.get("id")) or not Data.text(value.get("trigger")) or not Data.number(value.get("weight",1)) or value.get("weight",1)<0:return false
	if value.has("title") and not Data.text(value.title): return false
	if value.has("speaker") and (not Data.text(value.speaker) or not value.speaker.begins_with("story.") or not value.speaker.trim_prefix("story.").is_valid_identifier()): return false
	var chance: Variant = value.get("chance", 1.0)
	if not Data.number(chance) or chance < 0.0 or chance > 1.0: return false
	if not value.get("conditions",[]) is Array or not value.get("effects",[]) is Array:return false
	for condition in value.get("conditions",[]):
		if not condition is Dictionary or not Data.only_keys(condition,["role","field","op","value"]):return false
		if not Data.text(condition.get("field")) or not condition.has("value") or condition.get("op") not in ["eq","gte","lte","has"]:return false
		if condition.value is Array or condition.value is Dictionary:return false
		if condition.op in ["gte","lte"] and not Data.number(condition.value):return false
		var field: String=condition.field
		if field in ["pair.link_level", "pair.romantic_status", "pair.can_form", "pair.has_bond"]:
			if value.trigger != "social.resolved" or condition.has("role"): return false
			match field:
				"pair.link_level":
					if condition.op not in ["eq", "lte", "gte"] or not Data.integer(condition.value) or absi(int(condition.value)) > 3: return false
				"pair.romantic_status":
					if condition.op != "eq" or condition.value not in Family.Romance: return false
				"pair.can_form", "pair.has_bond":
					if condition.op != "eq" or condition.value != true: return false
			continue
		if field in ["moodlets","participant_moodlets"]:
			if condition.op != "has" or not Data.text(condition.value): return false
			if field == "moodlets" and not Data.text(condition.get("role")): return false
			if field == "participant_moodlets" and condition.has("role"): return false
			continue
		if condition.has("role"):
			if not Data.text(condition.role):return false
			if field not in ["mood","activity","traits"] and not (field.begins_with("need.") and field.trim_prefix("need.").to_upper() in Needs):return false
		elif field not in ["type","minute"] and not (field.begins_with("context.") and field.split(".").size()<=3 and Array(field.split(".")).all(func(key):return key.is_valid_identifier())):return false
	var has_pair_opinions := false
	var has_romantic_effect := false
	var state_fields := {}
	for effect in value.get("effects",[]):
		if not effect is Dictionary or _has_chance(effect): return false
		if effect.get("op") == "romance.set":
			if has_romantic_effect or value.trigger != "social.resolved" or not Data.only_keys(effect, ["op", "status"]): return false
			if effect.get("status") not in Family.Romance: return false
			has_romantic_effect = true
			continue
		if effect.get("op") == "opinion.pair_delta":
			if has_pair_opinions or value.trigger != "social.resolved" or not Data.only_keys(effect, ["op", "delta", "direction"]): return false
			if not Data.integer(effect.get("delta")) or effect.delta == 0 or effect.delta < -100 or effect.delta > 100: return false
			if effect.get("direction", "both") not in ["both", "actor", "other"]: return false
			has_pair_opinions = true
			continue
		if effect.get("op") in ["state.increment", "state.mark_day"]:
			var daily: bool = effect.op == "state.mark_day"
			if not Data.only_keys(effect, ["op", "field"] if daily else ["op", "field", "amount"]): return false
			if not Data.text(effect.get("field")): return false
			if not daily and (not Data.integer(effect.get("amount")) or effect.amount == 0): return false
			if state_fields.has(effect.op) or effect.field in state_fields.values(): return false
			state_fields[effect.op] = effect.field
			continue
		if effect.get("op") == "moodlet.remove_type":
			if not Data.only_keys(effect,["op","owner","definition"]) or not Data.text(effect.get("owner")) or not Data.text(effect.get("definition")): return false
			continue
		if effect.get("op") != "moodlet.add" or not Data.text(effect.get("owner")): return false
		var allowed: Array=["op","owner","target","tags","context","context_from_result"]
		allowed.append_array(["definition","duration_minutes","modifiers","keep_longer"])
		if not Data.only_keys(effect,allowed) or not effect.get("context_from_result",false) is bool:return false
		if not effect.get("keep_longer",false) is bool: return false
		if effect.has("target") and not Data.text(effect.target):return false
		if not Data.text(effect.get("definition")) or not Data.integer(effect.get("duration_minutes")) or effect.duration_minutes<=0:return false
	return true
static func _has_chance(value: Variant) -> bool:
	if value is Dictionary:
		if value.has("chance"):return true
		for item in value.values():
			if _has_chance(item):return true
	elif value is Array:
		for item in value:
			if _has_chance(item):return true
	return false
func _matches(fact: Result,snapshot: Dictionary,conditions: Array) -> bool:
	return matches_conditions(fact, snapshot, conditions, _registry)

static func matches_conditions(fact: Result,snapshot: Dictionary,conditions: Array, registry: RefCounted) -> bool:
	for condition in conditions:
		var known:=true;var value: Variant
		if condition.field.begins_with("pair."):
			var first := fact.active_resident("actor", registry)
			var second := fact.active_resident("other", registry)
			if first == null or second == null or first == second: return false
			match condition.field:
				"pair.link_level": value = registry.social_links.get_level(first, second)
				"pair.romantic_status": value = Family.Romance.keys()[registry.family.romantic_status(first, second)]
				"pair.can_form": value = registry.family.can_set_romantic_status(first, second, Family.Romance.PARTNERS)
				"pair.has_bond": value = registry.family.romantic_status(first,second) != Family.Romance.NONE
		elif condition.field == "participant_moodlets":
			var present := false
			for identity in snapshot.participants:
				var participant := fact.active_resident(identity.role,registry)
				if participant != null and participant.moodlets.has_type(condition.value,participant.moodlets.current_minute()):
					present = true
					break
			if not present: return false
			continue
		elif condition.has("role"):
			var person:=fact.active_resident(condition.role,registry)
			if person==null:return false
			if condition.field == "moodlets":
				if not person.moodlets.has_type(condition.value,person.moodlets.current_minute()): return false
				continue
			match condition.field:
				"mood":value=person.mood
				"activity":value=Activity.keys()[person.activity]
				"traits":value=person.traits.map(func(trait_id):return Traits.keys()[trait_id])
				_:value=person.get_need(Needs[condition.field.trim_prefix("need.").to_upper()]).value
		else:
			value=snapshot
			for key in condition.field.split("."):
				if not value is Dictionary or not value.has(key):known=false;break
				value=value[key]
		if not known:return false
		match condition.op:
			"eq":
				if value!=condition.value:return false
			"has":
				if not value is Array or not value.has(condition.value):return false
			"gte","lte":
				if not Data.number(value) or (value<condition.value if condition.op=="gte" else value>condition.value):return false
	return true
func _event_context(fact: Result,snapshot: Dictionary,definition: Dictionary,source: String,story_info: Dictionary,token: String,minute: int) -> Dictionary:
	var people: Array=[]
	for identity in snapshot.participants:
		var person:=fact.active_resident(identity.role,_registry)
		people.append({"role":identity.role,"id":identity.id,"instance":identity.instance,"name":String(person.resident_name) if person!=null else String(identity.id)})
	var story: Dictionary={}
	if source=="story":
		for key in ["definition_id","instance_id"]:
			if Data.text(story_info.get(key)):story[key]=story_info[key]
		for effect in definition.get("effects",[]):
			for role in [effect.get("owner",""),effect.get("target","")]:
				if not role.begins_with("story."):continue
				var person:=_effect_resident(fact,role,story_info)
				if person==null or people.any(func(row):return row.instance==person.get_instance_id()):continue
				var identity:=Result.resident(person,role)
				identity["name"]=person.resident_name
				people.append(identity)
	var context: Dictionary={"event_id":token,"definition_id":definition.id,"source":source,"result_type":snapshot.type,"result_id":snapshot.id,"minute":snapshot.minute,"execution_minute":minute,"participants":people,"context":snapshot.context.duplicate(true) if Facts.plain(snapshot.context) else {},"story":story}
	if definition.has("title"): context["event_title"] = definition.title
	if source == "story" and definition.has("speaker"):
		var speaker := _effect_resident(fact,definition.speaker,story_info)
		if speaker != null:
			var author := Result.resident(speaker,"speaker")
			author["name"] = speaker.resident_name
			context["speaker"] = author
	Result._freeze(context) # Reuse the receipt's recursive JSON protection, not a second context system.
	return context

func _effect_resident(fact: Result, role: String, story_info: Dictionary) -> RefCounted:
	if not role.begins_with("story."): return fact.active_resident(role,_registry)
	var identity: Dictionary=story_info.get("roles",{}).get(role.trim_prefix("story."),{})
	if identity.is_empty():return null
	var person: RefCounted=_registry.get_resident(identity.id)
	return person if person!=null and _registry.is_resident_active(person) and person.get_instance_id()==identity.instance else null

func _prepare_pair_opinions(fact: Result, delta: int, direction: String) -> Dictionary:
	var first := fact.active_resident("actor", _registry)
	var second := fact.active_resident("other", _registry)
	if first == null or second == null: return {}
	var link: Dictionary = _registry.social_links.get_link(first, second)
	if link.is_empty(): return {}
	var left: Dictionary = first._prepare_opinion_change(second.id, delta if direction != "other" else 0, false)
	var right: Dictionary = second._prepare_opinion_change(first.id, delta if direction != "actor" else 0, false)
	return {"first": first, "second": second, "revision": link.revision, "delta": delta, "direction": direction,
		"before": Vector2i(left.before, right.before), "after": Vector2i(left.after, right.after)}

func _commit(fact: Result,snapshot: Dictionary,definition: Dictionary,minute: int,source: String,story_info: Dictionary,guard: Callable=Callable()) -> Dictionary:
	if not guard.is_null() and (not guard.is_valid() or not guard.call(definition)):return {"status":"prepare_failed"}
	var token:=JSON.stringify(["day",snapshot.id,definition.id]);var writes: Array=[];var destinations: Dictionary={}
	# Capture only factual display data before effect preparation and final validations.
	var context:=_event_context(fact,snapshot,definition,source,story_info,token,minute)
	var effects: Array=definition.get("effects",[])
	var effect_story: Dictionary=story_info if source=="story" and guard.is_valid() else {}
	var opinions: Dictionary = {}
	var romance: Dictionary = {}
	var state_writes: Dictionary = {}
	var removals: Array = []
	for effect in effects:
		if effect.op in ["state.increment", "state.mark_day"]:
			if _director == null or effect_story.is_empty(): return {"status":"prepare_failed"}
			var prepared: Dictionary
			if effect.op == "state.mark_day":
				@warning_ignore("integer_division")
				var day: int = int(snapshot.minute) / Clock.MINUTES_PER_DAY
				prepared = _director.prepare_state_day(effect_story.instance_id, effect.field, day)
			else:
				prepared = _director.prepare_state_increment(effect_story.instance_id, effect.field, int(effect.amount))
			if prepared.is_empty(): return {"status":"prepare_failed"}
			state_writes[effect.op] = prepared
			continue
		if effect.op == "romance.set":
			romance = {"first": fact.active_resident("actor", _registry), "second": fact.active_resident("other", _registry),
				"next": Family.Romance[effect.status]}
			continue
		if effect.op == "opinion.pair_delta":
			opinions = _prepare_pair_opinions(fact, int(effect.delta), effect.get("direction", "both"))
			if opinions.is_empty(): return {"status":"prepare_failed"}
			continue
		var person := _effect_resident(fact, effect.owner, effect_story)
		if person==null:return {"status":"prepare_failed"}
		var target: RefCounted=_effect_resident(fact,effect.target,effect_story) if effect.has("target") else null
		if effect.has("target") and target==null:return {"status":"prepare_failed"}
		var store: RefCounted=person.moodlets
		if effect.op == "moodlet.remove_type":
			var entries: Array = store.active(minute,{"type":effect.definition})
			var key := "%d:%s" % [store.get_instance_id(),effect.definition]
			if entries.is_empty() or destinations.has(key): return {"status":"prepare_failed"}
			destinations[key] = true
			removals.append({"person":person,"role":effect.owner,"store":store,"type":effect.definition,"entries":entries})
			continue
		var target_ref: Variant=null
		if target!=null:target_ref={"kind":"resident","id":target.id}
		if not effect.get("context",{}) is Dictionary:return {"status":"prepare_failed"}
		var effect_context: Dictionary=effect.get("context",{}).duplicate(true)
		if effect.get("context_from_result",false):effect_context.merge(snapshot.context,true)
		var raw: Dictionary={"id":effect.definition,"type":effect.definition,"created_minute":minute,"source_occurrence_id":token,"tags":effect.get("tags",[]),"context":effect_context,"target":target_ref}
		if effect.get("keep_longer",false): raw["keep_longer"] = true
		var duration: int=int(effect.duration_minutes)
		if duration>9223372036854775807-minute:return {"status":"prepare_failed"}
		raw.merge({"expires_at_minute":minute+duration,"modifiers":effect.get("modifiers",[])})
		var previous: Dictionary=store.get_entry(raw.id)
		var prepared: Dictionary=store.prepare_add(raw)
		var key: String=str(store.get_instance_id())+":"+raw.id
		if prepared.is_empty() or destinations.has(key):return {"status":"prepare_failed"}
		destinations[key]=true
		writes.append({"person":person,"role":effect.owner,"target":target,"target_role":effect.get("target",""),"store":store,"raw":raw,"prepared":prepared,"previous":previous})
	# Reuse the stores' two-phase contract. No effect callbacks before all checks.
	for write in writes:
		if write.store.prepare_add(write.raw)!=write.prepared:return {"status":"prepare_failed"}
	if not _matches(fact,snapshot,definition.get("conditions",[])):return {"status":"prepare_failed"}
	if _minute()!=minute:return {"status":"prepare_failed"}
	for write in writes:
		if _effect_resident(fact,write.role,effect_story)!=write.person or (write.target!=null and _effect_resident(fact,write.target_role,effect_story)!=write.target):return {"status":"prepare_failed"}
		if write.person.moodlets!=write.store or write.store.get_entry(write.raw.id)!=write.previous:return {"status":"prepare_failed"}
	for removal in removals:
		if _effect_resident(fact,removal.role,effect_story) != removal.person or removal.person.moodlets != removal.store: return {"status":"prepare_failed"}
		if removal.store.active(minute,{"type":removal.type}) != removal.entries: return {"status":"prepare_failed"}
	# A selected story must still own these actors after effect preparation.
	if not guard.is_null() and (not guard.is_valid() or not guard.call(definition)):return {"status":"prepare_failed"}
	if not opinions.is_empty() and _prepare_pair_opinions(fact, opinions.delta, opinions.direction) != opinions: return {"status":"prepare_failed"}
	for op in state_writes:
		var increment: Dictionary = state_writes[op]
		var confirmed: Dictionary
		if op == "state.mark_day":
			confirmed = _director.prepare_state_day(increment.instance_id, increment.field, increment.amount)
		else:
			confirmed = _director.prepare_state_increment(increment.instance_id, increment.field, increment.amount)
		if confirmed != increment: return {"status":"prepare_failed"}
	var romance_receipt: Result
	if not romance.is_empty():
		if not _registry.family.can_set_romantic_status(romance.first, romance.second, romance.next): return {"status":"prepare_failed"}
		romance_receipt = _registry.family._apply_romance(romance.first,romance.second,romance.next,minute,effect_story.get("instance_id",""))
	# Silent writes precede all opinion, relationship and store observers.
	for write in writes:write.store._apply_event_add(write.prepared)
	for removal in removals: removal.store._apply_remove_entries(removal.entries.map(func(entry): return entry.id))
	for increment in state_writes.values(): _director._apply_state_increment(increment)
	if not opinions.is_empty():
		_registry.social_links._apply_pair_opinions(opinions.first, opinions.second, minute, opinions.before, opinions.after)
	for write in writes:write.store.changed.emit(write.prepared.id)
	for removal in removals:
		for entry in removal.entries: removal.store.changed.emit(entry.id)
	if romance_receipt != null: _registry.family._publish_romance(romance_receipt)
	event_committed.emit(context,fact) # Optional presentation happens only after the complete gameplay commit.
	return {"status":"completed","event_id":token,"definition_id":definition.id,"minute":minute,"context":context}
