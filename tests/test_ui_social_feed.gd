extends SceneTree
const F=preload("res://tests/residents_ui_fixture.gd")
const E=preload("res://scripts/social_event.gd")
var checks:=0
var failures:=0
func _initialize() -> void: call_deferred("run")
func check(ok: bool,message: String) -> void:
	checks+=1
	if not ok: failures+=1;push_error(message)
func run() -> void:
	var world=F.create(self)
	var received: Array[String]=[]
	world.day_events.event_committed.connect(func(context,_receipt):received.append(preload("res://scripts/chat_controller.gd").new().format_context(context)))
	var initial: int=world.social_feed.messages.size()
	# Isolate the domain contact from the existing 50% daytime narrative gate.
	var probe:=RandomNumberGenerator.new()
	for seed_value in 1000:
		probe.seed=seed_value
		if probe.randf()>=0.5:
			world.day_events.rng.seed=seed_value
			break
	var event=world.social_events.resolve(world.residents[0],world.residents[1],E.Context.CONVERSATION)
	check(event!=null and world.social_feed.messages.size()==initial and received.is_empty(),"A refused narrative admission adds no message to the confirmed domain contact")
	check(world.day_events.rng.state==probe.state,"The actual contact consumes exactly one unsuccessful narrative admission")
	# Exercise both confirmed sources through the same ChatController.
	world.chat_controller.advance(world.chat_controller.background_interval_seconds + 0.01) # Test delivery past the cooldown boundary.
	preload("res://tests/day_effect_test_setup.gd").emit_notice(world)
	check(world.social_feed.messages.back().text==received.back(),"Daytime message keeps exact sender and text")
	world.resident_runtimes[0].shepherd._report_status("Мне некуда привести овцу")
	check(world.social_feed.messages.back().text=="Реплика для чата; Работа пастуха; %s; Некуда привести овцу." % world.residents[0].resident_name,"Shepherd status uses central technical formatting")
	var before: Array=received.duplicate()
	world.social_feed._show_latest()
	check(received==before,"Rendering cannot generate additional social messages")
	check(world.social_feed._column.get_child(0).get_child(0).text==world.social_feed.messages.back().text,"Latest actual message remains at top")
	var game_minute: int=world.game_time.total_minutes
	paused=true
	await create_timer(12.15,true).timeout
	check(world.social_feed.messages.is_empty() and not world.social_feed.visible,"Original 12-second real lifetime expires even while simulation paused")
	check(world.game_time.total_minutes==game_minute and received==before,"Expiry does not advance game time or publish events")
	paused=false
	world.free()
	print("E5 social feed: %d checks, %d failures" % [checks,failures])
	quit(1 if failures else 0)
