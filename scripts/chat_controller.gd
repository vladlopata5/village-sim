extends RefCounted
## Sole gameplay message formatter/publisher. Passive, immediate; no gameplay or queues.
const Result = preload("res://scripts/confirmed_game_result.gd")
# Reuse canonical receipts, with no retained event IDs or context history.
static var _consumer := RefCounted.new()
const Data = preload("res://scripts/event_store_data.gd")
const Facts = preload("res://scripts/event_facts.gd")
const Skills = preload("res://scripts/skill_type.gd")
const Chronicle = preload("res://scripts/settlement_chronicle.gd")
const BuildingDefinition = preload("res://scripts/building_definition.gd")
const BuildingType = preload("res://scripts/building_type.gd")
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
	"competition.barbs":"Колкость",
	"competition.techniques":"Обсуждение приёмов",
	"competition.awkward_actor":"Неловкое сравнение",
	"competition.awkward_other":"Неловкое сравнение",
	"competition.silent_rivalry":"Молчаливое соперничество",
	"competition.boasting":"Хвастовство"
}
const REACTIONS := {"POSITIVE":"+","NEUTRAL":"0","NEGATIVE":"−"}
var _feed: WeakRef

func setup(feed: Object) -> void:
	_feed = weakref(feed) if is_instance_valid(feed) else null

# Direct domain sources already committed the action; no narrative selection is involved.
func publish_result(receipt: Result, speaker: RefCounted = null) -> bool:
	if receipt==null: return false
	var packet:=receipt.snapshot()
	if packet.type not in ["building.unlocked","building.placed","shepherd.status"]: return false
	if packet.type!="building.placed":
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
	var text := format_context(context)
	if text.is_empty(): return false
	var feed: Object = _feed.get_ref() if _feed != null else null
	if not is_instance_valid(feed) or not feed.has_method("add_message"): return false
	if feed is Node and (feed.is_queued_for_deletion() or not feed.is_inside_tree() or not feed.is_node_ready()): return false
	var delivered: Variant = feed.call("add_message", text)
	return delivered if delivered is bool else true

func format_context(context: Dictionary) -> String:
	if not Facts.plain(context): return ""
	if context.get("result_type") in ["building.unlocked","building.placed","shepherd.status"]:
		return _format_result(context)
	if not Data.text(context.get("definition_id")) or not context.get("participants") is Array or not context.get("context") is Dictionary: return ""
	var names: PackedStringArray = []
	for person in context.participants:
		if not person is Dictionary or not Data.text(person.get("id")): return ""
		var name: Variant=person.get("name")
		names.append(name if Data.text(name) else person.id)
	if names.is_empty(): return ""
	var parts: PackedStringArray = ["Реплика для чата", EVENT_NAMES.get(context.definition_id,context.definition_id), ", ".join(names)]
	var result: Dictionary = context.context
	if Data.text(result.get("interaction")): parts.append(result.interaction)
	if result.get("reaction_1") in REACTIONS and result.get("reaction_2") in REACTIONS:
		parts.append(REACTIONS[result.reaction_1]+"/"+REACTIONS[result.reaction_2])
	if Data.text(result.get("skill")):
		var key: String = result.skill.to_upper()
		parts.append(Skills.display_name(Skills.Type[key]) if key in Skills.Type else result.skill)
	if Data.integer(result.get("new_rank")): parts.append("ранг %d" % int(result.new_rank))
	var story: Variant = context.get("story",{})
	if story is Dictionary and Data.text(story.get("definition_id")):
		parts.append("Конкуренция" if story.definition_id=="competition" else story.definition_id)
	if Data.minute(context.get("minute")):
		parts.append(Chronicle.date_text(int(context.minute))+" "+Chronicle.time_text(int(context.minute)))
	return "; ".join(parts)+"."

func _format_result(packet: Dictionary) -> String:
	if not packet.get("context") is Dictionary or not packet.get("participants") is Array: return ""
	var details: Dictionary=packet.context
	if packet.result_type=="building.placed":
		var building_name:=_building_name(details.get("building_type"))
		return "Староста; Размещено строительство; %s." % building_name if not building_name.is_empty() else ""
	if packet.participants.size()!=1 or not packet.participants[0] is Dictionary: return ""
	var name: Variant=packet.participants[0].get("name")
	if not Data.text(name): return ""
	if packet.result_type=="building.unlocked":
		var building_name:=_building_name(details.get("building_type"))
		return "Реплика для чата; Открыта постройка; %s; %s." % [name,building_name] if not building_name.is_empty() else ""
	var reason: Variant=details.get("reason")
	return "Реплика для чата; Работа пастуха; %s; %s." % [name,SHEPHERD_REASONS[reason]] if reason in SHEPHERD_REASONS else ""

func _building_name(category: Variant) -> String:
	if not Data.integer(category) or int(category) not in BuildingType.Type.values(): return ""
	return BuildingDefinition.for_type(int(category)).display_name
