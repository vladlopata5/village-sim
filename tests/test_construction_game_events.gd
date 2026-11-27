extends "res://tests/test_staged_builder.gd"

func run() -> void:
	await fixed_notifications()
	await callback_and_lifecycle()
	await actual_builders()
	print("Construction notifications: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func notification_world(legacy: bool) -> Node:
	var world = load("res://scenes/main_3d.tscn").instantiate()
	world.legacy_events_enabled = legacy
	root.add_child(world)
	world.game_time.set_process(false); world.game_time.total_minutes = 420
	world.game_logger.console_enabled = false; world.social_events.enabled = false
	world.decision_dispatcher.set_process(false)
	for runtime in world.resident_runtimes:
		runtime.decision._deciding = true; runtime.view.set_physics_process(false)
		runtime.data.set_traits([]); runtime.intents.abort_current(runtime.intents.current_intent)
		for need in runtime.data.needs.values(): need.value = 0
	return world

func simple_site(world: Node, id: StringName = &"notice-site") -> RefCounted:
	var definition: RefCounted = D.for_type(T.HOME)
	definition.construction_requirements = {}; definition.construction_work_required = 1; definition.max_builders = 8
	preload("res://tests/construction_recipe_expectations.gd").single_stage(definition)
	var site := B.new(id, definition, Vector2.ZERO, B.State.UNDER_CONSTRUCTION)
	site.bind_result_context(world.game_time, world.player_control)
	world._observe_building_completion(site); world._observe_building_completion(site)
	check(site.construction_completed.get_connections().size() == 1, "Repeated registration keeps exactly one Main subscription")
	return site

func completion_entries(world: Node) -> Array:
	return world.chronicle.entries().filter(func(e): return e.definition_id == "personal.construction_finished")

func disconnect_site(site: RefCounted) -> void:
	for signal_name in ["construction_changed", "construction_completed"]:
		for connection in site.get_signal_connection_list(signal_name): site.disconnect(signal_name, connection.callable)

func fixed_notifications() -> void:
	for legacy in [false, true]:
		for ids in [[], ["missing"], ["inactive"], ["a", "b"]]:
			var world := notification_world(legacy)
			var site := simple_site(world)
			for id in ids:
				var builder_id: String = world.residents[0].id if id == "a" else world.residents[1].id if id == "b" else id
				check(site.claim_builder_slot(builder_id), "Confirmed claims include both actual and unavailable builders")
			var messages: int = world.social_feed.messages.size()
			var before: Array = world.residents.map(func(p): return [p._skill_xp.duplicate(true), p.moodlets.find()])
			var rng: Array = []
			if legacy: rng = [world.game_events.selector.rng.state, world.game_events.executor.rng.state, world.game_events.candidate_picker.rng.state]
			site.construction_completed.emit({"initial_construction":true, "minute":1})
			check(completion_entries(world).is_empty(), "Synthetic signal without a confirmed first-build receipt cannot announce construction")
			check(site.add_construction_work(1) and site.complete_construction(1440), "Actual first construction completes")
			var rows := completion_entries(world)
			check(rows.size() == 1 and rows[0].minute == 1440 and rows[0].text == "Завершено строительство «%s»." % site.display_name and rows[0].participants == [{"kind":"building", "id":String(site.id)}], "Guaranteed objective record has the building, captured date and no selected builder")
			check(world.social_feed.messages.size() == messages and world.residents.map(func(p): return [p._skill_xp.duplicate(true), p.moodlets.find()]) == before, "Notification grants neither work_satisfaction, XP nor additional chat")
			var fact: RefCounted = site.construction_result()
			site.construction_completed.emit({"initial_construction":false, "building_name":"spoof", "minute":5})
			site.construction_changed.emit(); world._on_building_completed({}, weakref(site))
			check(not site.complete_construction(1441) and completion_entries(world) == rows and site.construction_result() == fact, "Duplicate delivery or ordinary state change cannot alter or repeat the entry")
			if legacy: check(rng == [world.game_events.selector.rng.state, world.game_events.executor.rng.state, world.game_events.candidate_picker.rng.state] and world.game_events.completed_events().is_empty(), "No old candidate lottery, admission or consequence roll is used")
			disconnect_site(site); world.free(); await process_frame

func callback_and_lifecycle() -> void:
	var world := notification_world(false)
	var site := simple_site(world)
	site.claim_builder_slot(world.residents[0].id)
	var changed := func():
		if site.is_built():
			world.game_time.total_minutes = 2000
			world.player_control.unregister_resident(world.residents[0].id)
	site.construction_changed.connect(changed)
	check(site.add_construction_work(1) and site.complete_construction(), "Completion with callback departure succeeds without an assigned resident")
	var rows := completion_entries(world)
	check(rows.size() == 1 and rows[0].minute == 420 and site.construction_result().snapshot().context.assigned_builder_ids.size() == 1, "Clock and builder snapshot are captured before later state callbacks")
	site.construction_changed.disconnect(changed)
	check(site.set_work_direction(B.WorkDirection.DEMOLISH) and site.set_work_direction(B.WorkDirection.BUILD), "Existing restoration path remains available")
	site.work_paused = false
	check(site.complete_construction(2001) and completion_entries(world) == rows, "Restoring a previously built object creates no new notification")
	check(site.begin_upgrade(), "Existing home upgrade starts")
	site.work_paused = false
	for stage in site.construction_definition().construction_stages:
		for resource in stage.materials: check(site.add_delivered_material(resource, stage.materials[resource]), "Upgrade materials supplied normally")
		check(site.add_construction_work(stage.work_minutes), "Upgrade work supplied normally")
	check(site.complete_construction(2002) and site.level == 2 and completion_entries(world) == rows, "Upgrade does not fabricate another initial-construction notification")
	var cancelled := simple_site(world, &"cancelled")
	check(cancelled.set_work_direction(B.WorkDirection.DEMOLISH) and not cancelled.complete_construction(2003) and completion_entries(world) == rows, "Unfinished or reversed construction stays silent")
	var already_built := B.new(&"existing", D.for_type(T.HOME))
	world._observe_building_completion(already_built)
	check(already_built.construction_completed.get_connections().is_empty(), "Built objects do not retroactively acquire a first-build notification")
	var definition: RefCounted = D.for_type(T.HOME)
	definition.construction_requirements = {}; definition.construction_work_required = 1
	preload("res://tests/construction_recipe_expectations.gd").single_stage(definition)
	var edited := B.new(&"edited-signal", definition, Vector2.ZERO, B.State.UNDER_CONSTRUCTION)
	edited.bind_result_context(world.game_time, world.player_control)
	edited.construction_completed.connect(func(payload): payload.minute = 1; payload.building_name = "Подмена"; payload.initial_construction = false)
	world._observe_building_completion(edited)
	check(edited.add_construction_work(1) and edited.complete_construction(1440), "Real receipt exists before mutable signal subscribers")
	var new_rows := completion_entries(world)
	var edited_entry: Array = new_rows.filter(func(e): return e.participants[0].id == "edited-signal")
	check(new_rows.size() == 2 and edited_entry.size() == 1 and edited_entry[0].minute == 1440 and edited_entry[0].text == "Завершено строительство «%s»." % edited.display_name, "Notification ignores edits to signal time, name and initial-construction flag")
	disconnect_site(edited); disconnect_site(site); disconnect_site(cancelled); world.free(); await process_frame

func actual_builders() -> void:
	var world := F.create(self)
	var site := place(world, T.SAWMILL, Vector3(-12, 0, 16)); supply(world, site)
	var actors := workers(world)
	var snapshots: Array = []
	site.construction_completed.connect(func(snapshot): snapshots.append(snapshot.duplicate(true)))
	check(world._request_work(actors[0]) and world._request_work(actors[1]), "Both actual Builder controllers claim the real site")
	await drive(world, site, actors)
	var entries := completion_entries(world)
	check(site.is_built() and site.active_builder_ids.is_empty() and snapshots.size() == 1, "Actual staged physical work completes once and clears claims")
	check(snapshots[0].assigned_builder_ids.size() == 2 and snapshots[0].assigned_builder_ids.has(actors[0].data.id) and snapshots[0].assigned_builder_ids.has(actors[1].data.id), "Both builders survive the unchanged pre-clear snapshot")
	check(entries.size() == 1 and entries[0].minute == snapshots[0].minute and entries[0].text.contains(site.display_name), "Live staged builders create one objective notification with the actual completion minute")
	check(world.residents.all(func(p): return p.moodlets.find({"type":"work_satisfaction"}).is_empty()), "No builder receives the retired inert satisfaction moodlet")
	check(world.game_events.completed_events().values().all(func(e): return e.definition_id != "personal.construction_finished"), "Old construction definition cannot execute in parallel")
	check(world._activated_buildings.has(site.id) and world.logistics._buildings.has(site.id), "Ordinary building/production activation remains intact")
	for resource in [R.LOG, R.STONE]: check(site.get_construction_reserved_in(resource) == 0 and world.warehouse_data.resources.get_reserved_out(resource) == 0, "Actual material reservations are released normally")
	world.free(); await process_frame
