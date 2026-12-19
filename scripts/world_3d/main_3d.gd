extends "res://scripts/main.gd"
## Shares Main's simulation wiring; canonical Town Center starter; replaces presentation factories.
const Coordinates = preload("res://scripts/world_3d/world_coordinates.gd")
const Executor = preload("res://scripts/world_3d/resident_executor_3d.gd")
const SELECTION_DRAG_THRESHOLD := 7.0
const GroupMovePositions = preload("res://scripts/world_3d/group_move_positions.gd")
const BuildingArea = preload("res://scripts/building_work_area.gd")
const BuildingView = preload("res://scripts/world_3d/building_view_3d.gd")
const ResidentView = preload("res://scripts/world_3d/resident_view_3d.gd")
const MapLabels = preload("res://scripts/world_3d/map_labels.gd")
const Geometry = preload("res://scripts/world_3d/world_geometry.gd")
const MapProfile = preload("res://scripts/map_generation_profile.gd")
const Map = preload("res://scripts/generated_map.gd")
const MapGenerator = preload("res://scripts/map_generator.gd")
const Foundation = preload("res://scripts/world_3d/camp_foundation.gd")
@export var procedural_map := false
@export var visitors_enabled := false
var visitors: Node
## Assign a seed to reproduce a map. Leaving it unset generates a fresh seed at launch.
@export var map_seed: int:
	set(value):
		map_seed = value
		_map_seed_is_explicit = true
@export var map_profile: MapProfile
@export var map_generator_script: Script = MapGenerator
var generated_map: Map
var foundation: Foundation
var _initial_pause := false
const BuildingNameGenerator = preload("res://scripts/building_name_generator.gd")
var building_names: BuildingNameGenerator
var _map_seed_is_explicit := false
var navigation = preload("res://scripts/navigation_grid.gd").new()
var navigation_debug = preload("res://scripts/world_3d/navigation_grid_debug.gd").new()
var build_grid = preload("res://scripts/build_grid.gd").new()
var farm_fields = preload("res://scripts/farm_fields.gd").new(build_grid)
var natural_grass = preload("res://scripts/natural_grass.gd").new(build_grid)
var grass_view = preload("res://scripts/world_3d/natural_grass_view_3d.gd").new()
var water_sources = preload("res://scripts/water_sources.gd").new()
var farm_layer = preload("res://scripts/world_3d/farm_layer_3d.gd").new()
var runtime_placement_blockers = preload("res://scripts/runtime_placement_blockers.gd").new()
var mycelium = preload("res://scripts/mycelium.gd").new(build_grid)
var mushroom_growth = preload("res://scripts/mushroom_growth.gd").new()
var mycelium_view = preload("res://scripts/world_3d/mycelium_view_3d.gd").new()
var roads = preload("res://scripts/road_grid.gd").new()
var road_tool = preload("res://scripts/world_3d/road_tool_3d.gd").new()
var road_navigation = preload("res://scripts/world_3d/road_navigation_3d.gd").new()
var road_layer = preload("res://scripts/world_3d/road_layer_3d.gd").new()
var _road_events: Array[Dictionary] = []
var _road_dragging := false
var _spring_grass_color: Color
var building_ghost: Node3D
var placement_work_area: Node3D
var work_areas = preload("res://scripts/work_areas.gd").new()
var work_area_overview = preload("res://scripts/world_3d/work_area_overview_3d.gd").new()
var work_highlight = preload("res://scripts/world_3d/resident_work_highlight_3d.gd").new()
var work_area_tool = preload("res://scripts/world_3d/work_area_tool_3d.gd").new()
var work_area_dialog: PanelContainer
var _area_draft_building: BuildingInstance
var forestry_area = preload("res://scripts/world_3d/forestry_area_3d.gd").new()
var _next_tree_id := 17
var _last_growth_minute := 0
var rocks: Array = []
var rock_views: Dictionary = {}
var _rock_receipts: Dictionary = {}
var rock_locations = preload("res://scripts/world_3d/natural_source_locations_3d.gd").new()
var trees: Array = []
var tree_views: Dictionary = {}
var tree_locations = preload("res://scripts/world_3d/tree_locations_3d.gd").new()
var entrance_zones = preload("res://scripts/world_3d/building_entrance_zones_3d.gd").new()
var social_venues = preload("res://scripts/world_3d/social_venues_3d.gd").new()
var building_uses = preload("res://scripts/world_3d/building_use_3d.gd").new()
var settlement_panel: PanelContainer
var work_areas_window: PanelContainer
var buildings_window: PanelContainer
var chronicle_window: PanelContainer
var assignment_dialog: PanelContainer
var debug_spawn: RefCounted
var developer_panel: PanelContainer
var debug_spawn_marker: MeshInstance3D
@onready var game_ui: Control = $HUD/GameUI
var ready_for_play := false
var sheep_discovery=preload("res://scripts/sheep_discovery.gd").new()
var animals: Array = []
var animal_executors: Array[Node3D] = []
var _clicks: Array[InputEventMouseButton] = []
var _pointer_position := Vector2.ZERO
var _tool_generation := 0
var _selection_press: InputEventMouseButton
var _selection_box := Panel.new()
var map_labels: MapLabels
var _confirming_placement := false
func _ready() -> void:
	if procedural_map:
		_initial_pause = get_tree().paused
		get_tree().paused = true
		if not _prepare_procedural_map():
			_show_map_error()
			return
	building_names = BuildingNameGenerator.new(MapGenerator.stage_seed(map_seed, 0, "building_names"))
	var stacks_enabled: bool=ground_resources.enable_stack_mode(build_grid.bounds)
	assert(stacks_enabled,"A new canonical world starts with an empty stack registry")
	decision_dispatcher = preload("res://scripts/ai_decision_dispatcher.gd").new()
	decision_dispatcher.name = "AIDecisionDispatcher"
	decision_dispatcher.clock = game_time
	add_child(decision_dispatcher)
	world_locations = preload("res://scripts/world_3d/building_locations_3d.gd").new()
	world_locations.navigation = navigation
	building_uses.navigation = navigation
	world_locations.uses = building_uses
	work_areas.grid = build_grid
	player_control.work_areas = work_areas
	map_labels = MapLabels.new()
	map_labels.name = "MapLabels"
	$HUD.add_child(map_labels)
	map_labels.setup($World/Camera3D,game_ui,resident_selection)
	map_labels.alt_changed.connect(_sync_animal_debug_labels)
	super._ready()
	player_control.resident_unregistered.connect(map_labels.remove_resident)
	social_venues.setup(self)
	player_control.construction_command = change_construction_direction
	player_control.upgrade_command = start_building_upgrade
	player_control.upgrade_cancel_command = cancel_building_upgrade
	game_ui.cancel_world_tool = _cancel_active_world_tool
	game_ui.bind_context_menu(interaction_menu)
	interactions.plan_group_move = _plan_group_move
	_selection_box.name = "SelectionBox"
	_selection_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_selection_box.z_index = 5
	var selection_style := StyleBoxFlat.new()
	selection_style.bg_color = Color(0.30,0.77,0.85,0.19)
	selection_style.border_color = Color("#83e5ee")
	selection_style.set_border_width_all(1)
	_selection_box.add_theme_stylebox_override("panel",selection_style)
	game_ui.add_child(_selection_box)
	_selection_box.hide()
	game_ui.blocking_ui_changed.connect(_clear_world_input)
	$World/Camera3D.ui_input_context = game_ui.input_context
	$World.add_child(work_area_tool)
	$World.add_child(work_highlight)
	work_highlight.setup(game_ui.info_panel,player_control,work_areas,world_locations)
	work_area_tool.changed.connect(_area_editor_changed)
	game_ui.info_panel.area_close_request = _request_close_work_area
	resident_selection.change_guard = _guard_area_selection
	resident_selection.group_change_guard = _guard_group_selection
	$World.add_child(work_area_overview)
	work_area_overview.setup(work_areas)
	resident_selection.selection_changed.connect(_sync_area_editor)
	game_ui.info_panel.presentation_changed.connect(_sync_area_editor)
	var area_details = game_ui.info_panel.area_details
	area_details.save_requested.connect(_confirm_work_area)
	area_details.cancel_requested.connect(_cancel_work_area)
	area_details.discard_requested.connect(_discard_work_area)
	area_details.tool_requested.connect(work_area_tool.select_tool)
	area_details.brush_requested.connect(work_area_tool.adjust_brush)
	area_details.name_requested.connect(work_area_tool.rename_draft)
	area_details.color_requested.connect(work_area_tool.choose_color)
	area_details.resident_requested.connect(_view_area_resident)
	area_details.building_requested.connect(_view_registered_building)
	resident_card_view().work_area_requested.connect(_choose_resident_area)
	player_control.work_assignment_changed.connect(_work_assignment_updated)
	player_control.building_work_area_changed.connect(_building_work_area_updated)
	work_areas.changed.connect(_work_areas_updated)
	settlement_panel = preload("res://scenes/ui/residents_window.tscn").instantiate()
	$HUD.add_child(settlement_panel)
	game_ui.register_window(&"residents", settlement_panel)
	settlement_panel.setup(player_control,resident_selection)
	chronicle_window = preload("res://scenes/ui/chronicle_window.tscn").instantiate()
	$HUD.add_child(chronicle_window)
	game_ui.register_window(&"chronicle", chronicle_window)
	chronicle_window.setup(chronicle)
	work_areas_window = preload("res://scenes/ui/work_areas_window.tscn").instantiate()
	$HUD.add_child(work_areas_window)
	game_ui.register_window(&"areas",work_areas_window)
	work_areas_window.setup(work_areas,player_control,resident_selection)
	work_areas_window.area_selected.connect(_view_work_area)
	work_areas_window.context_requested.connect(_context_area_selected)
	work_areas_window.create_requested.connect(_start_work_area)
	work_areas_window.focus_requested.connect(_focus_registered_area)
	work_areas_window.show_all_changed.connect(work_area_overview.set_enabled)
	buildings_window = preload("res://scenes/ui/buildings_window.tscn").instantiate()
	$HUD.add_child(buildings_window)
	game_ui.register_window(&"buildings",buildings_window)
	buildings_window.setup(player_control,resident_selection,_ui_visitors,_ui_natural_progress)
	buildings_window.building_selected.connect(_view_registered_building)
	buildings_window.focus_requested.connect(_focus_registered_building)
	game_ui.info_panel.area_details.focus_requested.connect(_focus_work_area)
	game_ui.info_panel.area_details.edit_requested.connect(_edit_work_area)
	building_card_view().work_area_requested.connect(_choose_building_area)
	building_card_view().work_area_edit_requested.connect(_edit_building_work_area)
	game_ui.info_panel.area_details.assign_building_requested.connect(_choose_area_building)
	game_ui.info_panel.area_details.assign_resident_requested.connect(_choose_area_resident)
	settlement_panel.context_requested.connect(_context_resident_selected)
	settlement_panel.building_requested.connect(_view_registered_building)
	settlement_panel.area_requested.connect(_view_work_area)
	settlement_panel.profession_requested.connect(_open_roster_resident_menu.bind(true))
	settlement_panel.workplace_menu_requested.connect(_open_roster_resident_menu.bind(false))
	buildings_window.context_requested.connect(_context_building_selected)
	for window in [work_areas_window,buildings_window,settlement_panel]: window.visibility_changed.connect(_validate_area_assignment)
	resident_selection.selection_changed.connect(_validate_area_assignment)
	player_control.building_unregistered.connect(_assignment_building_removed)
	player_control.building_work_area_changed.connect(_assignment_building_removed)
	work_areas.changed.connect(_validate_area_assignment)
	work_areas.presentation_changed.connect(_validate_area_assignment)
	player_control.profession_changed.connect(_area_resident_changed)
	player_control.work_assignment_changed.connect(_area_resident_changed)
	player_control.resident_unregistered.connect(_area_resident_changed)
	player_control.residents_changed.connect(_validate_area_assignment)
	area_departure_dialog=preload("res://scripts/ui/work_area_departure_dialog.gd").new()
	game_ui.get_node("Windows").add_child(area_departure_dialog)
	area_departure_dialog.coordinator=game_ui
	area_departure_dialog.confirmed.connect(_confirm_resident_area)
	area_departure_dialog.visibility_changed.connect(func():
		if not area_departure_dialog.visible:
			_clear_area_offer())
	work_area_dialog = preload("res://scripts/ui/work_area_dialog.gd").new()
	game_ui.get_node("Windows").add_child(work_area_dialog)
	work_area_dialog.setup(player_control,resident_selection,game_ui)
	game_ui.info_panel.area_details.delete_requested.connect(work_area_dialog.open_delete)
	assignment_dialog=preload("res://scenes/ui/assignment_dialog.tscn").instantiate()
	game_ui.get_node("Windows").add_child(assignment_dialog)
	assignment_dialog.setup(player_control,resident_selection,game_ui)
	settlement_panel.assignment_requested.connect(assignment_dialog.open_for.bind(settlement_panel))
	buildings_window.resident_assignment_requested.connect(assignment_dialog.open_for_building.bind(buildings_window))
	assignment_dialog.focus_requested.connect(_focus_assignment_target)
	assignment_dialog.building_focus_requested.connect(_focus_registered_building)
	resident_card_view().workplace_requested.connect(_choose_resident_workplace)
	resident_card_view().home_focus_requested.connect(_focus_work_area)
	resident_card_view().work_building_requested.connect(_view_registered_building)
	resident_card_view().work_area_view_requested.connect(_view_work_area)
	settlement_panel.visibility_changed.connect(func():
		if not settlement_panel.visible: assignment_dialog.close())
	building_card_view().settlement_management_requested.connect(_open_residents)
	building_card_view().staffing_requested.connect(_open_residents)
	building_card_view().household_requested.connect(_open_household_residents)
	game_ui.update_population(residents.size())
	$World.add_child(navigation_debug)
	navigation_debug.setup(navigation)
	navigation.changed.connect(_on_navigation_changed)
	resident_selection.selection_changed.connect(_update_navigation_debug)
	_pointer_position = get_viewport().get_mouse_position()
	if generated_map != null:
		_setup_roads()
		_setup_fields()
		_apply_generated_terrain()
		_setup_forest()
		_setup_rocks()
		_setup_mycelium()
	else:
		_setup_forest()
		_setup_rocks()
		_setup_roads()
		_setup_mycelium()
		_setup_fields()
		_setup_test_river()
	_setup_grass()
	water_sources.setup(farm_fields,navigation,world_locations)
	logistics.sources.bind_water(water_sources)
	build_grid.terrain_allowed=func(cell):return farm_fields.in_bounds(cell) and farm_fields.terrain(cell)!=farm_fields.Terrain.WATER
	roads.surface_allowed=build_grid.terrain_allowed
	_setup_season_visuals()
	navigation.prepare_connectivity() # Once after all initial world registration.
	_setup_wild_sheep()
	ready_for_play = not procedural_map
	sheep_discovery.setup(self)
	tree_exiting.connect(sheep_discovery.stop)
	if OS.is_debug_build():
		debug_spawn=preload("res://scripts/debug_spawn_service.gd").new()
		debug_spawn.world=self
		developer_panel=preload("res://scripts/debug_panel.gd").new()
		$HUD.add_child(developer_panel)
		developer_panel.setup(debug_spawn)
		developer_panel.visibility_changed.connect(_sync_animal_debug_labels)
		developer_panel.add_navigation_toggle(_set_navigation_debug,navigation_debug.visible)
		developer_panel.z_index=3
		developer_panel.escape_handler = game_ui.try_escape
		developer_panel.ui_input_context = game_ui.input_context
		game_ui.register_pointer_control(developer_panel)
		game_ui.blocking_ui_changed.connect(developer_panel._paused_clicks.clear)
		developer_panel.placement_started.connect(_start_debug_placement)
		developer_panel.placement_cancelled.connect(_debug_input_cancelled)
		debug_spawn_marker=MeshInstance3D.new()
		var marker_mesh := PlaneMesh.new()
		marker_mesh.size=Vector2(0.8,0.8)
		debug_spawn_marker.mesh=marker_mesh
		var marker_material := StandardMaterial3D.new()
		marker_material.albedo_color=Color(1.0,0.8,0.1)
		marker_material.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
		debug_spawn_marker.material_override=marker_material
		$World.add_child(debug_spawn_marker)
		debug_spawn_marker.hide()
		developer_panel.placement_cancelled.connect(debug_spawn_marker.hide)
	if procedural_map:
		if developer_panel != null: developer_panel.set_process_input(false)
		foundation = Foundation.new()
		add_child(foundation)
		foundation.setup(self,generated_map,map_profile,_initial_pause)
		tree_exiting.connect(_release_foundation_pause)
	if visitors_enabled:
		visitors = preload("res://scripts/world_3d/settlement_visitors.gd").new()
		add_child(visitors)
		visitors.setup(self, MapGenerator.stage_seed(map_seed, 0, "visitor_arrivals"))
		resident_card_view().invite_requested.connect(visitors.invite)

func _resolve_map_seed(arguments: PackedStringArray) -> int:
	for index in range(arguments.size()-1,-1,-1):
		var argument := arguments[index]
		if argument.begins_with("--map-seed="):
			var seed_text := argument.trim_prefix("--map-seed=")
			if seed_text.is_valid_int(): return seed_text.to_int()
	if _map_seed_is_explicit: return map_seed
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	return rng.seed

func _prepare_procedural_map() -> bool:
	if map_profile == null: map_profile = MapProfile.new()
	map_seed = _resolve_map_seed(OS.get_cmdline_user_args())
	if map_generator_script == null or not map_generator_script.can_instantiate(): return false
	var generator: Variant = map_generator_script.new()
	if not generator is MapGenerator: return false
	generated_map = generator.generate(map_seed,map_profile,BuildingDefinition.for_type(BuildingType.Type.TOWN_CENTER).footprint_cells)
	if generated_map == null: return false
	var bounds := generated_map.bounds
	build_grid = preload("res://scripts/build_grid.gd").new(bounds)
	navigation = preload("res://scripts/navigation_grid.gd").new(bounds)
	farm_fields = preload("res://scripts/farm_fields.gd").new(build_grid)
	roads = preload("res://scripts/road_grid.gd").new(bounds)
	entrance_zones.bounds = bounds
	natural_grass = preload("res://scripts/natural_grass.gd").new(build_grid,MapGenerator.stage_seed(map_seed,generated_map.attempt,"grass"))
	mycelium = preload("res://scripts/mycelium.gd").new(build_grid)
	field.set_world_bounds(bounds)
	var visual: MeshInstance3D = $World/Ground/Mesh
	var ground_mesh: PlaneMesh = visual.mesh.duplicate()
	ground_mesh.size = bounds.size
	visual.mesh = ground_mesh
	var collision: CollisionShape3D = $World/Ground/Collision
	var shape: BoxShape3D = collision.shape.duplicate()
	shape.size = Vector3(bounds.size.x,1,bounds.size.y)
	collision.shape = shape
	return true

func _show_map_error() -> void:
	set_process(false)
	set_physics_process(false)
	game_ui.hide()
	tree_exiting.connect(_release_foundation_pause)
	var error := Label.new()
	error.position = Vector2(24,24)
	error.text = "Не удалось создать карту для seed %d.\nЗапустите игру с другим seed или настройками профиля." % map_seed
	$HUD.add_child(error)

func _release_foundation_pause() -> void:
	if foundation == null or foundation.pending(): get_tree().paused = _initial_pause

func _apply_generated_terrain() -> void:
	for entry in [[generated_map.water,farm_fields.Terrain.WATER],
		[generated_map.sand,farm_fields.Terrain.SAND],[generated_map.dirt,farm_fields.Terrain.DIRT]]:
		if not entry[0].is_empty():
			var accepted: bool = farm_fields.set_terrain(entry[0],entry[1])
			assert(accepted,"Generated terrain belongs to the shared cell grid")

func _create_test_residents() -> void:
	if not procedural_map: super._create_test_residents()

func _toggle_pause() -> void:
	if procedural_map and not ready_for_play: return
	super._toggle_pause()

func _unhandled_key_input(event: InputEvent) -> void:
	if procedural_map and not ready_for_play: return
	super._unhandled_key_input(event)

func _setup_wild_sheep() -> void:
	if generated_map != null:
		for herd in generated_map.herds:
			var habitat: Vector3 = build_grid.cell_to_world(herd.center)
			for cell in herd.cells: _add_wild_sheep(habitat,build_grid.cell_to_world(cell))
		return
	# Shared habitat is data only; this open meadow is west of the starter center.
	var center := Vector3(4.25,0,6.25)
	var offsets := [Vector3(-1,0,0),Vector3(0,0,1),Vector3(1,0,-1)]
	for offset in offsets: _add_wild_sheep(center,center+offset)

func _add_wild_sheep(center: Vector3, point: Vector3) -> void:
	assert(navigation.is_world_walkable(point),"Sheep spawn must be walkable")
	var animal = preload("res://scripts/animal_data.gd").new(StringName("sheep_%02d" % (animals.size()+1)),center,point)
	var executor = preload("res://scripts/world_3d/animal_executor_3d.gd").new()
	executor.name = String(animal.id)
	$World.add_child(executor)
	executor.navigation = navigation
	executor.setup(animal,game_time)
	animals.append(animal)
	animal_executors.append(executor)
	executor.view.set_debug_label(_animal_debug_labels_enabled())
	interactions.register_target(animal.id,"Овца",animal,executor.get_sim_position,[&"animal"])
	executor.tree_exiting.connect(interactions.remove_target.bind(animal.id))
	var registered: bool = runtime_placement_blockers.register_circle(animal.id,executor.get_world_position,Balance.SHEEP_NAV_RADIUS)
	assert(registered,"Each sheep owns one placement blocker, never a navigation blocker")
	executor.tree_exiting.connect(runtime_placement_blockers.unregister.bind(animal.id))
func _animal_debug_labels_enabled() -> bool:
	return is_instance_valid(developer_panel) and developer_panel.visible and not map_labels.alt_held
func _sync_animal_debug_labels() -> void:
	var enabled := _animal_debug_labels_enabled()
	for executor in animal_executors:
		if is_instance_valid(executor): executor.view.set_debug_label(enabled)
func get_animal_executor(id: StringName) -> Node3D:
	for body in animal_executors:
		if is_instance_valid(body) and body.data.id==id: return body
	return null
func _open_roster_resident_menu(id: String, profession: bool) -> void:
	var person = player_control.get_resident(id)
	if person == null: return
	resident_selection.select(person)
	var panel: Control = game_ui.info_panel
	panel.set_expanded(true)
	panel.select_tab(&"work")
	await get_tree().process_frame
	if resident_selection.selected_resident != person or not panel.expanded or panel.active_tab != &"work": return
	var card = resident_card_view()
	if profession:
		card.profession_choice.show_popup()
	else:
		card.workplace_menu.show_popup()

func _open_household_residents(household_id: StringName) -> void:
	game_ui.info_panel.set_expanded(true)
	game_ui.info_panel.select_tab(&"info")
	building_card_view().show_household(household_id)
	_open_residents()
	assignment_dialog.begin_household_selection(household_id,settlement_panel)
func _open_residents(role: int=-1) -> void:
	settlement_panel.preset_profession(role)
	game_ui.open_window(&"residents")
func _create_resident_presentation(data: ResidentData, start: Vector2) -> Node:
	var executor = Executor.new()
	executor.name = "ResidentExecutor_" + data.id
	$World/ResidentViews.add_child(executor)
	executor.position = Coordinates.to_world(start)
	executor.navigation = navigation
	executor.setup(data)
	map_labels.register(executor.view,StringName(data.id),true)
	var registered: bool = runtime_placement_blockers.register_circle(StringName(data.id), executor.get_world_position, Geometry.RESIDENT_RADIUS)
	assert(registered, "Each resident has one runtime placement blocker")
	executor.tree_exiting.connect(runtime_placement_blockers.unregister.bind(StringName(data.id)))
	executor.set_time_speed(game_time.speed_multiplier)
	game_time.speed_changed.connect(executor.set_time_speed)
	executor.movement.cell_entered.connect(roads.visit)
	executor.movement.surface_speed = roads.execution_speed
	executor.intent_failed.connect(_on_movement_failed.bind(data))
	return executor
func _create_building_presentation(building: BuildingInstance) -> Node:
	var view = BuildingView.new()
	view.name = String(building.id)
	$World/BuildingViews.add_child(view)
	view.position = Coordinates.to_world(building.position)
	assert(view.position.is_equal_approx(build_grid.snap(view.position, building.definition.footprint_cells, building.quarter_turns)), "Building source center must already be footprint-aligned")
	view.setup(building)
	map_labels.register(view,building.id,false)
	building.construction_changed.connect(_building_work_changed.bind(building))
	building_uses.register(building,view)
	entrance_zones.register(building)
	_set_building_area_debug(view,navigation_debug.visible,building)
	var cells: Array = build_grid.footprint_cells(view.position, building.definition.footprint_cells, building.quarter_turns)
	var registered: bool = build_grid.occupy(building.id, cells)
	assert(registered, "Building registration must own a free footprint")
	mycelium.clear_cells(cells) # Only after successful footprint ownership.
	natural_grass.clear_cells(cells)
	# The gazebo is an open walkable pavilion; its footprint still prevents placement.
	if building.type not in [BuildingType.Type.GAZEBO,BuildingType.Type.BENCH]:navigation.add_blocker(building.id, Geometry.footprint(building))
	social_venues.register(building)
	roads.edit(cells,true) # Actual footprint only; cancellation never restores roads.
	roads.clear_trampling(cells)
	return view
func _setup_construction() -> void:
	placement = preload("res://scripts/world_3d/building_placement_3d.gd").new()
	placement.unlocks=building_unlocks
	placement.grid = build_grid
	placement.ground_resources = ground_resources
	placement.entrance_zones = entrance_zones
	placement.runtime_blockers = runtime_placement_blockers
	placement.setup(buildings)
	placement.logger = game_logger
	placement.placed.connect(_show_building)
	construction_panel = preload("res://scenes/ui/action_panel.tscn").instantiate()
	$HUD.add_child(construction_panel)
	construction_panel.catalogue.bind_unlocks(building_unlocks)
	construction_panel.definition_selected.connect(_select_building_definition)
	construction_panel.road_selected.connect(_select_road_tool)
	construction_panel.collapse_changed.connect(_construction_collapsed)
	game_ui.info_panel.preview_close_requested.connect(_cancel_building_placement)
	resident_selection.selection_changed.connect(_selection_tool_changed)
	game_ui.mount_construction(construction_panel)
	building_ghost = preload("res://scripts/world_3d/building_ghost_3d.gd").new()
	building_ghost.name = "BuildingGhost3D"
	$World.add_child(building_ghost)
	building_ghost.setup(placement,game_ui,$World/Camera3D)
	placement_work_area = preload("res://scripts/world_3d/placement_work_area_3d.gd").new()
	placement_work_area.name = "PlacementWorkArea"
	$World.add_child(placement_work_area)
	placement_work_area.setup(trees,rocks,mycelium)
	placement.changed.connect(_refresh_building_placement)
	placement.changed.connect(_placement_ui_changed)
func _setup_roads() -> void:
	roads.allowed = _trampling_cell_allowed
	roads.setup_trampling(game_time.total_minutes)
	game_time.minute_changed.connect(roads.on_minute)
	road_layer.base_color = _ground_base_color
	road_tool.roads=roads
	road_tool.build_grid=build_grid
	road_tool.runtime_blockers=runtime_placement_blockers
	road_layer.name="DirtRoadLayer"
	$World.add_child(road_layer)
	road_navigation.setup(roads,navigation)
	road_layer.setup(roads)
func _setup_season_visuals() -> void:
	var grass: MeshInstance3D = $World/Ground/Mesh
	# Own one material per world; other worlds and non-grass surfaces stay independent.
	grass.material_override = grass.material_override.duplicate()
	_spring_grass_color = grass.material_override.albedo_color
	game_time.season_changed.connect(_season_changed)
	_season_changed(game_time.get_season(),game_time.get_season())
func _season_changed(_previous: int, current: int) -> void:
	var palette := preload("res://scripts/season.gd").palette(current,_spring_grass_color)
	$World/Ground/Mesh.material_override.albedo_color = palette.grass
	road_layer.refresh_base_colors()
func _trampling_cell_allowed(cell: Vector2i) -> bool:
	return roads.in_bounds(cell) and farm_fields.terrain(cell)!=farm_fields.Terrain.WATER and farm_fields.state(cell)==farm_fields.State.BARE and build_grid.occupant(cell).is_empty() and not runtime_placement_blockers.static_cell_occupied(cell,build_grid)
func _ground_base_color(cell: Vector2i) -> Color:
	if farm_fields.terrain(cell)==farm_fields.Terrain.DIRT:return farm_layer.DIRT_COLOR
	if farm_fields.terrain(cell)==farm_fields.Terrain.SAND:return farm_layer.SAND_COLOR
	if farm_fields.terrain(cell)==farm_fields.Terrain.WATER:return farm_layer.WATER_COLOR
	return mycelium_view.LAND_COLOR if mycelium.has_mycelium(cell) else $World/Ground/Mesh.material_override.albedo_color
func _setup_mycelium() -> void:
	mycelium.allowed=_mushroom_cell_allowed
	# Fixed-seed sampling without replacement, stratified across the authored territory.
	# Each of 30 consecutive bands contributes one of the original 150 cells.
	if generated_map == null:
		var original: Array=authored_mycelium_cells()
		var random:=RandomNumberGenerator.new();random.seed=Balance.MUSHROOM_GROWTH_SEED
		for band in range(30): mycelium.add_mycelium(original[band*5+random.randi_range(0,4)])
	else:
		for group in generated_map.mycelium_groups:
			for cell in group: mycelium.add_mycelium(cell)
		for cell in generated_map.mushrooms: mycelium.add_mushrooms(cell)
	production.bind_nature(mycelium,work_areas,logistics)
	$World.add_child(mycelium_view);mycelium_view.setup(mycelium)
	add_child(mushroom_growth);mushroom_growth.setup(mycelium,game_time,Balance.MUSHROOM_GROWTH_SEED)
	roads.changed.connect(_clear_road_mushrooms)
func authored_mycelium_cells() -> Array:
	var result: Array=[]
	var origin: Vector2i=build_grid.world_to_cell(Vector3(-5.75,0,1.25))
	var spans: Array=[[-4,-1],[-7,3],[-8,7],[-9,8],[-8,9],[-9,8],[-7,10],[-8,9],[-6,7],[-4,6],[-3,3]]
	for y in spans.size():
		for x in range(spans[y][0],spans[y][1]+1):
			if Vector2i(x,y) not in [Vector2i(-1,3),Vector2i(3,6),Vector2i(-4,7)]: result.append(origin+Vector2i(x,y))
	return result
func _mushroom_cell_allowed(cell: Vector2i) -> bool:
	return mycelium.in_bounds(cell) and farm_fields.terrain(cell)!=farm_fields.Terrain.WATER and farm_fields.state(cell)==farm_fields.State.BARE and build_grid.occupant(cell).is_empty() and not roads.contains(cell) and ground_resources.get_at(cell)==null and not runtime_placement_blockers.static_cell_occupied(cell,build_grid)
func _clear_road_mushrooms() -> void:
	mycelium.clear_cells(roads.cells())
func _sync_catalogue() -> void:
	construction_panel.catalogue.sync_tool(placement.selected_definition,road_tool.active)
func _placement_ui_changed() -> void:
	_sync_catalogue()
	if not placement.is_active() and not _confirming_placement: game_ui.info_panel.clear_type_preview()
func _construction_collapsed(collapsed: bool) -> void:
	if collapsed and (placement.is_active() or _confirming_placement or road_tool.active): _cancel_active_world_tool()
func _selection_tool_changed() -> void:
	if work_area_tool.active():
		if resident_selection.selected_work_area != work_area_tool.edited_area: _cancel_work_area()
		return
	if resident_selection.selected_entity != null or resident_selection.has_group: _cancel_active_world_tool()
func _cancel_building_placement() -> void:
	# Also records cancellation while base confirm has cleared its definition.
	_tool_generation+=1
	placement.cancel()
	_clear_world_input()
	game_ui.info_panel.clear_type_preview()
	_sync_catalogue()
func _select_road_tool() -> void:
	if road_tool.active:
		_cancel_road_tool()
		return
	if not _leave_work_area_editor(_select_road_tool): return
	_cancel_debug_placement()
	_cancel_building_placement()
	interaction_menu.hide()
	road_tool.select()
	_sync_catalogue()
func _cancel_road_tool() -> void:
	_tool_generation+=1
	road_tool.cancel()
	_clear_world_input()
	_sync_catalogue()
func _select_building_definition(definition: BuildingDefinition) -> void:
	if not building_unlocks.is_unlocked(definition.type):return
	if placement.selected_definition==definition:
		_cancel_building_placement()
		return
	# Capture only presentation state before synchronous cancellation/selection callbacks.
	if not _leave_work_area_editor(_select_building_definition.bind(definition)): return
	var expansion: bool=game_ui.info_panel.expanded
	_cancel_debug_placement()
	_cancel_road_tool()
	_cancel_building_placement()
	interaction_menu.hide()
	resident_selection.clear()
	placement.select(definition)
	game_ui.info_panel.show_type_preview(definition,construction_panel.catalogue.description(definition),expansion)
func _confirm_building_placement(serial := false) -> BuildingInstance:
	var definition: BuildingDefinition=placement.selected_definition
	var turns: int=placement.quarter_turns
	var point: Vector3=placement.world_position
	var generation := _tool_generation
	_confirming_placement=true
	var building: BuildingInstance=placement.confirm() # Exactly one domain confirmation.
	_confirming_placement=false
	if building!=null and generation==_tool_generation and not placement.is_active():
		_tool_generation+=1
		_clear_world_input()
		if serial:
			placement.select(definition)
			placement.set_orientation(turns)
			placement.update_world_position(point)
		_refresh_building_placement()
	if not placement.is_active(): game_ui.info_panel.clear_type_preview()
	_sync_catalogue()
	if building!=null:
		# Only this player confirmation path reports placement, after its normal commit/UI work.
		var receipt = preload("res://scripts/confirmed_game_result.gd").new(self,"building.placed",String(building.id),game_time.total_minutes,[],{"building_id":String(building.id),"building_type":building.type,"building_name":building.display_name})
		if is_instance_valid(chat_controller): chat_controller.publish_result(receipt)
	return building
func _process(_delta: float) -> void:
	if foundation != null and foundation.pending():
		foundation.update_preview(ground_pick(_pointer_position))
		return
	_poll_building_work()
	for id in _removal_operations.keys():
		if _removal_operations[id].building.state == BuildingInstance.State.REMOVED: _continue_building_refund(id)
	if debug_spawn_marker!=null:
		debug_spawn_marker.hide()
		if developer_panel.active() and get_viewport().gui_get_hovered_control()==null:
			var debug_hit := ground_pick(_pointer_position)
			if debug_hit.has("position"):
				debug_spawn_marker.global_position=debug_hit.position+Vector3(0,0.03,0)
				debug_spawn_marker.show()
	if work_area_tool.active() and not game_ui.info_panel.area_details.confirming_discard():
		var over_ui: bool = game_ui.input_context.pointer_blocked(_pointer_position)
		work_area_tool.pointer(null if over_ui else _area_ground_point(_pointer_position))
	if not ready_for_play or not placement.is_active(): return
	var hit := ground_pick(_pointer_position)
	placement.has_ground_position = not hit.is_empty()
	if hit.has("position"): placement.update_world_position(hit.position)
	_refresh_building_placement()
func ground_pick(screen_position: Vector2) -> Dictionary:
	var camera: Camera3D = $World/Camera3D
	var origin := camera.project_ray_origin(screen_position)
	var query := PhysicsRayQueryParameters3D.create(origin, origin + camera.project_ray_normal(screen_position) * 10000.0, 1)
	return $World.get_world_3d().direct_space_state.intersect_ray(query)
# D1 coordinator is local to the canonical world; resource/worker owners retain their cleanup.
var _offline_buildings: Dictionary = {}
var _direction_commands: Dictionary = {}
var _removal_operations: Dictionary = {}
var _upgrade_commands: Dictionary = {}
var _upgrade_demolish_after: Dictionary = {}
var _upgrade_refunds: Dictionary = {}
var upgrade_results: Dictionary = {}
var demolition_results: Dictionary = {} # Completed operation receipts; quantities, never resource storage.
func cancel_construction(id: StringName) -> bool:
	var building: BuildingInstance = player_control.get_building(id)
	if building == null or building.is_built(): return false
	return change_construction_direction(id,true)
func change_construction_direction(id: StringName, demolish: bool) -> bool:
	var building: BuildingInstance = player_control.get_building(id)
	if building == null or building.removal_started or _direction_commands.has(id) or _upgrade_commands.has(id): return false
	if building.is_upgrading():
		if not demolish:return false
		_upgrade_demolish_after[id]=true
		return cancel_building_upgrade(id) if building.work_direction==BuildingInstance.WorkDirection.BUILD else true
	var direction := BuildingInstance.WorkDirection.DEMOLISH if demolish else BuildingInstance.WorkDirection.BUILD
	if not building.is_built() and building.work_direction == direction: return false
	_direction_commands[id] = true # Covers callbacks from the final accrued work minute too.
	for runtime in resident_runtimes:
		if runtime.builder.site == building: runtime.builder._accrue_work(game_time.total_minutes)
	var was_operational := building.is_built()
	_offline_buildings[id] = building
	if not building.set_work_direction(direction):
		_direction_commands.erase(id)
		return false
	_activated_buildings.erase(id)
	if was_operational:
		# Fence is already visible through is_built() before any owned cleanup emits signals.
		interactions.remove_target(id)
		building.dispose_production()
		logistics.remove_building(id,false)
		for runtime in resident_runtimes:
			var night_use: bool=runtime.schedule.uses_night_building(id)
			var assigned: bool = runtime.data.work_location_id == id
			if assigned: player_control.clear_work_assignment(runtime.data.id)
			if player_control.get_household_home(runtime.data.household_id) == building: player_control.clear_home(runtime.data.id)
			if (assigned or runtime.recipe_work.building == building) and not night_use: runtime.intents.abort_current(runtime.intents.current_intent)
			if runtime.intents.pending_intent.building_id == id: runtime.intents.pending_intent = preload("res://scripts/resident_intent.gd").new()
			# This uses today's immediate portal exit. The removal barrier below also supports a future delayed exit.
			runtime.view.interrupt_building_use(id)
		fallback_housing.validate()
	for runtime in resident_runtimes:
		if runtime.builder.site == building or runtime.builder.source == building: runtime.builder.abort("изменено направление строительства")
	_direction_commands.erase(id)
	_poll_building_work()
	return true
func _building_work_changed(building: BuildingInstance) -> void:
	if _offline_buildings.has(building.id): call_deferred("_poll_building_work")
func _building_cleanup_pending(building: BuildingInstance) -> bool:
	if building_uses.inside_count(building.id) > 0: return true
	if building.animal_housing!=null and (building.animal_housing.count()>0 or building.animal_housing.reserved_count()>0): return true
	for runtime in resident_runtimes:
		if runtime.view.is_inside_building(building.id): return true
		if runtime.shepherd._mutating or runtime.clothing._mutating or runtime.farmer._mutating: return true
		if runtime.builder._mutating or runtime.recipe_work._mutating or runtime.data.inventory._transferring: return true
	for resource in ResourceType.Type.values():
		if building.resources.get_reserved_in(resource)>0 or building.resources.get_reserved_out(resource)>0 or building.get_construction_reserved_in(resource)>0: return true
	return false
func _poll_building_work() -> void:
	for id in _offline_buildings.keys():
		var building: BuildingInstance = _offline_buildings.get(id)
		if building == null or _direction_commands.has(id) or _upgrade_commands.has(id): continue
		if building.is_upgrading():
			if _upgrade_cleanup_pending(building):continue
			if building.work_paused:building.work_paused=false;building._notify_construction_changed()
			if building.work_direction==BuildingInstance.WorkDirection.DEMOLISH and preload("res://scripts/work_progress.gd").reached(0.0,building.construction_progress):_finish_upgrade_refund(building)
			continue
		if building.is_built():
			_offline_buildings.erase(id)
			continue
		if _building_cleanup_pending(building): continue
		if building.work_paused:
			building.work_paused = false
			building._notify_construction_changed()
		if building.can_complete_construction(): building.complete_construction(game_time.total_minutes)
		elif building.ready_for_removal(): _finish_building_removal(building)
func _demolition_cells(footprint: Array, seed_value: int) -> Array:
	var inside := footprint.duplicate()
	var outside: Array = []
	var seen: Dictionary = {}
	for cell in inside: seen[cell] = true
	for cell in footprint:
		for offset in ground_resources._ordered_offsets(2):
			var candidate: Vector2i = cell+offset
			if seen.has(candidate): continue
			seen[candidate] = true
			outside.append(candidate)
	# Local generator never consumes resident/global RNG; Fisher-Yates per region.
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	for region in [inside,outside]:
		for index in range(region.size()-1,0,-1):
			var other := rng.randi_range(0,index)
			var saved: Variant = region[index]
			region[index] = region[other]
			region[other] = saved
	inside.append_array(outside)
	return inside
func _demolition_cell_allowed(cell: Vector2i, anchors: Array) -> bool:
	if roads.contains(cell) or not _ground_cell_allowed(cell): return false
	var target := Coordinates.to_world(ground_resources.position_from_cell(cell))
	for anchor in anchors:
		if navigation.can_reach_point(anchor,target): return true
	return false
func _finish_building_removal(building: BuildingInstance) -> void:
	var id: StringName = building.id
	if not ready_for_play or not is_instance_valid(ground_resources._clock) or _building_cleanup_pending(building): return
	if building.removal_started or not building.ready_for_removal(): return
	building.removal_started = true # Idempotency before resource/registration callbacks.
	var groups: Array = [{},{}] # Contents first, structural refund second.
	var planned_loss: Dictionary = {}
	for resource in ResourceType.Type.values():
		var amount: int = building.resources.get_amount(resource)
		if amount>0: groups[0][resource] = amount
		var required: int = building.structural_material_amount(resource)
		var refund: int = floori(required*Balance.DEMOLITION_MATERIAL_RETURN_RATIO) if building.previously_built else building.get_delivered_amount(resource)
		if refund>0: groups[1][resource] = refund
		if building.previously_built and required-refund>0: planned_loss[resource] = required-refund
	# Own the operation before draining. Synchronous callbacks cannot issue a second command.
	var operation := {"building":building,"groups":groups,"cells":_demolition_cells(build_grid.occupied_cells(id),String(id).hash()),"planned_loss":planned_loss,"placed":{},"discarded":{},"anchors":[]}
	_removal_operations[id] = operation
	var drained: Dictionary = building.resources.drain_for_removal()
	if not drained.ok:
		building.removal_started = false
		_removal_operations.erase(id)
		return
	groups[0] = drained.contents
	for callback in [_activate_completed_building.bind(building),_building_work_changed.bind(building)]:
		if building.construction_changed.is_connected(callback): building.construction_changed.disconnect(callback)
	player_control.unregister_building(id)
	for runtime in resident_runtimes:
		runtime.builder.unregister_building(building)
		runtime.recipe_work.unregister_building(building)
		runtime.needs.unregister_food_building(building)
	if resident_selection.selected_building == building: resident_selection.clear()
	var presentation: Node = world_locations.get_view(id)
	building_uses.unregister(id)
	entrance_zones.release(id)
	world_locations.unregister(id)
	interactions.remove_target(id)
	if is_instance_valid(presentation):
		presentation.hide()
		presentation.collision_layer = 0
		presentation.queue_free()
	build_grid.release(id)
	navigation.remove_blocker(id)
	building._state = BuildingInstance.State.REMOVED
	production.additional_buildings.erase(building)
	if production.building == building: production.building = null
	if gatherer_hut_data == building: gatherer_hut_data = null
	if kitchen_data == building: kitchen_data = null
	# At least one exterior resident component admits accessible rubble without per-cell A*.
	for runtime in resident_runtimes:
		var point := Coordinates.to_world(runtime.view.get_drop_sim_position())
		if navigation.is_world_walkable(point): operation.anchors.append(point)
	_offline_buildings.erase(id)
	_continue_building_refund(id)
func _continue_building_refund(id: StringName) -> void:
	if not ready_for_play or not is_instance_valid(ground_resources._clock): return
	var operation: Dictionary = _removal_operations[id]
	if operation.get("placing",false): return
	operation.placing = true
	for group in operation.groups:
		for resource in ResourceType.Type.values():
			var quantity: int = group.get(resource,0)
			if quantity<=0: continue
			var result: Dictionary = ground_resources.place_in_cells(resource,quantity,operation.cells,_demolition_cell_allowed.bind(operation.anchors))
			operation.placed[resource] = int(operation.placed.get(resource,0))+result.placed
			operation.discarded[resource] = int(operation.discarded.get(resource,0))+result.discarded
			group[resource] = result.remaining
			if result.remaining>0:
				operation.placing = false
				return # Technical failure retains only the uncommitted remainder.
	demolition_results[id] = {"placed":operation.placed,"discarded":operation.discarded,"planned_loss":operation.planned_loss}
	_removal_operations.erase(id)
func _drop_cargo(resource: ResourceType.Type, amount: int, runtime: ResidentRuntime) -> int:
	if amount!=1 or resource not in ResourceType.Type.values() or not is_instance_valid(runtime) or not is_instance_valid(runtime.view): return DropResult.Status.FAILED
	var point: Vector2=runtime.view.get_drop_sim_position()
	if not point.is_finite(): return DropResult.Status.FAILED
	return _place_worker_cargo(resource,amount,point)

func _place_worker_cargo(resource: ResourceType.Type, amount: int, point: Vector2) -> int:
	var result:=place_ground_resources(resource,amount,point,GroundResources.PlacementMode.WORKER)
	if result.remaining!=0: return DropResult.Status.FAILED
	if result.placed==1 and result.discarded==0: return DropResult.Status.PLACED
	if result.placed==0 and result.discarded==1: return DropResult.Status.DISCARDED
	return DropResult.Status.FAILED

# Creation is separate from views, reservations and worker inventory commits.
func place_ground_resources(resource: int, quantity: int, point: Vector2, mode: int = GroundResources.PlacementMode.NATURAL) -> Dictionary:
	var failed:={"placed":0,"discarded":0,"remaining":quantity,"stack_ids":[]}
	if not ready_for_play or not ground_resources.is_stack_mode() or not point.is_finite() or not build_grid.bounds.has_point(Coordinates.world_plane(Coordinates.to_world(point))) or quantity<=0 or resource not in ResourceType.Type.values() or mode not in GroundResources.PlacementMode.values(): return failed
	if mode==GroundResources.PlacementMode.WORKER and (quantity!=1 or not navigation.is_world_walkable(Coordinates.to_world(point))): return failed
	var reachable: Callable
	if mode==GroundResources.PlacementMode.WORKER: reachable=_ground_cell_reachable.bind(point)
	return ground_resources.place_near(resource,quantity,ground_resources.cell_from_position(point),mode,_ground_cell_allowed,reachable)
func _ground_cell_allowed(cell: Vector2i) -> bool:
	var point:=Coordinates.to_world(ground_resources.position_from_cell(cell))
	if mycelium.amount(cell)>0 or not build_grid.validation_reason([cell]).is_empty() or not navigation.is_world_walkable(point): return false
	# Stacks may share ground with residents; exclude buildings, trees and rocks.
	var plane:=Coordinates.world_plane(point)
	return runtime_placement_blockers.first_overlap(Rect2(plane-Vector2.ONE*0.05,Vector2.ONE*0.1),true).is_empty()
func _ground_cell_reachable(cell: Vector2i, origin: Vector2) -> bool:
	# Drops are placed immediately; no movement leg or route preparation is added.
	return navigation.can_reach_point(Coordinates.to_world(origin),Coordinates.to_world(ground_resources.position_from_cell(cell)))
func _on_movement_failed(intent: RefCounted, data: ResidentData) -> void:
	var runtime = get_resident_runtime(data)
	if runtime == null or runtime.intents.current_intent != intent: return
	game_logger.info(GameLogger.AI, "%s: маршрут недоступен — %s" % [data.resident_name, intent.reason_id])
	if runtime.needs.on_eat_unavailable(intent): return
	if runtime.social.on_leisure_unavailable(intent): return
	if runtime.schedule.on_sleep_slot_unavailable(intent): return
	if runtime.commands.active_command != null: runtime.commands.cancel_current()
	else: runtime.intents.abort_current(intent)
func _input(event: InputEvent) -> void:
	# Observe pointer motion without consuming UI clicks; placement ray follows this viewport position.
	if event is InputEventMouse: _pointer_position = event.position
	if event is InputEventKey and map_labels != null: map_labels.observe_key(event)
	if _selection_press != null and _advance_selection_gesture(event):
		get_viewport().set_input_as_handled()
		return
	if work_area_tool.active() and event is InputEventKey and event.pressed and not event.echo and event.ctrl_pressed and (event.keycode == KEY_Z or event.physical_keycode == KEY_Z):
		if game_ui.info_panel.expanded and game_ui.info_panel.active_tab == &"edit" and not game_ui.input_context.text_editing() and not game_ui.info_panel.area_details.confirming_discard():
			work_area_tool.undo_geometry()
			get_viewport().set_input_as_handled()
			return
	if work_area_tool.active():
		var released: bool = event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed
		if (event is InputEventMouseMotion or released) and not game_ui.info_panel.area_details.confirming_discard():
			var over_ui: bool = game_ui.input_context.pointer_blocked(event.position)
			work_area_tool.pointer(null if over_ui else _area_ground_point(event.position))
		if released: work_area_tool.end_drag()
	if work_area_tool.active() and event is InputEventMouseButton:
		if event.pressed and event.ctrl_pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN] and work_area_tool.tool != work_area_tool.Tool.TRANSFORM and game_ui.info_panel.active_tab == &"edit":
			if not game_ui.info_panel.area_details.confirming_discard():
				work_area_tool.adjust_brush(1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1)
			get_viewport().set_input_as_handled()
			return
	if not road_tool.active: return
	# Release always ends a stroke, including releases consumed by a UI control.
	if event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT and not event.pressed:
		_road_dragging=false
		_road_events.append({"end":true})
	if event is InputEventMouseMotion and _road_dragging and game_ui.input_context.pointer_blocked(event.position):
		_road_events.append({"end":true}) # Never interpolate across a UI-covered gap.
func _unhandled_input(event: InputEvent) -> void:
	if foundation != null and foundation.pending():
		if event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT and event.pressed:
			_queue_world_click(event)
			get_viewport().set_input_as_handled()
		return
	if not ready_for_play: return
	if event is InputEventKey and game_ui.input_context.text_editing(): return
	if event is InputEventMouse and game_ui.input_context.pointer_blocked(event.position):
		get_viewport().set_input_as_handled()
		return
	if developer_panel!=null and developer_panel.active():
		if event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_LEFT,MOUSE_BUTTON_RIGHT]:
			_queue_world_click(event)
			get_viewport().set_input_as_handled()
		return
	if work_area_tool.active():
		if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE: _request_close_work_area()
		elif event is InputEventKey and event.pressed and event.keycode == KEY_ENTER: _confirm_work_area()
		elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT: _request_close_work_area()
		elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			var point: Variant = _area_ground_point(event.position)
			if point != null and not game_ui.info_panel.area_details.confirming_discard():
				work_area_tool.press(point, event.position, $World/Camera3D)
		else: return
		get_viewport().set_input_as_handled()
		return
	if road_tool.active:
		if event is InputEventKey and event.pressed and event.keycode==KEY_ESCAPE:
			_cancel_road_tool()
			get_viewport().set_input_as_handled()
		elif event is InputEventMouseButton and event.pressed and event.button_index==MOUSE_BUTTON_RIGHT:
			_cancel_road_tool()
			get_viewport().set_input_as_handled()
		elif event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT:
			if event.pressed:
				_road_dragging=true
				_road_events.append({"screen":event.position,"erase":event.shift_pressed})
			get_viewport().set_input_as_handled()
		elif event is InputEventMouseMotion and _road_dragging:
			_road_events.append({"screen":event.position,"erase":event.shift_pressed})
			get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and not event.echo and placement.is_active() and event.keycode == KEY_R:
		placement.rotate()
		get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		if placement.is_active(): _cancel_building_placement()
		elif _selection_press != null: _cancel_selection_gesture()
		else: resident_selection.clear()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		if event.button_index == MOUSE_BUTTON_LEFT and not placement.is_active():
			_selection_press = event.duplicate()
		else:
			_cancel_selection_gesture()
			_queue_world_click(event)
		get_viewport().set_input_as_handled()

func _advance_selection_gesture(event: InputEvent) -> bool:
	if event is InputEventMouseMotion:
		var box := Rect2(_selection_press.position,event.position - _selection_press.position).abs()
		if _selection_box.visible or box.size.length() >= SELECTION_DRAG_THRESHOLD:
			_selection_box.position = box.position
			_selection_box.size = box.size
			_selection_box.show()
			return true
		return false
	if not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT or event.pressed: return false
	var press := _selection_press
	var box := Rect2(press.position,event.position - press.position).abs()
	var dragged := _selection_box.visible or box.size.length() >= SELECTION_DRAG_THRESHOLD
	_cancel_selection_gesture()
	if dragged: resident_selection.set_residents(_residents_in_selection_box(box),press.shift_pressed)
	elif not game_ui.input_context.pointer_blocked(event.position): _queue_world_click(press)
	return true

func _residents_in_selection_box(box: Rect2) -> Array[String]:
	var ids: Array[String] = []
	var camera: Camera3D = $World/Camera3D
	for runtime in resident_runtimes:
		if not is_instance_valid(runtime) or not is_instance_valid(runtime.view) or runtime.data.is_visitor: continue
		if not runtime.view.physical_building_id().is_empty(): continue
		var point: Vector3 = runtime.view.get_world_position() + Vector3.UP * 0.55
		if camera.is_position_behind(point): continue
		var screen := camera.unproject_position(point)
		if box.has_point(screen) and not game_ui.input_context.pointer_blocked(screen): ids.append(runtime.data.id)
	return ids

func _cancel_selection_gesture() -> void:
	_selection_press = null
	_selection_box.hide()

func _physics_process(_delta: float) -> void:
	if foundation != null and foundation.pending():
		var clicks := _clicks.duplicate()
		_clicks.clear()
		for event in clicks:
			var hit := ground_pick(event.position)
			if hit.has("position") and foundation.confirm(hit.position): break
		return
	if road_tool.active:
		for event in _road_events:
			if event.has("end"):
				road_tool.end_stroke()
				continue
			if game_ui.input_context.pointer_blocked(event.screen):
				road_tool.end_stroke()
				continue
			var hit := ground_pick(event.screen)
			if hit.has("position"): road_tool.paint(hit.position,event.erase)
			else: road_tool.end_stroke()
	_road_events.clear()
	_update_label_hover()
	var pending := _clicks.duplicate()
	_clicks.clear()
	for event in pending:
		if event.get_meta("tool_generation",-1)!=_tool_generation: continue
		if not game_ui.input_context.pointer_blocked(event.position):
			handle_world_click(event.button_index, ground_pick(event.position) if placement.is_active() or (developer_panel!=null and developer_panel.active()) else pick(event.position), event.position, event.shift_pressed)
func _update_label_hover() -> void:
	if not ready_for_play: return
	if placement.is_active() or work_area_tool.active() or road_tool.active or _selection_press != null or (developer_panel != null and developer_panel.active()) or not get_viewport().get_visible_rect().has_point(_pointer_position) or game_ui.input_context.pointer_blocked(_pointer_position):
		map_labels.set_hover(null)
		return
	if Engine.get_physics_frames() % 3 == 0:
		map_labels.set_hover(pick(_pointer_position).get("collider"))
func _queue_world_click(event: InputEventMouseButton) -> void:
	var queued: InputEventMouseButton=event.duplicate()
	queued.set_meta("tool_generation",_tool_generation)
	_clicks.append(queued)
func pick(screen_position: Vector2) -> Dictionary:
	var camera: Camera3D = $World/Camera3D
	var origin := camera.project_ray_origin(screen_position)
	var end := origin + camera.project_ray_normal(screen_position) * 10000.0
	# Exact resident hits have stable priority over building/ground.
	for mask in [2, 8, 5]:
		var query := PhysicsRayQueryParameters3D.create(origin, end, mask)
		var hit: Dictionary = $World.get_world_3d().direct_space_state.intersect_ray(query)
		if not hit.is_empty(): return hit
	return {}
func handle_world_click(button: int, hit: Dictionary, screen: Vector2 = Vector2.ZERO, serial := false) -> void:
	if developer_panel!=null and developer_panel.active():
		if button==MOUSE_BUTTON_RIGHT: developer_panel.cancel_placement()
		elif button==MOUSE_BUTTON_LEFT:
			if hit.has("position"): developer_panel.confirm_world(hit.position)
			else: developer_panel._show_result(debug_spawn.rejected("Нет попадания по земле внутри карты"))
		if not developer_panel.active(): debug_spawn_marker.hide()
		return
	if work_area_tool.active(): return
	if road_tool.active: return
	if placement.is_active():
		if button == MOUSE_BUTTON_RIGHT: _cancel_building_placement()
		elif button == MOUSE_BUTTON_LEFT:
			placement.has_ground_position = hit.has("position")
			if hit.has("position"): placement.update_world_position(hit.position)
			_confirm_building_placement(serial)
		_refresh_building_placement()
		return
	var collider: Object = hit.get("collider")
	if button == MOUSE_BUTTON_LEFT:
		if collider is ResidentView:
			if serial: resident_selection.toggle_resident(collider.resident_data)
			else: resident_selection.select(collider.resident_data)
		elif collider is BuildingView: resident_selection.select_building(collider.building_data)
		else: resident_selection.clear()
	elif button == MOUSE_BUTTON_RIGHT:
		var ids: Array = resident_selection.resident_ids
		if ids.is_empty() or (resident_selection.selected_resident != null and resident_selection.selected_resident.is_visitor): return
		if collider is ResidentView: interaction_menu.open_for(ids,StringName(collider.resident_data.id),screen)
		elif collider is BuildingView: interaction_menu.open_for(ids,collider.building_data.id,screen)
		elif collider != null and collider.has_meta("animal_id"): interaction_menu.open_for(ids,collider.get_meta("animal_id"),screen)
		elif collider == $World/Ground and hit.has("position"):
			interaction_menu.hide()
			var destination := Coordinates.to_sim(hit.position)
			if ids.size() == 1: player_control.move_to(ids[0],destination)
			else: player_control.move_group(_plan_group_move(ids,destination))

func _plan_group_move(ids: Array, destination: Vector2) -> Dictionary:
	var required := {}
	for id: String in ids:
		if not player_control.can_stage_move(id): return {}
		required[id] = true
	var origins := {}
	for runtime in resident_runtimes:
		if is_instance_valid(runtime) and is_instance_valid(runtime.view) and required.has(runtime.data.id):
			origins[runtime.data.id] = runtime.view.get_exit_world_position()
	if origins.size() != ids.size(): return {}
	return GroupMovePositions.plan(navigation,origins,Coordinates.to_world(destination))

func _set_navigation_debug(enabled: bool) -> void:
	navigation_debug.set_enabled(enabled)
	_set_work_area_debug(enabled)
func _update_navigation_debug() -> void:
	var data = resident_selection.selected_resident
	var runtime = get_resident_runtime(data) if data != null else null
	navigation_debug.bind_movement(runtime.view.movement if runtime != null else null)

func _bind_resident_control(runtime: ResidentRuntime) -> void:
	super._bind_resident_control(runtime)
	runtime.builder.material_planner = _plan_construction_material
	runtime.builder.material_lower_bound = _construction_material_lower_bound
	runtime.builder.material_path_current = _construction_path_current
	if not navigation.changed.is_connected(runtime.builder.on_navigation_changed): navigation.changed.connect(runtime.builder.on_navigation_changed)

func _construction_material_lower_bound(origin: Vector2, access: Vector2, destination: Vector2) -> float:
	return navigation.minimum_path_cost(Coordinates.to_world(origin),Coordinates.to_world(access)) + navigation.minimum_path_cost(Coordinates.to_world(access),Coordinates.to_world(destination))
func _construction_path_current(path: Dictionary) -> bool:
	return path.get("navigation_id",-1) == navigation.get_instance_id() and path.get("revision",-1) == navigation.revision
func _construction_material_path(start: Vector2, target: Vector2) -> Dictionary:
	var from_world := Coordinates.to_world(start)
	var to_world := Coordinates.to_world(target)
	if not navigation.can_reach_point(from_world,to_world): return {}
	var raw := navigation.find_raw_path(from_world,to_world)
	if not navigation.is_raw_path_walkable(raw): return {}
	return {"raw":raw,"navigation_id":navigation.get_instance_id(),"revision":navigation.revision,"start":from_world,"target":to_world}
func _plan_construction_material(origin: Vector2, access: Vector2, destination: Vector2) -> Dictionary:
	var pickup := _construction_material_path(origin,access)
	if pickup.is_empty(): return {}
	var delivery := _construction_material_path(access,destination)
	if delivery.is_empty(): return {}
	# Actual distance/speed integration on raw polylines, same units as movement.
	var cost: float = navigation.raw_path_travel_cost(pickup.raw) + navigation.raw_path_travel_cost(delivery.raw)
	return {"source_path":pickup,"delivery_path":delivery,"origin":origin,"access":access,"destination":destination,"cost":cost}

func _on_navigation_changed(_revision: int) -> void:
	# Reuse local availability events; cached logistics offers must see new locations.
	logistics.recalculate()

func _wander_available_2d(resident_id: String) -> bool:
	var origin: Variant = _production_position_2d(resident_id)
	return origin is Vector2 and navigation.is_world_walkable(Coordinates.to_world(origin))
func _bind_resident_social(runtime: ResidentRuntime) -> void:
	super._bind_resident_social(runtime)
	runtime.needs.standing_target_provider = _wander_target_2d.bind(runtime.data.id)
	runtime.social.leisure_options_provider = _leisure_options.bind(runtime.data.id)
	social_contacts.presence_provider=_operation_presence
func _operation_presence(runtime: Node) -> Dictionary:
	var id: StringName=_physical_operation_location(runtime)
	var people: Array=[]
	var place: Dictionary={}
	if not id.is_empty():
		var view: Node=building_uses.view(id)
		if view!=null:
			place={"id":String(id),"type":BuildingType.Type.keys()[view.building_data.type],"instance":view.building_data.get_instance_id(),"built":view.building_data.is_built(),"state":preload("res://scripts/building_instance.gd").State.keys()[view.building_data.state]}
			for marker in view.get_markers(preload("res://scripts/world_3d/building_slot_3d.gd")):
				if marker.occupant.is_empty():continue
				var other: Node=social_world.get_runtime(marker.occupant)
				if other!=null and _physical_operation_location(other)==id and other.data.activity!=preload("res://scripts/resident_activity.gd").Type.SLEEPING and other.data not in people:people.append(other.data)
	return {"place":place,"people":people}

func _physical_operation_location(runtime: Node) -> StringName:
	var id: StringName=runtime.view.physical_building_id()
	return id if not id.is_empty() else social_venues.physical_location_id(runtime.data.id)

func _leisure_options(resident_id: String) -> Array:
	var person: RefCounted = player_control.get_resident(resident_id)
	var origin: Variant = _production_position_2d(resident_id) if person != null and person.is_visitor else _food_position_2d(resident_id)
	return preload("res://scripts/world_3d/leisure_places_3d.gd").collect(buildings,world_locations,building_uses,navigation,Coordinates.to_world(origin)) if origin is Vector2 else []
func _wander_target_2d(rng: RandomNumberGenerator, resident_id: String):
	var origin: Variant = _production_position_2d(resident_id)
	if not origin is Vector2: return null
	return WanderTarget.nearby(origin, rng, field.playable_bounds, _reachable_wander_target)
func _reachable_wander_target(origin: Vector2, target: Vector2) -> bool:
	return navigation.has_walkable_path(Coordinates.to_world(origin), Coordinates.to_world(target))

func _setup_forest() -> void:
	tree_locations.navigation = navigation
	forestry_area.setup(self)
	_last_growth_minute = game_time.total_minutes
	game_time.minute_changed.connect(_grow_trees)
	if generated_map != null:
		for cell in generated_map.tree_cells():
			var point: Vector3 = build_grid.cell_to_world(cell)
			_register_tree(preload("res://scripts/tree_data.gd").new(StringName("tree_%04d" % (trees.size()+1)),Coordinates.to_sim(point)))
		_next_tree_id = trees.size()+1
		return
	# Explicit natural world positions, away from starter residents/building access points.
	for row in range(4):
		for column in range(4):
			var point := Vector3(-25.25-column*3.0,0,-13.25+row*3.0)
			var tree = preload("res://scripts/tree_data.gd").new(StringName("tree_%02d" % (row*4+column+1)),Coordinates.to_sim(point))
			_register_tree(tree)
	for runtime in resident_runtimes: _bind_lumberjack(runtime)
func _refresh_building_placement() -> void:
	building_ghost.refresh()
	placement_work_area.refresh(placement)

func _tree_world_position(tree: RefCounted) -> Vector3: return Coordinates.to_world(tree.position)
func tree_footprint(tree: RefCounted) -> Rect2:
	var point := Coordinates.world_plane(_tree_world_position(tree))
	return Rect2(point-Vector2.ONE*tree.physical_radius,Vector2.ONE*tree.physical_radius*2.0)
func _deplete_tree(tree: RefCounted) -> Dictionary:
	if not tree_views.has(tree.id): return {} # Exactly-once world removal/yield.
	navigation.remove_traversal_modifier(tree.id)
	runtime_placement_blockers.unregister(tree.id)
	var view: Node = tree_views[tree.id]
	view.queue_free()
	tree_views.erase(tree.id)
	placement_work_area.trees_changed()
	return place_ground_resources(tree.yield_resource_type,tree.yield_amount,tree.position)
func _work_available(runtime: ResidentRuntime) -> bool:
	if runtime.data.profession in [Profession.Type.LUMBERJACK,Profession.Type.MINER,Profession.Type.CLAY_DIGGER]:
		var controller = runtime.get_node_or_null("Miner" if runtime.data.profession in [Profession.Type.MINER,Profession.Type.CLAY_DIGGER] else "Lumberjack")
		return controller != null and controller.has_work()
	return super._work_available(runtime)
func _request_work(runtime: ResidentRuntime) -> bool:
	if runtime.data.profession in [Profession.Type.LUMBERJACK,Profession.Type.MINER,Profession.Type.CLAY_DIGGER]:
		var controller = runtime.get_node_or_null("Miner" if runtime.data.profession in [Profession.Type.MINER,Profession.Type.CLAY_DIGGER] else "Lumberjack")
		return controller != null and controller.request_work()
	return super._request_work(runtime)
func _show_ground_resource(drop) -> void:
	var view = preload("res://scripts/world_3d/ground_resource_view_3d.gd").new()
	$World.add_child(view)
	view.setup(drop)
	_ground_views[drop] = view
	var id: StringName = drop.id
	_ground_ids[drop] = id
	interactions.register_target(id,ResourceType.display_name(drop.resource_type)+" на земле",drop,_ground_position.bind(drop),[&"ground_resource"])

func _register_tree(tree: RefCounted) -> void:
	trees.append(tree)
	if placement_work_area != null: placement_work_area.trees_changed()
	var view = preload("res://scripts/world_3d/tree_view_3d.gd").new()
	$World.add_child(view)
	view.setup(tree)
	tree_views[tree.id] = view
	_refresh_tree_blocker(tree)
func _refresh_tree_blocker(tree: RefCounted) -> void:
	navigation.set_traversal_modifier(tree.id,tree_footprint(tree),preload("res://scripts/balance_config.gd").TREE_TRAVERSAL_SPEED_MULTIPLIER)
	runtime_placement_blockers.unregister(tree.id)
	runtime_placement_blockers.register_circle(tree.id,_tree_world_position.bind(tree),tree.physical_radius,true,true)
	_clear_grass_around(_tree_world_position(tree),tree.physical_radius)
func spawn_sapling(position: Vector2) -> RefCounted:
	var tree = preload("res://scripts/tree_data.gd").new(StringName("tree_%02d" % _next_tree_id),position)
	_next_tree_id += 1
	tree.make_sapling()
	_register_tree(tree)
	game_logger.info(GameLogger.PRODUCTION,"Посажен саженец — %s" % tree.id)
	return tree
func _grow_trees(now: int) -> void:
	var minutes := maxi(now-_last_growth_minute,0)
	_last_growth_minute = now
	for tree in trees:
		if tree.grow(minutes):
			placement_work_area.trees_changed()
			_refresh_tree_blocker(tree)
			game_logger.info(GameLogger.PRODUCTION,"Саженец вырос — %s" % tree.id)

func _set_work_area_debug(enabled: bool) -> void:
	for view in $World/BuildingViews.get_children():
		var building = player_control.get_building(StringName(view.name))
		if building != null: _set_building_area_debug(view,enabled,building)

func _set_building_area_debug(view: Node3D, enabled: bool, building: BuildingInstance) -> void:
	var region: RefCounted
	if enabled:
		var area_size := BuildingArea.square_size(building.type)
		if area_size != Vector2i.ZERO:
			region = BuildingArea.square_region(build_grid,view.position,area_size)
	view.set_work_area_debug(enabled,region)

func _resource_route_available(start: Vector2, target: Vector2) -> bool:
	var from_world := Coordinates.to_world(start)
	var to_world := Coordinates.to_world(target)
	return navigation.can_reach_point(from_world,to_world) and navigation.has_walkable_path(from_world,to_world)

func _create_starting_buildings() -> void:
	if procedural_map: return
	warehouse_data = BuildingData.new(&"town_center", "Городской центр", BuildingType.Type.TOWN_CENTER)
	warehouse_data.position = Vector2(300,237.5)
	warehouse_data.resources.configure_warehouse(Balance.WAREHOUSE_SHARED_CAPACITY, Balance.TOWN_CENTER_CATEGORY_QUOTAS)
	warehouse_data.resources.add(ResourceType.Type.FOOD,Balance.TOWN_CENTER_STARTING_FOOD)
	buildings.append(warehouse_data)
	_assign_building_name(warehouse_data)
	var view = _create_building_presentation(warehouse_data)
	_register_building_location(warehouse_data,view)
	warehouse_data.construction_changed.connect(_activate_completed_building.bind(warehouse_data))
func _view_work_area(area_id: StringName) -> void:
	var area = work_areas.get_area(area_id)
	if area == null: return
	resident_selection.select_work_area(area)
	game_ui.info_panel.set_expanded(true)

# Short-lived UI source identity only; domain links still belong to PlayerControl.
var _area_assignment_source: RefCounted
enum AreaAssignment { BUILDING, AREA_BUILDING, RESIDENT, AREA_RESIDENT }
var _area_assignment_kind := AreaAssignment.BUILDING
var area_departure_dialog: PanelContainer
var _resident_area_offer: Dictionary = {}
var _group_area_offer: Dictionary = {}
var _building_area_offer: Dictionary = {}
func _area_assignment_window(kind: int) -> Control:
	if kind==AreaAssignment.AREA_BUILDING: return buildings_window
	if kind==AreaAssignment.AREA_RESIDENT: return settlement_panel
	return work_areas_window
func _choose_building_area(id: StringName) -> void:
	var building = player_control.get_building(id)
	if building == null or resident_selection.selected_building != building or player_control.get_building_work_area(id)==null: return
	game_ui.open_window(&"areas")
func _choose_area_building(id: StringName) -> void:
	var area = work_areas.get_area(id)
	if area == null or resident_selection.selected_work_area != area: return
	game_ui.open_window(&"buildings")
func _choose_resident_area(id: String) -> void:
	var resident = player_control.get_resident(id)
	if resident==null or resident_selection.selected_resident!=resident or not player_control.can_assign_work_area(id): return
	game_ui.open_window(&"areas")
func _choose_area_resident(id: StringName) -> void:
	var area = work_areas.get_area(id)
	if area==null or resident_selection.selected_work_area!=area: return
	game_ui.open_window(&"residents")
func _area_resident_changed(_id: String) -> void: _validate_area_assignment()
func _assignment_building_removed(_id: StringName) -> void: _validate_area_assignment()
func _area_context_current(source: RefCounted, kind: int) -> bool:
	if source==null or resident_selection.selected_entity!=source or not _area_assignment_window(kind).visible: return false
	if kind==AreaAssignment.BUILDING: return player_control.get_building(source.id)==source
	if kind==AreaAssignment.RESIDENT: return player_control.get_resident(source.id)==source
	return work_areas.get_area(source.id)==source
func _validate_area_assignment() -> bool:
	if not _group_area_offer.is_empty():
		if _group_area_current(_group_area_offer): return true
		area_departure_dialog.close()
		return false
	if _area_assignment_source==null: return false
	if not _area_context_current(_area_assignment_source,_area_assignment_kind):
		_end_area_assignment()
		return false
	if (not _building_area_offer.is_empty() and not _building_offer_current(_building_area_offer)) or (not _resident_area_offer.is_empty() and not _resident_offer_current(_resident_area_offer)):
		area_departure_dialog.close()
		return false
	return true
func _clear_area_offer() -> void:
	_area_assignment_source=null
	_resident_area_offer.clear();_building_area_offer.clear()
	_group_area_offer.clear()
func _end_area_assignment() -> void:
	var window: Control = _area_assignment_window(_area_assignment_kind)
	_clear_area_offer()
	if is_instance_valid(area_departure_dialog): area_departure_dialog.close()
	if window.visible: game_ui.close_window()
func _offer_resident_area(resident: RefCounted, area: RefCounted) -> void:
	if area_departure_dialog.visible or resident==null or area==null or player_control.get_resident(resident.id)!=resident or not player_control.can_assign_work_area(resident.id): return
	var building = player_control.get_building(resident.work_location_id)
	if not resident.work_location_id.is_empty() and building==null: return
	_resident_area_offer={"resident":resident,"area":area,"area_revision":area.revision,"revision":resident.work_assignment_revision,"building":building}
	var target: RefCounted = resident if _area_assignment_kind==AreaAssignment.AREA_RESIDENT else area
	var caution := ""
	if building != null:
		caution = "Рабочее место %s будет снято." % building.display_name
		if resident.profession == Profession.Type.CLAY_DIGGER: caution += " Несовместимая добыча глины будет отменена."
	var label := "Назначить жителю «%s»" % resident.resident_name if target == area else "Назначить область «%s»" % area.display_name
	area_departure_dialog.open(area.display_name if target == area else resident.resident_name,label,caution)
	var caption := "Открыть карточку жителя" if target==resident else "Открыть карточку области"
	area_departure_dialog.inspect_with(_inspect_area_target.bind(target),_inspect_area_target.bind(target,true),caption)
func _resident_offer_current(offer: Dictionary) -> bool:
	var resident = offer.resident
	var area = offer.area
	return player_control.get_resident(resident.id)==resident and player_control.can_assign_work_area(resident.id) and work_areas.get_area(area.id)==area and area.revision==offer.area_revision and resident.work_assignment_revision==offer.revision and player_control.get_building(resident.work_location_id)==offer.building
func _confirm_resident_area() -> void:
	if not area_departure_dialog.visible or area_departure_dialog.confirm_button.disabled or not _validate_area_assignment(): return
	if not _group_area_offer.is_empty():
		var group := _group_area_offer.duplicate()
		area_departure_dialog.close()
		if _group_area_current(group): player_control.assign_group_work_area(group.ids,group.area.id)
		return
	var source := _area_assignment_source
	var kind := _area_assignment_kind
	var building_offer := not _building_area_offer.is_empty()
	# Closing clears the global proposal. Retain only this pair across synchronous callbacks.
	var offer: Dictionary = _building_area_offer.duplicate() if building_offer else _resident_area_offer.duplicate()
	area_departure_dialog.close()
	if offer.is_empty() or not _area_context_current(source,kind): return
	var accepted := false
	if building_offer:
		if not _building_offer_current(offer): return
		accepted=player_control.assign_building_work_area(offer.building.id,offer.area.id)
	else:
		if not _resident_offer_current(offer): return
		var resident = offer.resident
		accepted=(resident.work_location_id.is_empty() and resident.work_area_id==offer.area.id) or player_control.assign_work_area(resident.id,offer.area.id)
	if accepted and _area_assignment_window(kind).visible: game_ui.close_window()
func _choose_resident_workplace(id: String) -> void:
	if resident_selection.selected_resident==player_control.get_resident(id): game_ui.open_window(&"buildings")
func _focus_assignment_target(target: RefCounted) -> void:
	if target is ResidentData:
		var runtime=get_resident_runtime(target)
		if runtime!=null: _focus_work_area(runtime.view.get_sim_position())
	elif player_control.get_building(target.id)==target: _focus_work_area(target.position)
func _context_area_selected(id: StringName) -> void:
	if area_departure_dialog.visible: return
	var area=work_areas.get_area(id)
	if area==null: return
	if resident_selection.has_group:
		_offer_group_area(area)
		return
	var source = resident_selection.selected_entity
	if source is ResidentData:
		_area_assignment_source = source
		_area_assignment_kind = AreaAssignment.RESIDENT
		_offer_resident_area(source,area)
	elif source is BuildingInstance:
		_area_assignment_source = source
		_area_assignment_kind = AreaAssignment.BUILDING
		if player_control.get_building(source.id) == source: _offer_building_area(source,area)
	else:
		work_areas_window.area_selected.emit(id)
		return
	if not area_departure_dialog.visible:
		area_departure_dialog.open(area.display_name)
		area_departure_dialog.inspect_with(_inspect_area_target.bind(area),_inspect_area_target.bind(area,true))
func _offer_group_area(area: RefCounted) -> void:
	var ids: Array = resident_selection.resident_ids
	var members := {}
	var leaves_building := false
	var includes_clay_digger := false
	for id: String in ids:
		var resident: RefCounted = player_control.get_resident(id)
		if resident == null: continue
		members[id] = [resident,resident.work_assignment_revision]
		if not resident.work_location_id.is_empty():
			leaves_building = true
			includes_clay_digger = includes_clay_digger or resident.profession == Profession.Type.CLAY_DIGGER
	_group_area_offer = {"ids":ids,"members":members,"area":area,"revision":area.revision}
	var error: String = player_control.group_work_area_error(ids,area.id)
	var message := error
	if message.is_empty() and leaves_building:
		message = "Рабочие места будут сняты."
		if includes_clay_digger: message += " Несовместимая добыча глины прекратится."
	area_departure_dialog.open(area.display_name,"Назначить область группе",message,error)
	area_departure_dialog.inspect_with(_inspect_group_area.bind(area),_inspect_group_area.bind(area,true))

func _group_area_current(offer: Dictionary) -> bool:
	var area: RefCounted = offer.area
	if not work_areas_window.visible or resident_selection.resident_ids != offer.ids: return false
	if work_areas.get_area(area.id) != area or area.revision != offer.revision: return false
	for id: String in offer.members:
		var resident: RefCounted = player_control.get_resident(id)
		var captured: Array = offer.members[id]
		if resident != captured[0] or resident.work_assignment_revision != captured[1]: return false
	return true

func _inspect_group_area(area: RefCounted, focus := false) -> void:
	if _group_area_offer.is_empty() or not _group_area_current(_group_area_offer): return
	area_departure_dialog.close()
	game_ui.close_window()
	_view_work_area(area.id)
	if focus: _focus_work_area(area.center,false)

func _context_building_selected(id: StringName) -> void:
	if area_departure_dialog.visible: return
	var area=resident_selection.selected_work_area
	var building=player_control.get_building(id)
	if building == null: return
	if area == null or work_areas.get_area(area.id) != area:
		_view_registered_building(id)
		return
	_area_assignment_source = area
	_area_assignment_kind = AreaAssignment.AREA_BUILDING
	if BuildingArea.supports(building):
		_offer_building_area(building,area)
	else:
		var reason := "Здание не использует рабочую область" if building.is_built() else "Здание ещё строится"
		var action := "Назначить область «%s»" % area.display_name
		area_departure_dialog.open(building.display_name, action, "", reason)
		area_departure_dialog.inspect_with(_inspect_area_target.bind(building), _inspect_area_target.bind(building,true), "Открыть карточку здания")
func _context_resident_selected(id: String) -> void:
	if area_departure_dialog.visible: return
	var area=resident_selection.selected_work_area
	var resident=player_control.get_resident(id)
	if resident==null: return
	if area!=null and work_areas.get_area(area.id)==area and player_control.can_assign_work_area(id):
		_area_assignment_source=area;_area_assignment_kind=AreaAssignment.AREA_RESIDENT
		_offer_resident_area(resident,area)
	else: resident_selection.select(resident)
func _offer_building_area(building: RefCounted, area: RefCounted) -> void:
	if area_departure_dialog.visible or area==null or not BuildingArea.supports(building): return
	_building_area_offer={"building":building,"area":area,"area_revision":area.revision,"previous":building.work_area_override_id}
	var target: RefCounted = building if _area_assignment_kind==AreaAssignment.AREA_BUILDING else area
	var label := "Назначить зданию %s" % building.display_name if target == area else "Назначить область «%s»" % area.display_name
	area_departure_dialog.open(target.display_name,label)
	var caption := "Открыть карточку здания" if target==building else "Открыть карточку области"
	area_departure_dialog.inspect_with(_inspect_area_target.bind(target),_inspect_area_target.bind(target,true),caption)
func _building_offer_current(offer: Dictionary) -> bool:
	return player_control.get_building(offer.building.id)==offer.building and BuildingArea.supports(offer.building) and work_areas.get_area(offer.area.id)==offer.area and offer.area.revision==offer.area_revision and offer.building.work_area_override_id==offer.previous
func _inspect_area_target(target: RefCounted, focus: bool = false) -> void:
	if not area_departure_dialog.visible or not _validate_area_assignment(): return
	var source := _area_assignment_source
	var building_offer := not _building_area_offer.is_empty()
	var offer: Dictionary = _building_area_offer.duplicate() if building_offer else _resident_area_offer.duplicate()
	if offer.is_empty():
		area_departure_dialog.close()
		if resident_selection.selected_entity != source: return
		if target is BuildingInstance and player_control.get_building(target.id) == target:
			if focus: _focus_registered_building(target.id)
			else: _view_registered_building(target.id)
		elif work_areas.get_area(target.id) == target:
			_end_area_assignment()
			work_areas_window.area_selected.emit(target.id)
			if focus: _focus_work_area(target.center)
		return
	var expected: RefCounted=offer.area
	if _area_assignment_kind==AreaAssignment.AREA_BUILDING: expected=offer.building
	elif _area_assignment_kind==AreaAssignment.AREA_RESIDENT: expected=offer.resident
	if target!=expected: return
	if focus and target is BuildingInstance:
		area_departure_dialog.close()
		_focus_registered_building(target.id)
		return
	_end_area_assignment()
	if resident_selection.selected_entity!=source: return
	if building_offer:
		if not _building_offer_current(offer): return
	elif not _resident_offer_current(offer): return
	if target is ResidentData: resident_selection.select(target)
	elif target is BuildingInstance: _view_registered_building(target.id)
	else: work_areas_window.area_selected.emit(target.id)
	game_ui.info_panel.set_expanded(true)
	if focus:
		if work_areas.get_area(target.id)==target: _focus_work_area(target.center)
		else: _focus_assignment_target(target)

func _assign_building_name(building: BuildingInstance) -> void:
	if building.proper_name.is_empty():
		building.set_proper_name(building_names.generate(building.type, buildings))

func _show_building(building: BuildingInstance) -> void:
	_assign_building_name(building)
	super._show_building(building)
	# Sites enter the shared registry before workplace activation; expose the same object.
	if is_instance_valid(buildings_window): buildings_window.observe(building)
func _view_registered_building(id: StringName) -> void:
	var building = player_control.get_building(id)
	if building == null: return
	resident_selection.select_building(building)
	game_ui.info_panel.set_expanded(true)
func _focus_registered_building(id: StringName) -> void:
	var building = player_control.get_building(id)
	if building != null: _focus_work_area(building.position, false)

func _focus_registered_area(id: StringName) -> void:
	var area = work_areas.get_area(id)
	if area != null: _focus_work_area(area.center,false)

func _view_area_resident(id: String) -> void:
	var resident = player_control.get_resident(id)
	if resident == null: return
	resident_selection.select(resident)
	game_ui.info_panel.set_expanded(true)

func _focus_work_area(center: Vector2, close_list: bool = true) -> void:
	if close_list: game_ui.close_window()
	var camera = $World/Camera3D
	camera.global_position += Coordinates.to_world(center)-camera.get_focus_position()

func _area_ground_point(screen: Vector2) -> Variant:
	var camera: Camera3D = $World/Camera3D
	return Plane(Vector3.UP, 0.0).intersects_ray(camera.project_ray_origin(screen), camera.project_ray_normal(screen))

func _prepare_area_editor() -> void:
	_cancel_debug_placement()
	_cancel_building_placement()
	_cancel_road_tool()
	game_ui.close_window()
	interaction_menu.hide()
	_clear_world_input()

func _start_work_area(resident_id: String = "") -> void:
	if not resident_id.is_empty() and not player_control.can_assign_work_area(resident_id): return
	if not _leave_work_area_editor(_start_work_area.bind(resident_id)): return
	_prepare_area_editor()
	resident_selection.clear()
	var camera = $World/Camera3D
	var focus: Vector3 = camera.get_focus_position()
	work_area_tool.start(work_areas, focus, resident_id)
	game_ui.info_panel.show_area_editor()

func _edit_building_work_area(id: StringName) -> void:
	var building: BuildingInstance = player_control.get_building(id)
	if building == null or resident_selection.selected_building != building or not BuildingArea.supports(building) or building.removal_started: return
	var assigned = work_areas.get_area(building.work_area_override_id)
	if assigned != null:
		resident_selection.select_work_area(assigned)
		_edit_work_area(assigned.id)
		return
	if not _leave_work_area_editor(_edit_building_work_area.bind(id)): return
	var area = player_control.get_building_work_area(id)
	var region := BuildingArea.editable_region(area,build_grid)
	var name := building.proper_name if not building.proper_name.is_empty() else building.definition.display_name
	_prepare_area_editor()
	resident_selection.clear()
	_area_draft_building = building
	work_area_tool.start(work_areas,Vector3.ZERO,"",null,region,"Область: " + name)
	game_ui.info_panel.show_area_editor()

func _building_area_draft_current(building: BuildingInstance) -> bool:
	return player_control.get_building(building.id) == building and BuildingArea.supports(building) and not building.removal_started and work_areas.get_area(building.work_area_override_id) == null

func _edit_work_area(id: StringName) -> void:
	var area = work_areas.get_area(id)
	if area == null or resident_selection.selected_work_area != area: return
	if work_area_tool.active() and work_area_tool.edited_area == area:
		game_ui.info_panel.show_area_editor()
		return
	if not _leave_work_area_editor(_edit_work_area.bind(id)): return
	_prepare_area_editor()
	work_area_tool.start(work_areas, Vector3.ZERO, "", area)
	game_ui.info_panel.show_area_editor()

func _area_editor_changed() -> void:
	game_ui.info_panel.area_details.update_editor(work_area_tool.preview, work_area_tool.tool, work_area_tool.brush_size, work_area_tool.feedback, work_area_tool.edited_area == null, work_area_tool.draft_name, work_area_tool.draft_color)

func _sync_area_editor() -> void:
	var editing: bool = game_ui.info_panel.expanded and game_ui.info_panel.active_tab == &"edit"
	work_area_tool.set_editable(editing)
	var selected = resident_selection.selected_work_area
	work_area_overview.set_active(selected.id if selected != null else &"")

var _after_area_discard: Callable
func _guard_group_selection(ids: Array) -> bool:
	return _leave_work_area_editor(resident_selection.set_residents.bind(ids))

func _guard_area_selection(target: RefCounted) -> bool:
	if not work_area_tool.active(): return true
	if work_area_tool.edited_area != null and work_areas.get_area(work_area_tool.edited_area.id) != work_area_tool.edited_area:
		_cancel_work_area()
		return true
	return _leave_work_area_editor(_select_after_area_discard.bind(target))

func _select_after_area_discard(target: RefCounted) -> void:
	if target == null:
		resident_selection.clear()
	elif target is ResidentData and player_control.get_resident(target.id) == target:
		_view_area_resident(target.id)
	elif target is BuildingInstance and player_control.get_building(target.id) == target:
		_view_registered_building(target.id)
	elif work_areas.get_area(target.id) == target:
		_view_work_area(target.id)

func _leave_work_area_editor(next: Callable = Callable()) -> bool:
	if not work_area_tool.active(): return true
	game_ui.info_panel.area_details.finish_name_edit(true)
	if work_area_tool.dirty():
		_request_close_work_area(next)
		return false
	_cancel_work_area()
	return true

func _request_close_work_area(next: Callable = Callable()) -> void:
	if not work_area_tool.active(): return
	game_ui.info_panel.area_details.finish_name_edit(true)
	_after_area_discard = next
	if work_area_tool.dirty():
		work_area_tool.end_drag()
		game_ui.info_panel.show_area_editor()
		game_ui.info_panel.area_details.prompt_discard()
	else:
		_discard_work_area()

func _discard_work_area() -> void:
	var closing_existing := work_area_tool.edited_area != null
	var building := _area_draft_building
	var next := _after_area_discard
	_cancel_work_area()
	if next.is_valid(): next.call()
	elif building != null and player_control.get_building(building.id) == building: _view_registered_building(building.id)
	elif closing_existing: resident_selection.clear()

func _cancel_work_area() -> void:
	_after_area_discard = Callable()
	_area_draft_building = null
	if not work_area_tool.active(): return
	_tool_generation += 1
	_clear_world_input()
	work_area_tool.cancel()
	game_ui.info_panel.area_editor_closed()

func _confirm_work_area() -> void:
	if not work_area_tool.active() or game_ui.info_panel.area_details.confirming_discard(): return
	game_ui.info_panel.area_details.finish_name_edit(true)
	if work_area_tool.edited_area != null:
		var current = work_area_tool.edited_area
		if work_areas.get_area(current.id) != current or current.revision != work_area_tool.edited_revision or current.presentation_revision != work_area_tool.edited_presentation:
			work_area_tool._report("Область изменилась. Отмените редактирование и начните заново.")
			return
		if work_areas.commit_edit(current.id, work_area_tool.preview, work_area_tool.draft_name, work_area_tool.draft_color): _cancel_work_area()
		return
	var building := _area_draft_building
	if building != null and not _building_area_draft_current(building):
		work_area_tool._report("Здание или его назначение изменилось. Начните редактирование заново.")
		return
	var id: String = work_area_tool.resident_id
	if not id.is_empty() and not player_control.can_assign_work_area(id):
		work_area_tool._report("Житель больше не может принять назначение.")
		return
	var area = work_areas.create(work_area_tool.preview, work_area_tool.draft_name, work_area_tool.draft_color)
	if area == null: return
	if building != null:
		if not _building_area_draft_current(building) or not player_control.assign_building_work_area(building.id,area.id):
			work_areas.remove(area.id)
			work_area_tool._report("Здание больше не может принять назначение.")
			return
	elif not id.is_empty() and not player_control.assign_work_area(id, area.id):
		work_areas.remove(area.id)
		return
	_cancel_work_area()
	if building != null: _view_registered_building(building.id)
	else: _view_work_area(area.id)
var _work_updates: Dictionary = {}
func _work_assignment_updated(id: String) -> void:
	for runtime in resident_runtimes:
		if is_instance_valid(runtime) and runtime.data.id==id:
			var miner=runtime.get_node_or_null("Miner")
			if miner!=null:miner.assignment_changed()
	decision_dispatcher.cancel(id)
	if _work_updates.has(id): return
	_work_updates[id] = true
	_flush_work_update.call_deferred(id)
func _flush_work_update(id: String) -> void:
	_work_updates.erase(id)
	for runtime in resident_runtimes:
		if is_instance_valid(runtime) and is_instance_valid(runtime.decision) and runtime.data.id == id and not runtime.intents.has_current_action(): runtime.decision.request_decision("work_assignment")
var _work_area_versions: Dictionary = {}
func _building_work_area_updated(building_id: StringName) -> void:
	logistics.recalculate() # Cancel invalid accepted gathering; never wake idle gatherers.
	for runtime in resident_runtimes:
		if runtime.data.profession in [Profession.Type.LUMBERJACK,Profession.Type.MINER,Profession.Type.CLAY_DIGGER] and runtime.data.work_location_id == building_id: _work_assignment_updated(runtime.data.id)
func _work_areas_updated() -> void:
	logistics.recalculate()
	# Creating an unrelated, unassigned area is presentation, not an AI wake-up.
	var versions: Dictionary = {}
	var changed: Dictionary = {}
	for area in work_areas.all():
		var version: Array = [area.get_instance_id(),area.revision]
		versions[area.id] = version
		if _work_area_versions.get(area.id) != version: changed[area.id] = true
	for id in _work_area_versions:
		if not versions.has(id): changed[id] = true
	_work_area_versions = versions
	for runtime in resident_runtimes:
		var building = player_control.get_building(runtime.data.work_location_id) if runtime.data.profession in [Profession.Type.LUMBERJACK,Profession.Type.MINER,Profession.Type.CLAY_DIGGER] else null
		if changed.has(runtime.data.work_area_id) or (building != null and changed.has(building.work_area_override_id)): _work_assignment_updated(runtime.data.id)

func _setup_rocks() -> void:
	rock_locations.navigation = navigation
	if generated_map != null:
		for cell in generated_map.stone_cells():
			var point: Vector3 = build_grid.cell_to_world(cell)
			_register_rock(preload("res://scripts/rock_data.gd").new(StringName("rock_%04d" % (rocks.size()+1)),Coordinates.to_sim(point)))
		for cell in generated_map.clay_cells():
			var point: Vector3 = build_grid.cell_to_world(cell)
			_register_rock(preload("res://scripts/clay_deposit_data.gd").new(StringName("clay_%04d" % (rocks.size()+1)),Coordinates.to_sim(point)))
		return
	# World units; isolated from starter portal and existing forest fixtures.
	var points := [Vector3(22.25,0,-6.25),Vector3(26.25,0,-6.25),Vector3(30.25,0,-6.25),Vector3(34.25,0,-6.25),Vector3(38.25,0,-6.25),Vector3(22.25,0,-11.25),Vector3(26.25,0,-11.25),Vector3(30.25,0,-11.25),Vector3(34.25,0,-11.25),Vector3(38.25,0,-11.25)]
	for index in points.size():
		_register_rock(preload("res://scripts/rock_data.gd").new(StringName("rock_%02d" % (index+1)),Coordinates.to_sim(points[index])))
	# Authored test-map clay patch; ordinary finite deposits, available in release too.
	for index in 3:
		_register_rock(preload("res://scripts/clay_deposit_data.gd").new(StringName("starter_clay_%02d"%(index+1)),Coordinates.to_sim(Vector3(10.25+index*4.0,0,-14.25))))
	for runtime in resident_runtimes: _bind_miner(runtime)
func _rock_world_position(rock: RefCounted) -> Vector3:
	return Coordinates.to_world(rock.position)
func _register_rock(rock: RefCounted) -> void:
	rocks.append(rock)
	if placement_work_area != null: placement_work_area.rocks_changed()
	var view = preload("res://scripts/world_3d/rock_view_3d.gd").new()
	$World.add_child(view)
	view.setup(rock)
	rock_views[rock.id] = view
	var center := Coordinates.world_plane(_rock_world_position(rock))
	navigation.add_blocker(rock.id,Rect2(center-Vector2.ONE*rock.physical_radius,Vector2.ONE*rock.physical_radius*2.0))
	runtime_placement_blockers.register_circle(rock.id,_rock_world_position.bind(rock),rock.physical_radius,true,true)
	_clear_grass_around(_rock_world_position(rock),rock.physical_radius)
func _complete_rock_cycle(rock: RefCounted, receipt: int, worker_position: Vector2) -> Dictionary:
	var key := "%s:%d" % [rock.id,receipt]
	if receipt <= 0 or receipt > rock.completed_cycles or _rock_receipts.has(key): return {}
	# Mark before emitting Ground added/navigation signals (which can reenter).
	_rock_receipts[key] = true
	assert(rock_locations.is_available(worker_position),"Mining yield must be on walkable ground")
	var result:=place_ground_resources(rock.resource_type,1,worker_position)
	if rock.stock > 0: return result
	rocks.erase(rock)
	placement_work_area.rocks_changed()
	var view: Node = rock_views.get(rock.id)
	rock_views.erase(rock.id)
	if is_instance_valid(view):
		view.collision_layer = 0
		view.queue_free()
	runtime_placement_blockers.unregister(rock.id)
	navigation.remove_blocker(rock.id)
	return result

func _bind_lumberjack(runtime: ResidentRuntime) -> void:
	var controller = preload("res://scripts/resident_lumberjack_controller.gd").new()
	controller.name = "Lumberjack"
	runtime.add_child(controller)
	controller.setup(runtime,game_time,trees,tree_locations,_deplete_tree)
	var vent = preload("res://scripts/resident_vent_anger_controller.gd").new()
	vent.name = "VentAnger"
	runtime.add_child(vent)
	vent.setup(runtime,game_time,trees,tree_locations)
	runtime.moodlet_actions.register_action("VENT_ANGER","angry",preload("res://scripts/balance_config.gd").VENT_ANGER_PRIORITY,vent)
	controller.world = self
	runtime.view.tree_exiting.connect(controller.abort.bind(false))

func _bind_miner(runtime: ResidentRuntime) -> void:
	var controller = preload("res://scripts/resident_miner_controller.gd").new()
	controller.name = "Miner"
	runtime.add_child(controller)
	controller.world = self
	controller.setup(runtime,game_time,rocks,rock_locations,_complete_rock_cycle)
	runtime.view.tree_exiting.connect(controller.abort.bind(false))

func register_spawned_resident(data: ResidentData, point: Vector3) -> ResidentRuntime:
	# Same production wiring as starter residents; data owns no duplicated position.
	var existing: RefCounted = player_control.get_resident(data.id)
	if find_resident(data.id)!=null or (existing != null and (existing != data or not data.is_visitor)): return null
	residents.append(data)
	var runtime := _create_resident_runtime(data,Coordinates.to_sim(point))
	_bind_resident_control(runtime)
	_bind_resident_social(runtime)
	_bind_resident_logistics(runtime)
	_bind_lumberjack(runtime)
	_bind_miner(runtime)
	if data.is_visitor:
		var promoted := player_control.promote_visitor(data)
		assert(promoted, "A live visitor must keep their registered identity")
		if resident_selection.selected_resident == data: runtime.view.set_selected(true)
	else:
		player_control.register_resident(data)
	_update_population()
	return runtime

func _start_debug_placement() -> void:
	if not _leave_work_area_editor():
		_cancel_debug_placement()
		return
	_cancel_road_tool()
	_cancel_building_placement()
	_clear_world_input()
	interaction_menu.hide()
func _debug_input_cancelled() -> void:
	_tool_generation+=1
	_clear_world_input()
func _cancel_debug_placement() -> void:
	if developer_panel!=null and developer_panel.active(): developer_panel.cancel_placement()

# Presentation hooks: canonical HUD has real time controls, no hidden telemetry.
func _build_hud() -> void:
	game_ui.time_controls.setup(game_time, _toggle_pause)
	game_ui.mount_messages(social_feed)
	game_ui.info_panel.setup(game_time,resident_selection,player_control,logistics.get_job,_ui_visitors,_ui_natural_progress)
	building_uses.slots_changed.connect(_ui_slots_changed)
func _update_population() -> void: game_ui.update_population(residents.size())
func _clear_world_input() -> void:
	_cancel_selection_gesture()
	_clicks.clear()
	_road_events.clear()
	_road_dragging = false
	road_tool.end_stroke()
func _cancel_active_world_tool() -> bool:
	if developer_panel != null and developer_panel.active():
		_cancel_debug_placement()
	elif work_area_tool.active(): _request_close_work_area()
	elif road_tool.active: _cancel_road_tool()
	elif placement.is_active() or _confirming_placement: _cancel_building_placement()
	else: return false
	_clear_world_input()
	return true

func _ui_visitors(building_id: StringName) -> Array:
	var view = building_uses.view(building_id)
	if view == null: return []
	var slot = preload("res://scripts/world_3d/building_slot_3d.gd")
	return view.get_markers(slot).filter(func(marker): return marker.purpose != slot.Purpose.CONSTRUCTION and (not marker.occupant.is_empty() or not marker.reserved_by.is_empty())).map(func(marker): return {"id":marker.occupant if not marker.occupant.is_empty() else marker.reserved_by,"purpose":marker.purpose})
func _ui_slots_changed(id: StringName, _purpose: int) -> void:
	if resident_selection.selected_building != null and resident_selection.selected_building.id == id: building_card_view()._refresh()

func _ui_natural_progress(building_id: StringName) -> PackedStringArray:
	# Read captured active contexts, never call work availability/path selection.
	var lines := PackedStringArray()
	for runtime in resident_runtimes:
		if not is_instance_valid(runtime): continue
		var forestry = runtime.get_node_or_null("Lumberjack")
		if forestry != null and forestry.hut != null and forestry.hut.id == building_id:
			if forestry.kind == &"CHOP" and forestry.tree != null:
				lines.append("%s • рубка: %s / %d ст. мин" % [runtime.data.resident_name,preload("res://scripts/work_progress.gd").display_minutes(forestry.tree.work_done),forestry.tree.work_required])
			elif forestry.kind == &"PLANT":
				lines.append("%s • посадка: %s / %d ст. мин" % [runtime.data.resident_name,preload("res://scripts/work_progress.gd").display_minutes(forestry.work_minutes),Balance.TREE_PLANTING_MINUTES])
		var miner = runtime.get_node_or_null("Miner")
		if miner != null and miner.committed_context != null and miner.committed_context.workplace != null and miner.committed_context.workplace.id == building_id and miner.rock != null:
			lines.append("%s • добыча: %s / %d ст. мин" % [runtime.data.resident_name,preload("res://scripts/work_progress.gd").display_minutes(miner.rock.work_done),miner.rock.work_required])
	return lines

func _setup_grass() -> void:
	natural_grass.allowed=_grass_cell_allowed
	natural_grass.populate(); natural_grass.setup(game_time)
	$World.add_child(grass_view); grass_view.setup(natural_grass)
	roads.levels_changed.connect(_grass_surface_changed)
	roads.changed.connect(_grass_roads_changed)
	mycelium.mushrooms_changed.connect(_grass_mushrooms_changed)
	ground_resources.added.connect(_grass_drop_added)
func _grass_cell_allowed(cell: Vector2i) -> bool:
	return farm_fields.in_bounds(cell) and farm_fields.terrain(cell)==farm_fields.Terrain.GRASS and farm_fields.state(cell)==farm_fields.State.BARE and not farm_fields.claimed(cell) and build_grid.occupant(cell).is_empty() and not roads.contains(cell) and roads.trample_level(cell)==0 and not mycelium.has_mycelium(cell) and mycelium.amount(cell)==0 and ground_resources.get_at(cell)==null and not runtime_placement_blockers.static_cell_occupied(cell,build_grid)
func _grass_surface_changed(cells: Array[Vector2i]) -> void: natural_grass.revalidate(cells)
func _grass_roads_changed() -> void: natural_grass.clear_cells(roads.cells())
func _grass_mushrooms_changed(cell: Vector2i, amount: int) -> void:
	if amount>0: natural_grass.clear_cells([cell])
func _grass_drop_added(drop: RefCounted) -> void:
	natural_grass.clear_cells([ground_resources.cell_from_position(drop.world_position)])
func _clear_grass_around(point: Vector3, radius: float) -> void:
	var extent:=Vector2i.ONE*ceili(radius*4.0+2.0)
	natural_grass.revalidate(build_grid.footprint_cells(point,extent))
func test_river_cells() -> Array:
	# Fixed brush strokes on this test map, not a river-generation mechanic.
	var strokes: Array[Rect2i]=[Rect2i(140,39,8,3),Rect2i(145,41,8,3),Rect2i(150,42,8,3),Rect2i(156,41,8,3),Rect2i(162,42,8,3),Rect2i(168,44,8,3),Rect2i(174,45,8,3),Rect2i(180,44,8,3),Rect2i(186,45,8,3)]
	var cells: Dictionary={}
	for stroke in strokes:
		for y in range(stroke.position.y,stroke.end.y):
			for x in range(stroke.position.x,stroke.end.x): cells[Vector2i(x,y)]=true
	return cells.keys()
func _setup_test_river() -> void:
	var created: bool=farm_fields.set_terrain(test_river_cells(),farm_fields.Terrain.WATER,_farm_cell_allowed)
	assert(created,"Authored test river must fit free cells without blocking existing objects")
func _setup_fields() -> void:
	farm_fields.changed.connect(_farm_cells_changed)
	farm_fields.setup(game_time)
	$World.add_child(farm_layer);farm_layer.setup(farm_fields)
func _farm_cell_allowed(cell: Vector2i) -> bool:
	if not farm_fields.in_bounds(cell) or not build_grid.occupant(cell).is_empty() or ground_resources.get_at(cell)!=null:return false
	var point: Vector3=build_grid.cell_to_world(cell)
	return navigation.is_world_walkable(point) and not runtime_placement_blockers.static_cell_occupied(cell,build_grid)
func _farm_cells_changed(cells: Array) -> void:
	natural_grass.revalidate(cells)
	var water_edits: Dictionary={}
	for cell in cells:water_edits[cell]=farm_fields.terrain(cell)==farm_fields.Terrain.WATER
	navigation.edit_terrain_cells(water_edits)
	for cell in cells:
		if farm_fields.terrain(cell)==farm_fields.Terrain.WATER:roads.clear_trampling([cell])
		if farm_fields.state(cell)!=farm_fields.State.BARE:
			roads.clear_trampling([cell])
			if roads.contains(cell):roads.remove_road(cell)
			mycelium.clear_cells([cell]) # Stock/claims only; persistent mycelium survives.

func paint_terrain(cells: Array, kind: int) -> bool:
	if not ready_for_play or kind not in farm_fields.Terrain.values():return false
	# Field model validates the complete edit before publishing any changed cells.
	return farm_fields.set_terrain(cells,kind,_terrain_cell_editable.bind(kind))
func _terrain_cell_editable(cell: Vector2i, kind: int) -> bool:
	if not farm_fields.in_bounds(cell) or not build_grid.occupant(cell).is_empty() or ground_resources.get_at(cell)!=null or mycelium.has_mycelium(cell):return false
	if kind==farm_fields.Terrain.WATER and roads.contains(cell):return false
	var point: Vector3=build_grid.cell_to_world(cell)
	var box:=Rect2(Coordinates.world_plane(point)-Vector2.ONE*build_grid.CELL_SIZE/2,Vector2.ONE*build_grid.CELL_SIZE)
	if not runtime_placement_blockers.first_overlap(box).is_empty():return false
	if not entrance_zones.validation_reason(box,box).is_empty():return false
	if water_sources.uses_cell(cell):return false
	for position in forestry_area.claims.values():
		if build_grid.world_to_cell(Coordinates.to_world(position))==cell:return false
	# Protect accepted endpoints, including movement, source/delivery and social intents.
	for actor in resident_runtimes:
		var intent: RefCounted=actor.intents.current_intent
		if intent!=null and build_grid.world_to_cell(Coordinates.to_world(intent.target_position))==cell:return false
	return true

# B2: local project commands. Ordinary owners keep their existing cancellation rules.
func start_building_upgrade(id: StringName) -> bool:
	var building: BuildingInstance=player_control.get_building(id)
	if building==null or _upgrade_commands.has(id) or _direction_commands.has(id) or not building.is_built() or building.is_upgrading():return false
	_upgrade_commands[id]=true
	if not building.begin_upgrade():_upgrade_commands.erase(id);return false
	_offline_buildings[id]=building
	# State is fenced before cleanup emits any callbacks. Do not unregister, dispose,
	# evict staff or replace containers: paid batches belong to this same building.
	_stop_upgrade_actions(building)
	_upgrade_commands.erase(id)
	_poll_building_work()
	return true
func _stop_upgrade_actions(building: BuildingInstance) -> void:
	building.supply.clear()
	for job in logistics.jobs.duplicate():
		if job.source_location_id==building.id or job.destination_location_id==building.id or job.workplace_location_id==building.id:logistics.cancel_transport(job,"улучшение здания")
	for runtime in resident_runtimes:
		if runtime.builder.source==building or runtime.builder.site==building:runtime.builder.abort("изменён строительный проект")
		var intent: RefCounted=runtime.intents.current_intent
		var lumberjack: Node=runtime.get_node_or_null("Lumberjack")
		if lumberjack!=null and lumberjack.hut==building:lumberjack.abort(false)
		if runtime.recipe_work.building==building:runtime.recipe_work.abort()
		var keep_sleep: bool=building.is_housing_usable() and runtime.schedule.uses_night_building(building.id)
		if intent!=null and intent.building_id==building.id and not keep_sleep:runtime.intents.abort_current(intent)
		var pending: RefCounted=runtime.intents.pending_intent
		if pending.building_id==building.id and not (building.is_housing_usable() and pending.reason_id==&"night_home"):runtime.intents.pending_intent=preload("res://scripts/resident_intent.gd").new()
		if not keep_sleep:runtime.view.interrupt_building_use(building.id)
	# Ownerless unpaid preparations can exist only in fixtures/reentrant callbacks.
	for batch in building.production_batches:
		if batch.worker_id.is_empty() and not batch.inputs_spent:batch.cancel();building.retire_production_batch(batch)
	logistics.recalculate()
func cancel_building_upgrade(id: StringName) -> bool:
	var building: BuildingInstance=player_control.get_building(id)
	if building==null or not building.is_upgrading() or _upgrade_commands.has(id):return false
	_upgrade_commands[id]=true
	for runtime in resident_runtimes:
		if runtime.builder.site==building:runtime.builder._accrue_work(game_time.total_minutes)
	if not building.cancel_upgrade():_upgrade_commands.erase(id);return false
	for runtime in resident_runtimes:
		if runtime.builder.site==building:runtime.builder.abort("отмена улучшения")
	_upgrade_commands.erase(id)
	_poll_building_work()
	return true
func _upgrade_cleanup_pending(building: BuildingInstance) -> bool:
	if building_uses.upgrade_blocking_count(building.id)>0:return true
	for runtime in resident_runtimes:
		if runtime.view.is_inside_building(building.id) and not (building.is_housing_usable() and building_uses.occupied_by(building.id,runtime.data.id,preload("res://scripts/world_3d/building_slot_3d.gd").Purpose.SLEEP)):return true
		if runtime.builder._mutating or runtime.recipe_work._mutating or runtime.data.inventory._transferring:return true
	# Paid production output promises are deliberately retained, unlike D1 demolition.
	return false
func _finish_upgrade_refund(building: BuildingInstance) -> void:
	var id: StringName=building.id
	if _upgrade_commands.has(id):return
	_upgrade_commands[id]=true
	if not _upgrade_refunds.has(id):
		var anchors: Array=[]
		for runtime in resident_runtimes:
			var point:=Coordinates.to_world(runtime.view.get_drop_sim_position())
			if navigation.is_world_walkable(point):anchors.append(point)
		_upgrade_refunds[id]={"remaining":building.construction_delivered,"placed":{},"discarded":{},"cells":_demolition_cells(build_grid.occupied_cells(id),String(id).hash()),"anchors":anchors}
	var receipt: Dictionary=_upgrade_refunds[id]
	for resource in receipt.remaining.keys():
		var quantity: int=receipt.remaining[resource]
		if quantity<=0:continue
		var result: Dictionary=ground_resources.place_in_cells(resource,quantity,receipt.cells,_demolition_cell_allowed.bind(receipt.anchors))
		receipt.placed[resource]=int(receipt.placed.get(resource,0))+result.placed
		receipt.discarded[resource]=int(receipt.discarded.get(resource,0))+result.discarded
		receipt.remaining[resource]=result.remaining
		if result.remaining>0:_upgrade_commands.erase(id);return
	if building.finish_upgrade_cancellation():
		upgrade_results[id]={"cancelled":true,"placed":receipt.placed,"discarded":receipt.discarded}
		_upgrade_refunds.erase(id);_offline_buildings.erase(id)
	_upgrade_commands.erase(id)
	if _upgrade_demolish_after.has(id):
		_upgrade_demolish_after.erase(id)
		change_construction_direction(id,true)
