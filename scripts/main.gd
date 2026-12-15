extends Node
## Shared simulation assembly. Only Main3D is playable.
const GameLogger = preload("res://scripts/game_logger.gd")
var game_logger = GameLogger.new()
const ResidentData = preload("res://scripts/resident_data.gd")
const WorldLocation = preload("res://scripts/world_location.gd")
const BuildingData = preload("res://scripts/building_data.gd")
const BuildingType = preload("res://scripts/building_type.gd")
const ResourceType = preload("res://scripts/resource_type.gd")
const Profession = preload("res://scripts/resident_profession.gd")
const LogisticsController = preload("res://scripts/logistics_controller.gd")
const DropResult = preload("res://scripts/cargo_drop_result.gd")
const GroundResources = preload("res://scripts/ground_resources.gd")
var ground_resources = GroundResources.new()
var food_availability = preload("res://scripts/food_availability.gd").new()
var _ground_views: Dictionary = {}
var logistics = LogisticsController.new()
const Balance = preload("res://scripts/balance_config.gd")
const Production = preload("res://scripts/gatherer_production.gd")
var production = Production.new()
var gatherer_hut_data: BuildingInstance
var warehouse_data: BuildingData
const BuildingInstance = preload("res://scripts/building_instance.gd")
const BuildingDefinition = preload("res://scripts/building_definition.gd")
var buildings: Array[BuildingInstance] = []
var fallback_housing = preload("res://scripts/fallback_housing.gd").new()
var building_unlocks = preload("res://scripts/building_unlocks.gd").new()
var placement = preload("res://scripts/building_placement.gd").new()
var construction_panel: PanelContainer
var kitchen_data: BuildingInstance
const ResidentFactory = preload("res://scripts/resident_factory.gd")
const ResidentGenerator = preload("res://scripts/resident_generator.gd")
const ResidentRuntime = preload("res://scripts/resident_runtime.gd")
const WanderTarget = preload("res://scripts/wander_target.gd")
const SocialWorld = preload("res://scripts/social_world.gd")
var social_world = SocialWorld.new()
var social_contacts = preload("res://scripts/social_contact_controller.gd").new()
var social_events = preload("res://scripts/social_event_service.gd").new()
var story_event_catalog = preload("res://scripts/story_event_catalog.gd").new()
var story_director = preload("res://scripts/night_story_director.gd").new()
var chat_controller = preload("res://scripts/chat_controller.gd").new()
var day_events = preload("res://scripts/day_event_processor.gd").new()
var _day_background: Array = []
var _temporary_background_index: Dictionary = {}
var _day_skill_sources: Dictionary = {} # Live weak identities, not a result history.
const Skill = preload("res://scripts/skill_type.gd")
var _lesson_consumer := RefCounted.new()
var _pending_lessons: Array[RefCounted] = []
var _processing_lessons := false
var chronicle = preload("res://scripts/settlement_chronicle.gd").new()
const BuildingNoticeText = preload("res://scripts/event_text_renderer.gd")
var _building_notifications: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/building_notifications.json"))
var social_feed: PanelContainer
const PlayerControl = preload("res://scripts/player_control.gd")
var player_control = PlayerControl.new()
const InteractionService = preload("res://scripts/interaction_service.gd")
const InteractionMenu = preload("res://scripts/interaction_menu.gd")
var interactions = InteractionService.new()
var interaction_menu: PanelContainer
var _ground_ids: Dictionary = {}
var residents: Array[ResidentData] = []
var resident_runtimes: Array[ResidentRuntime] = []
var decision_dispatcher: Node
@onready var game_time = $GameTime
@onready var field = $World/Field
@onready var resident_selection = $ResidentSelection

var world_locations: RefCounted
func _ready() -> void:
	building_unlocks.resident_active=_event_resident_active
	placement.unlocks=building_unlocks
	game_logger.setup(game_time)
	interactions.control = player_control
	for system in [social_world, ground_resources, logistics, production]:
		system.logger = game_logger
	resident_card_view().bind_selection(resident_selection)
	building_card_view().bind_selection(resident_selection)
	fallback_housing.setup(buildings,world_locations)
	_create_starting_buildings()
	food_availability.setup(buildings, world_locations)
	# Shared natural gathering selection; resource work is executed physically.
	add_child(production)
	production.setup(game_time, gatherer_hut_data, residents, world_locations, _production_position_2d)
	_create_test_residents()
	player_control.logger = game_logger
	player_control.setup(residents, buildings)
	resident_card_view().bind_control(player_control)
	building_card_view().bind_control(player_control)
	resident_selection.find_resident = player_control.get_resident
	player_control.resident_unregistered.connect(resident_selection.remove_resident)
	resident_selection.selection_changed.connect(_update_selection)
	for runtime in resident_runtimes: _bind_resident_control(runtime)
	add_child(social_world)
	social_world.position_provider = _resident_position_2d
	social_world.resident_active = player_control.is_resident_active
	for runtime in resident_runtimes: _bind_resident_social(runtime)
	add_child(social_events)
	social_events.logger = game_logger
	social_events.setup(social_world, game_time, buildings, _event_resident_active, player_control.social_links)
	add_child(social_contacts)
	social_contacts.setup(player_control,game_time,_event_resident_active,social_events)
	social_feed = preload("res://scripts/social_feed.gd").new()
	social_feed.name = "SocialFeed"
	$HUD.add_child(social_feed)
	chat_controller.setup(social_feed, player_control, get_tree())
	player_control.social_links.transition_committed.connect(_on_relationship_transition)
	building_unlocks.discovered.connect(_on_building_discovered)
	_setup_day_events()
	_build_hud()
	interaction_menu = InteractionMenu.new()
	interaction_menu.service = interactions
	$HUD.add_child(interaction_menu)
	add_child(ground_resources)
	ground_resources.setup(game_time)
	ground_resources.added.connect(_show_ground_resource)
	ground_resources.removed.connect(_remove_ground_resource)
	_configure_logistics()
	if game_time.get_phase() == "День":
		for runtime in resident_runtimes:
			# Early schedule setup precedes work-source registration; hand ownership to AI.
			runtime.intents.clear_reason(&"day_work")
			runtime.decision.request_decision("startup_work")
	game_time.phase_changed.connect(field.show_phase)
	field.show_phase(game_time.get_phase())
	_setup_construction()
	_setup_story_director()

# These two domain results have guaranteed building notifications, not event selection.
func _on_building_discovered(type: int) -> void:
	var fact: RefCounted = building_unlocks.discovery_result(type)
	if fact == null or not fact.belongs_to(building_unlocks): return
	var record: Dictionary = building_unlocks.discovery(type)
	var notice: Dictionary = _building_notifications.openings[BuildingType.Type.keys()[type]]
	var rendered: Dictionary = BuildingNoticeText.render(notice.chronicle, {"actor": record.identity})
	if not rendered.ok: push_error("Invalid building opening text"); return
	if not _record_building_notification(fact, notice.id, rendered.text, [record.actor]): return
	# Chronicle callbacks may remove the discoverer or reuse their public ID.
	var person: RefCounted = fact.active_resident("actor", player_control)
	if person != null and _event_resident_active(person) and not is_queued_for_deletion():
		if is_instance_valid(chat_controller): chat_controller.publish_result(fact, person)

func _observe_building_completion(building: RefCounted) -> void:
	if building.previously_built or building.is_upgrading(): return
	for connection in building.construction_completed.get_connections():
		if connection.callable.get_object() == self and connection.callable.get_method() == "_on_building_completed": return
	building.construction_completed.connect(_on_building_completed.bind(weakref(building)))

func _on_building_completed(_snapshot: Dictionary, source: WeakRef) -> void:
	var building: RefCounted = source.get_ref()
	if building == null: return
	var fact: RefCounted = building.construction_result()
	if fact == null or not fact.belongs_to(building): return
	var snapshot: Dictionary = fact.snapshot()
	if snapshot.type != "construction.completed" or not snapshot.context.initial_construction: return
	var notice: Dictionary = _building_notifications.construction_completed
	var rendered: Dictionary = BuildingNoticeText.render(notice.chronicle, {"payload": snapshot.context})
	if not rendered.ok: push_error("Invalid construction completion text"); return
	_record_building_notification(fact, notice.id, rendered.text, [{"kind":"building", "id":snapshot.context.building_id}])

func _record_building_notification(fact: RefCounted, definition_id: String, text: String, participants: Array) -> bool:
	var snapshot: Dictionary = fact.snapshot()
	if not snapshot.time_known or not fact.take_once(self): return false
	var prepared: Dictionary = chronicle.prepare_add({"id":snapshot.id, "definition_id":definition_id, "text":text, "minute":snapshot.minute, "participants":participants})
	if prepared.is_empty(): return false
	chronicle._apply_event_add(prepared)
	chronicle.changed.emit(prepared.id)
	return true

func _setup_story_director() -> void:
	story_director.setup(player_control, game_time)
	player_control.family.romance_committed.connect(story_director.observe_romance)
	var definitions: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/competition.json"))
	var lessons: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/mentorship.json"))
	var quarrels: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/quarrel.json"))
	var pride: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/pride.json"))
	var fall: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/fall.json"))
	var redemption: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/redemption.json"))
	var embitterment: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/embitterment.json"))
	var loneliness: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/loneliness.json"))
	var rapprochement: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/rapprochement.json"))
	var understanding: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/understanding.json"))
	var career: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/career.json"))
	var conspiracy: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/conspiracy.json"))
	var love: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/stories/love.json"))
	var configured: bool = definitions is Array and lessons is Array and quarrels is Array and pride is Array and fall is Array and redemption is Array and embitterment is Array and loneliness is Array and rapprochement is Array and understanding is Array and career is Array and conspiracy is Array and love is Array and story_director.configure(definitions + lessons + quarrels + pride + fall + redemption + embitterment + loneliness + rapprochement + understanding + career + conspiracy + love)
	assert(configured, "Invalid story catalog")
	social_world.conversation_weight = story_director.conversation_weight
	social_contacts.conversation_weight = story_director.conversation_weight
	social_contacts.operation_partner_weight = story_director.conversation_weight.bind(false)
	social_events.lesson_provider = story_director.lesson_for
	social_events.contact_modifiers_provider = story_director.contact_modifiers
	chat_controller.thought_provider = story_director.thought_for
	# phase_changed follows the entire minute signal, including all resident maintenance.
	game_time.phase_changed.connect(_on_story_phase_changed)
	player_control.residents_changed.connect(_sync_day_skill_sources)
	_sync_day_skill_sources()
	_on_story_phase_changed(game_time.get_phase()) # Also support a scene starting at night.

func _on_story_phase_changed(phase: String) -> void:
	if phase != "Ночь": return
	var minute: int = game_time.total_minutes
	var has_structural_work: bool = buildings.any(func(building): return building.is_structural_work() and building.work_remaining() > 0)
	var result: Dictionary = story_director.process_night(_has_professional_work_context.bind(has_structural_work))
	if game_logger.debug_enabled:
		game_logger.debug(GameLogger.SCHEDULE, "NightStoryDirector: minute=%d status=%s night=%d finished=%d started=%d active=%d attempts=%d" % [minute, result.status, result.get("night", -1), result.get("finished", []).size(), result.get("started", []).size(), story_director.active_stories().size(), result.get("attempts", []).size()])

func _has_professional_work_context(person: ResidentData, has_structural_work: bool) -> bool:
	# Reject only proven absence. Job offers may search routes or depend on current activity.
	if person.profession == Profession.Type.BUILDER: return has_structural_work
	if not person.work_location_id.is_empty():
		var view: Node = world_locations.get_view(person.work_location_id)
		var workplace: RefCounted = view.building_data if view != null else null
		if workplace == null or not workplace.is_built(): return false
		if person.profession == Profession.Type.PORTER: return workplace.definition.porter_capacity > 0
		return workplace.definition.worker_profession == person.profession
	return player_control.can_assign_work_area(person.id) and player_control.work_areas.get_area(person.work_area_id) != null

func _setup_day_events() -> void:
	day_events.setup(player_control, game_time, story_director)
	day_events.event_committed.connect(chat_controller.publish)
	day_events.processing_finished.connect(_process_lessons)
	var parser := JSON.new()
	if parser.parse(FileAccess.get_file_as_string("res://assets/events/day_background.json")) != OK or not parser.data is Array:
		push_error("Invalid daytime background definitions")
		return
	_day_background = parser.data
	var temporary: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/conspiracy_background.json"))
	var processor = preload("res://scripts/day_event_processor.gd")
	var permanent_ids: Array = _day_background.map(func(event): return event.id)
	assert(temporary is Array, "Missing temporary backgrounds")
	for event in temporary:
		assert(processor.valid_definition(event) and event.id not in permanent_ids and not _temporary_background_index.has(event.id), "Invalid temporary background")
		_temporary_background_index[event.id] = event
	var stories: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/story_competition.json"))
	var lessons: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/story_mentorship.json"))
	var quarrels: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/story_quarrel.json"))
	var pride: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/story_pride.json"))
	var fall: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/story_fall.json"))
	var redemption: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/story_redemption.json"))
	var embitterment: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/story_embitterment.json"))
	var loneliness: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/story_loneliness.json"))
	var rapprochement: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/story_rapprochement.json"))
	var understanding: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/story_understanding.json"))
	var shared: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/story_shared.json"))
	var career: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/story_career.json"))
	var conspiracy: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/story_conspiracy.json"))
	var love: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/story_love.json"))
	var configured: bool = stories is Array and lessons is Array and quarrels is Array and pride is Array and fall is Array and redemption is Array and embitterment is Array and loneliness is Array and rapprochement is Array and understanding is Array and career is Array and conspiracy is Array and love is Array and shared is Array and story_event_catalog.configure(stories + lessons + quarrels + pride + fall + redemption + embitterment + loneliness + rapprochement + understanding + career + conspiracy + love, shared)
	assert(configured, "Invalid story events")
	social_events.interaction_committed.connect(_on_day_social_committed)

func _on_relationship_transition(receipt: RefCounted) -> void:
	story_director.observe_relationship(receipt)
	if is_instance_valid(chat_controller): chat_controller.publish_result(receipt)

func _on_day_social_committed(result: RefCounted) -> void:
	if result.cancelled: return
	var fact: RefCounted = result.confirmed_result()
	if fact == null: return
	if fact.snapshot().context.has("lesson"):
		if not fact.take_once(_lesson_consumer): return
		_pending_lessons.append(fact)
		_process_lessons()
		return
	_handle_day_fact(fact, Balance.SOCIAL_FOLLOWUP_EVENT_CHANCE)

func _on_personal_result(fact: RefCounted, producer: Node) -> void:
	if not fact.belongs_to(producer): return
	var offered: Dictionary = story_event_catalog.prepare(fact, story_director, player_control)
	var background := _temporary_background(fact.snapshot().type)
	if offered.definitions.is_empty() and background.is_empty(): return
	day_events.handle(fact, Balance.PERSONAL_STORY_EVENT_CHANCE, offered.definitions, background, offered.guard, offered.story)

func _process_lessons() -> void:
	if _processing_lessons or day_events.is_processing(): return
	_processing_lessons = true
	while not _pending_lessons.is_empty():
		var fact: RefCounted = _pending_lessons.pop_front()
		_handle_day_fact(fact, 1.0)
		var lesson: Dictionary = fact.snapshot().context.lesson
		var student: RefCounted = fact.active_resident(lesson.student,player_control)
		if student == null or lesson.negative_count>0: continue
		var skill: Skill.Type = Skill.Type[lesson.skill.to_upper()]
		var xp: int = Balance.MENTORSHIP_POSITIVE_XP if lesson.student_reaction=="POSITIVE" and lesson.mentor_reaction=="POSITIVE" else Balance.MENTORSHIP_NEUTRAL_XP
		# The daytime processor has released its guard. A crossing emits the normal skill receipt.
		student.add_skill_xp(skill, xp)
	_processing_lessons = false

func _handle_day_fact(fact: RefCounted, admission: float) -> void:
	var offered: Dictionary = story_event_catalog.prepare(fact, story_director, player_control)
	var trigger: String = fact.snapshot().type
	var temporary: Array = []
	if trigger == "social.resolved":
		var actor: RefCounted = fact.active_resident("actor", player_control)
		var other: RefCounted = fact.active_resident("other", player_control)
		if actor != null and other != null and not actor.is_visitor and not other.is_visitor:
			temporary = _temporary_background(trigger)
	else:
		temporary = _temporary_background(trigger)
	day_events.handle(fact, admission, offered.definitions, _day_background + temporary, offered.guard, offered.story)

func _temporary_background(trigger: String) -> Array:
	var result: Array = []
	for id in story_director.temporary_background_ids():
		var event: Dictionary = _temporary_background_index.get(id,{})
		if not event.is_empty() and event.trigger == trigger: result.append(event)
	return result

func _sync_day_skill_sources() -> void:
	for id in _day_skill_sources.keys():
		var row: Dictionary = _day_skill_sources[id]
		var previous: RefCounted = row.reference.get_ref()
		if previous != null and player_control.get_resident(id) == previous: continue
		if previous != null and previous.skill_raised.is_connected(row.callback): previous.skill_raised.disconnect(row.callback)
		_day_skill_sources.erase(id)
	for person in player_control.get_residents():
		person.bind_result_clock(game_time)
		person.professional_story_xp_bonus = story_director.professional_xp_bonus
		if _day_skill_sources.has(person.id): continue
		var reference: WeakRef = weakref(person)
		var callback := _on_day_skill_raised.bind(reference)
		_day_skill_sources[person.id] = {"reference": reference, "callback": callback}
		person.skill_raised.connect(callback)

func _on_day_skill_raised(_transition: int, _skill: int, _previous: int, _new: int, reference: WeakRef) -> void:
	if not is_inside_tree() or is_queued_for_deletion(): return
	var person: RefCounted = reference.get_ref()
	if person == null or not player_control.is_resident_active(person): return
	var fact: RefCounted = person.skill_result()
	if fact == null or not fact.belongs_to(person): return
	story_director.submit_skill_result(fact)
	_handle_day_fact(fact, Balance.SKILL_RAISED_EVENT_CHANCE)

func resident_card_view() -> Control: return $HUD/GameUI.resident_card
func building_card_view() -> Control: return $HUD/GameUI.building_card
func ui_input_context() -> RefCounted: return $HUD/GameUI.input_context
func _update_population() -> void: $HUD/GameUI.update_population(residents.size())

func _unhandled_key_input(event: InputEvent) -> void:
	var context = ui_input_context()
	if context != null and context.text_editing(): return
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	if event.physical_keycode == KEY_SPACE:
		_toggle_pause()
		get_viewport().set_input_as_handled()
		return
	if event.shift_pressed:
		match event.physical_keycode:
			KEY_1: game_time.debug_skip_minutes(60)
			KEY_2: game_time.debug_skip_minutes(360)
			KEY_3: game_time.debug_next_phase()
			KEY_4: _debug_add_hunger()
			KEY_5: _debug_set_fatigue()
			KEY_6: _debug_set_hunger(75)
			KEY_7: _debug_set_hunger(100)
			KEY_8:
				if kitchen_data != null: kitchen_data.resources.add(ResourceType.Type.FOOD, 1)
			KEY_9: logistics.recalculate()
			_: return
	else:
		match event.physical_keycode:
			KEY_1: game_time.set_speed(1)
			KEY_2: game_time.set_speed(2)
			KEY_4: game_time.set_speed(4)
			_: return
	get_viewport().set_input_as_handled()

func _debug_add_hunger() -> void:
	var selected = resident_selection.selected_resident
	if selected != null:
		selected.hunger += 25

func _debug_set_fatigue() -> void:
	var selected = resident_selection.selected_resident
	if selected != null:
		selected.fatigue = 100

func _debug_set_hunger(value: int = 75) -> void:
	var selected = resident_selection.selected_resident
	if selected != null:
		selected.hunger = value

func _toggle_pause() -> void:
	game_time.toggle_pause()
	$HUD/GameUI.time_controls.refresh_pause()

func _create_test_residents() -> void:
	var generator = ResidentGenerator.new(42, "settlement")
	var starting_preferences := generator.generate_preferences()
	residents.append(ResidentFactory.create(
		"resident_001", "Степан", 30, Profession.Type.PORTER,
		generator.generate_traits(),
		20, 35, preload("res://scripts/household_data.gd").id_for(_starting_home_id(0)), warehouse_data.id, starting_preferences.liked, starting_preferences.disliked))
	for index in range(3):
		var data = generator.generate(["Анна", "Фёдор", "Марина"][index])
		data.household_id = preload("res://scripts/household_data.gd").id_for(_starting_home_id(index+1))
		if index == 1:
			data.profession = Profession.Type.GATHERER
			data.work_location_id = gatherer_hut_data.id if gatherer_hut_data != null else &""
		residents.append(data)
	# Source centers align physical footprint edges to BuildGrid 0.5 at world scale 1:25.
	var start_positions = [Vector2(120, 80), Vector2(220, 100), Vector2(-100, 100), Vector2(0, 180)]
	for index in range(residents.size()):
		var data = residents[index]
		assert(find_resident(data.id) == data, "Resident IDs must be unique")
		_create_starting_home(data,index)
		_create_resident_runtime(data,start_positions[index])

func _resident_interaction_position(resident_id: String) -> Vector2:
	return _resident_position_2d(resident_id) + Vector2(36, 0)

func _wander_available_2d(resident_id: String) -> bool:
	return field.playable_bounds.has_point(_resident_position_2d(resident_id))

func _wander_target_2d(rng: RandomNumberGenerator, resident_id: String):
	return WanderTarget.nearby(_resident_position_2d(resident_id), rng, field.playable_bounds)

func _resident_position_2d(resident_id: String) -> Vector2:
	var runtime = social_world.get_runtime(resident_id)
	return runtime.view.get_sim_position() if runtime != null else Vector2.ZERO

func _production_position_2d(resident_id: String) -> Variant:
	var runtime = social_world.get_runtime(resident_id)
	return runtime.view.get_sim_position() if runtime != null else null

func find_resident(resident_id: String) -> ResidentData:
	for data in residents:
		if data.id == resident_id:
			return data
	return null

func get_resident_runtime(data: ResidentData) -> ResidentRuntime:
	for runtime in resident_runtimes:
		if is_instance_valid(runtime) and runtime.data == data:
			return runtime
	return null

func _observe_work_result(kind: String, operation: String, person: RefCounted, amount: int, snapshot: Dictionary) -> void:
	building_unlocks.observe(kind,operation,person,amount,game_time.total_minutes,snapshot)

func _event_resident_active(data: RefCounted) -> bool:
	if data == null: return false
	var runtime: Node = social_world.get_runtime(data.id)
	return runtime != null and runtime.data == data

func _update_selection() -> void:
	if is_instance_valid(interaction_menu): interaction_menu.hide()
	for runtime in resident_runtimes:
		if is_instance_valid(runtime) and is_instance_valid(runtime.view): runtime.view.set_selected(resident_selection.contains_resident(runtime.data.id))
	for building in buildings:
		var view = world_locations.get_view(building.id)
		if view != null: view.set_selected(building == resident_selection.selected_building)

func _committed_work_assignment(resident_id: String) -> Dictionary:
	var runtime = get_resident_runtime(find_resident(resident_id))
	return runtime.decision.get_committed_work_assignment() if runtime != null and is_instance_valid(runtime.decision) else {}

func _work_available(runtime: ResidentRuntime) -> bool:
	match runtime.data.profession:
		Profession.Type.PORTER:
			return logistics.has_available_job(runtime.data.id)
		Profession.Type.BUILDER: return runtime.builder.has_work()
		Profession.Type.FARMER: return runtime.farmer.has_work()
		Profession.Type.SAWYER, Profession.Type.COOK, Profession.Type.WEAVER, Profession.Type.TAILOR, Profession.Type.MILLER, Profession.Type.POTTER, Profession.Type.STONEMASON: return runtime.self_logistics.has_work()
		Profession.Type.GATHERER: return runtime.self_logistics.has_work()
		Profession.Type.SHEPHERD: return runtime.shepherd.has_work() or runtime.self_logistics.has_work()
		_: return false

func _request_work(runtime: ResidentRuntime) -> bool:
	match runtime.data.profession:
		Profession.Type.PORTER: return _request_haul_work(runtime)
		Profession.Type.BUILDER: return runtime.builder.request_work()
		Profession.Type.FARMER: return runtime.farmer.request_work()
		Profession.Type.SAWYER, Profession.Type.COOK, Profession.Type.WEAVER, Profession.Type.TAILOR, Profession.Type.MILLER, Profession.Type.POTTER, Profession.Type.STONEMASON: return runtime.self_logistics.request_work()
		Profession.Type.GATHERER: return runtime.self_logistics.request_work()
		Profession.Type.SHEPHERD: return runtime.shepherd.request_work() or runtime.self_logistics.request_work()
		_: return false

func _configure_logistics() -> void:
	logistics.assignment_control = player_control
	player_control.building_unregistered.connect(logistics.remove_building)
	player_control.resident_unregistered.connect(_on_resident_unregistered)
	logistics.setup(warehouse_data, kitchen_data, null)
	if gatherer_hut_data != null: logistics.add_production_source(gatherer_hut_data)
	for runtime in resident_runtimes:
		_bind_resident_logistics(runtime)
	logistics.position_provider = _production_position_2d
	logistics.cargo_drop_handler = _drop_executor_cargo
	logistics.surplus_ground_handler = _place_worker_cargo
	logistics.job_cancelled.connect(_on_job_cancelled)
	logistics.bind_world(game_time, world_locations)
	logistics.sources.bind_ground(ground_resources)
	logistics.sources.route_available = _resource_route_available
	logistics.sources.work_object_current = func(building): return building in buildings
	logistics.recalculate()

func _on_resident_unregistered(resident_id: String) -> void:
	social_events.cancel_resident(resident_id)
	social_world.cancel_contacts(resident_id)
	if is_instance_valid(decision_dispatcher): decision_dispatcher.cancel(resident_id)
	logistics.unregister_resident(resident_id)

func _resource_route_available(_start: Vector2, _target: Vector2) -> bool: return true

func _drop_executor_cargo(resource: ResourceType.Type, amount: int, resident_id: String) -> int:
	var runtime = get_resident_runtime(find_resident(resident_id))
	return _drop_cargo(resource,amount,runtime) if runtime!=null else DropResult.Status.FAILED

func _on_job_cancelled(resident_id: String) -> void:
	var runtime = get_resident_runtime(find_resident(resident_id))
	if runtime != null: _on_haul_cancelled(resident_id, runtime)

func _request_haul_work(runtime: ResidentRuntime) -> bool:
	if not logistics.use_executor(runtime.data, game_time, world_locations, runtime.intents, runtime.schedule): return false
	var job = logistics.claim_best_job(runtime.data.id)
	if job == null: return false
	if logistics.start_claimed_job(job, runtime.data.id): return true
	logistics.cancel_job(job)
	return false

func _on_haul_cancelled(resident_id: String, runtime: ResidentRuntime) -> void:
	if resident_id == runtime.data.id and is_instance_valid(runtime.decision):
		runtime.decision.call_deferred("request_decision", "job_cancelled")

func _drop_cargo(_resource: ResourceType.Type, _amount: int, _runtime: ResidentRuntime) -> int:
	# The canonical presentation supplies geometry-aware placement.
	return DropResult.Status.FAILED

func _place_worker_cargo(_resource: ResourceType.Type, _amount: int, _point: Vector2) -> int:
	return DropResult.Status.FAILED

func _ground_position(drop: RefCounted) -> Vector2: return drop.world_position

func _remove_ground_resource(drop) -> void:
	var id: StringName = _ground_ids.get(drop, &"")
	interactions.remove_target(id)
	_ground_ids.erase(drop)
	var view = _ground_views.get(drop)
	if is_instance_valid(view):
		view.queue_free()
	_ground_views.erase(drop)

func _show_building(building: BuildingInstance) -> void:
	building.bind_result_context(game_time,player_control)
	_observe_building_completion(building)
	var view = _create_building_presentation(building)
	_register_building_location(building, view)
	# The same registry/view is reactivated after construction or restoration.
	building.construction_changed.connect(_activate_completed_building.bind(building))
	for runtime in resident_runtimes:
		runtime.recipe_work.register_building(building)
	if building.is_built(): _activate_completed_building(building)

var _activated_buildings: Dictionary = {}
func _activate_completed_building(building: BuildingInstance) -> void:
	if not building.is_built() or _activated_buildings.has(building.id): return
	_activated_buildings[building.id] = true
	match building.type:
		BuildingType.Type.TOWN_CENTER:
			logistics.add_warehouse(building)
		BuildingType.Type.STORAGE:
			if not building.resources.is_warehouse(): building.resources.configure_warehouse(Balance.WAREHOUSE_SHARED_CAPACITY, Balance.STORAGE_CATEGORY_QUOTAS)
			logistics.add_warehouse(building)
		BuildingType.Type.FOOD:
			if kitchen_data == null:
				kitchen_data = building
			logistics.add_kitchen(building)
		BuildingType.Type.LUMBERJACK_HUT:
			building.resources.set_allowed_resource_types([ResourceType.Type.LOG])
			building.resources.set_capacity(ResourceType.Type.LOG,building.definition.local_resource_capacity)
			logistics.register_building(building)
		BuildingType.Type.QUARRY:
			building.resources.set_allowed_resource_types([ResourceType.Type.STONE])
			building.resources.set_capacity(ResourceType.Type.STONE,building.definition.local_resource_capacity)
			logistics.register_building(building)
		BuildingType.Type.CLAY_HUT:
			building.resources.set_allowed_resource_types([ResourceType.Type.CLAY])
			building.resources.set_capacity(ResourceType.Type.CLAY,building.definition.local_resource_capacity)
			logistics.register_building(building)
		BuildingType.Type.SAWMILL:
			building.resources.set_allowed_resource_types([ResourceType.Type.LOG,ResourceType.Type.PLANK])
			building.resources.set_capacity(ResourceType.Type.LOG,Balance.SAWMILL_INPUT_CAPACITY)
			building.resources.set_capacity(ResourceType.Type.PLANK,Balance.SAWMILL_OUTPUT_CAPACITY)
			logistics.register_building(building)
		BuildingType.Type.SHEPHERD_HUT, BuildingType.Type.WEAVER_WORKSHOP, BuildingType.Type.TAILOR_WORKSHOP, BuildingType.Type.FARM, BuildingType.Type.WINDMILL, BuildingType.Type.WELL, BuildingType.Type.POTTERY_WORKSHOP, BuildingType.Type.STONEMASON_WORKSHOP, BuildingType.Type.DINING_HALL:
			logistics.register_building(building)
		BuildingType.Type.GATHERER_HUT:
			if gatherer_hut_data == null:
				gatherer_hut_data = building
				production.building = building
			elif building != production.building and building not in production.additional_buildings: production.additional_buildings.append(building)
			logistics.add_production_source(building)
	player_control.register_building(building)
	interactions.register_building(building, world_locations.get_position.bind(building.id))
	for runtime in resident_runtimes: runtime.needs.register_food_building(building)
	logistics.recalculate()


# Presentation factories preserve the same starter data and controller wiring.
func _register_building_location(building: BuildingInstance, view: Node) -> void:
	world_locations.register(WorldLocation.new(building.id, building.display_name), view)
	interactions.register_building(building, world_locations.get_position.bind(building.id))
	building.display_name_changed.connect(_building_name_changed.bind(building.id))

func _building_name_changed(id: StringName) -> void:
	var building := player_control.get_building(id)
	var location = world_locations.get_location(id)
	if building == null or location == null: return
	location.display_name = building.display_name
	player_control.building_name_changed.emit(id)
func _create_resident_runtime(data: ResidentData, start: Vector2) -> ResidentRuntime:
	var view = _create_resident_presentation(data, start)
	var runtime = ResidentRuntime.new()
	runtime.name = data.id
	$Residents.add_child(runtime)
	resident_runtimes.append(runtime)
	runtime.logger = game_logger
	runtime.food_availability = food_availability
	runtime.setup(data, view, game_time, world_locations, buildings, fallback_housing)
	runtime.recipe_work.result_committed.connect(_observe_work_result)
	runtime.recipe_work.production_completed.connect(_on_personal_result.bind(runtime.recipe_work))
	runtime.social.leisure_completed.connect(_on_personal_result.bind(runtime.social))
	interactions.register_target(StringName(data.id), data.resident_name, data, _resident_interaction_position.bind(data.id), [&"resident"])
	return runtime

func _bind_resident_control(runtime: ResidentRuntime) -> void:
	runtime.needs.resident_active=_event_resident_active
	runtime.operation_start_provider=social_contacts.submit_operation
	runtime.schedule.housing_control = player_control
	runtime.shepherd.setup(runtime,self)
	runtime.farmer.setup(runtime,self)
	runtime.clothing.setup(runtime,self)
	player_control.register_intents(runtime.data.id, runtime.intents)
	player_control.register_commands(runtime.data.id, runtime.commands)
	player_control.register_assignments(runtime.data.id, runtime.assignments)
	player_control.profession_changed.connect(runtime.builder.on_profession_changed)
	player_control.work_assignment_changed.connect(runtime.recipe_work.on_assignment_changed)
	runtime.decision.work_available = _work_available.bind(runtime)
	runtime.decision.work_request = _request_work.bind(runtime)
	runtime.schedule.work_decision = runtime.decision.request_decision
	if is_instance_valid(decision_dispatcher):
		runtime.decision.bind_dispatcher(decision_dispatcher)
		runtime.decision.queued_work_valid = _queued_work_valid.bind(runtime)

func _queued_work_valid(runtime: ResidentRuntime) -> bool:
	# Registration identity and an already-owned haul are cheap guards, not a new eligibility policy.
	return player_control.get_resident(runtime.data.id) == runtime.data and get_resident_runtime(find_resident(runtime.data.id)) == runtime and logistics.get_job(runtime.data.id) == null

func _bind_resident_social(runtime: ResidentRuntime) -> void:
	social_world.register(runtime)
	runtime.recipe_work.position_provider = _production_position_2d
	runtime.builder.position_provider = _production_position_2d
	runtime.needs.position_provider = _food_position_2d
	runtime.needs.ground_position_provider = _production_position_2d
	runtime.builder.cargo_drop_handler = _drop_cargo.bind(runtime)
	runtime.social.world = social_world
	runtime.assignments.bind_social_world()
	runtime.wander.target_provider = _wander_target_2d.bind(runtime.data.id)
	runtime.wander.target_available = _wander_available_2d.bind(runtime.data.id)

func _bind_resident_logistics(runtime: ResidentRuntime) -> void:
	logistics.register_resident(runtime.data)
	logistics.use_executor(runtime.data, game_time, world_locations, runtime.intents, runtime.schedule)
	runtime.gathering_work_provider = logistics._executors[runtime.data.id].is_actively_gathering
	runtime.builder.bind_sources(logistics.sources)
	runtime.needs.bind_sources(logistics.sources)
	runtime.self_logistics.setup(runtime,self)

func _food_position_2d(resident_id: String) -> Variant:
	var runtime = get_resident_runtime(find_resident(resident_id))
	if runtime == null: return null
	# A new route exits an occupied interior before moving; use that same walkable origin.
	return runtime.view.get_drop_sim_position() if runtime.view.has_method("get_drop_sim_position") else _production_position_2d(resident_id)

# Scene assembly hooks: playable Main3D and isolated deterministic domain fixtures.
# There are no 2D presentation defaults.
func _build_hud() -> void: pass
func _setup_construction() -> void: pass
func _create_starting_buildings() -> void: pass
func _starting_home_id(_index: int) -> StringName: return &""
func _create_starting_home(_data: ResidentData, _index: int) -> void: pass
func _create_resident_presentation(_data: ResidentData, _start: Vector2) -> Node: return null
func _create_building_presentation(_building: BuildingInstance) -> Node: return null
func _show_ground_resource(_drop) -> void: pass

func _exit_tree() -> void:
	food_availability.dispose()
