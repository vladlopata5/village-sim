extends RefCounted
## Sole gameplay message formatter/publisher. Chat-only clock/RNG; no gameplay or queues.
const Result = preload("res://scripts/confirmed_game_result.gd")
# Reuse canonical receipts, with no retained event IDs or context history.
static var _consumer := RefCounted.new()
const Data = preload("res://scripts/event_store_data.gd")
const Facts = preload("res://scripts/event_facts.gd")
const Skills = preload("res://scripts/skill_type.gd")
const Chronicle = preload("res://scripts/settlement_chronicle.gd")
const Conspiracy = preload("res://scripts/conspiracy_arc.gd")
const Love = preload("res://scripts/love_arc.gd")
const BuildingDefinition = preload("res://scripts/building_definition.gd")
const BuildingType = preload("res://scripts/building_type.gd")
const SocialLinks = preload("res://scripts/social_link_store.gd")
const DIRECT_RESULTS := ["building.unlocked", "building.placed", "shepherd.status", "relationship.changed"]
const SHEPHERD_REASONS := {
	"not_shepherd":"Нужна профессия пастуха",
	"no_hut":"Некуда привести овцу",
	"claimed":"Овцу уже забрали",
	"housing_full":"В хижине больше нет места",
	"animal_gone":"Животное исчезло",
	"wool_full":"Нет места для шерсти",
	"interrupted":"Действие прервано",
	"cannot_catch":"Не удаётся догнать овцу",
	"work_unavailable":"Работа стала недоступна",
	"service_unavailable":"Место обслуживания недоступно",
	"shearing_interrupted":"Стрижка прервана",
	"hut_unreachable":"Не удаётся добраться до хижины",
	"escort_interrupted":"Сопровождение прервано",
	"acceptance_cancelled":"Приёмка овцы отменена",
	"animal_unavailable":"Овца недоступна",
	"entrance_unavailable":"Вход недоступен",
	"hut_unavailable":"Хижина перестала работать",
	"wool_reserve_lost":"Потерян резерв для шерсти",
	"service_lost":"Место обслуживания потеряно"
}
const EVENT_NAMES := {
	"social.work_business_chat":"Разговор о делах",
	"social.work_useful_hint":"Полезный совет",
	"social.work_extra_questions":"Лишние вопросы",
	"social.meal_funny_story":"Забавная история",
	"social.meal_quiet_lunch":"Тихий обед",
	"social.work_ill_timed_joke":"Несвоевременная шутка",
	"social.work_in_the_way":"Неуместное присутствие",
	"social.meal_awkward_question":"Неловкий вопрос",
	"social.meal_failed_joke":"Неудачная шутка",
	"social.meal_bad_manners":"Плохие манеры",
	"social.anger_outburst_actor":"Вспышка гнева",
	"social.anger_outburst_other":"Вспышка гнева",
	"social.work_pleasant_encounter":"Приятная встреча",
	"social.work_kind_word":"Доброе слово",
	"social.meal_pleasant_company":"Приятная трапеза",
	"social.conversation_pleasant":"Приятный разговор",
	"social.conversation_one_sided_actor":"Односторонний интерес",
	"social.conversation_one_sided_other":"Односторонний интерес",
	"social.conversation_awkward_actor":"Неловкий разговор",
	"social.conversation_awkward_other":"Неловкий разговор",
	"social.conversation_empty":"Разговор ни о чём",
	"social.conversation_misunderstood_actor":"Недопонимание",
	"social.conversation_misunderstood_other":"Недопонимание",
	"social.conversation_unpleasant":"Неприятный разговор",
	"personal.skill_progress_advanced":"Повышение навыка",
	"redemption.reconciliation_actor":"Искреннее примирение",
	"redemption.reconciliation_other":"Искреннее примирение",
	"redemption.amends_actor":"Попытка загладить вину",
	"redemption.amends_other":"Попытка загладить вину",
	"redemption.rejected_actor":"Отвергнутые извинения",
	"redemption.rejected_other":"Отвергнутые извинения",
	"redemption.grudges_actor":"Возвращение старых обид",
	"redemption.grudges_other":"Возвращение старых обид",
	"fall.rejected_actor":"Отвергнутое примирение",
	"fall.rejected_other":"Отвергнутое примирение",
	"fall.honesty_actor":"Откровенный разговор",
	"fall.honesty_other":"Откровенный разговор",
	"fall.condemnation_actor":"Осуждение окружающих",
	"fall.condemnation_other":"Осуждение окружающих",
	"fall.alienation_actor":"Нарастающее отчуждение",
	"fall.alienation_other":"Нарастающее отчуждение",
	"fall.work":"Уход в работу",
	"pride.boasting_actor":"Хвастовство",
	"pride.boasting_other":"Хвастовство",
	"pride.arrogance_actor":"Высокомерие",
	"pride.arrogance_other":"Высокомерие",
	"pride.argument_actor":"Перепалка",
	"pride.argument_other":"Перепалка",
	"pride.criticism_actor":"Отрезвляющая критика",
	"pride.criticism_other":"Отрезвляющая критика",
	"quarrel.conflict":"Конфликт",
	"competition.barbs":"Колкость",
	"competition.techniques":"Обсуждение приёмов",
	"competition.awkward_actor":"Неловкое сравнение",
	"competition.awkward_other":"Неловкое сравнение",
	"competition.silent_rivalry":"Молчаливое соперничество",
	"competition.boasting":"Хвастовство",
	"mentorship.explained":"Успешное объяснение",
	"mentorship.unclear":"Непонятное объяснение",
	"mentorship.foolish":"Бестолковый ученик",
	"mentorship.both_frustrated":"Непонятное объяснение и бестолковый ученик",
	"mentorship.pride":"Гордость за ученика"
}
const STORY_NAMES := {"competition":"Конкуренция","mentorship":"Наставничество","quarrel":"Ссора","pride":"Гордыня","fall":"Падение","redemption":"Искупление","embitterment":"Озлобление","loneliness":"Одиночество","rapprochement":"Сближение","feud":"Вражда","obsession":"Одержимость","truce":"Перемирие","insecurity":"Неуверенность","perseverance":"Упорство","disappointment":"Разочарование","inspiration":"Вдохновение"}
const Balance = preload("res://scripts/balance_config.gd")
const Activity = preload("res://scripts/resident_activity.gd")
const SYSTEM_EVENTS := ["personal.skill_progress_advanced"]
var background_interval_seconds: float = Balance.CHAT_BACKGROUND_INTERVAL_SECONDS
var thought_provider: Callable
var thought_min_seconds: float = Balance.CHAT_THOUGHT_MIN_SECONDS
var thought_max_seconds: float = Balance.CHAT_THOUGHT_MAX_SECONDS
var rng := RandomNumberGenerator.new()
var _registry: WeakRef
var _tree: WeakRef
var _frame_callback: Callable
var _last_tick_usec := 0
var _elapsed := 0.0 # Monotonic, unpaused real seconds; never game minutes.
var _last_publication := -INF
var _next_thought := -1.0
var _publishing := 0
var _pending_reactions: Array=[] # Only already-published UI handles/counts/deadlines.
var _updating_reactions := false
var _pending_replies: Array = []
var _updating_replies := false
const Profession = preload("res://scripts/resident_profession.gd")
const Choice = preload("res://scripts/weighted_choice.gd")
const REACTIONS := {"POSITIVE":"+","NEUTRAL":"0","NEGATIVE":"−"}
var _feed: WeakRef

func _init() -> void:
	rng.randomize() # Private stream; no global or simulation RNG draws.

func setup(feed: Object, registry: RefCounted = null, tree: SceneTree = null) -> void:
	_disconnect_clock()
	_feed = weakref(feed) if is_instance_valid(feed) else null
	_registry = weakref(registry) if registry!=null else null
	_tree = weakref(tree) if tree!=null else null
	_last_tick_usec = Time.get_ticks_usec()
	if tree!=null:
		# A static weak callback cannot retain this RefCounted after the world is freed.
		_frame_callback=Callable(get_script(),"_dispatch_frame").bind(weakref(self))
		tree.process_frame.connect(_frame_callback)
	if _next_thought<0.0: _schedule_thought()

static func _dispatch_frame(receiver: WeakRef) -> void:
	var controller: RefCounted=receiver.get_ref()
	if controller!=null: controller._on_frame()

func _notification(what: int) -> void:
	if what!=NOTIFICATION_PREDELETE: return
	# Inline cleanup: do not resurrect a zero-reference receiver through a method call.
	var tree: SceneTree = _tree.get_ref() if _tree!=null else null
	if tree!=null and _frame_callback.is_valid() and tree.process_frame.is_connected(_frame_callback):
		tree.process_frame.disconnect(_frame_callback)

func _disconnect_clock() -> void:
	var tree: SceneTree = _tree.get_ref() if _tree!=null else null
	if tree!=null and _frame_callback.is_valid() and tree.process_frame.is_connected(_frame_callback):
		tree.process_frame.disconnect(_frame_callback)

func _sync_clock() -> void:
	var tree: SceneTree = _tree.get_ref() if _tree!=null else null
	if tree==null: return
	var now:=Time.get_ticks_usec()
	if not tree.paused: _elapsed+=maxf(0.0,float(now-_last_tick_usec)/1000000.0)
	_last_tick_usec=now # Refresh even on pause, so paused time never catches up.

func _on_frame() -> void:
	_sync_clock()
	var tree: SceneTree = _tree.get_ref() if _tree!=null else null
	if tree!=null:
		_update_reactions(tree.paused)
		_update_replies(tree.paused)
		if not tree.paused: _try_thought()

# Deterministic real-time entry point for focused tests, with no SceneTree clock.
func advance(real_seconds: float, paused: bool = false) -> void:
	var tree: SceneTree = _tree.get_ref() if _tree!=null else null
	if paused or (tree!=null and tree.paused):
		_update_reactions(true) # Expired messages are pruned even while delays are frozen.
		_update_replies(true)
		return
	if not is_finite(real_seconds) or real_seconds<=0.0: return
	_elapsed+=real_seconds
	_update_reactions(false)
	_update_replies(false)
	_try_thought()

func _schedule_thought() -> void:
	var minimum:=maxf(0.001,thought_min_seconds)
	_next_thought=_elapsed+rng.randf_range(minimum,maxf(minimum,thought_max_seconds))

func _try_thought() -> void:
	if _next_thought<0.0: _schedule_thought()
	if _elapsed<_next_thought or _publishing>0: return
	_next_thought=INF # Reserve the attempt before any publication callback.
	var registry: RefCounted = _registry.get_ref() if _registry!=null else null
	var candidates: Array=[]
	if registry!=null:
		for person in registry.get_residents():
			if registry.is_resident_active(person): candidates.append(person)
	if candidates.is_empty():
		_schedule_thought()
		return
	var person: RefCounted=candidates[rng.randi_range(0,candidates.size()-1)]
	var mood: int=roundi(person.mood)
	# A lazy mood refresh can notify gameplay subscribers before formatting completes.
	if _next_thought!=INF: return # Another successful message already reset silence.
	if not registry.is_resident_active(person):
		_schedule_thought()
		return
	var text: String="Повседневная мысль; %s; настроение %d; деятельность %s." % [person.resident_name,mood,Activity.Type.keys()[person.activity]]
	var identity := Result.resident(person, "actor")
	identity["name"] = person.resident_name
	var context := {"source": "thought", "participants": [identity], "context": {"mood": mood}}
	if thought_provider.is_valid():
		var story: Dictionary = thought_provider.call(person)
		if not story.is_empty():
			text = "Повседневная мысль; %s; %s" % [story_name(story.definition_id), story.topic]
			if story.has("counter"): text += "; %s=%d" % [story.counter, story.value]
			if not _theme(story.definition_id).is_empty(): context["theme"] = story.definition_id
	if not _deliver(text,context): _schedule_thought() # No per-frame retries if UI is absent.

static func story_name(id: String) -> String:
	var theme := _theme(id)
	return theme[0] if not theme.is_empty() else STORY_NAMES.get(id,id)

static func _theme(id: String) -> Array:
	return Love.THEMES.get(id,Conspiracy.THEMES.get(id,[]))

static func _message_theme(context: Dictionary) -> Array:
	var story: Variant = context.get("story",{})
	var id: String = context.get("theme",story.get("definition_id","") if story is Dictionary else "")
	return _theme(id)

func _background(context: Dictionary) -> bool:
	return context.get("source")=="background" and context.get("definition_id") not in SYSTEM_EVENTS

# Direct domain sources already committed the action; no narrative selection is involved.
func publish_result(receipt: Result, speaker: RefCounted = null) -> bool:
	if receipt==null: return false
	var packet:=receipt.snapshot()
	if packet.type not in DIRECT_RESULTS: return false
	if packet.type not in ["building.placed", "relationship.changed"]:
		if speaker==null or packet.participants.size()!=1: return false
		var actor: Dictionary=packet.participants[0]
		if actor.role!="actor" or actor.id!=String(speaker.id) or actor.instance!=speaker.get_instance_id(): return false
		actor["name"]=speaker.resident_name
	packet["result_id"]=packet.id
	packet["result_type"]=packet.type
	Result._freeze(packet)
	return publish(packet,receipt)

func publish(context: Dictionary,receipt: Result = null) -> bool:
	if receipt==null: return false
	var origin:=receipt.snapshot()
	if context.get("result_id")!=origin.id or context.get("result_type")!=origin.type: return false
	if not receipt.take_once(_consumer): return false
	_sync_clock()
	# Dropped receipts stay consumed. Story/system/player sources bypass this gate.
	if _background(context) and (_publishing>0 or _elapsed-_last_publication<maxf(0.0,background_interval_seconds)): return false
	return _deliver(format_context(context),context)

func _deliver(text: String, context: Dictionary, discussion: Dictionary = {}, reply_to: int = 0) -> bool:
	if text.is_empty(): return false
	var feed: Object = _feed.get_ref() if _feed != null else null
	if not is_instance_valid(feed) or not feed.has_method("add_message"): return false
	if feed is Node and (feed.is_queued_for_deletion() or not feed.is_inside_tree() or not feed.is_node_ready()): return false
	_publishing+=1
	var plan: Dictionary={}
	var created_at := _elapsed
	var audience: Dictionary = {}
	if feed.has_method("has_message"):
		audience = _audience(_author(context))
		if feed.has_method("set_reactions"):
			plan = _reaction_plan(context, audience)
	var delivered: Variant = feed.call("add_message", text)
	_publishing-=1
	var successful: bool = delivered if delivered is bool else true
	if successful:
		_last_publication=_elapsed
		_schedule_thought()
		_pending_reactions=_pending_reactions.filter(_message_alive)
		# Publishing may evict a parent whose reply was already visited this frame.
		for index in range(_pending_replies.size() - 1, -1, -1):
			var pending: Dictionary = _pending_replies[index]
			if not _message_alive(pending):
				pending.discussion.count -= 1
				_pending_replies.remove_at(index)
		if is_instance_valid(feed) and delivered is Label and is_instance_valid(delivered) and feed.has_message(delivered):
			var handle := {"feed": weakref(feed), "message": weakref(delivered)}
			if not plan.is_empty():
				var theme := _message_theme(context)
				if not theme.is_empty(): delivered.set_meta("chat_reaction_topic",theme[2])
				_pending_reactions.append(handle.merged({"counts": plan.counts, "due": created_at + plan.delay}))
			if reply_to != 0:
				delivered.set_meta("chat_reply", {"parent": reply_to, "root": discussion.root_id, "topic": discussion.topic})
			_schedule_replies(handle, context, audience.get("awake", []), discussion, created_at)
	return successful

func format_context(context: Dictionary) -> String:
	if not Facts.plain(context): return ""
	if context.get("result_type") in DIRECT_RESULTS:
		return _format_result(context)
	if not Data.text(context.get("definition_id")) or not context.get("participants") is Array or not context.get("context") is Dictionary: return ""
	var names: PackedStringArray = []
	for person in context.participants:
		if not person is Dictionary or not Data.text(person.get("id")): return ""
		var name: Variant=person.get("name")
		names.append(name if Data.text(name) else person.id)
	if names.is_empty(): return ""
	var parts: PackedStringArray = ["Реплика для чата", context.get("event_title", EVENT_NAMES.get(context.definition_id,context.definition_id)), ", ".join(names)]
	if context.has("speaker"): parts.append("Реакция: " + String(context.speaker.name))
	var result: Dictionary = context.context
	if Data.text(result.get("interaction")): parts.append("Рабочие вопросы" if result.interaction=="WORK_QUESTIONS" else result.interaction)
	if result.get("reaction_1") in REACTIONS and result.get("reaction_2") in REACTIONS:
		parts.append(REACTIONS[result.reaction_1]+"/"+REACTIONS[result.reaction_2])
	if Data.text(result.get("skill")):
		var key: String = result.skill.to_upper()
		parts.append(Skills.display_name(Skills.Type[key]) if key in Skills.Type else result.skill)
	if Data.integer(result.get("new_rank")): parts.append("ранг %d" % int(result.new_rank))
	var story: Variant = context.get("story",{})
	if story is Dictionary and Data.text(story.get("definition_id")):
		parts.append(story_name(story.definition_id))
	if Data.minute(context.get("minute")):
		parts.append(Chronicle.date_text(int(context.minute))+" "+Chronicle.time_text(int(context.minute)))
	return "; ".join(parts)+"."

func _format_result(packet: Dictionary) -> String:
	if not packet.get("context") is Dictionary or not packet.get("participants") is Array: return ""
	var details: Dictionary=packet.context
	if packet.result_type=="building.placed":
		var building_name := str(details.get("building_name", _building_name(details.get("building_type"))))
		return "Староста; Размещено строительство; %s." % building_name if not building_name.is_empty() else ""
	if packet.result_type=="relationship.changed":
		return _format_relationship_change(packet.participants, details)
	if packet.participants.size()!=1 or not packet.participants[0] is Dictionary: return ""
	var name: Variant=packet.participants[0].get("name")
	if not Data.text(name): return ""
	if packet.result_type=="building.unlocked":
		var building_name:=_building_name(details.get("building_type"))
		return "Реплика для чата; Открыта постройка; %s; %s." % [name,building_name] if not building_name.is_empty() else ""
	var reason: Variant=details.get("reason")
	return "Реплика для чата; Работа пастуха; %s; %s." % [name,SHEPHERD_REASONS[reason]] if reason in SHEPHERD_REASONS else ""

func _format_relationship_change(participants: Array, details: Dictionary) -> String:
	if participants.size()!=2: return ""
	var names := PackedStringArray()
	for person in participants:
		if not person is Dictionary or not Data.text(person.get("name")): return ""
		names.append(person.name)
	if not SocialLinks.valid_level(details.get("previous_level")) or not SocialLinks.valid_level(details.get("new_level")): return ""
	if not Data.integer(details.get("opinion_1")) or not Data.integer(details.get("opinion_2")): return ""
	return "Изменение отношений; %s; %s → %s; opinion: %d/%d." % [
		", ".join(names), SocialLinks.level_name(details.previous_level), SocialLinks.level_name(details.new_level),
		details.opinion_1, details.opinion_2]

func _building_name(category: Variant) -> String:
	if not Data.integer(category) or int(category) not in BuildingType.Type.values(): return ""
	return BuildingDefinition.for_type(int(category)).display_name

func _reaction_kind(context: Dictionary) -> String:
	if context.get("result_type")=="building.placed": return "mayor"
	if context.get("source")=="thought": return "thought"
	if context.get("source")=="reply": return "reply"
	if context.get("source")=="story": return "story"
	return "background" if _background(context) else "system"

func _reaction_emotion(context: Dictionary) -> String:
	if _reaction_kind(context)=="mayor": return "mayor"
	if context.get("result_type") in ["building.unlocked","skill.raised"]: return "positive"
	if context.get("result_type")=="shepherd.status": return "negative"
	var details: Dictionary=context.get("context",{})
	if context.get("source") in ["thought", "reply"]:
		if details.get("mood",50.0)<Balance.CHAT_REACTION_MOOD_LOW: return "negative"
		if details.get("mood",50.0)>=Balance.CHAT_REACTION_MOOD_HIGH: return "positive"
	if details.get("reaction_1")=="POSITIVE" and details.get("reaction_2")=="POSITIVE": return "positive"
	if details.get("reaction_1")=="NEGATIVE" and details.get("reaction_2")=="NEGATIVE": return "negative"
	return "neutral"

func _author(context: Dictionary) -> Dictionary:
	if context.get("result_type") == "building.placed": return {}
	if context.has("speaker"): return context.speaker
	for participant in context.get("participants", []):
		if participant.get("role") == "actor": return participant
	return {}

func _audience(author: Dictionary) -> Dictionary:
	var registry: RefCounted = _registry.get_ref() if _registry != null else null
	var awake: Array = []
	var population := 0
	if registry != null:
		for person in registry.get_residents():
			if not registry.is_resident_active(person): continue
			population += 1
			if person.activity == Activity.Type.SLEEPING: continue
			if person.get_instance_id() == author.get("instance") and String(person.id) == author.get("id"): continue
			awake.append(person)
	return {"population": population, "awake": awake}

func _reaction_plan(context: Dictionary, audience: Dictionary = {}) -> Dictionary:
	if audience.is_empty(): audience = _audience(_author(context))
	var population: int = audience.population
	var awake: int = audience.awake.size()
	var kind := _reaction_kind(context)
	var limits: Array=Balance.CHAT_REACTION_PERCENT_RANGES[kind]
	# Draw from the population range first, then cap by eligible awake residents.
	var amount:=mini(awake,rng.randi_range(floori(population*float(limits[0])/100.0),floori(population*float(limits[1])/100.0)))
	if amount<=0: return {} # No delay or pending entry for zero reactions.
	var weights: Array=Balance.CHAT_REACTION_WEIGHTS[_reaction_emotion(context)]
	var options: Array=[]
	for index in weights.size(): options.append({"id":index,"option_weight":weights[index]})
	var counts: Array=[0,0,0,0,0,0]
	for index in amount: counts[Choice.pick(options,rng).id]+=1
	return {"counts":counts,"delay":rng.randf_range(Balance.CHAT_REACTION_DELAY_MIN_SECONDS,Balance.CHAT_REACTION_DELAY_MAX_SECONDS)}

func _message_alive(pending: Dictionary) -> bool:
	var feed: Object=pending.feed.get_ref()
	var message: Object=pending.message.get_ref()
	return is_instance_valid(feed) and is_instance_valid(message) and feed.has_message(message)

func _update_reactions(paused: bool) -> void:
	if _updating_reactions or _pending_reactions.is_empty(): return
	_updating_reactions=true
	var waiting: Array=_pending_reactions
	_pending_reactions=[]
	for pending in waiting:
		if not _message_alive(pending): continue
		if not paused and _elapsed>=pending.due:
			# Remove before UI callbacks; reactions do not count as a message publication.
			pending.feed.get_ref().set_reactions(pending.message.get_ref(),pending.counts.duplicate())
		else: _pending_reactions.append(pending)
	_updating_reactions=false

func _current_resident(identity: Dictionary, registry: RefCounted) -> RefCounted:
	if registry == null or identity.is_empty(): return null
	var person: RefCounted = registry.get_resident(identity.get("id", ""))
	if not registry.is_resident_active(person) or person.get_instance_id() != identity.get("instance"): return null
	return person

func _discussion(context: Dictionary) -> Dictionary:
	var details: Dictionary = context.get("context", {})
	var definition: String = context.get("definition_id", "Сообщение")
	var topic: String = context.get("event_title", EVENT_NAMES.get(definition, definition))
	if context.get("source") == "thought": topic = "Повседневная мысль"
	var theme := _message_theme(context)
	if not theme.is_empty(): topic += " · " + theme[3]
	var professions: Array = []
	var skill := -1
	var kind := _reaction_kind(context)
	if context.get("result_type") in ["building.placed", "building.unlocked"]:
		var category: int = details.building_type
		var building = BuildingDefinition.for_type(category)
		var label: String = details.get("building_name", building.display_name)
		topic = ("Строительство · " if kind == "mayor" else "Открытие · ") + label
		if kind == "mayor": professions.append(Profession.Type.BUILDER)
		if building.worker_profession != Profession.Type.NONE: professions.append(building.worker_profession)
	elif context.get("result_type") == "shepherd.status":
		topic = "Работа пастуха"
		professions.append(Profession.Type.SHEPHERD)
	elif context.get("result_type") == "skill.raised":
		var key: String = String(details.get("skill", "")).to_upper()
		if key in Skills.Type:
			skill = Skills.Type[key]
			topic = "Повышение навыка · " + Skills.display_name(skill)
	elif details.get("interaction") == "MEAL":
		professions.append(Profession.Type.COOK)
	return {"topic": topic, "participants": context.get("participants", []).duplicate(true),
		"professions": professions, "skill": skill, "count": 0}

func _reply_weight(person: RefCounted, author: RefCounted, discussion: Dictionary) -> float:
	var weight := Balance.CHAT_REPLY_BASE_WEIGHT
	if author != null and absi(person.get_opinion(author.id)) >= Balance.CHAT_REPLY_OPINION_THRESHOLD:
		weight += Balance.CHAT_REPLY_OPINION_BONUS
	if person.profession in discussion.professions or (discussion.skill >= 0 and Profession.professional_skill(person.profession) == discussion.skill):
		weight += Balance.CHAT_REPLY_PROFESSION_BONUS
	return weight

func _can_reply(person: RefCounted, registry: RefCounted, excluded: Array) -> bool:
	return registry.is_resident_active(person) and person.activity != Activity.Type.SLEEPING and person.get_instance_id() not in excluded

func _choose_reply_author(awake: Array, registry: RefCounted, discussion: Dictionary, author: RefCounted, excluded: Array) -> RefCounted:
	var candidates: Array = []
	for identity in discussion.participants:
		var person := _current_resident(identity, registry)
		if _can_reply(person, registry, excluded) and person not in candidates:
			candidates.append(person)
	if candidates.is_empty() or rng.randf() >= Balance.CHAT_REPLY_PARTICIPANT_CHANCE:
		candidates.clear()
		# Partial shuffle on the existing publication snapshot. No second population walk.
		var draws := mini(awake.size(), Balance.CHAT_REPLY_CANDIDATE_LIMIT + excluded.size())
		for index in draws:
			var chosen := rng.randi_range(index, awake.size() - 1)
			var person: RefCounted = awake[chosen]
			awake[chosen] = awake[index]
			awake[index] = person
			if _can_reply(person, registry, excluded): candidates.append(person)
			if candidates.size() == Balance.CHAT_REPLY_CANDIDATE_LIMIT: break
	var options: Array = []
	for person in candidates:
		options.append({"person": person, "option_weight": _reply_weight(person, author, discussion)})
	var selected: Variant = Choice.pick(options, rng)
	return selected.person if selected != null else null

func _schedule_replies(handle: Dictionary, context: Dictionary, awake: Array, discussion: Dictionary, created_at: float) -> void:
	var kind := _reaction_kind(context)
	if awake.is_empty() or discussion.get("count", 0) >= Balance.CHAT_REPLY_DISCUSSION_LIMIT: return
	if rng.randf() >= Balance.CHAT_REPLY_CHANCES[kind]: return
	var registry: RefCounted = _registry.get_ref() if _registry != null else null
	if registry == null: return
	if discussion.is_empty():
		discussion = _discussion(context)
		discussion["root_id"] = handle.message.get_ref().get_instance_id()
	var author_identity := _author(context).duplicate()
	var author := _current_resident(author_identity, registry)
	var excluded: Array = [author_identity.get("instance")]
	for index in 2:
		if discussion.count >= Balance.CHAT_REPLY_DISCUSSION_LIMIT: break
		if index == 1 and rng.randf() >= Balance.CHAT_REPLY_EXTRA_CHANCE: break
		var person := _choose_reply_author(awake, registry, discussion, author, excluded)
		if person == null: break
		excluded.append(person.get_instance_id())
		discussion.count += 1
		var delay := rng.randf_range(Balance.CHAT_REPLY_DELAY_MIN_SECONDS, Balance.CHAT_REPLY_DELAY_MAX_SECONDS)
		_pending_replies.append(handle.merged({"due": created_at + delay, "author": author_identity,
			"kind": kind, "responder": Result.resident(person, "actor"), "discussion": discussion}))

func _update_replies(paused: bool) -> void:
	if _updating_replies or _pending_replies.is_empty(): return
	_updating_replies = true
	var registry: RefCounted = _registry.get_ref() if _registry != null else null
	var waiting := _pending_replies
	_pending_replies = []
	for pending in waiting:
		var person := _current_resident(pending.responder, registry)
		if not _reply_ready(pending, person):
			pending.discussion.count -= 1
		elif paused or _elapsed < pending.due:
			_pending_replies.append(pending)
		elif not _publish_reply(pending, person, registry):
			pending.discussion.count -= 1
	_updating_replies = false

func _reply_ready(pending: Dictionary, person: RefCounted) -> bool:
	return person != null and person.activity != Activity.Type.SLEEPING and _message_alive(pending) and _feed != null and _feed.get_ref() == pending.feed.get_ref()

func _publish_reply(pending: Dictionary, person: RefCounted, registry: RefCounted) -> bool:
	var mood: float = person.mood
	# Mood refresh can call subscribers, including resident removal or feed eviction.
	if not registry.is_resident_active(person) or not _reply_ready(pending, person): return false
	var author := _current_resident(pending.author, registry)
	var kinds := {"mayor": "сообщение старосты", "thought": "повседневную мысль", "reply": "ответ",
		"background": "фоновое событие", "story": "сюжетное событие", "system": "системное уведомление"}
	var parent: String = kinds[pending.kind]
	var author_name: String = pending.author.get("name", "")
	if not author_name.is_empty(): parent += " (%s)" % author_name
	var traits: String = person.trait_description()
	if traits.is_empty(): traits = "нет"
	var parts: PackedStringArray = ["Ответ", person.resident_name, "на " + parent, pending.discussion.topic,
		"настроение %d" % roundi(mood), "черты характера: " + traits]
	if author != null: parts.append("отношение к автору: %d" % person.get_opinion(author.id))
	var theme_id := Conspiracy.resident_theme(person)
	if thought_provider.is_valid():
		var current: Dictionary = thought_provider.call(person)
		if not _theme(current.get("definition_id","")).is_empty(): theme_id = current.definition_id
	if not theme_id.is_empty(): parts.append(_theme(theme_id)[3])
	var identity := Result.resident(person, "actor")
	identity["name"] = person.resident_name
	var context := {"source": "reply", "participants": [identity], "context": {"mood": mood}}
	if not theme_id.is_empty(): context["theme"] = theme_id
	return _deliver("; ".join(parts) + ".",context,pending.discussion,pending.message.get_ref().get_instance_id())
