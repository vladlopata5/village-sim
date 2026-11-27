extends "res://tests/test_day_simple_social.gd"
const Chronicle = preload("res://scripts/settlement_chronicle.gd")

func _run() -> void:
	shared_transaction()
	await legacy_owner_and_lifetime()
	await no_legacy_main()
	print("Chronicle ownership: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func shared_transaction() -> void:
	for invalid in [false, true]:
		var f := fixture()
		var history: RefCounted = f.service.chronicle
		check(history == f.service.chronicle and history == f.service.executor.chronicle, "Caller, service and executor share the injected store")
		var data := content(f.service)
		data.definitions[0].effects.append({"op":"chat.say", "owner":{"role":"actor"}, "text":"Вот это день!"})
		if invalid: data.definitions[0].text.chronicle = "{payload.missing}"
		load_content(f, data)
		var notices: Array = []
		f.a.moodlets.changed.connect(func(_id): notices.append(["moodlet", history.size(), f.service.completed_events().size()]))
		history.changed.connect(func(id):
			notices.append(["history", f.a.moodlets.size(), f.service.replay(id).status])
			f.service.executor.publish(id))
		f.service.resident_message.connect(func(_id, _name, _text): notices.append(["chat", history.size(), f.a.moodlets.size()]))
		var result := raise_rank(f)
		if invalid:
			check(result.status != "completed" and history.size() == 0 and f.a.moodlets.size() == 0 and notices.is_empty(), "Invalid chronicle text cancels every effect and notice with an external store")
		else:
			check(result.status == "completed" and history.size() == 1, "Legacy event commits into the caller-owned chronicle")
			var entry: Dictionary = history.entries()[0]
			check(entry.minute == 635 and Chronicle.time_text(entry.minute) == "10:35" and Chronicle.date_text(entry.minute) == "День 1 · Весна", "Injected storage preserves real game time and date")
			check(notices == [["moodlet", 1, 1], ["moodlet", 1, 1], ["history", 2, "completed"], ["chat", 1, 2]], "All writes and completion metadata precede notices; chat follows store notices and nested publish is idempotent")
			var original: Array = history.entries()
			var draws: Array = [f.rng.draws, f.service.executor.rng.draws]
			f.service.replay(result.occurrence_id)
			check(history.entries() == original and [f.rng.draws, f.service.executor.rng.draws] == draws and notices.size() == 4, "Replay neither appends, notifies nor consumes RNG")
		for connection in history.changed.get_connections(): history.changed.disconnect(connection.callable)
		cleanup(f)
		check(history.size() == int(not invalid), "The caller retains history after the service is destroyed")

func legacy_owner_and_lifetime() -> void:
	var world := prepare_main()
	var history: RefCounted = world.chronicle
	var window: Control = world.chronicle_window
	check(history == world.game_events.chronicle and history == world.game_events.executor.chronicle and history == window.store, "Main3D owns one exact store used by service, executor and UI")
	check(history.size() == 1 and history.entries()[0].definition_id == "building.open.shepherd_hut", "Startup discovery retains its original narrative entry")
	world.game_ui.open_window(&"chronicle"); await process_frame
	check(window.visible and not window.empty_label.visible, "Existing history window renders committed legacy records")
	var before: Array = history.entries()
	world.game_events.free(); world.game_events = null
	world.game_ui.open_window(&"residents"); world.game_ui.open_window(&"chronicle")
	await process_frame
	check(world.chronicle == history and window.store == history and history.entries() == before and window.visible, "Destroying the optional service preserves history and its direct UI connection")
	world.free(); await process_frame
	check(history.changed.get_connections().is_empty(), "Destroying the world disconnects the UI from the externally retained store")

func no_legacy_world() -> Node:
	var world = load("res://scenes/main_3d.tscn").instantiate()
	world.legacy_events_enabled = false
	check(world.game_events == null and world.chronicle != null, "Real Main3D scene creates its chronicle without ever constructing GameEventService")
	root.add_child(world)
	world.game_time.set_process(false); world.game_time.total_minutes = 420
	world.game_logger.console_enabled = false; world.decision_dispatcher.set_process(false)
	for runtime in world.resident_runtimes:
		runtime.decision._deciding = true; runtime.view.set_physics_process(false)
		runtime.intents.abort_current(runtime.intents.current_intent)
		runtime.data.set_traits([])
		for need in runtime.data.needs.values(): need.value = 0
		world.player_control.assign_profession(runtime.data.id, ProfessionType.NONE)
	world.social_events.rng = SocialRng.new(); world.social_events.enabled = true
	return world

func no_legacy_main() -> void:
	var world := no_legacy_world()
	var history: RefCounted = world.chronicle
	var window: Control = world.chronicle_window
	check(world.game_events == null and window.store == history and history.size() == 1 and history.entries()[0].definition_id == "building.open.shepherd_hut", "Independent confirmed sheep opening is recorded without the legacy service")
	world.construction_panel.buttons[&"chronicle"].pressed.emit(); await process_frame
	check(window.visible and not window.empty_label.visible, "The normal green-panel button opens the independently populated history without a legacy service")
	world.game_ui.open_window(&"residents")
	world.game_ui.open_window(&"chronicle"); await process_frame
	check(window.visible and world.game_ui.try_escape() and not window.visible, "Window switching and Esc keep working without the service")
	var messages: Array = []
	world.day_events.resident_message.connect(func(id, name, text): messages.append([id, name, text]))
	world.day_events.rng.seed = gate_seed(true)
	var result := contact(world, SocialResult.Context.WORK, [50, 50])
	check(result.confirmed_result() != null and messages.size() == 1 and messages.back()[0] == world.residents[0].id, "Confirmed contact still reaches the production business-chat background")
	MoodSetup.set_value(world.residents[0], 20); MoodSetup.set_value(world.residents[1], 50)
	world.day_events.rng.seed = gate_seed(true)
	result = contact(world, SocialResult.Context.WORK, [0, 0])
	var snapshot: Dictionary = result.confirmed_result().snapshot().context
	check(messages.size() == 2 and world.residents[0].moodlets.is_active("angry", world.game_time.total_minutes), "New anger background still grants its guaranteed moodlet and chat")
	check(world.residents[0].get_opinion(world.residents[1].id) == snapshot.opinion_after_1 and world.residents[1].get_opinion(world.residents[0].id) == snapshot.opinion_after_2, "Independent social simulation commits both directed opinions")
	world.residents[0].moodlets.remove("angry")
	for index in 2: world.player_control.assign_profession(world.residents[index].id, ProfessionType.COOK)
	var probe := RandomNumberGenerator.new()
	for value in 1000:
		probe.seed = value
		if probe.randi_range(0, world.residents.size() - 1) == 0:
			world.story_director.rng.seed = value; break
	world.game_time.debug_skip_minutes(960)
	check(world.story_director.active_stories().size() == 1, "Real night schedule launches Competition without a legacy service")
	world.game_time.debug_skip_minutes(480)
	resolve_pair(world, world.residents[0], world.residents[1], [0, 0])
	check(messages.size() == 3 and world.residents[0].moodlets.is_active("irritation", world.game_time.total_minutes) and not world.residents[0].moodlets.is_active("angry", world.game_time.total_minutes), "Competition takes priority over the eligible anger background and applies its existing effects")
	check(world.chronicle == history and history.size() == 1, "Background/story channels add no entries beyond the independent startup discovery")
	world.game_ui.open_window(&"chronicle"); await process_frame
	check(window.visible and not window.empty_label.visible and history.changed.get_connections().size() == 1, "One direct UI subscription survives contacts, midnight and story execution")
	world.free(); await process_frame
	check(history.changed.get_connections().is_empty(), "No absent-service UI subscription leak")
