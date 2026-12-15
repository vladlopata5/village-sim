extends SceneTree

const F = preload("res://tests/residents_ui_fixture.gd")
const Buildings = preload("res://scripts/ui/buildings_window.gd")
const C = preload("res://scripts/world_3d/world_coordinates.gd")
const Definition = preload("res://scripts/building_definition.gd")
const Type = preload("res://scripts/building_type.gd").Type
const Role = preload("res://scripts/resident_profession.gd").Type
const Goods = preload("res://scripts/resource_type.gd").Type
const Category = preload("res://scripts/resource_category.gd").Type

var checks := 0
var failures := 0
var shots := ""

func _initialize() -> void: run.call_deferred()

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)

func settle() -> void:
	for frame in 5: await process_frame

func shot(label: String) -> void:
	if shots.is_empty(): return
	await settle()
	await RenderingServer.frame_post_draw
	check(root.get_texture().get_image().save_png(shots.path_join(label + ".png")) == OK, "Screenshot " + label)

func cell(window: Control, building: RefCounted, key: StringName) -> Dictionary:
	return window._models.get(building.id, {}).get(key, {})

func visible_ids(window: Control) -> Array:
	return window._order.filter(func(id): return window.rows[id].visible)

func search_for(window: Control, query: String) -> void:
	window.search.text = query
	window.search.text_changed.emit(query)

func pick(window: Control, tab: int) -> void:
	F.click(self, window.tab_buttons[tab])
	await settle()

func site(world: Node, type: int, position: Vector3) -> RefCounted:
	F.unlock_for_scenario(world, type)
	world._select_building_definition(Definition.for_type(type))
	world.handle_world_click(MOUSE_BUTTON_LEFT, {"position":position})
	world._cancel_active_world_tool()
	return world.buildings[-1]

func run() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--shots="): shots = argument.trim_prefix("--shots=")
	if DisplayServer.get_name() == "headless": root.size = Vector2i(1600, 900)
	var world := F.create(self)
	await settle()
	var ui = world.game_ui
	var window = world.buildings_window
	var player = world.player_control
	var selection = world.resident_selection
	var panel = ui.info_panel
	var camera = world.get_node("World/Camera3D")
	var mill = F.building(world, Type.SAWMILL, Vector3(-24,0,-20))
	var kitchen = F.building(world, Type.FOOD, Vector3(-12,0,8))
	var hut = F.building(world, Type.LUMBERJACK_HUT, Vector3(-30,0,9))
	var house = F.building(world, Type.HOME, Vector3(17,0,-18))
	var vacant = F.building(world, Type.HOME, Vector3(4,0,-26))
	var hall = F.building(world, Type.DINING_HALL, Vector3(21,0,7))
	var bench = F.building(world, Type.BENCH, Vector3(10,0,17))
	var flowers = F.building(world, Type.FLOWERBED, Vector3(-17,0,21))
	var storage = F.building(world, Type.STORAGE, Vector3(36,0,10))
	var building_site = site(world, Type.HOME, Vector3(22,0,22))
	var second_site = site(world, Type.BENCH, Vector3(-28,0,21))
	check(not building_site.is_built() and not second_site.is_built(), "Fixtures are registered unfinished construction projects")
	var sawyer = world.residents[0]
	var cook = world.residents[1]
	var porter = world.residents[2]
	var spare = world.residents[3]
	check(player.assign_workplace(sawyer.id, mill.id, Role.SAWYER)
		and player.assign_workplace(cook.id, kitchen.id, Role.COOK)
		and player.assign_workplace(porter.id, storage.id, Role.PORTER), "Real staff assignments")
	check(player.assign_home(sawyer.id, house.id) and player.assign_home(cook.id, house.id), "Two residents occupy one real household")
	check(world.building_uses.reserve_visitor(kitchen.id, cook.id, 71)
		and world.building_uses.reserve_visitor(bench.id, spare.id, 72)
		and world.building_uses.reserve_visitor(hall.id, porter.id, 73), "Reservations use the ordinary physical visitor places")
	mill.resources.add(Goods.LOG, 3)
	mill.resources.add(Goods.PLANK, 2)
	kitchen.resources.add(Goods.FRIED_MUSHROOM, 4)
	hut.resources.add(Goods.LOG, 2)
	var original_capacity: int = storage.resources.shared_capacity
	check(storage.resources.set_category_quota(Category.LOG, 18) and storage.resources.add(Goods.LOG, 10), "Real warehouse stock and limits")
	var stage: RefCounted = building_site.current_construction_stage()
	for resource in stage.materials:
		building_site.add_delivered_material(resource, stage.materials[resource])
	building_site.add_construction_work(10)
	building_site.claim_builder_slot(spare.id)
	second_site.add_delivered_material(Goods.LOG, 1)

	ui.open_window(&"buildings")
	await settle()
	check(window.rows.size() == player.get_buildings().size() and flowers.id in visible_ids(window), "All contains decorations, construction and multiple-purpose buildings")
	check(cell(window, house, &"state").text == "Заселён" and cell(window, house, &"workers").text == "—", "All shows housing state and inapplicable jobs")
	check(cell(window, building_site, &"state").text == building_site.work_status() and cell(window, building_site, &"workers").text == "—", "Construction status and inapplicable jobs in All")
	check(window.rows[house.id].get_icon(0) != null and window.rows[mill.id].get_icon(0) != window.rows[house.id].get_icon(0), "Name cells use the building catalogue icons")
	var bounds: Rect2 = window.get_global_rect()
	var old_name: String = mill.proper_name
	var long_name := "Дубовый зал с невероятно длинным названием " + "очень ".repeat(15) + "далеко"
	check(player.rename_building(mill.id, long_name), "Long proper name accepted")
	await settle()
	check(window.rows[mill.id].get_tooltip_text(0) == mill.display_name and window.rows[mill.id].get_text_overrun_behavior(0) == TextServer.OVERRUN_TRIM_ELLIPSIS and window.get_global_rect() == bounds, "Long name has ellipsis, full tooltip and fixed geometry")
	player.rename_building(mill.id, old_name)
	search_for(window, "ЛЕСОПИЛКА")
	check(visible_ids(window) == [mill.id] and "1 / " in window.count_label.text, "Case-insensitive search by type")
	search_for(window, old_name)
	check(visible_ids(window) == [mill.id], "Search by proper name")
	F.click(self, window.reset_filters)
	await settle()
	check(window.search.text.is_empty() and visible_ids(window).size() == world.buildings.size(), "Reset clears search")

	await F.row_click(self, window, str(mill.id))
	await settle()
	check(selection.selected_building == mill and panel.expanded and window.table.get_selected() == window.rows[mill.id] and not bounds.intersects(panel.get_global_rect()), "Open building card and distinguish its row beside the list")
	await shot("01-all")
	await pick(window, Buildings.Tab.PRODUCTION)
	check(visible_ids(window).has(kitchen.id) and visible_ids(window).has(hut.id) and not visible_ids(window).has(building_site.id), "Production contains processors and extractors, but no worksites")
	check(cell(window, mill, &"state").text == world.building_card_view().get_node("%Summary").text, "Production state comes from the existing card reader")
	check(cell(window, mill, &"input").value > 0.0 and "3/" in cell(window, mill, &"input").tooltip and cell(window, hut, &"input").text == "—", "Production buffer breakdown and absence")
	await shot("02-production")
	var widths: Array = range(window.table.columns).map(func(index): return window.table.get_column_width(index))
	var sort_summary: Array = []
	for index in range(window.table.columns - 1):
		var first_descending: bool = window.sort_column == window.fields()[index] and not window.descending
		F.click(self, window.column_header_buttons[index])
		await settle()
		sort_summary.append(window.sort_column == window.fields()[index] and window._markers[index].visible and window.descending == first_descending)
		F.click(self, window.column_header_buttons[index])
		await settle()
		sort_summary.append(window.descending != first_descending and widths == range(window.table.columns).map(func(i): return window.table.get_column_width(i)))
	check(sort_summary.all(func(ok): return ok), "Every production column toggles its mark and keeps fixed widths")

	window._sort(&"input")
	var order: Array = visible_ids(window)
	var reorders: int = window.row_creation_count
	kitchen.resources.add(Goods.MUSHROOM, kitchen.resources.get_capacity(Goods.MUSHROOM))
	window._process(0.3)
	check(order == visible_ids(window) and cell(window, kitchen, &"input").value > cell(window, mill, &"input").value and window.row_creation_count == reorders, "Buffer updates in place without automatic reordering")
	window._sort(&"input")
	check(visible_ids(window).find(kitchen.id) < visible_ids(window).find(mill.id), "Explicit descending sort uses buffer fraction, not formatted text")
	var state: String = cell(window, mill, &"state").text
	var index: int = Array(window._states).find(state) + 1
	window.state_filter.select(index)
	window.state_filter.item_selected.emit(index)
	check(index > 0 and visible_ids(window).has(mill.id) and visible_ids(window).all(func(id):return window._models[id].state.text == state), "State filter limits the current tab")
	window.vacancy_filter.select(1)
	window.vacancy_filter.item_selected.emit(1)
	check(visible_ids(window).all(func(id):return window._models[id].vacancy), "Vacancy filter uses actual worker and porter places")
	F.click(self, window.reset_filters)

	await pick(window, Buildings.Tab.STORAGE)
	check(visible_ids(window).size() == 2 and visible_ids(window).has(world.warehouse_data.id) and visible_ids(window).has(storage.id), "Storage includes the starter warehouse and excludes internal buffers")
	check(cell(window, storage, &"storage").text == "10/%d" % original_capacity and cell(window, storage, &"unallocated").value == original_capacity - storage.resources.get_allocated_capacity(), "Physical fill and allocation are distinct")
	var before: int = cell(window, storage, &"unallocated").value
	check(storage.resources.set_category_quota(Category.LOG, 20), "Warehouse accepts changed category limit")
	window._process(0.3)
	check(cell(window, storage, &"unallocated").value == before - 2 and cell(window, storage, &"storage").text == "10/%d" % original_capacity, "Quota changes update the unallocated amount only")
	await shot("03-storage")

	await pick(window, Buildings.Tab.HOMES)
	check(visible_ids(window).size() == 2 and not window.state_filter.visible and not window.vacancy_filter.visible, "Housing shows applicable filter controls only")
	check(cell(window, house, &"occupants").text == "2/%d" % house.housing_capacity() and cell(window, house, &"households").text == "1/1" and cell(window, vacant, &"households").text == "0/1" and cell(window, house, &"beds").value == house.housing_capacity() - 2, "Households and free places use real occupancy")
	await shot("04-homes")

	await pick(window, Buildings.Tab.PUBLIC)
	check(visible_ids(window).size() == 3 and visible_ids(window).has(kitchen.id) and not visible_ids(window).has(flowers.id), "Public includes the kitchen, dining hall and bench, and excludes decoration")
	check(cell(window, bench, &"visitors").text == "1/2" and cell(window, hall, &"visitors").text == "1/6" and cell(window, kitchen, &"visitors").text == "1/4", "Visitor reservations count as occupied seats")
	await shot("05-public")
	world.building_uses.release_visitor_reservation(bench.id, spare.id, 72)
	window._process(0.3)
	check(cell(window, bench, &"visitors").text == "0/2", "Releasing a seat is reflected in the open table")

	await pick(window, Buildings.Tab.CONSTRUCTION)
	check(visible_ids(window).size() == 2 and not window.state_filter.visible and not window.vacancy_filter.visible, "Construction shows only unfinished projects without inapplicable filters")
	check(cell(window, building_site, &"progress").value > 0.0 and cell(window, building_site, &"progress").text.is_empty(), "Construction progress bar has no printed percentage")
	check(cell(window, building_site, &"materials").items == preload("res://scripts/ui/building_readout.gd").construction_materials(building_site) and cell(window, building_site, &"builders").value == 1, "Construction uses delivered totals and confirmed builder claims")
	await shot("06-construction")
	check(building_site.add_construction_work(building_site.current_work_remaining()), "Construction advances beyond the first stage")
	window._process(0.3)
	var material_rows: Array = cell(window, building_site, &"materials").items
	for resource in stage.materials:
		check(material_rows.any(func(item): return item[0] == resource and item[1] >= stage.materials[resource]), "Previously consumed deliveries stay visible in the total")
	preload("res://tests/construction_recipe_expectations.gd").complete(building_site)
	await settle()
	check(not visible_ids(window).has(building_site.id), "Completed building vanishes from Construction")
	await pick(window, Buildings.Tab.HOMES)
	check(visible_ids(window).has(building_site.id), "Completed house appears in Homes")

	await pick(window, Buildings.Tab.ALL)
	player.clear_work_assignment(sawyer.id)
	player.assign_workplace(porter.id, mill.id, Role.PORTER)
	selection.select(sawyer)
	await F.row_click(self, window, str(mill.id))
	await settle()
	var menu = world.assignment_dialog
	check(menu.visible and menu.title_label.text == mill.display_name and menu.buttons[Role.PORTER].disabled and "заняты" in menu.buttons[Role.PORTER].tooltip_text and not menu.buttons[Role.SAWYER].disabled, "Cursor menu explains disabled actions and keeps the existing profession")
	check(Rect2(Vector2.ZERO, ui.size).encloses(menu.get_global_rect()) and menu.get_global_rect().encloses(menu.focus_button.get_global_rect()), "Compact menu is contained by the viewport")
	await shot("07-assignment-menu")
	F.click(self, menu.focus_button)
	await settle()
	check(not menu.visible and selection.selected_resident == sawyer and window.visible and camera.get_focus_position().is_equal_approx(C.to_world(mill.position)), "Menu focus pans without changing the source or closing the list")
	await F.row_click(self, window, str(mill.id))
	await settle()
	F.key(self, KEY_ESCAPE)
	check(not menu.visible and sawyer.work_location_id.is_empty(), "Escape dismisses the menu without assignment")
	await F.row_click(self, window, str(mill.id))
	await settle()
	F.click_at(self, Vector2(2,2))
	check(not menu.visible and sawyer.work_location_id.is_empty(), "Outside click dismisses the menu without assignment")
	await F.row_click(self, window, str(mill.id))
	await settle()
	F.click(self, menu.buttons[Role.SAWYER])
	await settle()
	check(sawyer.profession == Role.SAWYER and sawyer.work_location_id == mill.id and not menu.visible, "Compatible work assignment is a single action and does not change profession")

	var area = preload("res://tests/work_area_fixture.gd").create(world.work_areas, C.to_sim(Vector3(0,0,0)), C.length_to_sim(8))
	world._view_work_area(area.id)
	await F.row_click(self, window, str(storage.id))
	await settle()
	var area_menu = world.area_departure_dialog
	check(area_menu.visible and area_menu.confirm_button.disabled and "не использует" in area_menu.confirm_button.tooltip_text, "Area context explains unsupported workplace")
	F.key(self, KEY_ESCAPE)
	await F.row_click(self, window, str(hut.id))
	await settle()
	F.click(self, area_menu.confirm_button)
	await settle()
	check(hut.work_area_override_id == area.id and selection.selected_work_area == area and not window.visible, "Area assignment reuses the existing rules and returns to the source")
	if DisplayServer.get_name() == "headless":
		for resolution in [Vector2i(1280,720), Vector2i(1906,932)]:
			root.size = resolution
			ui.open_window(&"buildings")
			await settle()
			for tab in Buildings.Tab.values():
				await pick(window, tab)
				var outer: Rect2 = window.get_global_rect()
				check(outer.encloses(window.table.get_global_rect())
					and outer.encloses(window.close_button.get_global_rect())
					and outer.encloses(window.column_header_buttons[-1].get_global_rect())
					and not window.table.is_h_scroll_enabled(), "All columns, table and footer fit tab %s at %s" % [tab, resolution])
		ui.close_window()
	var last_refreshes: int = window.refresh_count
	storage.resources.add(Goods.LOG, 1)
	window._process(0.3)
	check(not window.is_processing() and window.refresh_count == last_refreshes, "Closed Buildings does not process updates")

	world.free()
	print("Buildings tabs: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)
