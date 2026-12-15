extends SceneTree

const F = preload("res://tests/residents_ui_fixture.gd")
const C = preload("res://scripts/world_3d/world_coordinates.gd")
const Grid = preload("res://scripts/build_grid.gd")
const Region = preload("res://scripts/cell_region.gd")
const Registry = preload("res://scripts/work_areas.gd")
const Balance = preload("res://scripts/balance_config.gd")
const TreeData = preload("res://scripts/tree_data.gd")
const Rock = preload("res://scripts/rock_data.gd")
const P = preload("res://scripts/resident_profession.gd").Type
const T = preload("res://scripts/building_type.gd").Type

var checks := 0
var failures := 0
var _shots := ""

func _initialize() -> void: run.call_deferred()

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)

func verify_geometry() -> void:
	var registry := Registry.new()
	registry.grid = Grid.new(Rect2(-4, 7, 60, 70))
	var grid := registry.grid
	var points := [Vector2i(4, 4), Vector2i(5, 4), Vector2i(4, 5), Vector2i(4, 6), Vector2i(6, 6)]
	var original := Region.new(grid, points)
	var translated := Region.new(grid, original.translated(Vector2i(3, 5)))
	check(not original.contains(C.to_sim(grid.cell_to_world(Vector2i(5, 5)))) and original.contains(C.to_sim(grid.cell_to_world(Vector2i(6, 6)))), "A hole and a disconnected island have exact membership")
	check(original.bounds.size == Vector2i(3, 3) and translated.bounds.position == Vector2i(7, 9) and translated.cells.size() == points.size(), "An irregular region translates without scaling")
	var expanded := Region.new(grid, original.resized(Rect2i(4, 4, 5, 5)))
	check(expanded.has(Vector2i(8, 8)) and not expanded.has(Vector2i(8, 5)) and not expanded.has(Vector2i(5, 8)), "Edge extension repeats occupied cells and holes at sides and corners")
	var cropped := Region.new(grid, expanded.resized(original.bounds))
	check(cropped.same_cells(original), "Edge clipping restores the irregular original")
	var path := original.segment_samples(grid.cell_to_world(Vector2i(4, 6)), grid.cell_to_world(Vector2i(6, 6)))
	check(Array(path).any(func(point): return not original.contains(C.to_sim(point))), "Path samples catch a skipped empty interval between two occupied endpoints")
	var exact := Region.new(grid, Region.rectangle(Rect2i(0, 0, 100, 40)))
	var too_many := Region.new(grid, exact.cells + [Vector2i(1, 40)])
	check(registry.validation_error(exact).is_empty() and not registry.validation_error(too_many).is_empty(), "Exactly 4000 cells allowed, 4001 rejected")
	var sparse := Region.new(grid, [Vector2i.ZERO, Vector2i(99, 99)])
	check(registry.validation_error(sparse).is_empty(), "Maximum span applies across sparse islands")
	for point in [Vector2i(100, 0), Vector2i(0, 100), Vector2i(-1, 4), Vector2i(4, 140)]:
		check(registry.create(Region.new(grid, [Vector2i.ZERO, point])) == null, "Independent width, height and map bounds are enforced")
	check(registry.create(Region.new(grid, [])) == null and registry.create(Region.new(grid, [Vector2i.ONE])) != null, "One cell is the minimum")
	var a := registry.create(original)
	var b := registry.create(original)
	check(a != null and b != null and a.id != b.id, "Two areas may overlap completely")

func shoot(name: String) -> void:
	if _shots.is_empty(): return
	for frame in range(5): await process_frame
	await RenderingServer.frame_post_draw
	check(root.get_texture().get_image().save_png(_shots.path_join(name + ".png")) == OK, "Screenshot " + name)

func mouse(screen: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = screen
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	root.push_input(event, true)

func motion(screen: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = screen
	root.push_input(event, true)

func control_wheel(screen: Vector2, up: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = screen
	event.button_index = MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN
	event.ctrl_pressed = true
	event.pressed = true
	root.push_input(event, true)

func stroke(camera: Camera3D, a: Vector3, b: Vector3) -> void:
	var start := camera.unproject_position(a)
	var end := camera.unproject_position(b)
	motion(start)
	await process_frame
	mouse(start, true)
	motion(end)
	await process_frame
	mouse(end, false)
	await process_frame

func editor(world: Node) -> void:
	var camera = world.get_node("World/Camera3D")
	world._focus_work_area(C.to_sim(Vector3(-10, 0, 3)))
	camera.set_zoom_distance(59)
	var panel = world.game_ui.info_panel
	var card = panel.area_details
	var tool = world.work_area_tool
	world.game_ui.open_window(&"areas")
	for frame in 3: await process_frame
	F.click(self, world.work_areas_window.create_button)
	for frame in 3: await process_frame
	check(tool.active() and panel.expanded and panel.active_tab == &"edit" and world.work_areas.all().is_empty(), "Create opens an expanded editor without registering the draft")
	var rect = tool.preview.bounds
	var panel_rect: Rect2 = panel.get_global_rect()
	check(rect.size == Balance.WORK_AREA_INITIAL_SIZE and tool.preview.cells.size() == 1600 and tool._handles.size() == 9, "Default rectangle and all nine handles")
	await shoot("01-rectangle")
	var center: Vector3 = tool._handles[4].global_position
	await stroke(camera, center, center + Vector3(1, 0, 1))
	check(tool.preview.bounds.position == rect.position + Vector2i(2, 2), "Dragging the center translates the entire draft")
	rect = tool.preview.bounds
	var edge: Vector3 = tool._handles[5].global_position
	await stroke(camera, edge, edge + Vector3(1, 0, 0))
	check(tool.preview.bounds.size == rect.size + Vector2i(2, 0), "Dragging a side handle changes only one axis")
	await stroke(camera, tool._handles[5].global_position, tool._handles[5].global_position - Vector3(1, 0, 0))
	check(tool.preview.bounds == rect, "Shrinking the side crops the added columns")
	F.click(self, card._tool_buttons[tool.Tool.ERASE])
	for frame in 2: await process_frame
	var zoom: float = camera.get_zoom_distance()
	var focus: Vector2 = camera.unproject_position(camera.get_focus_position())
	for step in 17: control_wheel(focus, true)
	check(tool.brush_size == 20 and camera.get_zoom_distance() == zoom, "Ctrl-wheel changes square brush size without zooming")
	var corner: Vector3 = world.build_grid.cell_to_world(rect.position + Vector2i(30, 10))
	await stroke(camera, corner, corner)
	check(tool.preview.cells.size() == 1200 and tool.preview.bounds == rect and panel.get_global_rect() == panel_rect, "Erase makes an L shape within unchanged card dimensions")
	motion(panel_rect.get_center())
	await shoot("02-l-shape")
	for step in 16: control_wheel(focus, false)
	var from: Vector3 = world.build_grid.cell_to_world(rect.position + Vector2i(20, 2))
	var to: Vector3 = world.build_grid.cell_to_world(rect.position + Vector2i(20, 38))
	await stroke(camera, from, to)
	check(not tool.preview.has(rect.position + Vector2i(20, 29)) and tool.preview.has(rect.position + Vector2i(30, 29)), "A continuous drag can split the shape into disconnected islands")
	var hole: Vector2i = rect.position + Vector2i(28, 29)
	var hole_point: Vector3 = world.build_grid.cell_to_world(hole)
	await stroke(camera, hole_point, hole_point)
	check(not tool.preview.has(hole) and tool.preview.has(hole + Vector2i(4, 0)), "Erase also creates an interior hole")
	F.click(self, card._tool_buttons[tool.Tool.ADD])
	await stroke(camera, hole_point, hole_point)
	check(tool.preview.has(hole), "Add brush restores erased cells")
	F.click(self, card._tool_buttons[tool.Tool.ERASE])
	await stroke(camera, hole_point, hole_point)
	motion(camera.unproject_position(world.build_grid.cell_to_world(rect.position + Vector2i(13, 30))))
	await shoot("03-disconnected")
	check(world.resident_selection.selected_entity == null and world.work_areas.all().is_empty(), "Brush and transforms create no live assignments or selection")
	F.click(self, card._save)
	var area = world.work_areas.all().back()
	check(area != null and not tool.active() and not area.region.has(hole), "Create commits only the finished cell set")
	world._view_work_area(area.id)
	panel.select_tab(&"edit")
	F.click(self, card._tool_buttons[tool.Tool.ADD])
	await stroke(camera, hole_point, hole_point)
	check(not area.region.has(hole) and tool.preview.has(hole), "An existing area stays unchanged while editing")
	panel._close()
	check(card.confirming_discard() and tool.active(), "Closing a changed area shows the confirmation")
	await process_frame
	await process_frame
	F.click(self, card._discard.get_child(1))
	check(not tool.active() and not area.region.has(hole), "Discard preserves the original area")
	world.game_ui.close_window()

func work_targets(world: Node) -> void:
	var home = F.building(world, T.LUMBERJACK_HUT, Vector3(25, 0, 25))
	var tree := TreeData.new(&"inside_cell_tree", C.to_sim(Vector3(35, 0, 20)))
	var excluded := TreeData.new(&"hole_tree", C.to_sim(Vector3(39, 0, 20)))
	var rock := Rock.new(&"inside_cell_rock", C.to_sim(Vector3(43, 0, 20)))
	var excluded_rock := Rock.new(&"hole_rock", C.to_sim(Vector3(41, 0, 20)))
	world._register_tree(tree)
	world._register_tree(excluded)
	world._register_rock(rock)
	world._register_rock(excluded_rock)
	var grid = world.build_grid
	var area = world.work_areas.create(Region.new(grid, [grid.world_to_cell(C.to_world(tree.position)), grid.world_to_cell(C.to_world(rock.position))]))
	var pc = world.player_control
	var logger = world.resident_runtimes[0]
	var miner = world.resident_runtimes[1]
	check(pc.assign_workplace(logger.data.id, home.id, P.LUMBERJACK) and pc.assign_building_work_area(home.id, area.id), "Custom cell area can be assigned to a building")
	check(pc.assign_profession(miner.data.id, P.MINER) and pc.assign_work_area(miner.data.id, area.id), "The same cell area can be assigned directly")
	var forestry = logger.get_node("Lumberjack")
	var mining = miner.get_node("Miner")
	var trees: Dictionary = forestry.best_target()
	var rocks: Dictionary = mining.best_target()
	check(world.forestry_area.tree_count(home) == 1 and trees.get("tree") == tree and rocks.get("rock") == rock,"Real CHOP/MINE reject sources in the gap between the included cells")
	var id: StringName = area.id
	var name: String = area.display_name
	check(pc.edit_work_area(id, Region.new(grid, [grid.world_to_cell(C.to_world(excluded.position))])),"Cell edit commits on the live area")
	check(world.work_areas.get_area(id) == area and area.display_name == name and home.work_area_override_id == id and miner.data.work_area_id == id, "Commit preserves identity, name and both assignments")
	check(forestry.best_target().get("tree") == excluded and mining.best_target().is_empty(), "New decisions immediately use saved geometry")

func run() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--shots="): _shots = argument.trim_prefix("--shots=")
	if DisplayServer.get_name() == "headless": root.size = Vector2i(1600, 900)
	verify_geometry()
	var world := F.create(self)
	for frame in 3: await process_frame
	await editor(world)
	work_targets(world)
	world.free()
	print("Cell work areas: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)
