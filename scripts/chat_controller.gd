extends RefCounted
## Immediate, passive presentation of committed event context. No gameplay or queues.
const Result = preload("res://scripts/confirmed_game_result.gd")
# Reuse canonical receipts, with no retained event IDs or context history.
static var _consumer := RefCounted.new()
const Data = preload("res://scripts/event_store_data.gd")
const Facts = preload("res://scripts/event_facts.gd")
const Skills = preload("res://scripts/skill_type.gd")
const Chronicle = preload("res://scripts/settlement_chronicle.gd")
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
	if not Facts.plain(context) or not Data.text(context.get("definition_id")) or not context.get("participants") is Array or not context.get("context") is Dictionary: return ""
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
