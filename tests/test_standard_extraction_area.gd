extends SceneTree

const F = preload("res://tests/residents_ui_fixture.gd")
const Geometry = preload("res://scripts/building_work_area.gd")
const Coords = preload("res://scripts/world_3d/world_coordinates.gd")
const Definition = preload("res://scripts/building_definition.gd")
const T = preload("res://scripts/building_type.gd").Type
const TreeData = preload("res://scripts/tree_data.gd")
const Rock = preload("res://scripts/rock_data.gd")
const Clay = preload("res://scripts/clay_deposit_data.gd")
var checks := 0
var failures := 0

func _initialize() -> void: call_deferred("run")

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)

func run() -> void:
	var world = F.create(self)
	world.set_process(false)
	world.set_physics_process(false)
	var preview = world.placement_work_area
	var grid = world.build_grid
	var center := Vector3(-37,0,21)
	for type in [T.LUMBERJACK_HUT,T.GATHERER_HUT,T.CLAY_HUT,T.QUARRY]:
		F.unlock_for_scenario(world,type)
		var definition = Definition.for_type(type)
		world._select_building_definition(definition)
		world.placement.update_world_position(center)
		preview.refresh(world.placement)
		var region: RefCounted = preview.region
		check(preview.visible and region.bounds.size == Vector2i(60,60) and region.cells.size() == 3600,"Uniform 30 m standard footprint")
		var corner: Vector2i = region.bounds.end - Vector2i.ONE
		var inside: Vector3 = grid.cell_to_world(corner)
		var outside: Vector3 = grid.cell_to_world(corner + Vector2i.RIGHT)
		var inside_sim := Coords.to_sim(inside)
		var outside_sim := Coords.to_sim(outside)
		var same_mesh = preview._area._fill.mesh
		match type:
			T.LUMBERJACK_HUT:
				world.trees.append(TreeData.new(&"corner_tree",inside_sim))
				world.trees.append(TreeData.new(&"outside_tree",outside_sim))
				preview.trees_changed()
			T.QUARRY:
				world.rocks.append(Rock.new(&"corner_rock",inside_sim))
				world.rocks.append(Rock.new(&"outside_rock",outside_sim))
				preview.rocks_changed()
			T.CLAY_HUT:
				world.rocks.append(Clay.new(&"corner_clay",inside_sim))
				world.rocks.append(Clay.new(&"outside_clay",outside_sim))
				preview.rocks_changed()
			T.GATHERER_HUT:
				world.mycelium.allowed = Callable()
				world.mycelium.add_mushrooms(corner)
				world.mycelium.add_mushrooms(corner+Vector2i.RIGHT)
		preview.refresh(world.placement)
		check(inside in preview._points and outside not in preview._points,"Type-specific sources in corner cells; adjacent outside cell excluded")
		check(preview.region == region and preview._area._fill.mesh == same_mesh,"Source refresh leaves mesh and cell set intact")
		world.placement.update_world_position(center+Vector3(0.04,0,0))
		preview.refresh(world.placement)
		check(preview.region == region,"Within a snapped position the geometry is reused")
		world.placement.update_world_position(Vector3(grid.bounds.position.x+3,0,21))
		preview.refresh(world.placement)
		var clipped: RefCounted = preview.region
		check(preview._area._fill.mesh == same_mesh and is_equal_approx(preview._area._fill.scale.x, clipped.bounds.size.x * grid.CELL_SIZE),"Moving and clipping reuse the same surface and resize it to the region")
		check(clipped.bounds.position.x==0 and clipped.bounds.size.x<60 and Rect2i(Vector2i.ZERO,grid.grid_size()).encloses(clipped.bounds),"Square clipped at the world edge")
		world._cancel_building_placement()
		check(not preview.visible,"Leaving the tool hides the overlay")
	var definition = Definition.for_type(T.LUMBERJACK_HUT)
	world._select_building_definition(definition)
	world.placement.update_world_position(center)
	preview.refresh(world.placement)
	var expected: RefCounted = preview.region
	var built = F.building(world,T.LUMBERJACK_HUT,center)
	var area: RefCounted = world.player_control.get_building_work_area(built.id)
	check(area.region.same_cells(expected) and area == world.player_control.get_building_work_area(built.id),"Built geometry matches preview and is cached")
	check(world.work_areas.all().is_empty(),"Standard area has no registry entry")
	world._cancel_building_placement()
	F.unlock_for_scenario(world,T.FARM)
	world._select_building_definition(Definition.for_type(T.FARM))
	world.placement.update_world_position(center)
	preview.refresh(world.placement)
	check(preview.visible and preview.region == null and preview._circle.visible,"Farm shows its existing circular area")
	world.free()
	print("Standard extraction areas: %d checks, %d failures" % [checks,failures])
	quit(int(failures>0))
