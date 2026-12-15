extends Node
## Temporary population owns its own calendar, not the settlement's workforce.
const Clock = preload("res://scripts/game_time.gd")
const Generator = preload("res://scripts/resident_generator.gd")
const Coordinates = preload("res://scripts/world_3d/world_coordinates.gd")
const Intent = preload("res://scripts/resident_intent.gd")
const Activity = preload("res://scripts/resident_activity.gd").Type
const Geometry = preload("res://scripts/world_3d/world_geometry.gd")
const ARRIVAL_MINUTE := 8 * 60
const STAY_MINUTES := 3 * Clock.MINUTES_PER_DAY
const ARRIVAL_CHANCE := 0.5
const MEAL_MINUTE := 12 * 60
const MEAL_LENGTH := 30
const ACTION_INTERVAL := 20
const COMFORTABLE_NEED := 10

class Visitor extends Node:
	var data: RefCounted
	var view: Node
	var intents := preload("res://scripts/resident_intent_controller.gd").new()
	var social := preload("res://scripts/resident_social_controller.gd").new()
	var wander := preload("res://scripts/resident_wander_controller.gd").new()
	var departure_at: int
	var next_action: int
	var next_departure_retry: int
	var meal_ends_at: int
	var arriving := true

var world: Node
var arrival_rng := RandomNumberGenerator.new()
var _routine_rng := RandomNumberGenerator.new()
var _generator: Generator
var _visitors: Dictionary = {}
var _last_arrival_day := -1

func setup(scene: Node, seed_value: int) -> void:
	world = scene
	arrival_rng.seed = seed_value
	_routine_rng.seed = seed_value ^ 0x56495349
	_generator = Generator.new(seed_value, "visitor")
	world.game_time.minute_changed.connect(_minute)
	world.resident_selection.selection_changed.connect(_selection_changed)
	world.player_control.resident_unregistered.connect(_on_unregistered)

func _minute(minute: int) -> void:
	if not world.ready_for_play: return
	var time_of_day := posmod(minute, Clock.MINUTES_PER_DAY)
	@warning_ignore("integer_division")
	var day := minute / Clock.MINUTES_PER_DAY
	if time_of_day == ARRIVAL_MINUTE and day > _last_arrival_day:
		_last_arrival_day = day
		if arrival_rng.randf() < ARRIVAL_CHANCE: spawn(minute)
	for visitor: Visitor in _visitors.values():
		_tick(visitor, minute, time_of_day)

func spawn(minute: int) -> Visitor:
	if not world.ready_for_play or world.warehouse_data == null: return null
	var entry: Variant = world.world_locations.get_position(world.warehouse_data.id)
	if not entry is Vector2: return null
	var edge: Variant = _reachable_edge(Coordinates.to_world(entry))
	if edge == null: return null
	var person: RefCounted = _generator.generate()
	if not world.player_control.register_visitor(person): return null
	var visitor := Visitor.new()
	visitor.data = person
	visitor.departure_at = minute + STAY_MINUTES
	visitor.next_action = minute
	visitor.view = world._create_resident_presentation(person, Coordinates.to_sim(edge))
	add_child(visitor)
	_visitors[person.id] = visitor
	person.bind_result_clock(world.game_time)
	person.moodlets.bind_clock(world.game_time)
	world.game_time.minute_changed.connect(person.moodlets.advance)
	for controller in [visitor.intents, visitor.social, visitor.wander]:
		visitor.add_child(controller)
	visitor.intents.setup(person)
	visitor.view.bind_building_use(world.building_uses, visitor.intents)
	visitor.view.intent_completed.connect(visitor.intents.report_arrival)
	visitor.view.intent_failed.connect(_movement_failed.bind(visitor))
	visitor.view.building_use_unavailable.connect(visitor.social.on_leisure_unavailable)
	visitor.social.locations = world.world_locations
	visitor.social.exit_building_provider = visitor.view.exit_for_action
	visitor.social.leisure_options_provider = world._leisure_options.bind(person.id)
	visitor.social.world = world.social_world
	visitor.social.setup(visitor, world.game_time)
	visitor.social.conversation_position_requested.connect(visitor.view.move_to)
	visitor.wander.setup(visitor, world.game_time)
	visitor.wander.target_provider = world._wander_target_2d.bind(person.id)
	visitor.wander.target_available = world._wander_available_2d.bind(person.id)
	world.social_world.register(visitor)
	visitor.intents.intent_arrived.connect(_arrived.bind(visitor))
	visitor.intents.intent_changed.connect(visitor.view.apply_intent)
	visitor.intents.submit(Intent.new(Intent.Type.MOVE_TO, &"visit_arrival", entry, 10))
	return visitor

func invite(person: RefCounted) -> bool:
	if person == null: return false
	var visitor: Visitor = _visitors.get(person.id)
	if visitor == null or visitor.data != person or not world.player_control.is_resident_active(person): return false
	_visitors.erase(person.id)
	world.social_world.unregister(person.id)
	visitor.intents.abort_current(visitor.intents.current_intent)
	var position: Vector3 = visitor.view.global_position
	_dispose(visitor)
	for need in person.needs.values(): need.value = COMFORTABLE_NEED
	return world.register_spawned_resident(person, position) != null

func _tick(visitor: Visitor, minute: int, time_of_day: int) -> void:
	var reason: StringName = visitor.intents.current_intent.reason_id
	if minute >= visitor.departure_at:
		if reason != &"visit_departure" and minute >= visitor.next_departure_retry:
			visitor.next_departure_retry = minute + ACTION_INTERVAL
			visitor.intents.abort_current(visitor.intents.current_intent)
			var edge: Variant = _reachable_edge(visitor.view.global_position)
			if edge != null:
				visitor.intents.submit(Intent.new(Intent.Type.MOVE_TO, &"visit_departure", Coordinates.to_sim(edge), 10))
		return
	if visitor.arriving:
		if not visitor.intents.has_current_action() and minute >= visitor.next_action:
			visitor.next_action = minute + ACTION_INTERVAL
			var entry: Variant = world.world_locations.get_position(world.warehouse_data.id) if world.warehouse_data != null else null
			if entry is Vector2 and world.navigation.can_reach_point(visitor.view.global_position, Coordinates.to_world(entry)):
				visitor.intents.submit(Intent.new(Intent.Type.MOVE_TO, &"visit_arrival", entry, 10))
		return
	if time_of_day >= Clock.NIGHT_START or time_of_day < Clock.NIGHT_END:
		if reason != &"visit_sleep": _stationary(visitor, &"visit_sleep", Activity.SLEEPING)
		return
	if reason == &"visit_sleep" or (reason == &"visit_meal" and minute >= visitor.meal_ends_at):
		visitor.intents.abort_current(visitor.intents.current_intent)
	if time_of_day == MEAL_MINUTE:
		visitor.meal_ends_at = minute + MEAL_LENGTH
		_stationary(visitor, &"visit_meal", Activity.EATING)
		return
	if visitor.intents.has_current_action() or minute < visitor.next_action: return
	visitor.next_action = minute + ACTION_INTERVAL
	match _routine_rng.randi_range(0, 2):
		0:
			if visitor.social.try_social(1): return
		1:
			if visitor.social.try_leisure(1): return
	visitor.wander.try_wander(1)

func _stationary(visitor: Visitor, reason: StringName, activity: Activity) -> void:
	visitor.intents.abort_current(visitor.intents.current_intent)
	visitor.intents.submit(Intent.new(Intent.Type.NONE, reason, Vector2.ZERO, 10, false))
	visitor.data.activity = activity

func _arrived(intent: Intent, visitor: Visitor) -> void:
	if intent.reason_id == &"visit_arrival":
		visitor.arriving = false
	elif intent.reason_id == &"visit_departure":
		# The executor is still unwinding its synchronous arrival callback.
		_remove_at_edge.call_deferred(visitor.data)

func _movement_failed(intent: Intent, visitor: Visitor) -> void:
	if visitor.intents.current_intent != intent: return
	if visitor.social.on_leisure_unavailable(intent): return
	visitor.intents.abort_current(intent)

func _remove_at_edge(person: RefCounted) -> void:
	if _visitors.has(person.id): world.player_control.unregister_visitor(person)

func _on_unregistered(id: String) -> void:
	var visitor: Visitor = _visitors.get(id)
	if visitor == null: return
	_visitors.erase(id)
	world.social_world.unregister(id)
	_dispose(visitor)

func _dispose(visitor: Visitor) -> void:
	var advance_moodlets: Callable = visitor.data.moodlets.advance
	if world.game_time.minute_changed.is_connected(advance_moodlets):
		world.game_time.minute_changed.disconnect(advance_moodlets)
	visitor.social.world = null
	visitor.view.free()
	visitor.queue_free()

func _selection_changed() -> void:
	for visitor: Visitor in _visitors.values():
		visitor.view.set_selected(visitor.data == world.resident_selection.selected_resident)

func _reachable_edge(origin: Vector3) -> Variant:
	var grid: RefCounted = world.navigation
	var inset := ceili(grid.clearance / grid.CELL_SIZE)
	var limits: Vector2i = grid.grid_size() - Vector2i.ONE * (inset + 1)
	var boundary: Array[Vector2i] = []
	for x in range(inset, limits.x + 1):
		boundary.append(Vector2i(x, inset))
		boundary.append(Vector2i(x, limits.y))
	for y in range(inset + 1, limits.y):
		boundary.append(Vector2i(inset, y))
		boundary.append(Vector2i(limits.x, y))
	if boundary.is_empty(): return null
	var start := _routine_rng.randi_range(0, boundary.size() - 1)
	for offset in boundary.size():
		var cell := boundary[(start + offset) % boundary.size()]
		var point: Vector3 = grid.cell_to_world(cell)
		if not grid.can_reach_point(origin, point): continue
		var radius := Vector2.ONE * Geometry.RESIDENT_RADIUS
		var bounds := Rect2(Coordinates.world_plane(point) - radius, radius * 2.0)
		if world.runtime_placement_blockers.first_overlap(bounds).is_empty(): return point
	return null
