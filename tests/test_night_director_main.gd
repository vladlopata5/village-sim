extends "res://tests/test_day_work_business_chat.gd"
const Night = preload("res://scripts/night_story_director.gd")

func _run() -> void:
	await empty_catalog_and_calendar()
	await accelerated_boundaries()
	await maintenance_and_departure()
	await start_inside_night()
	print("Main3D night director: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func trace_director(world: Node) -> Array:
	var lines: Array = []
	world.game_logger.line_logged.connect(func(line, _level):
		if "NightStoryDirector:" in line: lines.append(line))
	return lines

func processed(lines: Array) -> Array:
	return lines.filter(func(line): return "status=processed " in line)

func test_definition() -> Dictionary:
	return {"id": "test.integration", "roles": ["actor"], "weight": 1, "max_days": 10,
		"start_conditions": [
			{"role": "actor", "field": "traits", "op": "has", "value": "GLUTTON"},
			{"role": "actor", "field": "need.hunger", "op": "eq", "value": 11}],
		"finish_conditions": [], "state": {}, "events": ["test.chat"],
		"continuations": [{"story": "", "weight": 1}]}

func empty_catalog_and_calendar() -> void:
	var world := prepare_main()
	var lines := trace_director(world)
	check(world.story_director.get_script() == Night and world.story_director.active_stories().is_empty(), "The real scene creates its one empty director")
	check(not world.game_logger.debug_enabled, "Night diagnostics are disabled by the existing default debug flag")
	var connections: Array = world.game_time.get_signal_connection_list("phase_changed")
	check(connections.filter(func(row): return row.callable == world._on_story_phase_changed).size() == 1, "Exactly one phase subscription, without a timer or frame callback")
	check(world.game_time.get_signal_connection_list("minute_changed").all(func(row): return row.callable != world._on_story_phase_changed), "Director is not polled every minute")
	world.game_time.debug_skip_minutes(959) # 07:00 -> 22:59, preserving all existing updates.
	var before: int = world.story_director.rng.state
	world.game_time.debug_skip_minutes(1)
	check(lines.is_empty() and world.story_director.rng.state != before, "An empty-catalog pass runs without DEBUG output")
	before = world.story_director.rng.state
	world.game_logger.debug_enabled = true
	world.game_time.debug_skip_minutes(60)
	check(world.game_time.total_minutes == 1440 and lines.is_empty() and world.story_director.rng.state == before, "Midnight produces no second pass")
	world.game_time.phase_changed.emit("Ночь")
	check(processed(lines).is_empty() and "status=already_processed" in lines.back() and world.story_director.rng.state == before, "A duplicate phase notification cannot process a night twice")
	world.game_time.debug_skip_minutes(1440 + 360)
	check(processed(lines).size() == 1 and "minute=2820" in processed(lines)[0] and "night=2" in processed(lines)[0], "A jump through a whole night calls synchronously at its real 23:00 boundary")
	check(world.game_time.total_minutes == 3240 and world.story_director.active_stories().is_empty(), "An empty catalog remains harmless after dawn")
	world.game_time.debug_skip_minutes(2 * 1440)
	check(processed(lines).size() == 3 and "night=4" in processed(lines).back(), "All crossed nights in a multi-day jump are processed once")
	check(processed(lines).all(func(line): return "finished=0 started=0 active=0" in line), "Empty production catalog creates no stories or effects")
	world.free()
	await process_frame

func accelerated_boundaries() -> void:
	for speed in [1, 2, 4, 20]:
		var world := prepare_main()
		var lines := trace_director(world)
		world.game_logger.debug_enabled = true
		world.game_time.debug_skip_minutes(959)
		world.game_time.set_speed(speed)
		paused = true
		world.game_time.advance(100)
		check(world.game_time.total_minutes == 1379 and lines.is_empty(), "Pause cannot start a night pass at speed %d" % speed)
		paused = false
		world.game_time.advance(1.0 / speed)
		check(world.game_time.total_minutes == 1380 and processed(lines).size() == 1, "The same boundary processes once at speed %d" % speed)
		world.game_time.advance(60.0 / speed)
		check(world.game_time.total_minutes == 1440 and processed(lines).size() == 1, "Acceleration preserves midnight identity at speed %d" % speed)
		world.game_time.advance(360.0 / speed)
		check(world.game_time.total_minutes == 1800 and processed(lines).size() == 1, "Dawn does not add a pass at speed %d" % speed)
		world.free()
		await process_frame

func maintenance_and_departure() -> void:
	var world := prepare_main()
	world.game_time.debug_skip_minutes(959)
	var actor: Node = world.resident_runtimes.back()
	actor.data.add_trait(Traits.Type.GLUTTON)
	actor.data.hunger = 10
	actor.need_dynamics._fractions[0] = 56
	var mood: int = actor.data.mood
	var test_story := test_definition()
	test_story.start_conditions.append({"role": "actor", "field": "mood", "op": "eq", "value": mood})
	check(world.story_director.configure([test_story]), "Only the test injects a small non-production definition")
	world.story_director.rng.seed = _lead_seed(world.residents.size(), world.residents.size() - 1)
	check(actor.data.memories.add({"id": "night-test", "type": "test", "topic": "test", "text": "Тест ночного обслуживания", "strength": 30, "created_minute": 1379, "source_occurrence_id": "test/night", "tags": [], "provenance": {"kind": "experienced"}}), "A normal memory is prepared for existing nightly decay")
	check(actor.data.moodlets.add({"id": "expires", "type": "expires", "created_minute": 1379, "expires_at_minute": 1380, "source_occurrence_id": "test/moodlet", "modifiers": [{"channel": "mood.offset", "value": 10}, {"channel": "need_growth_rate", "need": "hunger", "multiplier": 0.5}]}), "A normal modifier expires exactly at the boundary")
	var order: Array = []
	actor.data.memories.changed.connect(func(id):
		if id == "night-test": order.append("memory"))
	actor.data.moodlets.changed.connect(func(id):
		if id == "expires": order.append("moodlet"))
	actor.data.get_need(0).changed.connect(func(): order.append("need"))
	world.game_time.minute_changed.connect(func(minute):
		if minute == 1380: order.append("minute_done"))
	world.game_logger.debug_enabled = true
	var lines := trace_director(world)
	world.game_logger.line_logged.connect(func(line, _level):
		if "NightStoryDirector:" in line and "status=processed " in line: order.append("director"))
	var day_rng: int = world.day_events.rng.state
	var contacts: int = world.social_contacts.operation_statistics.contacts
	world.game_time.debug_skip_minutes(1)
	print("NIGHT_MAINTENANCE_ORDER ", JSON.stringify(order))
	check(order == ["memory", "moodlet", "need", "minute_done", "director"], "Existing memory -> moodlet -> need updates finish before the director phase callback")
	check(actor.data.memories.get_entry("night-test").strength == 25 and actor.data.moodlets.size() == 0 and actor.data.hunger == 11, "Night maintenance and the exact-minute normal hunger rate remain intact")
	check(world.story_director.active_stories().size() == 1 and world.story_director.active_stories()[0].roles.actor.instance == actor.data.get_instance_id(), "Story conditions see the updated need and expired mood bonus")
	check(world.day_events.rng.state == day_rng and world.social_contacts.operation_statistics.contacts == contacts, "The night pass neither consumes daytime RNG nor creates another social contact")
	check("finished=0 started=1 active=1" in processed(lines)[0], "Existing logger reports the confirmed pass results")
	var departed: RefCounted = actor.data
	world.player_control.unregister_resident(departed.id, false)
	var replacement := Data.new(departed.id, "Иван", 25)
	world.player_control.register_resident(replacement)
	check(world.story_director.active_stories().size() == 1 and world.story_director.events_for(replacement).is_empty(), "Departure is not a daytime story pass and a reused ID never inherits a role")
	world.game_time.debug_skip_minutes(1440)
	check(world.story_director.active_stories().is_empty() and "finished=1 started=0 active=0" in processed(lines).back(), "The next real night finishes the departed actor's story")
	world.free()
	await process_frame

func _lead_seed(count: int, wanted: int) -> int:
	var probe := RandomNumberGenerator.new()
	for value in 1000:
		probe.seed = value
		if probe.randi_range(0, count - 1) == wanted: return value
	return 0

func start_inside_night() -> void:
	var world = load("res://scenes/main_3d.tscn").instantiate()
	world.get_node("GameTime").total_minutes = 1440 + 60
	world.game_logger.console_enabled = false
	world.game_logger.debug_enabled = true
	var lines := trace_director(world)
	root.add_child(world)
	world.game_time.set_process(false)
	check(processed(lines).size() == 1 and "night=1" in processed(lines)[0], "A scene initialized at 01:00 processes the current night once")
	world.game_time.phase_changed.emit("Ночь")
	check(processed(lines).size() == 1 and world.story_director.active_stories().is_empty(), "A repeated night signal after startup is still harmless")
	world.game_logger.debug_enabled = false
	var count: int = lines.size()
	world.game_time.phase_changed.emit("Ночь")
	check(lines.size() == count, "The existing debug flag disables subsequent diagnostics")
	world.free()
	await process_frame
