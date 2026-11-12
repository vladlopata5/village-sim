extends "res://tests/test_textile_production.gd"

const Social = preload("res://scripts/social_event.gd")
const Activity = preload("res://scripts/resident_activity.gd").Type
const Data = preload("res://scripts/resident_data.gd")
const Skill = preload("res://scripts/skill_type.gd")
const MoodSetup = preload("res://tests/mood_test_setup.gd")
const Assignment = preload("res://scripts/resident_assignment.gd")

class CallbackRolls extends RefCounted:
	var before_roll: Callable
	func randf_range(_from: float, _to: float) -> float:
		return _draw()
	func randf() -> float:
		return _draw()
	func _draw() -> float:
		if before_roll.is_valid():
			var callback := before_roll
			before_roll = Callable()
			callback.call()
		return 0.0

func run() -> void:
	await reproduce()
	for departing in [0, 1]:
		await approach(departing)
		await venue_wait(departing)
		await departure_during_arrival(departing)
	await reentrant_opinions()
	await pending_intent()
	await venue_reservation_callback()
	await game_event_departure()
	print("Social departure: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)

func reproduce() -> void:
	seed(777)
	var world := F.create(self)
	world.game_time.total_minutes = 360
	var actor = world.resident_runtimes[0]
	var target = world.resident_runtimes[1]
	var a: RefCounted = actor.data
	var b: RefCounted = target.data
	var control = world.player_control
	var links = control.social_links
	check(links.commit_transition(links.prepare_transition(a, b, 1, 360), 360), "Diagnostic fixture: same +1 link as the long-run probe")
	a.set_opinion(b.id, 20)
	b.set_opinion(a.id, 21)
	check(not world.social_world.target_option(a.id, b.id).is_empty(), "Registered target is available")
	var notifications: Array = []
	world.social_events.event_resolved.connect(func(result): notifications.append(result))
	world.social_events.interaction_committed.connect(func(result): notifications.append(result))
	var before := snapshot(world, a, b)
	world.social_events.set_seed(777)
	var rng_state: int = world.social_events.rng.state
	world.social_events.enabled = true
	control.unregister_resident(b.id, false)
	control.unregister_resident(b.id, false)
	check(target.is_inside_tree() and world.social_world.get_runtime(b.id) == null, "Inactive resident can retain its loaded runtime")
	check(world.social_world.target_option(a.id, b.id).is_empty(), "Departed target is unavailable")
	check(world.social_world.options_for(a.id).all(func(option): return option.target_id != b.id), "Automatic selection excludes the target")
	check(world.social_world.options_for(b.id).is_empty() and not target.social.try_social_at(a.id, 5000), "Departed resident cannot initiate")
	check(world.social_events.resolve(a, b, Social.Context.CONVERSATION) == null, "Late resolve rejects a departed target")
	check(world.social_events.resolve(b, a, Social.Context.MEAL) == null, "Late resolve rejects a departed source")
	check(world.social_events.trigger(target, Social.Context.WORK, &"test") == null, "Inactive runtime cannot publish a work contact")
	check(snapshot(world, a, b) == before and world.social_events.rng.state == rng_state and notifications.is_empty(),
		"Refusal preserves +20/+21, link, cooldown, stores, RNG and event history")
	var newcomer := Data.new("unrelated_newcomer", "Новый житель", 25)
	check(world.register_spawned_resident(newcomer, Vector3(-16, 0, 20)) != null and control.get_resident(b.id) == null,
		"Registering an unrelated newcomer cannot reactivate a departed resident")
	control.register_resident(b)
	check(world.social_world.get_runtime(b.id) == target and not world.social_world.target_option(a.id, b.id).is_empty()
		and snapshot(world, a, b) == before, "Same identity returns with its existing social data")
	world.game_events.selector.set_chance("social.resolved", 0) # This fixture checks ordinary contact commits, not optional story bonuses.
	world.social_events.rng = CallbackRolls.new() # Explicit two negative reactions, independent of balance-specific seed outcomes.
	var active = world.social_events.resolve(a, b, Social.Context.CONVERSATION)
	check(active != null and notifications.size() == 2 and a.get_opinion(b.id) == 19 and b.get_opinion(a.id) == 20,
		"With both registered, explicit rolls commit both negative reactions")
	control.unregister_resident(b.id, true)
	var replacement := Data.new(b.id, "Новая жительница", 25)
	control.register_resident(replacement)
	check(links.get_level(a, replacement) == 0 and not a.has_relationship(b.id) and not b.has_relationship(a.id),
		"Permanent removal clears both directions and leaves a reused ID unlinked")
	check(world.social_world.get_runtime(b.id) == null and world.social_events.resolve(a, replacement, Social.Context.WORK) == null,
		"The previous loaded runtime cannot stand in for a replacement")
	world.free()
	await process_frame

func snapshot(world: Node, a: RefCounted, b: RefCounted) -> Array:
	return [a.get_opinion(b.id), b.get_opinion(a.id), world.player_control.social_links.get_link(a, b),
		a.memories.find(), b.memories.find(), a.moodlets.active(world.game_time.total_minutes),
		b.moodlets.active(world.game_time.total_minutes), world.game_events.completed_events(), world.game_events.last_occurrence()]

func approach(departing: int) -> void:
	var world := F.create(self)
	var pair: Array = world.resident_runtimes.slice(0, 2)
	var actor: Node = pair[0]
	var target: Node = pair[1]
	var assignment := Assignment.new(&"departure_talk", actor.data.id, Assignment.TALK_TO, StringName(target.data.id))
	check(world.player_control.add_assignment(actor.data.id, assignment) and actor.assignments.start(assignment.id),
		"Real TALK_TO assignment selects an available target")
	var intent = actor.social._active
	var before := snapshot(world, actor.data, target.data)
	world.social_events.enabled = true
	world.player_control.unregister_resident(pair[departing].data.id, false)
	check(clean(actor) and clean(target) and world.social_world.groups.is_empty() and assignment.state == Assignment.State.CANCELLED,
		"Departure cancels both the approach and its player assignment (%d)" % departing)
	world.player_control.register_resident(pair[departing].data)
	check(not actor.intents.report_arrival(intent), "Old arrival remains stale after re-registration")
	check(snapshot(world, actor.data, target.data) == before, "Stale approach has no mechanical or narrative effects")
	for index in [1 - departing, departing, departing]:
		world.player_control.unregister_resident(pair[index].data.id, false)
	check(clean(actor) and clean(target), "Removing both residents in either order is safe")
	world.free()
	await process_frame

func venue_wait(departing: int) -> void:
	var world := F.create(self)
	var place = F.building(world, T.GAZEBO, Vector3(-12, 0, 16))
	var actor: Node = world.resident_runtimes[0]
	var target: Node = world.resident_runtimes[1]
	actor.view.global_position = Vector3(-16, 0, 20)
	target.view.global_position = Vector3(-14.5, 0, 20)
	check(actor.social.try_social_at(target.data.id, 5600) and world.building_uses.inside_count(place.id) == 2, "Venue reserves two positions")
	F.walk(world, actor)
	check(actor.data.activity == Activity.IDLE and actor.social._active != null, "First arrival is still waiting for a partner")
	var before := snapshot(world, actor.data, target.data)
	world.player_control.unregister_resident([actor, target][departing].data.id, false)
	world.social_events.enabled = true
	F.walk(world, target)
	check(world.building_uses.inside_count(place.id) == 0 and world.social_world.groups.is_empty() and clean(actor) and clean(target),
		"Venue cancels both halves and releases all reservations (%d)" % departing)
	check(snapshot(world, actor.data, target.data) == before, "Interrupted venue waiting has no social effects")
	world.free()
	await process_frame

func departure_during_arrival(departing: int) -> void:
	var world := F.create(self)
	var actor: Node = world.resident_runtimes[0]
	var target: Node = world.resident_runtimes[1]
	var data: RefCounted = [actor, target][departing].data
	check(actor.social.try_social_at(target.data.id, 5600), "Street approach starts before callback removal")
	var before := snapshot(world, actor.data, target.data)
	world.social_events.enabled = true
	world.social_world.membership_changing.connect(func():
		world.player_control.unregister_resident(data.id)
		world.player_control.register_resident(data), CONNECT_ONE_SHOT)
	F.walk(world, actor)
	check(world.social_world.groups.is_empty() and clean(actor) and clean(target),
		"Arrival cannot resume a cancelled approach after synchronous return (%d)" % departing)
	check(snapshot(world, actor.data, target.data) == before, "Cancelled arrival changes neither direction")
	world.free()
	await process_frame

func reentrant_opinions() -> void:
	var world := F.create(self)
	var a: RefCounted = world.residents[0]
	var b: RefCounted = world.residents[1]
	var before := snapshot(world, a, b)
	var published: Array = []
	var nested: Array = []
	world.social_events.event_resolved.connect(func(result): published.append(result))
	world.social_events.interaction_committed.connect(func(result): published.append(result))
	var rolls := CallbackRolls.new()
	world.social_events.rng = rolls
	rolls.before_roll = func():
		world.player_control.unregister_resident(b.id)
		nested.append(world.social_events.resolve(b, a, Social.Context.WORK))
		world.player_control.register_resident(b)
	check(world.social_events.resolve(a, b, Social.Context.MEAL) == null and nested == [null] and snapshot(world, a, b) == before and published.is_empty(),
		"Removal during a roll aborts both writes, including after immediate return")
	var observed: Array = []
	a.relationship_changed.connect(func(_id):
		observed.append([a.get_opinion(b.id), b.get_opinion(a.id)])
		world.player_control.unregister_resident(b.id)
		nested.append(world.social_events.resolve(a, b, Social.Context.WORK))
		world.player_control.register_resident(b), CONNECT_ONE_SHOT)
	check(world.social_events.resolve(a, b, Social.Context.CONVERSATION) == null and observed == [[-1, -1]] and nested == [null, null],
		"Opinion callback sees both committed directions, and cannot resolve another contact during departure")
	check(a.get_opinion(b.id) == -1 and b.get_opinion(a.id) == -1 and published.is_empty()
		and world.game_events.completed_events() == before[7] and world.game_events.last_occurrence() == before[8],
		"A committed pair keeps both values but invalidates its pending follow-up")
	world.free()
	await process_frame

func pending_intent() -> void:
	var world := F.create(self)
	var actor: Node = world.resident_runtimes[0]
	var target: Node = world.resident_runtimes[1]
	var held := Intent.new(Intent.Type.NONE, &"test_held_action", Vector2.ZERO, 1, false)
	actor.intents.submit(held)
	check(actor.social.try_social_at(target.data.id, 5600) and actor.intents.pending_intent.reason_id == &"social",
		"Existing intent controller queues social behind a noninterruptible action")
	world.player_control.unregister_resident(target.data.id)
	check(clean(actor) and actor.intents.current_intent == held, "Departure drops the pending social intent and keeps the unrelated action")
	actor.intents.clear_completed(held)
	check(clean(actor), "Completing the unrelated action cannot activate the stale contact")
	world.free()
	await process_frame

func venue_reservation_callback() -> void:
	var world := F.create(self)
	var place = F.building(world, T.GAZEBO, Vector3(-12, 0, 16))
	var actor: Node = world.resident_runtimes[0]
	var target: Node = world.resident_runtimes[1]
	actor.view.global_position = Vector3(-16, 0, 20)
	target.view.global_position = Vector3(-14.5, 0, 20)
	world.building_uses.slots_changed.connect(func(_id, _purpose):
		world.player_control.unregister_resident(actor.data.id)
		world.player_control.register_resident(actor.data), CONNECT_ONE_SHOT)
	check(not actor.social.try_social_at(target.data.id, 5600), "Returning during a slot callback cannot restart the cancelled request")
	check(world.building_uses.inside_count(place.id) == 0 and world.social_world.groups.is_empty() and clean(actor) and clean(target),
		"Cancellation during reservation leaves no provisional venue or actions")
	world.free()
	await process_frame

func game_event_departure() -> void:
	for queued in [false, true]:
		var world := F.create(self)
		var a: RefCounted = world.residents[0]
		var b: RefCounted = world.residents[1]
		var engine: Node = world.game_events
		var c: RefCounted = world.residents[2]
		MoodSetup.set_value(a, 20)
		world.social_events.rng = CallbackRolls.new()
		engine.selector.rng = CallbackRolls.new()
		engine.selector.set_chance("social.resolved", 1)
		engine.selector.set_chance("skill.raised", 1)
		var effects := CallbackRolls.new()
		engine.executor.rng = effects
		var before: Array = []
		var ids: Array = []
		var depart := func():
			world.player_control.unregister_resident(b.id)
			world.player_control.register_resident(b)
		if queued:
			engine.event_completed.connect(func(_row):
				var result = world.social_events.resolve(a, b, Social.Context.CONVERSATION)
				ids.append(result.confirmed_context().occurrence_id)
				check(engine.replay(ids[0]).status == "pending", "Nested contact is queued during a different event")
				before.append(snapshot(world, a, b))
				depart.call(), CONNECT_ONE_SHOT)
			c.add_skill_xp(Skill.Type.GATHERING, 400)
		else:
			effects.before_roll = func():
				ids.append(engine.last_occurrence().occurrence_id)
				before.append(snapshot(world, a, b))
				depart.call()
			world.social_events.resolve(a, b, Social.Context.CONVERSATION)
		check(ids.size() == 1 and engine.replay(ids[0]).status not in ["completed", "unknown_occurrence", "pending"],
			"Queued or preparing social event is rejected after departure and immediate return")
		if not before.is_empty():
			check(snapshot(world, a, b) == before[0], "Rejected follow-up leaves opinions, memories, moodlets, links and completed events intact")
		world.free()
		await process_frame

func clean(actor: Node) -> bool:
	return actor.social._active == null and actor.social._option.is_empty() and actor.intents.current_intent.reason_id != &"social" and actor.intents.pending_intent.reason_id != &"social"
