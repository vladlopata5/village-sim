extends SceneTree
const U = preload("res://scripts/building_unlocks.gd")
const T = preload("res://scripts/building_type.gd").Type
const Person = preload("res://scripts/resident_data.gd")
const Gender = preload("res://scripts/trait_type.gd").GrammaticalGender
const Text = preload("res://scripts/event_text_renderer.gd")
var checks := 0
var failures := 0
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures += 1; push_error(message)
func _initialize() -> void: call_deferred("run")
func world_for_test(legacy: bool = true) -> Node:
	var world = preload("res://tests/domain_world.gd").instantiate()
	world.legacy_events_enabled = legacy
	root.add_child(world)
	world.game_time.set_process(false); world.game_logger.console_enabled = false
	world.social_events.enabled = false
	for runtime in world.resident_runtimes:
		runtime.decision._deciding = true; runtime.view.set_process(false)
		for need in runtime.data.needs.values(): need.value = 0
	return world
func run() -> void:
	content_contract()
	all_openings()
	identity_cases()
	nested_and_replay()
	legacy_failures()
	print("Building opening notifications: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))
func content_contract() -> void:
	var old: Array = JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/building_unlocks.json")).definitions
	var current: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/building_notifications.json")).openings
	check(old.size() == 8 and current.size() == 8, "Exactly eight fixed opening notices")
	for definition in old:
		var notice: Dictionary = current[T.keys()[int(definition.params.building_type)]]
		check(not definition.enabled and notice.id == definition.id and notice.chronicle == definition.text.chronicle and notice.chat == definition.effects[0].text, "Archive disabled, original ID and all wording retained")
		check(notice.size() == 3, "Notice data has no conditions, weights, probability or gameplay effects")
func all_openings() -> void:
	for legacy in [false, true]:
		for feminine in [false, true]:
			for kind in U.CONDITIONS:
				var world := world_for_test(legacy)
				var person: RefCounted = world.residents[0]
				person.resident_name = "Анна" if feminine else "Степан"
				person.grammatical_gender = Gender.FEMININE if feminine else Gender.MASCULINE
				var minute: int = 1439 if feminine else 1440
				world.game_time.total_minutes = minute
				var proof: Dictionary = U.identity(person)
				var type: int = U.CONDITIONS[kind]
				var notice: Dictionary = world._building_notifications.openings[T.keys()[type]]
				var before: int = world.chronicle.size()
				var prior_rng: Array = []
				if legacy: prior_rng = [world.game_events.selector.rng.state, world.game_events.executor.rng.state, world.game_events.candidate_picker.rng.state]
				world.building_unlocks.discovered.emit(type)
				check(world.chronicle.size() == before, "An unconfirmed discovered callback is not a notification")
				var limit: int = U.LIMITS.get(kind, 1)
				if limit > 1:
					world.building_unlocks.observe(kind, "below", person, limit - 1, minute, proof)
					check(world.chronicle.size() == before and not world.building_unlocks.is_unlocked(type), "No notice before the cumulative threshold")
				world.building_unlocks.observe(kind, "success", person, 1, minute, proof)
				check(world.building_unlocks.is_unlocked(type) and world.chronicle.size() == before + 1, "Every confirmed opening produces one guaranteed record: " + str([kind, legacy, feminine]))
				var entry: Dictionary = world.chronicle.entries().back()
				check(entry.definition_id == notice.id and entry.minute == minute and entry.text == Text.render(notice.chronicle, {"actor":proof.identity}).text and not "{" in entry.text, "Old wording, name, gender and original date survive")
				check(world.social_feed.messages.size() == 1 and world.social_feed.messages[0].text == "%s: «%s»." % [person.resident_name, notice.chat], "Exactly the original discoverer's first-person line reaches SocialFeed")
				var reward: Dictionary = person.moodlets.get_entry("progress_driver")
				check(reward.is_empty() == (type == T.SHEPHERD_HUT), "Seven gameplay rewards and the sheep exception remain unchanged")
				if type != T.SHEPHERD_HUT: check(reward.expires_at_minute == minute + 1440 and person.mood == 60, "Existing reward duration and +10 mood are unchanged")
				var fact: RefCounted = world.building_unlocks.discovery_result(type)
				var data: Array = world.chronicle.entries()
				world.building_unlocks.observe(kind, "success", person, 10, minute + 10, proof)
				world.building_unlocks.discovered.emit(type); world._on_building_discovered(type)
				check(world.chronicle.entries() == data and world.social_feed.messages.size() == 1 and world.building_unlocks.discovery_result(type) == fact and person.moodlets.get_entry("progress_driver") == reward, "Repeated operations/callbacks neither record, speak nor refresh rewards")
				if legacy: check(prior_rng == [world.game_events.selector.rng.state, world.game_events.executor.rng.state, world.game_events.candidate_picker.rng.state] and world.game_events.completed_events().is_empty(), "Opening notification never enters the old selector, executor or RNG")
				world.free()
func identity_cases() -> void:
	for mode in ["departed", "reused", "unlocked", "chronicle", "renamed"]:
		var world := world_for_test(false)
		var original: RefCounted = world.residents[0]
		var proof: Dictionary = U.identity(original)
		var replacement := Person.new(original.id, "Подмена", 22)
		var depart := func():
			world.player_control.unregister_resident(original.id)
			if mode != "departed": world.player_control.register_resident(replacement)
		if mode in ["departed", "reused"]: depart.call()
		elif mode == "unlocked": world.building_unlocks.unlocked.connect(func(_type): depart.call(), CONNECT_ONE_SHOT)
		elif mode == "chronicle": world.chronicle.changed.connect(func(_id): depart.call(), CONNECT_ONE_SHOT)
		else: original.resident_name = "Новое имя"
		world.building_unlocks.observe("grain", "identity", original, 1, 1440, proof)
		check(world.chronicle.size() == 1 and world.chronicle.entries()[0].text.contains(proof.identity.name) and world.chronicle.entries()[0].minute == 1440, "Objective notice uses the original frozen name even if actor is unavailable: " + mode)
		check(world.social_feed.messages.size() == int(mode == "renamed") and replacement.moodlets.size() == 0, "No chat/reward goes to a departed or substituted identity: " + mode)
		world.free()
func nested_and_replay() -> void:
	var world := world_for_test(false)
	var person: RefCounted = world.residents[0]
	var order: Array = []
	world.building_unlocks.unlocked.connect(func(type):
		order.append(["unlocked", type])
		if type == T.FARM: world.building_unlocks.observe("clay", "nested", person, 5, 1440))
	person.moodlets.changed.connect(func(_id): order.append(["moodlet", -1]))
	world.chronicle.changed.connect(func(_id):
		var entry: Dictionary = world.chronicle.entries().back()
		order.append(["chronicle", entry.definition_id])
		world.building_unlocks.discovered.emit(T.FARM))
	world.social_feed._column.child_entered_tree.connect(func(_label): order.append(["chat", -1]))
	world.building_unlocks.observe("grain", "outer", person, 1, 1440)
	check(order == [["unlocked",T.FARM],["moodlet",-1],["chronicle","building.open.farm"],["chat",-1],["unlocked",T.POTTERY_WORKSHOP],["moodlet",-1],["chronicle","building.open.pottery_workshop"],["chat",-1]], "Nested openings keep gameplay/reward/chronicle/chat order; replay inside changed does not duplicate")
	check(world.chronicle.entries()[0].sequence < world.chronicle.entries()[1].sequence, "Same-minute records retain confirmed commit order")
	world.free()
func legacy_failures() -> void:
	for mode in ["empty", "disabled", "bad_text"]:
		var world := world_for_test()
		if mode == "empty": check(world.game_events.catalog.load_data({"definitions":[]}, world.game_events.facts), "Empty legacy catalog")
		elif mode == "disabled": world.game_events.enabled = false
		else:
			for definition in world.game_events.catalog._by_trigger["building.unlocked"]: definition.text.chronicle = "{actor.invalid}"
		world.building_unlocks.observe("grain", "independent", world.residents[0], 1, 1440)
		check(world.chronicle.size() == 1 and world.social_feed.messages.size() == 1, "Unavailable old narration cannot block guaranteed notifications: " + mode)
		world.free()
