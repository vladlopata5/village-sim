extends RefCounted
## Explicitly called daytime channel. World subscriptions belong to its caller.
const Result=preload("res://scripts/confirmed_game_result.gd")
const Data=preload("res://scripts/event_store_data.gd")
const Text=preload("res://scripts/event_text_renderer.gd")
const Choice=preload("res://scripts/weighted_choice.gd")
const Needs=preload("res://scripts/need_type.gd").Type
const Traits=preload("res://scripts/trait_type.gd").Type
const Activity=preload("res://scripts/resident_activity.gd").Type
signal resident_message(resident_id: String,resident_name: String,text: String)
# One receipt-consumer identity for this channel, even across processor instances.
# No facts/IDs are retained here: receipts hold only a weak reference to the token.
static var _consumer:=RefCounted.new()
static var _busy:=false
var rng:=RandomNumberGenerator.new()
var _registry_ref: WeakRef
var _registry: RefCounted:
	get:return _registry_ref.get_ref() if _registry_ref!=null else null
var _clock: WeakRef

func _init() -> void:rng.randomize()
func setup(registry: RefCounted,clock: Node) -> void:
	assert(_registry==null or _registry==registry,"One world per processor")
	_registry_ref=weakref(registry);_clock=weakref(clock)
func _minute() -> int:
	var clock: Node=_clock.get_ref() if _clock!=null else null
	return clock.total_minutes if is_instance_valid(clock) else -1
func handle(fact: Result,admission: float,story: Array=[],background: Array=[],story_guard: Callable=Callable()) -> Dictionary:
	if fact==null or _registry==null or _minute()<0 or not is_finite(admission) or admission<0 or admission>1:return {"status":"invalid_input"}
	if not fact.take_once(_consumer):return {"status":"duplicate"}
	if _busy:return {"status":"reentrant_suppressed"} # Consume, never queue effect-generated results.
	_busy=true
	var result:=_run(fact,admission,story,background,story_guard)
	_busy=false
	return result
func _run(fact: Result,admission: float,story: Array,background: Array,story_guard: Callable) -> Dictionary:
	var snapshot:=fact.snapshot();var minute:=_minute()
	if not snapshot.time_known or snapshot.minute>minute:return {"status":"invalid_fact_time"}
	var roll:=rng.randf() # Exactly one gate, including 0% and 100%.
	if admission==0 or (admission<1 and roll>=admission):return {"status":"not_admitted"}
	if not Data.json_value(story) or not Data.json_value(background):return {"status":"invalid_definition"}
	var stories:=story.duplicate(true);var backgrounds:=background.duplicate(true);var ids: Dictionary={}
	for definition in stories+backgrounds:
		if not valid_definition(definition) or ids.has(definition.id):return {"status":"invalid_definition"}
		ids[definition.id]=true
	var options:=_eligible(fact,snapshot,stories);var source: String="story"
	if options.is_empty():options=_eligible(fact,snapshot,backgrounds);source="background"
	if options.is_empty():return {"status":"no_match"}
	# Reuse the ordinary positive-weight picker; there is no empty/none ticket.
	var maximum:=0.0
	for option in options:maximum=maxf(maximum,option.option_weight)
	for option in options:option.option_weight/=maximum
	var selected: Dictionary=Choice.pick(options,rng).definition
	var outcome:=_commit(fact,snapshot,selected,minute,story_guard if source=="story" else Callable())
	outcome["source"]=source
	return outcome
func _eligible(fact: Result,snapshot: Dictionary,definitions: Array) -> Array:
	var result: Array=[]
	for definition in definitions:
		if definition.trigger==snapshot.type and definition.get("weight",1)>0 and _matches(fact,snapshot,definition.get("conditions",[])):
			result.append({"option_weight":float(definition.get("weight",1)),"definition":definition})
	return result

static func valid_definition(value: Variant) -> bool:
	if not value is Dictionary or not Data.only_keys(value,["id","trigger","weight","conditions","effects","chat"]):return false
	if not Data.text(value.get("id")) or not Data.text(value.get("trigger")) or not Data.number(value.get("weight",1)) or value.get("weight",1)<0:return false
	if not value.get("conditions",[]) is Array or not value.get("effects",[]) is Array or not value.get("chat") is Dictionary:return false
	var chat: Dictionary=value.chat
	if not Data.only_keys(chat,["speaker","text"]) or not Data.text(chat.get("speaker")) or not Data.text(chat.get("text")):return false
	for condition in value.get("conditions",[]):
		if not condition is Dictionary or not Data.only_keys(condition,["role","field","op","value"]):return false
		if not Data.text(condition.get("field")) or not condition.has("value") or condition.get("op") not in ["eq","gte","lte","has"]:return false
		if condition.value is Array or condition.value is Dictionary:return false
		if condition.op in ["gte","lte"] and not Data.number(condition.value):return false
		var field: String=condition.field
		if condition.has("role"):
			if not Data.text(condition.role):return false
			if field not in ["mood","activity","traits"] and not (field.begins_with("need.") and field.trim_prefix("need.").to_upper() in Needs):return false
		elif field not in ["type","minute"] and not (field.begins_with("context.") and field.split(".").size()<=3 and Array(field.split(".")).all(func(key):return key.is_valid_identifier())):return false
	for effect in value.get("effects",[]):
		if not effect is Dictionary or _has_chance(effect) or effect.get("op") not in ["moodlet.add","memory.add"] or not Data.text(effect.get("owner")):return false
		var allowed: Array=["op","owner","target","tags","context","context_from_result"]
		allowed.append_array(["definition","duration_minutes","modifiers"] if effect.op=="moodlet.add" else ["kind","topic","text","strength","permanent"])
		if not Data.only_keys(effect,allowed) or not effect.get("context_from_result",false) is bool:return false
		if effect.has("target") and not Data.text(effect.target):return false
		if effect.op=="moodlet.add":
			if not Data.text(effect.get("definition")) or not Data.integer(effect.get("duration_minutes")) or effect.duration_minutes<=0:return false
		else:
			if not Data.text(effect.get("kind")) or not Data.text(effect.get("topic")) or not Data.text(effect.get("text")):return false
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
	for condition in conditions:
		var known:=true;var value: Variant
		if condition.has("role"):
			var person:=fact.active_resident(condition.role,_registry)
			if person==null:return false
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
func _values(fact: Result,snapshot: Dictionary,speaker: RefCounted) -> Dictionary:
	var values: Dictionary={"context":snapshot.context,"speaker":speaker.event_text_projection()}
	for participant in snapshot.participants:
		if not participant.role.is_valid_identifier() or participant.role in ["context","speaker","owner"]:continue
		var person:=fact.active_resident(participant.role,_registry)
		if person!=null:values[participant.role]=person.event_text_projection()
	return values

func _commit(fact: Result,snapshot: Dictionary,definition: Dictionary,minute: int,guard: Callable=Callable()) -> Dictionary:
	if not guard.is_null() and (not guard.is_valid() or not guard.call(definition)):return {"status":"prepare_failed"}
	var speaker:=fact.active_resident(definition.chat.speaker,_registry)
	if speaker==null:return {"status":"prepare_failed"}
	var values:=_values(fact,snapshot,speaker)
	var speech:=Text.render(definition.chat.text,values)
	if not speech.ok or speech.text.strip_edges().is_empty():return {"status":"text_failed"}
	var token:=JSON.stringify(["day",snapshot.id,definition.id]);var writes: Array=[];var destinations: Dictionary={}
	var effects: Array=definition.get("effects",[])
	for index in effects.size():
		var effect: Dictionary=effects[index];var person:=fact.active_resident(effect.owner,_registry)
		if person==null:return {"status":"prepare_failed"}
		var target: RefCounted=fact.active_resident(effect.target,_registry) if effect.has("target") else null
		if effect.has("target") and target==null:return {"status":"prepare_failed"}
		var memory: bool=effect.op=="memory.add"
		var store: RefCounted=person.memories if memory else person.moodlets
		var target_ref: Variant=null
		if target!=null:target_ref={"kind":"resident","id":target.id}
		if not effect.get("context",{}) is Dictionary:return {"status":"prepare_failed"}
		var effect_context: Dictionary=effect.get("context",{}).duplicate(true)
		if effect.get("context_from_result",false):effect_context.merge(snapshot.context,true)
		var raw: Dictionary={"id":JSON.stringify([token,index]) if memory else effect.definition,"type":effect.kind if memory else effect.definition,"created_minute":minute,"source_occurrence_id":token,"tags":effect.get("tags",[]),"context":effect_context,"target":target_ref}
		if memory:
			var owner_values:=values.duplicate(true);owner_values["owner"]=person.event_text_projection()
			var text:=Text.render(effect.text,owner_values)
			if not text.ok or text.text.strip_edges().is_empty():return {"status":"text_failed"}
			raw.merge({"text":text.text,"topic":effect.topic,"strength":effect.get("strength"),"permanent":effect.get("permanent",false),"provenance":{"kind":"experienced"},"participants":snapshot.participants.map(func(p):return {"kind":"resident","id":p.id})})
		else:
			var duration: int=int(effect.duration_minutes)
			if duration>9223372036854775807-minute:return {"status":"prepare_failed"}
			raw.merge({"expires_at_minute":minute+duration,"modifiers":effect.get("modifiers",[])})
		var previous: Dictionary=store.get_entry(raw.id)
		var prepared: Dictionary=store.prepare_add(raw)
		var key: String=str(store.get_instance_id())+":"+raw.id
		if prepared.is_empty() or destinations.has(key):return {"status":"prepare_failed"}
		destinations[key]=true
		writes.append({"person":person,"role":effect.owner,"target":target,"target_role":effect.get("target",""),"store":store,"memory":memory,"raw":raw,"prepared":prepared,"previous":previous})
	# Reuse the stores' two-phase contract. No effect callbacks before all checks.
	for write in writes:
		if write.store.prepare_add(write.raw)!=write.prepared:return {"status":"prepare_failed"}
	if not _matches(fact,snapshot,definition.get("conditions",[])):return {"status":"prepare_failed"}
	if _minute()!=minute or fact.active_resident(definition.chat.speaker,_registry)!=speaker:return {"status":"prepare_failed"}
	for write in writes:
		if fact.active_resident(write.role,_registry)!=write.person or (write.target!=null and fact.active_resident(write.target_role,_registry)!=write.target):return {"status":"prepare_failed"}
		if (write.person.memories if write.memory else write.person.moodlets)!=write.store or write.store.get_entry(write.raw.id)!=write.previous:return {"status":"prepare_failed"}
	# A selected story must still own these actors after effect preparation.
	if not guard.is_null() and (not guard.is_valid() or not guard.call(definition)):return {"status":"prepare_failed"}
	# Only non-failing silent primitives until every mandatory write exists.
	var message: Dictionary={"resident_id":speaker.id,"resident_name":speaker.resident_name,"text":speech.text}
	for write in writes:write.store._apply_event_add(write.prepared)
	for write in writes:write.store.changed.emit(write.prepared.id)
	resident_message.emit(message.resident_id,message.resident_name,message.text)
	return {"status":"completed","event_id":token,"definition_id":definition.id,"minute":minute,"chat":message}
