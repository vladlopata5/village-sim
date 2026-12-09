extends Node
## Paused founding workflow for the procedural scene. Main3D owns the rest of the simulation.
const Coordinates = preload("res://scripts/world_3d/world_coordinates.gd")
const Layouts = preload("res://scripts/world_3d/building_layouts_3d.gd")
const Geometry = preload("res://scripts/world_3d/world_geometry.gd")
const Definition = preload("res://scripts/building_definition.gd")
const Types = preload("res://scripts/building_type.gd").Type
const Resources = preload("res://scripts/resource_type.gd").Type
const Balance = preload("res://scripts/balance_config.gd")
const Catalog = preload("res://scripts/resource_catalog.gd")
const Clock = preload("res://scripts/game_time.gd")
const Map = preload("res://scripts/generated_map.gd")
const Profile = preload("res://scripts/map_generation_profile.gd")
enum State { CHOOSING, SETTLING, COMPLETE }
var state := State.CHOOSING
var world: Node
var profile: Profile
var map: Map
var preview: MeshInstance3D
var panel: PanelContainer
var feedback: Label
var _last_snap := Vector3.INF
var _previous_pause := false
var _definition: Definition

func setup(main: Node, draft: Map, settings: Profile, prior_pause: bool) -> void:
	world = main
	map = draft
	profile = settings
	_previous_pause = prior_pause
	_definition = Definition.for_type(Types.TOWN_CENTER)
	world.game_ui.hide()
	panel = PanelContainer.new()
	panel.name = "FoundingPanel"
	panel.position = Vector2(24,24)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation",8)
	var heading := Label.new()
	heading.text = "Основание поселения"
	heading.add_theme_font_size_override("font_size",24)
	column.add_child(heading)
	feedback = Label.new()
	feedback.text = "Выберите место для лагеря на большом берегу."
	column.add_child(feedback)
	var seed_label := Label.new()
	seed_label.text = "%s · Seed %d" % [profile.title,map.seed_value]
	column.add_child(seed_label)
	panel.add_child(column)
	world.get_node("HUD").add_child(panel)
	preview = MeshInstance3D.new()
	preview.name = "FoundingFootprint"
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(_definition.footprint_cells)*world.build_grid.CELL_SIZE
	preview.mesh = mesh
	var material := StandardMaterial3D.new()
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	preview.material_override = material
	world.get_node("World").add_child(preview)
	preview.hide()
	var camera: Camera3D = world.get_node("World/Camera3D")
	var focus: Vector3 = world.build_grid.cell_to_world(map.camp_sites[0].get_center())
	camera.global_position += focus-camera.get_focus_position()

func pending() -> bool: return state != State.COMPLETE

func update_preview(hit: Dictionary) -> void:
	if state != State.CHOOSING: return
	if not hit.has("position"):
		preview.hide()
		return
	var snap: Vector3 = world.build_grid.snap(hit.position,_definition.footprint_cells)
	if snap != _last_snap:
		var plan := _site(snap)
		var error: String = plan.get("error","")
		feedback.text = "ЛКМ · Основать лагерь" if error.is_empty() else error
		preview.position = snap+Vector3.UP*0.035
		preview.material_override.albedo_color = Color(0.46,0.9,0.53,0.5) if error.is_empty() else Color(0.9,0.25,0.23,0.5)
		_last_snap = snap
	preview.show()

func _site(point: Vector3) -> Dictionary:
	if not point.is_finite(): return {"error":"Выберите место для лагеря на карте."}
	var grid: RefCounted = world.build_grid
	var center: Vector3 = grid.snap(point,_definition.footprint_cells)
	var cells: Array = grid.footprint_cells(center,_definition.footprint_cells)
	var reason: String = grid.validation_reason(cells)
	if not reason.is_empty(): return {"error":reason}
	var size: Vector2 = Vector2(_definition.footprint_cells)*grid.CELL_SIZE
	var footprint := Rect2(Coordinates.world_plane(center)-size*0.5,size)
	var zone := Layouts.entrance_zone(_definition,center,0)
	reason = world.entrance_zones.validation_reason(footprint,zone)
	if not reason.is_empty(): return {"error":reason}
	cells.append_array(grid.footprint_cells(Coordinates.from_plane(zone.get_center()),Vector2i((zone.size/grid.CELL_SIZE).ceil())))
	for cell in cells:
		if map.bank_at(cell) != Map.Bank.LARGE or world.farm_fields.terrain(cell)==world.farm_fields.Terrain.WATER:
			return {"error":"Лагерь и вход должны находиться на большом берегу."}
	var cleared := {}
	for tree in world.trees:
		var position := Coordinates.world_plane(Coordinates.to_world(tree.position))
		var closest := position.clamp(footprint.position,footprint.end)
		if position.distance_squared_to(closest) <= tree.physical_radius*tree.physical_radius:
			cleared[tree.id]=true
	var blockers: RefCounted = world.runtime_placement_blockers
	if not blockers.first_overlap(footprint,false,world.tree_views).is_empty() or not blockers.first_overlap(zone,false,world.tree_views).is_empty():
		return {"error":"Лагерь или вход пересекается с препятствием."}
	var spawn := _spawn_points(zone,footprint,cleared)
	if spawn.size() != profile.starting_residents: return {"error":"Рядом со входом недостаточно свободного места."}
	return {"center":center,"cleared":cleared,"spawn":spawn}

func _spawn_points(zone: Rect2, footprint: Rect2, ignored: Dictionary) -> Array[Vector3]:
	var result: Array[Vector3] = []
	var entrance: Vector3 = world.build_grid.cell_to_world(world.build_grid.world_to_cell(Coordinates.from_plane(zone.get_center())))
	if not world.navigation.is_world_walkable(entrance): return result
	for radius in range(6):
		for y in range(-radius,radius+1):
			for x in range(-radius,radius+1):
				if maxi(absi(x),absi(y))!=radius: continue
				var candidate := entrance+Vector3(x,0,y)
				var plane := Coordinates.world_plane(candidate)
				if footprint.grow(Geometry.RESIDENT_RADIUS+0.5).has_point(plane): continue
				if map.bank_at(world.build_grid.world_to_cell(candidate)) != Map.Bank.LARGE: continue
				if not world.navigation.is_world_walkable(candidate) or not world.navigation.can_reach_point(entrance,candidate): continue
				var box := Rect2(plane-Vector2.ONE*Geometry.RESIDENT_RADIUS,Vector2.ONE*Geometry.RESIDENT_RADIUS*2)
				if not world.runtime_placement_blockers.first_overlap(box,false,ignored).is_empty(): continue
				result.append(candidate)
				if result.size()==profile.starting_residents: return result
	return result

static func supply_amounts(food: int) -> Dictionary:
	var result := {Resources.FOOD:food}
	for type in [Types.FOOD,Types.LUMBERJACK_HUT]:
		var recipe: Dictionary = Definition.for_type(type).construction_requirements
		for resource in recipe: result[resource] = result.get(resource,0)+recipe[resource]
	return result

func _stock(building: RefCounted) -> bool:
	var amounts := supply_amounts(profile.starting_food)
	var minimum := {}
	for resource in amounts:
		var category := Catalog.get_category(resource)
		minimum[category] = minimum.get(category,0)+amounts[resource]
	var quotas := Balance.TOWN_CENTER_CATEGORY_QUOTAS.duplicate()
	for category in minimum: quotas[category] = maxi(quotas.get(category,0),minimum[category])
	var total := 0
	for quota in quotas.values(): total += quota
	while total > Balance.WAREHOUSE_SHARED_CAPACITY:
		var source := -1
		var surplus := 0
		for category in quotas:
			var spare: int = quotas[category]-minimum.get(category,0)
			if spare > surplus: source=category; surplus=spare
		if source < 0: return false
		var excess := mini(surplus,total-Balance.WAREHOUSE_SHARED_CAPACITY)
		quotas[source]-=excess
		total-=excess
	if not building.resources.configure_warehouse(Balance.WAREHOUSE_SHARED_CAPACITY,quotas): return false
	for resource in amounts:
		if not building.resources.add(resource,amounts[resource]): return false
	return true

func confirm(point: Vector3) -> bool:
	if state != State.CHOOSING: return false
	var plan := _site(point)
	if plan.has("error"):
		feedback.text = plan.error
		return false
	var building = preload("res://scripts/building_data.gd").new(&"town_center","Стартовый лагерь",Types.TOWN_CENTER)
	building.position = Coordinates.to_sim(plan.center)
	if not _stock(building):
		feedback.text = "Стартовые запасы не помещаются в центральном здании."
		return false
	state = State.SETTLING
	preview.hide()
	feedback.text = "Обустройство лагеря · двое суток"
	for tree in world.trees.duplicate():
		if not plan.cleared.has(tree.id): continue
		world.navigation.remove_traversal_modifier(tree.id)
		world.runtime_placement_blockers.unregister(tree.id)
		world.tree_views[tree.id].queue_free()
		world.tree_views.erase(tree.id)
		world.trees.erase(tree)
	world.warehouse_data = building
	world.buildings.append(building)
	world._show_building(building)
	get_tree().create_timer(profile.transition_seconds,true,false,true).timeout.connect(_finish.bind(plan.spawn))
	return true

func _finish(points: Array[Vector3]) -> void:
	if state!=State.SETTLING or not is_instance_valid(world): return
	# The transition advances the calendar only. Residents spawn after the two setup days.
	world.game_time.total_minutes += 2*Clock.MINUTES_PER_DAY
	world._last_growth_minute = world.game_time.total_minutes
	world.game_ui.info_panel.refresh_calendar()
	var generator = preload("res://scripts/resident_generator.gd").new(
		preload("res://scripts/map_generator.gd").stage_seed(map.seed_value,map.attempt,"residents"),"founder")
	for point in points: world.register_spawned_resident(generator.generate(),point)
	state = State.COMPLETE
	panel.queue_free()
	preview.queue_free()
	world.game_ui.show()
	world.ready_for_play = true
	if world.developer_panel != null: world.developer_panel.set_process_input(true)
	world.game_time.toggle_pause()
	world.game_ui.time_controls.refresh_pause()

func release_pause() -> void:
	if pending() and is_inside_tree(): get_tree().paused = _previous_pause
