extends "res://tests/test_day_event_processor.gd"
const Chat = preload("res://scripts/chat_controller.gd")
const Family = preload("res://scripts/resident_family.gd")
const Mood = preload("res://tests/mood_test_setup.gd")
class Sink extends RefCounted:
	var texts: Array=[]
	var accepted:=true
	func add_message(text: String) -> bool:
		texts.append(text)
		return accepted
class NoFormatting extends Chat:
	func format_context(_context: Dictionary) -> String:return ""

func run() -> void:
	all_production_definitions()
	format_examples()
	mismatched_delivery()
	presentation_independence()
	failed_effects_never_publish()
	context_survives_callbacks()
	invalid_display_data_does_not_veto_effect()
	presentation_identity_does_not_veto_effect()
	print("Chat separation: %d checks, %d failures" % [checks,failures]);quit(int(failures!=0))

func all_production_definitions() -> void:
	var backgrounds: Array=JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/day_background.json"))
	var stories: Array=JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/story_competition.json"))
	check(backgrounds.size()==27 and stories.size()==6,"All existing definitions remain present")
	for raw in backgrounds+stories:
		var f:=fixture();f.a.resident_name="Тоби";f.b.resident_name="Брум"
		Mood.set_value(f.a,20);Mood.set_value(f.b,20)
		var event: Dictionary=raw.duplicate(true)
		for key in ["story_roles","story_pair","professional_skill_raised"]:event.erase(key)
		var story: bool=raw.id.begins_with("competition.")
		check(not event.has("chat") and not event.has("text") and Processor.valid_definition(event),"Definitions carry only conditions, weights and fixed gameplay effects")
		var details: Dictionary={"interaction":"WORK","reaction_1":"NEUTRAL","reaction_2":"NEUTRAL","tags_1":["EATING"],"tags_2":["EATING"]} if event.trigger=="social.resolved" else {"skill":"cooking","previous_rank":1,"new_rank":2}
		for condition in event.get("conditions",[]):
			if condition.has("role"):continue
			if condition.field == "pair.link_level":
				var links: RefCounted = f.registry.social_links
				check(links.commit_transition(links.prepare_transition(f.a,f.b,int(condition.value),600),600),"Fixture uses a real ordinary relationship")
				continue
			if condition.field == "pair.romantic_status":
				check(f.registry.family.set_romantic_status(f.a,f.b,Family.Romance.PARTNERS),"Fixture uses an existing couple")
				continue
			if condition.field == "pair.can_form": continue
			var key: String=condition.field.trim_prefix("context.")
			if condition.op=="eq":details[key]=condition.value
			elif condition.op=="has":details[key]=[condition.value]
			elif condition.op=="gte":details[key]=condition.value
		var identities: Array=[Result.resident(f.a,"actor")]
		if event.trigger=="social.resolved":identities.append(Result.resident(f.b,"other"))
		var input:=Result.new(f.a,event.trigger,"confirmed:"+event.id,600,identities,details)
		var chat:=Chat.new();var sink:=Sink.new();chat.setup(sink);f.processor.event_committed.connect(chat.publish)
		var out: Dictionary=f.processor.handle(input,1.0,[event] if story else [],[] if story else [event],Callable(),{"definition_id":"competition","instance_id":"competition/test"})
		check(out.status=="completed" and sink.texts.size()==1,"Every successful definition immediately produces exactly one technical notice")
		if out.status!="completed":cleanup(f);continue
		var packet: Dictionary=out.context
		check(packet.event_id==out.event_id and packet.definition_id==event.id and packet.source==("story" if story else "background") and packet.result_type==event.trigger and packet.result_id==input.snapshot().id,"Context identifies event, source and exact confirmed result")
		check(packet.minute==600 and packet.execution_minute==600 and packet.context==details,"Only confirmed result-specific data and game time are passed")
		check(packet.participants[0]=={"role":"actor","id":"a","instance":f.a.get_instance_id(),"name":"Тоби"} and packet.participants.size()==identities.size(),"Participants retain roles, IDs and original object identities with minimal names")
		check(packet.story==({"definition_id":"competition","instance_id":"competition/test"} if story else {}),"Only a selected story carries its definition and instance identity")
		check(packet.is_read_only() and packet.participants.is_read_only() and packet.participants[0].is_read_only() and packet.context.is_read_only() and packet.story.is_read_only(),"Subscribers cannot mutate shared context")
		var edited: Dictionary=packet.duplicate(true);edited.participants[0].name="Замена"
		check(packet.participants[0].name=="Тоби" and not sink.texts[0].contains("Замена"),"Editable subscriber copies do not affect other recipients")
		for effect in event.effects:
			if effect.op == "romance.set":
				check(f.registry.family.romantic_status(f.a,f.b) == Family.Romance[effect.status],"Technical notice follows the confirmed couple status")
				continue
			var owner: RefCounted=f.a if effect.owner=="actor" else f.b
			check(owner.moodlets.get_entry(effect.definition).expires_at_minute==720,"Fixed gameplay duration remains120 minutes")
		check(sink.texts[0].begins_with("Реплика для чата; "+event.get("title",Chat.EVENT_NAMES.get(event.id,""))+"; Тоби") and not sink.texts[0].contains("«"),"All production event IDs have central technical names, without resident quotes")
		var second_chat:=Chat.new();second_chat.setup(sink)
		check(not chat.publish(packet,input) and not second_chat.publish(packet,input) and sink.texts.size()==1,"Chat receipt prevents duplicate direct callbacks, including a replacement controller")
		var state: int=f.processor.rng.state
		check(f.processor.handle(input,1.0,[],[event]).status=="duplicate" and sink.texts.size()==1 and f.processor.rng.state==state,"Repeated confirmed result cannot publish or apply twice")
		cleanup(f)

func format_examples() -> void:
	var chat:=Chat.new()
	var packet: Dictionary={"definition_id":"social.meal_pleasant_company","participants":[{"id":"a","name":"Тоби"},{"id":"b","name":"Брум"}],"context":{"interaction":"MEAL","reaction_1":"POSITIVE","reaction_2":"POSITIVE"},"story":{}}
	check(chat.format_context(packet)=="Реплика для чата; Приятная трапеза; Тоби, Брум; MEAL; +/+.","Exact meal example")
	packet.definition_id="competition.barbs";packet.context={"interaction":"WORK","reaction_1":"NEGATIVE","reaction_2":"NEGATIVE"};packet.story={"definition_id":"competition"}
	check(chat.format_context(packet)=="Реплика для чата; Колкость; Тоби, Брум; WORK; −/−; Конкуренция.","Exact story example")
	packet.definition_id="personal.skill_progress_advanced";packet.participants.resize(1);packet.context={"skill":"cooking","new_rank":2};packet.story={}
	check(chat.format_context(packet)=="Реплика для чата; Повышение навыка; Тоби; Кулинария; ранг 2.","Exact skill example reuses existing localized skill names")
	packet.minute=1440
	check(chat.format_context(packet).ends_with("День 2 · Весна 00:00."),"Time comes from the supplied occurrence, without reading world state")
	check(chat.format_context({}).is_empty() and not chat.publish(packet),"Invalid context or unavailable sink fails only presentation")

func presentation_independence() -> void:
	for mode in ["absent","unbound","format","reject","freed","unready","detached"]:
		var f:=fixture();var event:=definition();event.effects=[mood(),mood("other","second")]
		var chat: RefCounted=NoFormatting.new() if mode=="format" else Chat.new()
		var sink:=Sink.new();sink.accepted=mode!="reject"
		if mode not in ["unbound","freed"]:chat.setup(sink)
		var feed: Node
		if mode in ["freed","unready","detached"]:
			feed=preload("res://scripts/social_feed.gd").new()
			if mode!="unready":root.add_child(feed)
			chat.setup(feed)
			if mode=="freed":feed.free()
			elif mode=="detached":root.remove_child(feed)
		if mode!="absent":f.processor.event_committed.connect(chat.publish)
		var input:=fact(f);var out: Dictionary=f.processor.handle(input,1.0,[],[event])
		check(out.status=="completed" and f.a.moodlets.get_entry("sample").expires_at_minute==720 and f.b.moodlets.get_entry("second").expires_at_minute==720 and f.messages.size()==1,"Chat failure cannot veto a complete gameplay transaction: "+mode)
		check(sink.texts.size()==int(mode=="reject"),"No retries, queues or extra publication paths: "+mode)
		var state: int=f.processor.rng.state
		check(f.processor.handle(input,1.0,[],[event]).status=="duplicate" and f.messages.size()==1 and f.processor.rng.state==state,"Failed presentation does not reopen receipt: "+mode)
		if mode!="absent":
			chat.setup(sink);var attempts: int=sink.texts.size()
			check(not chat.publish(out.context,input) and sink.texts.size()==attempts,"Failed delivery remains consumed without an automatic or manual retry")
		if is_instance_valid(feed):feed.free()
		cleanup(f)

func failed_effects_never_publish() -> void:
	var f:=fixture();var event:=definition();event.effects=[mood(),mood("other","second")];event.effects[1].modifiers=[{"channel":"need_growth_rate","need":"missing","multiplier":0.5}]
	var chat:=Chat.new();var sink:=Sink.new();chat.setup(sink);f.processor.event_committed.connect(chat.publish)
	check(f.processor.handle(fact(f),1.0,[],[event]).status=="prepare_failed" and f.messages.is_empty() and sink.texts.is_empty() and f.a.moodlets.size()==0 and f.b.moodlets.size()==0,"Rejected gameplay publishes neither context nor technical text")
	cleanup(f)

func context_survives_callbacks() -> void:
	var f:=fixture();var event:=definition();event.effects=[mood()]
	var original: int=f.a.get_instance_id()
	f.a.moodlets.changed.connect(func(_id):
		f.registry.unregister_resident("a");f.registry.register_resident(Person.new("a","Подмена",25)))
	var chat:=Chat.new();var sink:=Sink.new();chat.setup(sink);f.processor.event_committed.connect(chat.publish)
	var out: Dictionary=f.processor.handle(fact(f),1.0,[],[event])
	check(out.status=="completed" and out.context.participants[0].instance==original and out.context.participants[0].name=="Иван" and sink.texts.size()==1 and not sink.texts[0].contains("Подмена"),"Committed context keeps original identities after post-commit departure/replacement")
	cleanup(f)

func presentation_identity_does_not_veto_effect() -> void:
	var f:=fixture();var event:=definition();event.effects=[mood("other","second")]
	var store:=RejectingStore.new("b");store.refuse_at=999;store.bind_clock(f.clock);f.b.moodlets=store
	store.callback=func():f.registry.unregister_resident("a")
	var out: Dictionary=f.processor.handle(fact(f),1.0,[],[event])
	check(out.status=="completed" and f.b.moodlets.get_entry("second").expires_at_minute==720 and f.messages.size()==1 and out.context.participants[0].name=="Иван","A no-longer-available display participant does not veto valid mandatory recipient effects")
	cleanup(f)

func invalid_display_data_does_not_veto_effect() -> void:
	var f:=fixture();var event:=definition();event.effects=[mood()]
	var node:=Node.new()
	var input:=Result.new(f.a,"meal.completed","opaque",600,[Result.resident(f.a,"actor")],{"unsafe":node})
	var out: Dictionary=f.processor.handle(input,1.0,[],[event])
	check(out.status=="completed" and f.a.moodlets.get_entry("sample").expires_at_minute==720 and out.context.context.is_empty(),"Non-JSON display details neither reach chat nor veto valid effects")
	node.free();cleanup(f)

func mismatched_delivery() -> void:
	var f:=fixture();var input:=fact(f)
	var out: Dictionary=f.processor.handle(input,1.0,[],[definition()])
	var chat:=Chat.new();var sink:=Sink.new();chat.setup(sink)
	var wrong: Dictionary=out.context.duplicate(true);wrong["result_id"]="unrelated"
	check(not chat.publish(wrong,input) and sink.texts.is_empty(),"A mismatched receipt cannot authorize or consume another event's publication")
	check(chat.publish(out.context,input) and sink.texts.size()==1 and not chat.publish(out.context,input),"The correct packet is still deliverable exactly once")
	cleanup(f)
