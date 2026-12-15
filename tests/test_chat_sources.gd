extends SceneTree
const Chat=preload("res://scripts/chat_controller.gd")
const Result=preload("res://scripts/confirmed_game_result.gd")
const Person=preload("res://scripts/resident_data.gd")
const Definition=preload("res://scripts/building_definition.gd")
const T=preload("res://scripts/building_type.gd").Type
const Fixture=preload("res://tests/canonical_ui_fixture.gd")
const C=preload("res://scripts/world_3d/world_coordinates.gd")
const SocialEvent=preload("res://scripts/social_event.gd")
class ReactionRoll extends RefCounted:
	var value:=100.0
	func randf_range(_minimum: float, _maximum: float) -> float: return value
class Sink extends RefCounted:
	var texts: Array=[]
	var accept:=true
	var callback: Callable
	func add_message(text: String) -> bool:
		texts.append(text)
		if callback.is_valid(): callback.call()
		return accept
class RejectFormat extends Chat:
	func format_context(_packet: Dictionary) -> String: return ""
var checks:=0
var failures:=0
func _initialize() -> void: call_deferred("run")
func check(ok: bool, text: String) -> void:
	checks+=1
	if not ok: failures+=1;push_error(text)
func run() -> void:
	direct_sources()
	await placements()
	opening_failures()
	shepherd_statuses()
	relationship_notices()
	print("Chat sources: %d checks, %d failures" % [checks,failures])
	quit(int(failures!=0))
func direct_sources() -> void:
	var chat:=Chat.new();var sink:=Sink.new();chat.setup(sink)
	var actor:=Person.new("actor","Тоби",25)
	var other:=Person.new("actor","Подмена",25)
	var opening:=Result.new(actor,"building.unlocked","sawmill",601,[Result.resident(actor,"actor")],{"building_type":T.SAWMILL})
	check(not chat.publish_result(opening,other) and sink.texts.is_empty(),"Reused public ID cannot speak for the original discoverer")
	check(chat.publish_result(opening,actor) and sink.texts==["Реплика для чата; Открыта постройка; Тоби; Лесопилка."],"Opening is centrally formatted from confirmed type and original actor")
	check(not chat.publish_result(opening,actor) and sink.texts.size()==1,"Same opening receipt cannot publish twice")
	var placed:=Result.new(actor,"building.placed","site",602,[],{"building_type":T.SAWMILL,"building_id":"site"})
	sink.callback=func(): check(not chat.publish_result(placed),"Nested callback cannot publish the same player result again")
	check(chat.publish_result(placed) and sink.texts.back()=="Староста; Размещено строительство; Лесопилка.","Exact elder example and reentrant publication protection")
	sink.callback=Callable()
	var second_chat:=Chat.new();second_chat.setup(sink)
	check(not second_chat.publish_result(placed),"Replacing ChatController does not duplicate a consumed receipt")
	for mode in ["reject","missing","format"]:
		var controller: RefCounted=RejectFormat.new() if mode=="format" else Chat.new()
		var ui:=Sink.new();ui.accept=mode!="reject"
		if mode!="missing":controller.setup(ui)
		var fact:=Result.new(actor,"building.placed",mode,602,[],{"building_type":T.HOME})
		check(not controller.publish_result(fact),"Chat failure is returned without touching gameplay: "+mode)
		check(not controller.publish_result(fact) and ui.texts.size()==int(mode=="reject"),"Failed presentation remains one-shot: "+mode)
	var unsupported:=Result.new(actor,"construction.completed","other",602,[],{})
	check(not chat.publish_result(unsupported),"Construction completion remains chronicle-only")
	var invalid:=Result.new(actor,"building.placed","invalid",602,[],{"building_type":999})
	check(not chat.publish_result(invalid),"Invalid type is only a presentation refusal")
func placements() -> void:
	var world=Fixture.make(self)
	await physics_frame
	await physics_frame
	check(not world.social_feed.messages.any(func(label):return label.text.begins_with("Староста;")),"Starting buildings do not generate elder messages")
	var sink:=Sink.new();world.chat_controller.setup(sink)
	var definition=Definition.for_type(T.HOME)
	world._select_building_definition(definition)
	world.placement.update_world_position(C.to_world(Vector2(-600,350)))
	check(world.placement.can_place() and sink.texts.is_empty(),"Valid preview produces no chat")
	var before: int=world.buildings.size()
	var chronicle_before: Array=world.chronicle.entries()
	var built=world._confirm_building_placement(true)
	check(built!=null and world.buildings.size()==before+1 and sink.texts==["Староста; Размещено строительство; %s." % built.display_name],"Real player confirmation creates one site and immediately one elder message")
	check(world.placement.is_active(),"Repeated placement tool remains active as before")
	check(world._confirm_building_placement()==null and sink.texts.size()==1,"Occupied placement fails without a second message")
	world._sync_catalogue();world.building_ghost.refresh()
	check(sink.texts.size()==1,"Repeated UI refresh cannot repeat a player confirmation message")
	world._cancel_building_placement()
	check(world._confirm_building_placement()==null and sink.texts.size()==1,"Cancelled placement produces no message")
	check(world.chronicle.entries()==chronicle_before,"Placement chat does not modify SettlementChronicle")
	# Each kind of chat refusal leaves the real domain/UI confirmation complete.
	for index in 4:
		var mode: String=["reject","missing","format","absent"][index]
		var controller: RefCounted=RejectFormat.new() if mode=="format" else Chat.new()
		var ui:=Sink.new();ui.accept=mode!="reject"
		if mode!="missing":controller.setup(ui)
		world.chat_controller=null if mode=="absent" else controller
		world._select_building_definition(definition)
		world.placement.update_world_position(C.to_world(Vector2(-600+index*200,600)))
		check(world.placement.can_place(),"Independent valid placement fixture: "+mode)
		before=world.buildings.size()
		built=world._confirm_building_placement(true)
		check(built!=null and world.buildings.size()==before+1 and world.placement.is_active(),"Chat failure cannot cancel building or repeated tool: "+mode)
		world._cancel_building_placement()
	world.chat_controller=Chat.new();world.chat_controller.setup(sink)
	var debug=preload("res://scripts/debug_spawn_service.gd").new();debug.world=world
	var count: int=sink.texts.size()
	var spawned: Dictionary=debug.spawn_building(C.to_world(Vector2(-600,900)),Definition.for_type(T.BENCH))
	check(spawned.ok and sink.texts.size()==count,"Developer ready-building spawn is not a player construction notice")
	world.free()
func opening_failures() -> void:
	for mode in ["reject","missing","format","absent"]:
		var world=preload("res://tests/domain_world.gd").instantiate();root.add_child(world)
		world.game_time.set_process(false);world.game_logger.console_enabled=false;world.social_events.enabled=false
		var actor: RefCounted=world.residents[0]
		var controller: RefCounted=RejectFormat.new() if mode=="format" else Chat.new()
		var sink:=Sink.new();sink.accept=mode!="reject"
		if mode!="missing":controller.setup(sink)
		world.chat_controller=null if mode=="absent" else controller
		world.building_unlocks.observe("grain","open",actor,1,700)
		check(world.building_unlocks.is_unlocked(T.FARM) and world.chronicle.size()==1 and not actor.moodlets.get_entry("progress_driver").is_empty(),"Chat failure leaves opening, reward and chronicle intact: "+mode)
		world._on_building_discovered(T.FARM)
		check(world.chronicle.size()==1 and sink.texts.size()==int(mode=="reject"),"Failed opening presentation does not repeat or affect records: "+mode)
		world.free()
func shepherd_statuses() -> void:
	var world=Fixture.make(self)
	var job: Node=world.resident_runtimes[0].shepherd
	var sink:=Sink.new();world.chat_controller.setup(sink)
	var reasons: Dictionary=job.NOTICE_REASONS
	check(reasons.size()==Chat.SHEPHERD_REASONS.size(),"Every existing shepherd reason has a technical label")
	for message in reasons:
		var before: int=sink.texts.size()
		job._report_status(message)
		check(sink.texts.size()==before+1 and sink.texts.back().begins_with("Реплика для чата; Работа пастуха; ") and sink.texts.back().ends_with(Chat.SHEPHERD_REASONS[reasons[message]]+"."),"Existing refusal/cancellation routes to ChatController: "+message)
	job._report_status("")
	check(sink.texts.size()==reasons.size(),"An empty reason still produces no message")
	world.chat_controller.setup(null)
	job._report_status("Действие прервано")
	check(job.phase==job.Phase.NONE,"Unavailable chat has no shepherd operation effects")
	world.free()

func relationship_notices() -> void:
	var world=Fixture.make(self)
	world.game_time.set_process(false)
	world._day_background=[]
	var sink:=Sink.new()
	world.chat_controller.setup(sink)
	var a: RefCounted=world.residents[0]
	var b: RefCounted=world.residents[1]
	a.resident_name="Тоби"
	b.resident_name="Брум"
	a.set_traits([])
	b.set_traits([])
	var links: RefCounted=world.player_control.social_links
	var receipts: Array=[]
	links.transition_committed.connect(func(receipt):receipts.append(receipt))
	var minute: int=world.game_time.total_minutes
	check(links.commit_transition(links.prepare_transition(a,b,1,minute),minute),"The shared commit path also publishes scripted changes")
	check(sink.texts.size()==1,"The scripted change establishes a recent publication")
	a.set_opinion(b.id,46)
	b.set_opinion(a.id,48)
	var rolls:=ReactionRoll.new()
	world.social_events.rng=rolls
	var result: RefCounted=world.social_events.resolve(a,b,SocialEvent.Context.WORK)
	check(result!=null and links.get_level(a,b)==2 and sink.texts.size()==2 and sink.texts.back()=="Изменение отношений; Тоби, Брум; Приятели → Друзья; opinion: 47/49.","Confirmed transition bypasses the recent-message interval with exact final opinions")
	if receipts.size()==2:
		check(world.chat_controller._reaction_kind({"result_type":"relationship.changed"})=="system" and not world.chat_controller.publish_result(receipts.back()) and sink.texts.size()==2,"A transition is a system notice and cannot be published again")
	else: check(false,"Each transition produces one receipt")
	sink.accept=false
	a.set_opinion(b.id,31)
	b.set_opinion(a.id,75)
	sink.callback=func():
		check(links.get_level(a,b)==1 and a.get_opinion(b.id)==30 and b.get_opinion(a.id)==50,"The chat sees the complete transition before drawing or refusing the notice")
	rolls.value=0.0
	result=world.social_events.resolve(a,b,SocialEvent.Context.WORK)
	check(result!=null and links.get_level(a,b)==1 and a.get_opinion(b.id)==30 and b.get_opinion(a.id)==50 and receipts.size()==3,"A rejected chat delivery cannot cancel the committed level or clamps")
	if result!=null and receipts.size()==3:
		check(result.confirmed_context().payload.opinion_after_2==74 and receipts.back().snapshot().context.opinion_2==50,"The ordinary reaction keeps its own delta and the separate transition captures the clamp")
	sink.callback=Callable()
	world.free()
