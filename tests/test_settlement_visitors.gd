extends SceneTree
const Main = preload("res://scenes/main_3d.tscn")
const Procedural = preload("res://scenes/procedural_main_3d.tscn")
const C = preload("res://scripts/world_3d/world_coordinates.gd")
const Clock = preload("res://scripts/game_time.gd")
const Visitors = preload("res://scripts/world_3d/settlement_visitors.gd")
const Skill = preload("res://scripts/skill_type.gd")
const Activity = preload("res://scripts/resident_activity.gd").Type
const Profession = preload("res://scripts/resident_profession.gd").Type
const Social = preload("res://scripts/social_event.gd")
const Fixture = preload("res://tests/residents_ui_fixture.gd")
const BuildingType = preload("res://scripts/building_type.gd").Type
var checks := 0
var failures := 0

class PositiveReactions extends RefCounted:
	func randf_range(_from: float, _to: float) -> float: return 99.9

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)

func roll_seed(want_arrival: bool) -> int:
	var rng := RandomNumberGenerator.new()
	for value in range(100):
		rng.seed = value
		if (rng.randf() < 0.5) == want_arrival: return value
	return -1

func arrive(visitor: Node) -> void:
	var target: Vector2 = visitor.intents.current_intent.target_position
	visitor.view.global_position = C.to_world(target)
	visitor.view._arrived()

func run() -> void:
	var scene_state := Procedural.get_state()
	var enabled := false
	for index in scene_state.get_node_property_count(0):
		if scene_state.get_node_property_name(0, index) == &"visitors_enabled":
			enabled = bool(scene_state.get_node_property_value(0, index))
	check(enabled, "The normal procedural game enables daily visitors")
	var world := Main.instantiate()
	world.visitors_enabled = true
	root.add_child(world)
	world.game_logger.console_enabled = false
	world.game_time.set_process(false)
	for runtime in world.resident_runtimes:
		runtime.view.set_physics_process(false)
		runtime.decision._deciding = true
		runtime.intents.abort_current(runtime.intents.current_intent)
	var service: Visitors = world.visitors
	var permanent: int = world.residents.size()
	var before: int = world.game_time.total_minutes
	service.arrival_rng.seed = roll_seed(true)
	world.game_time.debug_skip_minutes(Visitors.ARRIVAL_MINUTE - before - 1)
	check(service._visitors.is_empty(), "A visitor cannot spawn before exactly 08:00")
	world.game_time.debug_skip_minutes(1)
	check(service._visitors.size() == 1, "The admitted 08:00 check spawns exactly one visitor through GameTime")
	var first: Node = service._visitors.values()[0] if not service._visitors.is_empty() else null
	if first == null:
		world.free()
		quit(1)
		return

	var id: String = first.data.id
	var spawn_position: Vector3 = first.view.global_position
	var edge: Vector2i = world.navigation.world_to_cell(spawn_position)
	var extent: Vector2i = world.navigation.grid_size() - Vector2i.ONE
	var inset := ceili(world.navigation.clearance / world.navigation.CELL_SIZE)
	check(edge.x in [inset, extent.x - inset] or edge.y in [inset, extent.y - inset], "Spawn is on the walkable perimeter")
	check(world.navigation.has_walkable_path(spawn_position,C.to_world(first.intents.current_intent.target_position)), "Entry route actually connects to the settlement")
	check(first.data.is_adult() and Skill.Type.values().all(func(skill): return first.data.get_skill_xp(skill) == 0), "Visitors are generated adults with no experience")
	check(world.player_control.get_residents().size() == permanent and world.residents.size() == permanent and world.social_world.get_runtime(id) == first, "Visitors are in the social roster and outside the workforce")
	check(not world.player_control.assign_profession(id, Profession.BUILDER) and first.data.household_id.is_empty(), "Visitor has no job or house")
	check(not world.player_control.family.compatible_pair(first.data, world.residents[0]) and world.story_director.stories_for(first.data).is_empty(), "No romances or director roles for visitors")
	check(first.departure_at == Visitors.ARRIVAL_MINUTE + 72 * 60, "Stay starts at spawn and lasts 72 hours")

	var state := service.arrival_rng.state
	service._minute(Visitors.ARRIVAL_MINUTE)
	check(service.arrival_rng.state == state and service._visitors.size() == 1, "Repeated 08:00 cannot reroll")
	service.arrival_rng.seed = roll_seed(false)
	service._minute(Clock.MINUTES_PER_DAY + Visitors.ARRIVAL_MINUTE)
	check(service._visitors.size() == 1, "Failed daily roll adds no visitor")
	service.arrival_rng.seed = roll_seed(true)
	service._minute(2 * Clock.MINUTES_PER_DAY + Visitors.ARRIVAL_MINUTE)
	check(service._visitors.size() == 2, "Another visitor can be present at the same time")
	var leaving: Node = service._visitors.values()[1] if service._visitors.size() > 1 else null
	if leaving == null:
		world.free()
		quit(1)
		return
	var leaving_id: String = leaving.data.id
	arrive(first)
	arrive(leaving)
	check(not first.arriving and not leaving.arriving, "Physical arrivals end the edge approach")

	var resident = world.residents[0]
	world.social_events.rng = PositiveReactions.new()
	var contact: RefCounted = world.social_events.resolve(resident, first.data, Social.Context.CONVERSATION)
	check(contact != null and resident.get_opinion(id) > 0 and first.data.get_opinion(resident.id) > 0, "Ordinary opinion is mutual for a resident and a visitor")
	var between_visitors: RefCounted = world.social_events.resolve(first.data, leaving.data, Social.Context.CONVERSATION)
	check(between_visitors != null and first.data.get_opinion(leaving_id) > 0, "Visitors can also form ordinary opinions of each other")
	var established: Dictionary = world.player_control.social_links.prepare_transition(resident, first.data, 1, world.game_time.total_minutes)
	check(world.player_control.social_links.commit_transition(established, world.game_time.total_minutes), "Ordinary relationship level can be committed")
	check(world.story_director.contact_modifiers(resident,first.data).is_empty(), "Guest contact has no story modifier")

	var venue: RefCounted = Fixture.building(world, BuildingType.GAZEBO, Vector3(-12, 0, 16))
	first.view.global_position = Vector3(-16, 0, 20)
	leaving.view.global_position = Vector3(-14.5, 0, 20)
	leaving.view.set_physics_process(false)
	first.view.set_physics_process(false)
	check(venue != null and first.social.try_social_at(leaving_id, 5600), "Visitors can plan an existing social venue")
	Fixture.walk(world, first)
	Fixture.walk(world, leaving)
	var group: RefCounted = world.social_world.group_of(id)
	check(group != null and group.venue_id == venue.id and group.participants.size() == 2, "Two visitors actually reach and occupy the gazebo")
	first.social.cancel_social()
	check(world.building_uses.inside_count(venue.id) == 0, "Leaving the conversation frees both venue places")

	var food: int = world.warehouse_data.resources.get_amount(preload("res://scripts/resource_type.gd").Type.FOOD)
	first.data.hunger = 27
	service._tick(first, 720, 720)
	check(first.data.activity == Activity.EATING and first.view.physical_building_id().is_empty(), "Own lunch is an outdoor activity")
	check(first.data.hunger == 27 and world.warehouse_data.resources.get_amount(preload("res://scripts/resource_type.gd").Type.FOOD) == food, "No need dynamics or settlement food are used")
	service._tick(first, Clock.NIGHT_START, Clock.NIGHT_START)
	check(first.data.activity == Activity.SLEEPING and first.view.physical_building_id().is_empty(), "Sleep is outside without housing")
	first.intents.abort_current(first.intents.current_intent)

	var card: Node = world.resident_card_view()
	var panel: Node = world.game_ui.info_panel
	world.handle_world_click(MOUSE_BUTTON_LEFT, {"collider": first.view.view})
	check(card.get_node("%Name").text.contains(first.data.resident_name) and card.get_node("%Age").visible and card.get_node("%Name").text.contains("♀" if first.data.sex == 1 else "♂") and card.get_node("%InviteVisitor").visible, "Compact visitor card shows identity and invitation")
	check(not card.get_node("%Summary").visible and not card.get_node("%Activity").visible and not card.get_node("%Scroll").visible, "Compact card omits permanent-resident details")
	panel.set_expanded(true)
	check(card.get_node("%VisitorBio").is_visible_in_tree() and not card.get_node("%VisitorSkills").visible, "Expanded card shows traits and hides an empty skills section")
	for index in 4: first.data.add_skill_xp(Skill.Type.values()[index], (index + 1) * 20)
	var skills: String = card.get_node("%VisitorSkills").text
	check(skills.contains(Skill.display_name(Skill.Type.FORESTRY)) and skills.contains(Skill.display_name(Skill.Type.LOGISTICS)) and skills.contains(Skill.display_name(Skill.Type.CONSTRUCTION)) and not skills.contains(Skill.display_name(Skill.Type.GATHERING)), "Visitor skills show only the three highest XP values")
	service._tick(first, first.departure_at, Visitors.ARRIVAL_MINUTE)
	check(first.intents.current_intent.reason_id == &"visit_departure", "A guest can still be invited after starting to leave")
	var saved: RefCounted = first.data
	var identity := saved.get_instance_id()
	card.get_node("%InviteVisitor").pressed.emit()
	check(world.player_control.get_resident(id) == saved and saved.get_instance_id() == identity and not saved.is_visitor, "Invitation preserves the same data identity")
	check(world.residents.size() == permanent + 1 and world.get_resident_runtime(saved) != null and saved.household_id.is_empty(), "Normal runtime starts with no housing requirement")
	check(saved.get_skill_xp(Skill.Type.FORESTRY) == 80 and world.player_control.social_links.get_level(resident, saved) == 1 and saved.needs.values().all(func(need): return need.value == Visitors.COMFORTABLE_NEED), "Skills, relationships and comfortable starting needs are preserved or initialized")
	check(not service.invite(saved) and not card.get_node("%InviteVisitor").visible and panel._tabs.has(&"work"), "Invitation is one-shot and the selected card becomes a normal resident card")
	service._remove_at_edge(saved)
	check(world.player_control.get_resident(id) == saved, "Old departure callback cannot remove an invited resident")

	world.resident_selection.select(leaving.data)
	var expiry: int = leaving.departure_at
	service._tick(leaving, expiry - 1, posmod(expiry - 1, Clock.MINUTES_PER_DAY))
	check(leaving.intents.current_intent.reason_id != &"visit_departure", "Departure does not start before the exact expiry")
	service._tick(leaving, expiry, posmod(expiry, Clock.MINUTES_PER_DAY))
	check(leaving.intents.current_intent.reason_id == &"visit_departure" and world.player_control.get_resident(leaving_id) != null, "At expiry the visitor walks out without disappearing early")
	if leaving.intents.current_intent.reason_id == &"visit_departure": arrive(leaving)
	await process_frame
	check(world.player_control.get_resident(leaving_id) == null and world.social_world.get_runtime(leaving_id) == null and world.resident_selection.selected_resident == null, "Edge arrival removes the guest and clears selection")
	world.game_time.debug_skip_minutes(60)
	check(saved.hunger > Visitors.COMFORTABLE_NEED, "The normal need dynamics run after invitation")
	var authored = preload("res://scripts/resident_generator.gd").new(17).generate("", -1, {Skill.Type.COOKING: 33})
	check(authored.get_skill_xp(Skill.Type.COOKING) == 33 and authored.get_skill_xp(Skill.Type.MINING) == 0, "The generator can accept starting XP explicitly")
	world.free()
	await production_route()
	print("Settlement visitors: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)

func production_route() -> void:
	var scene := Procedural.instantiate()
	scene.map_seed = 104729
	scene.map_profile = preload("res://scripts/map_generation_profile.gd").new()
	scene.map_profile.transition_seconds = 0.0
	root.add_child(scene)
	scene.game_logger.console_enabled = false
	scene.game_time.set_process(false)
	var service: Visitors = scene.visitors
	service.arrival_rng.seed = roll_seed(true)
	service._minute(Visitors.ARRIVAL_MINUTE)
	check(service._visitors.is_empty(), "The unfounded procedural map has no visitors")
	var map: RefCounted = scene.generated_map
	if map == null:
		check(false, "The canonical procedural seed generates a map")
		scene.free()
		return
	var formation: Vector3 = scene.build_grid.cell_to_world(map.camp_sites[0].get_center())
	var confirmed: bool = scene.foundation.confirm(formation)
	check(confirmed, "The visitor integration uses a normally founded camp")
	await process_frame
	scene.game_time.debug_skip_minutes(Visitors.ARRIVAL_MINUTE - scene.game_time.total_minutes)
	check(service._visitors.size() == 1, "The established procedural camp admits a reachable visitor at 08:00")
	scene.free()
