extends SceneTree

const F = preload("res://tests/residents_ui_fixture.gd")
const Region = preload("res://scripts/cell_region.gd")
const Area = preload("res://scripts/work_area.gd")
const C = preload("res://scripts/world_3d/world_coordinates.gd")
const Types = preload("res://scripts/building_type.gd").Type
const Profession = preload("res://scripts/resident_profession.gd").Type
const Column = preload("res://scripts/ui/work_areas_window.gd").Column

var checks := 0
var failures := 0
var shots := ""

func _initialize() -> void: run.call_deferred()
func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func settle() -> void:
	for frame in 4: await process_frame

func shot(name: String) -> void:
	if shots.is_empty(): return
	await settle()
	await RenderingServer.frame_post_draw
	check(root.get_texture().get_image().save_png(shots.path_join(name + ".png")) == OK, "Screenshot " + name)

func key(code: Key, ctrl := false) -> void:
	for pressed in [true,false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.pressed = pressed
		event.ctrl_pressed = ctrl
		root.push_input(event,true)

func make_area(world: Node, position: Vector3, extent: Vector2i, name: String, color: int = -1) -> Area:
	var start: Vector2i = world.build_grid.world_to_cell(position)
	return world.work_areas.create(Region.new(world.build_grid,Region.rectangle(Rect2i(start,extent))),name,color)

func drag(world: Node, start: Vector3, stop: Vector3) -> void:
	var camera: Camera3D = world.get_node("World/Camera3D")
	var tool = world.work_area_tool
	tool.press(start,camera.unproject_position(start),camera)
	tool.pointer(stop)
	tool.end_drag()

func run() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--shots="): shots = argument.trim_prefix("--shots=")
	if DisplayServer.get_name() == "headless": root.size = Vector2i(1600,900)
	var world := F.create(self)
	var ui = world.game_ui
	var panel = ui.info_panel
	var card = panel.area_details
	var list = world.work_areas_window
	var tool = world.work_area_tool
	var selected = world.resident_selection
	var player = world.player_control
	var forest := make_area(world,Vector3(-21,0,-8),Vector2i(40,40),"Берёзовая роща",3)
	var stone := make_area(world,Vector3(-9,0,-1),Vector2i(43,20),"Каменоломня",1)
	var pasture := make_area(world,Vector3(-6,0,-14),Vector2i(28,30),"Овечий луг",4)
	var small := make_area(world,Vector3(-18,0,-14),Vector2i(3,1),"Клочок земли")
	check(small.color_index == 0 and world.work_areas.next_color() == 2,"Unused palette entries are allocated first")
	var house = F.building(world,Types.LUMBERJACK_HUT,Vector3(-28,0,3))
	var first = world.residents[0]
	var second = world.residents[1]
	player.assign_profession(first.id,Profession.LUMBERJACK)
	player.assign_profession(second.id,Profession.MINER)
	player.assign_work_area(first.id,forest.id)
	player.assign_work_area(second.id,forest.id)
	player.assign_building_work_area(house.id,forest.id)
	world._focus_work_area(C.to_sim(Vector3(-6,0,0)))
	world.get_node("World/Camera3D").set_zoom_distance(72)
	ui.open_window(&"areas")
	await settle()
	check(list.rows.size() == 4 and not list.show_all.button_pressed and not world.work_area_overview.enabled, "Area list initially has four rows and all-areas overlay off")
	check(list.rows[small.id].get_text(Column.AREA).contains("0.75") and list.rows[forest.id].get_text(Column.AREA) == "400 м²", "Area is exact and printed without trailing decimals")
	check(list.rows[forest.id].get_text(Column.RESIDENTS) == "2" and list.rows[forest.id].get_text(Column.BUILDINGS) == "1", "Counts use direct assignments")
	var widths: Array = Column.values().map(func(index): return list.table.get_column_width(index))
	var outer: Rect2 = list.get_global_rect()
	for index in [Column.NAME,Column.AREA,Column.RESIDENTS,Column.BUILDINGS]:
		for direction in range(2):
			F.click(self,list.column_header_buttons[index])
			await settle()
			check(list.sort_column == index and list.column_header_buttons[index].button_pressed and list._markers[index].visible and outer == list.get_global_rect() and widths == Column.values().map(func(i):return list.table.get_column_width(i)), "Each sortable header is active without shifting columns")
	list._sort(Column.AREA)
	await settle()
	check(list._root.get_first_child().get_metadata(0) == small.id,"Area sorting uses numeric cell count")
	list.search.text = "кАмЕн"
	list.search.text_changed.emit(list.search.text)
	await settle()
	check(list.rows[stone.id].visible and not list.rows[forest.id].visible,"Search filters by name without case sensitivity")
	list.search.text = ""
	list.search.text_changed.emit("")
	list._sort(Column.NAME)
	await settle()
	await shot("01-table")
	var focus_row: TreeItem = list.rows[stone.id]
	var focus_rect: Rect2 = list.table.get_item_area_rect(focus_row,Column.FOCUS)
	F.click_at(self,list.table.global_position + focus_rect.get_center())
	await settle()
	check(selected.selected_entity == null and list.visible and world.get_node("World/Camera3D").get_focus_position().is_equal_approx(C.to_world(stone.center)), "Row target moves the camera without selecting or assigning")
	list.activate_row(forest.id)
	panel.set_expanded(false)
	await settle()
	check(selected.selected_work_area == forest and card.compact.visible and "Жители: 2 · Здания: 1" in card.compact.text,"Compact card shows committed area and counts")
	await shot("02-compact")
	panel.set_expanded(true)
	await settle()
	check(card.body.visible and card._resident_rows.get_child_count() == 2 and card._building_rows.get_child_count() == 1,"Info displays both assignment lists")
	await shot("03-info")
	F.click(self,card._resident_rows.get_child(0).get_child(0))
	await settle()
	check(selected.selected_resident == first, "Resident name links to the resident card")
	world._view_work_area(forest.id)
	await settle()
	F.click(self,card._resident_rows.get_child(0).get_child(1))
	await settle()
	check(first.work_area_id.is_empty() and card._resident_rows.get_child_count() == 1, "Resident cross clears only that assignment")
	F.click(self,card._building_rows.get_child(0).get_child(0))
	await settle()
	check(selected.selected_building == house, "Building name links to the building card")
	world._view_work_area(forest.id)
	await settle()
	F.click(self,card._building_rows.get_child(0).get_child(1))
	await settle()
	check(house.work_area_override_id.is_empty() and card._building_rows.get_child_count() == 0, "Building cross restores its standard area")
	F.click(self,card.assign_building_button)
	await settle()
	await F.row_click(self,world.buildings_window,str(house.id))
	await settle()
	check(world.area_departure_dialog.visible and house.work_area_override_id.is_empty(), "Plus opens the existing picker with one compact assignment choice")
	key(KEY_ESCAPE)
	check(not world.area_departure_dialog.visible and house.work_area_override_id.is_empty(), "Escape closes the menu without assigning")
	await F.row_click(self,world.buildings_window,str(house.id))
	await settle()
	F.click(self,world.area_departure_dialog.confirm_button)
	await settle()
	check(house.work_area_override_id == forest.id and not world.area_departure_dialog.visible,"One action assigns without a second confirmation")
	world._view_area_resident(first.id)
	ui.open_window(&"areas")
	await settle()
	await F.row_click(self,list,str(forest.id))
	await settle()
	check(world.area_departure_dialog.visible and first.work_area_id.is_empty(),"Area row offers contextual assignment for the selected resident")
	F.click_at(self,Vector2(2,2))
	await settle()
	check(not world.area_departure_dialog.visible and first.work_area_id.is_empty(),"Outside click dismisses without assigning")
	await F.row_click(self,list,str(forest.id))
	await settle()
	F.click(self,world.area_departure_dialog.confirm_button)
	await settle()
	check(first.work_area_id == forest.id, "Context assigns to a resident through the standard API")
	world._view_work_area(forest.id)
	panel.select_tab(&"edit")
	await settle()
	check(card.rename_button.visible and card._palette.size() == 8 and card._palette[forest.color_index].button_pressed, "Editing exposes all eight colors and the inline pencil")
	F.click(self,card.rename_button)
	card.name_editor.text = "Отменённое имя"
	key(KEY_ESCAPE)
	check(not card.name_editor.visible and tool.draft_name == forest.display_name, "Escape cancels the text edit only")
	F.click(self,card.rename_button)
	card.name_editor.text = "  "
	key(KEY_ENTER)
	check(tool.draft_name == forest.display_name, "Empty draft name is rejected")
	F.click(self,card.rename_button)
	card.name_editor.text = "  Роща у заводи  "
	card.name_editor.release_focus()
	F.click(self,card._palette[6])
	await settle()
	check(tool.draft_name == "Роща у заводи" and forest.display_name == "Берёзовая роща" and forest.color_index == 3 and tool.draft_color == 6, "Rename and color remain in the draft until Save")
	var saved_shape = forest.region
	var center := tool._handles[4].global_position as Vector3
	drag(world,center,center + Vector3(2,0,1))
	check(not tool.preview.same_cells(saved_shape),"Transform changes draft geometry")
	key(KEY_Z,true)
	check(tool.preview.same_cells(saved_shape) and tool.draft_color == 6,"One Ctrl+Z reverts the transform alone")
	tool.select_tool(tool.Tool.ERASE)
	var from := world.build_grid.cell_to_world(saved_shape.bounds.position + Vector2i(8,8)) as Vector3
	drag(world,from,from + Vector3(3,0,0))
	check(tool.preview.cells.size() < saved_shape.cells.size(), "Continuous brush creates a changed geometry")
	key(KEY_Z,true)
	check(tool.preview.same_cells(saved_shape),"One Ctrl+Z reverts the entire brush stroke")
	tool.select_tool(tool.Tool.TRANSFORM)
	await shot("04-editor")
	var observed: Array = []
	var observe_save := func(): observed.append([forest.display_name,forest.color_index,forest.region])
	forest.presentation_changed.connect(observe_save)
	drag(world,center,center + Vector3(1,0,0))
	var changed_shape = tool.preview
	F.click(self,card._save)
	await settle()
	forest.presentation_changed.disconnect(observe_save)
	check(observed == [["Роща у заводи",6,changed_shape]] and forest.region == changed_shape and first.work_area_id == forest.id and house.work_area_override_id == forest.id, "Save publishes one consistent area without losing ID or assignments")
	ui.open_window(&"areas")
	await settle()
	F.click(self,list.show_all)
	await settle()
	check(world.work_area_overview.enabled and world.work_area_overview._overlays.size() == 4 and not world.work_area_overview._overlays[forest.id].visible, "All areas are cached and active area is drawn by the prominent overlay")
	var mesh = world.work_area_overview._overlays[stone.id]._fill.mesh
	world.work_area_overview._refresh()
	check(world.work_area_overview._overlays[stone.id]._fill.mesh == mesh, "Unchanged areas keep their meshes")
	ui.close_window()
	await shot("05-overlap")
	world._view_work_area(forest.id)
	ui.open_window(&"areas")
	await settle()
	F.click(self,list.create_button)
	await settle()
	check(selected.selected_entity == null and panel._tabs == [&"edit"] and tool.edited_area == null and tool.preview.cells.size() == 1600 and tool.draft_name != forest.display_name, "Regression: Create from an existing card opens an independent 40 by 40 draft with no Info")
	panel.select_tab(&"info")
	panel.set_expanded(false)
	check(panel.active_tab == &"edit" and panel.expanded,"New draft remains in the editor and cannot expose previous area info")
	F.click(self,card._cancel)
	await settle()
	check(not tool.active() and selected.selected_entity == null and panel.day_summary.visible,"Cancel creation closes the draft card")
	ui.open_window(&"areas")
	await settle()
	F.click(self,list.create_button)
	await settle()
	tool.rename_draft("Черновое имя")
	ui.open_window(&"areas")
	await settle()
	F.click(self,list.create_button)
	await settle()
	check(card.confirming_discard() and tool.draft_name == "Черновое имя","A second Create asks before discarding a changed draft")
	F.click(self,card._discard.get_child(1))
	await settle()
	check(tool.active() and tool.draft_name == world.work_areas.next_name() and panel._tabs == [&"edit"],"Accepting discard creates a clean draft")
	var automatic: String = tool.draft_name
	F.click(self,card._save)
	await settle()
	var created: Area = selected.selected_work_area
	check(created != null and created.display_name == automatic and panel.active_tab == &"info" and player.get_work_area_residents(created.id).is_empty() and player.get_work_area_buildings(created.id).is_empty(), "Create opens new committed Info without inherited assignments")
	if created != null:
		F.click(self,card.delete_button)
		await settle()
		check(world.work_area_dialog.visible and world.work_areas.get_area(created.id) == created, "Deletion asks for confirmation")
		F.click(self,world.work_area_dialog.confirm_button)
		await settle()
		check(world.work_areas.get_area(created.id) == null and not world.work_area_overview._overlays.has(created.id), "Deletion removes area and cached overview mesh")
	world.free()
	print("Work area interface: %d checks, %d failures" % [checks,failures])
	quit(1 if failures else 0)
