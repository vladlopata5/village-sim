extends SceneTree
const Chat = preload("res://scripts/chat_controller.gd")
const Feed = preload("res://scripts/social_feed.gd")
const Person = preload("res://scripts/resident_data.gd")
const Registry = preload("res://scripts/player_control.gd")
const Result = preload("res://scripts/confirmed_game_result.gd")
const Balance = preload("res://scripts/balance_config.gd")
const Activity = preload("res://scripts/resident_activity.gd").Type
const Profession = preload("res://scripts/resident_profession.gd").Type
const Mood = preload("res://tests/mood_test_setup.gd")
const Traits = preload("res://scripts/trait_type.gd").Type

class MeasuredChat extends Chat:
	var evaluated := 0
	func _reply_weight(person: RefCounted, author: RefCounted, discussion: Dictionary) -> float:
		evaluated += 1
		return super._reply_weight(person, author, discussion)

class MeasuredRegistry extends Registry:
	var walks := 0
	func get_residents() -> Array:
		walks += 1
		return super.get_residents()

var failures := 0
var checks := 0
var sequence := 0

func _initialize() -> void: call_deferred("run")

func check(ok: bool, description: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(description)

func fixture(size: int) -> Dictionary:
	var registry := MeasuredRegistry.new()
	var people: Array = []
	for index in size:
		people.append(Person.new("p%d" % index, "Житель %d" % index, 25))
	registry.setup(people, [])
	var chat := MeasuredChat.new()
	chat.rng.seed = 1204
	chat.thought_min_seconds = 120.0
	chat.thought_max_seconds = 120.0
	var feed := Feed.new()
	root.add_child(feed)
	chat.setup(feed, registry)
	return {"chat": chat, "registry": registry, "people": people, "feed": feed}

func mayor_context() -> Dictionary:
	return {"result_type": "building.placed", "context": {"building_type": 5}}

func publish_mayor(f: Dictionary) -> void:
	sequence += 1
	var receipt := Result.new(f.registry, "building.placed", str(sequence), 600, [], mayor_context().context)
	check(f.chat.publish_result(receipt), "Mayor publication succeeds")

func handle(feed: Node, label: Label) -> Dictionary:
	return {"feed": weakref(feed), "message": weakref(label)}

func run() -> void:
	selection()
	probabilities()
	discussion_chain()
	cancellation()
	eviction_during_reply_delivery()
	await frame_delivery()
	benchmark(30)
	benchmark(100)
	print("Chat replies: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func selection() -> void:
	var f := fixture(30)
	var author: RefCounted = f.people[0]
	var participant: RefCounted = f.people[1]
	var context := {"source": "story", "definition_id": "competition.barbs", "participants": [Result.resident(author, "actor"), Result.resident(participant, "other")]}
	var topic: Dictionary = f.chat._discussion(context)
	var identity: Dictionary = f.chat._author(context)
	var awake: Array = f.chat._audience(identity).awake
	var excluded := [author.get_instance_id()]
	var hits := 0
	for index in 4000:
		var picked: RefCounted = f.chat._choose_reply_author(awake, f.registry, topic, author, excluded)
		hits += int(picked == participant)
	check(hits > 1900 and hits < 2250, "Participant branch has a 50 percent preference")
	participant.activity = Activity.SLEEPING
	var awake_now: Array = f.chat._audience(identity).awake
	var safe := true
	for index in 100:
		var picked: RefCounted = f.chat._choose_reply_author(awake_now, f.registry, topic, author, excluded)
		safe = safe and picked != author and picked != participant
	check(safe, "Awake registry excludes direct author and sleeping participants")
	participant.profession = Profession.SAWYER
	var building: Dictionary = f.chat._discussion(mayor_context())
	check(is_equal_approx(f.chat._reply_weight(participant, null, building), 2.0), "Sawmill topic favors sawyer")
	for opinion in [-25, 25]:
		participant.set_opinion(author.id, opinion)
		check(is_equal_approx(f.chat._reply_weight(participant, author, building), 3.0), "Strong opinions in both directions add weight")
	f.feed.free()

func probabilities() -> void:
	var f := fixture(30)
	var message: Label = f.feed.add_message("test")
	var message_handle := handle(f.feed, message)
	var awake: Array = f.chat._audience({}).awake
	for kind in Balance.CHAT_REPLY_CHANCES:
		var context := {"source": kind, "context": {}, "participants": []}
		if kind == "mayor": context = mayor_context()
		var planned := 0
		var extras := 0
		var valid := true
		for sample in 3000:
			f.chat._pending_replies.clear()
			f.chat._schedule_replies(message_handle, context, awake, {}, 0.0)
			var replies: Array = f.chat._pending_replies
			if replies.is_empty(): continue
			planned += 1
			if replies.size() == 2:
				extras += 1
				valid = valid and replies[0].responder.instance != replies[1].responder.instance
			for reply in replies: valid = valid and reply.due >= 4.0 and reply.due <= 12.0
		check(absf(planned / 3000.0 - Balance.CHAT_REPLY_CHANCES[kind]) < 0.035, "Reply chance matches " + kind)
		check(absf(float(extras) / planned - 0.25) < 0.06 and valid, "Distinct extra reply and 4-12 second delays for " + kind)
	f.feed.free()

func discussion_chain() -> void:
	var f := fixture(20)
	for index in 50:
		publish_mayor(f)
		if not f.chat._pending_replies.is_empty(): break
	var pending: Dictionary = f.chat._pending_replies[0]
	var original: Label = pending.message.get_ref()
	var root_id := original.get_instance_id()
	var state: Dictionary = pending.discussion
	var responder: RefCounted = f.registry.get_resident(pending.responder.id)
	Mood.set_value(responder, 75)
	responder.add_trait(Traits.SOCIABLE)
	var due: float = pending.due
	f.chat._pending_replies = [pending] # Isolate one branch from the optional sibling.
	state.count = 1
	f.chat.advance(due - 0.001)
	f.chat.advance(60.0, true)
	check(f.feed.messages.back() == original and f.chat._pending_replies.size() == 1, "Reply stays pending through pause before deadline")
	# Find an RNG seed whose next reply admission succeeds, accounting for reaction and thought draws.
	var preview := Chat.new()
	var context := {"source": "reply", "participants": [Result.resident(responder, "actor")], "context": {"mood": 75}}
	var audience: Dictionary = f.chat._audience(f.chat._author(context))
	for seed_value in 1000:
		preview.rng.seed = seed_value
		var plan: Dictionary = preview._reaction_plan(context, audience)
		preview.rng.randf_range(120.0, 120.0)
		if not plan.is_empty() and preview.rng.randf() < Balance.CHAT_REPLY_CHANCES.reply:
			f.chat.rng.seed = seed_value
			break
	var rng_before: int = responder.xp_rng.state
	var mood_before: float = responder.mood
	f.chat.advance(0.002)
	var first: Label = f.feed.messages.back()
	check(first.text.contains("на сообщение старосты") and first.text.contains("Лесопилка") and first.text.contains("настроение 75") and first.text.contains(responder.trait_description()) and not first.text.contains("отношение к автору"), "Reply reads current mood and traits without fabricating an opinion of the mayor")
	check(f.chat._last_publication == f.chat._elapsed and f.chat._next_thought > f.chat._elapsed, "Reply resets regulator as a full message")
	check(first.get_meta("chat_reply").root == root_id and first.get_meta("chat_reply").parent == root_id, "First reply records stable parent and root metadata")
	check(not f.chat._pending_replies.is_empty(), "Published reply can schedule a follow-up")
	check(responder.xp_rng.state == rng_before and responder.mood == mood_before and responder.activity == Activity.IDLE, "Publishing a reply leaves mood, activity and gameplay RNG untouched")
	check(f.chat._pending_reactions.any(func(p): return p.message.get_ref() == first and p.counts.reduce(func(a,b): return a+b) <= 2), "Actual reply schedules its own 0-10 percent reactions")
	if f.chat._pending_replies.is_empty(): f.feed.free(); return
	var next: Dictionary = f.chat._pending_replies.front()
	var next_person: RefCounted = f.registry.get_resident(next.responder.id)
	next_person.set_opinion(responder.id, -20)
	var next_due: float = next.due
	var first_id := first.get_instance_id()
	f.feed.expire_message(original)
	f.chat.advance(next_due - f.chat._elapsed + 0.001)
	var child: Label = f.feed.messages.back()
	check(child.text.contains("на ответ") and child.text.contains("отношение к автору: -20") and child.get_meta("chat_reply").root == root_id and child.get_meta("chat_reply").parent == first_id, "Reply to reply keeps the root topic after root eviction and reads directional opinion")
	check(f.chat._reaction_kind({"source": "reply"}) == "reply" and Balance.CHAT_REACTION_PERCENT_RANGES.reply == [0, 10], "Reply reactions use 0-10 percent")
	check(next_person.get_opinion(responder.id) == -20, "Displaying a directional opinion does not change it")
	# Reserve the last free slot and show that an eligible sibling branch cannot overbook it.
	f.chat._pending_replies.clear()
	state.count = Balance.CHAT_REPLY_DISCUSSION_LIMIT - 1
	var reply_context := {"source": "reply", "participants": [Result.resident(next_person, "actor")]}
	var awake: Array = f.chat._audience(f.chat._author(reply_context)).awake
	var probe := RandomNumberGenerator.new()
	for seed_value in 1000:
		probe.seed = seed_value
		if probe.randf() < Balance.CHAT_REPLY_CHANCES.reply:
			f.chat.rng.seed = seed_value
			break
	f.chat._schedule_replies(handle(f.feed, child), reply_context, awake, state, f.chat._elapsed)
	check(state.count == Balance.CHAT_REPLY_DISCUSSION_LIMIT and f.chat._pending_replies.size() == 1, "Scheduling reserves the fifth shared slot before a possible extra")
	f.chat._schedule_replies(handle(f.feed, first), reply_context, awake, state, f.chat._elapsed)
	check(state.count == Balance.CHAT_REPLY_DISCUSSION_LIMIT and f.chat._pending_replies.size() == 1, "Another branch cannot overbook the fifth slot")
	f.feed.free()

func cancellation() -> void:
	for reason in ["expired", "sleep", "replaced"]:
		var f := fixture(12)
		for index in 50:
			publish_mayor(f)
			if not f.chat._pending_replies.is_empty(): break
		var pending: Dictionary = f.chat._pending_replies.front()
		var person: RefCounted = f.registry.get_resident(pending.responder.id)
		if reason == "expired": f.feed.expire_message(pending.message.get_ref())
		elif reason == "sleep": person.activity = Activity.SLEEPING
		else:
			f.registry.unregister_resident(person.id)
			f.registry.register_resident(Person.new(person.id, "Подмена", 25))
		f.chat.advance(60.0, true)
		check(not f.chat._pending_replies.has(pending), "Cancel immediately when pending parent/respondent unavailable: " + reason)
		check(f.chat._last_publication == 0.0, "Cancellation cannot affect chat activity")
		f.feed.free()

func eviction_during_reply_delivery() -> void:
	var f := fixture(10)
	var oldest: Label = f.feed.add_message("Oldest parent")
	f.feed.add_message("First filler")
	f.feed.add_message("Second filler")
	var newest: Label = f.feed.add_message("Newest parent")
	var older_discussion: Dictionary = {"count": 1, "root_id": oldest.get_instance_id(), "topic": "Old"}
	var newer_discussion: Dictionary = {"count": 5, "root_id": newest.get_instance_id(), "topic": "New"}
	f.chat._pending_replies.append(handle(f.feed, oldest).merged({"due": 12.0, "author": {},
		"kind": "mayor", "responder": Result.resident(f.people[0], "actor"), "discussion": older_discussion}))
	f.chat._pending_replies.append(handle(f.feed, newest).merged({"due": 4.0, "author": {},
		"kind": "mayor", "responder": Result.resident(f.people[1], "actor"), "discussion": newer_discussion}))
	f.chat.advance(4.0)
	check(f.feed.messages.back().text.begins_with("Ответ") and not f.feed.has_message(oldest), "Publishing a due reply evicts the oldest parent")
	check(f.chat._pending_replies.is_empty() and older_discussion.count == 0, "Evicted parent's already visited pending reply and reservation are cleared in the same frame")
	f.feed.free()

func frame_delivery() -> void:
	var f := fixture(20)
	# Use the production controller here to exercise its weak SceneTree callback.
	f.chat = Chat.new()
	f.chat.setup(f.feed, f.registry, self)
	f.chat.rng.seed = 1204
	for index in 50:
		publish_mayor(f)
		if not f.chat._pending_replies.is_empty(): break
	var due: float = f.chat._pending_replies.front().due
	paused = true
	f.chat._last_tick_usec = Time.get_ticks_usec() - 20000000
	f.chat._on_frame()
	check(not f.feed.messages.back().text.begins_with("Ответ"), "SceneTree pause freezes the actual reply callback")
	paused = false
	f.chat._last_tick_usec = Time.get_ticks_usec() - ceili((due - f.chat._elapsed + 0.01) * 1000000.0)
	await process_frame
	await process_frame
	check(f.feed.messages.back().text.begins_with("Ответ"), "Normal ChatController frame scheduling delivers a reply")
	f.chat.setup(null)
	f.feed.free()

func benchmark(size: int) -> void:
	var f := fixture(size)
	var topic: Dictionary = f.chat._discussion(mayor_context())
	var awake: Array = f.chat._audience({}).awake
	var iterations := 10000
	for index in 500: f.chat._choose_reply_author(awake, f.registry, topic, null, [])
	f.chat.evaluated = 0
	f.registry.walks = 0
	var start := Time.get_ticks_usec()
	for index in iterations: f.chat._choose_reply_author(awake, f.registry, topic, null, [])
	var selection_us := float(Time.get_ticks_usec() - start) / iterations
	check(f.registry.walks == 0 and f.chat.evaluated == iterations * 5, "Random selection scores five without walking the population")
	start = Time.get_ticks_usec()
	for index in iterations:
		var current_awake: Array = f.chat._audience({}).awake
		f.chat._choose_reply_author(current_awake, f.registry, topic, null, [])
	var full_us := float(Time.get_ticks_usec() - start) / iterations
	check(f.registry.walks == iterations, "Selection with population snapshot uses one shared traversal")
	print("CHAT_REPLY_BENCH population=%d iterations=%d selection_us=%.2f with_snapshot_us=%.2f" % [size, iterations, selection_us, full_us])
	f.feed.free()
