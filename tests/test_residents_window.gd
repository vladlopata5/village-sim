extends SceneTree
const AreaFixture = preload("res://tests/work_area_fixture.gd")
const F=preload("res://tests/residents_ui_fixture.gd")
const P=preload("res://scripts/resident_profession.gd").Type
const T=preload("res://scripts/building_type.gd").Type
const C=preload("res://scripts/settlement_residents_panel.gd").Column
const Icon=preload("res://scripts/ui/resident_card_icon.gd")
const Resident=preload("res://scripts/resident_data.gd")
var checks:=0
var failures:=0
func _initialize() -> void: call_deferred("run")
func check(ok: bool, message: String) -> void:
	checks+=1
	if not ok: failures+=1;push_error(message)
func flush(window: Node) -> void: window._projection_changed();window._flush()
func click_cell(window: Node, id: String, column: int, gear: bool = false) -> bool:
	var table: Tree = window.table
	var row: TreeItem = window.rows[id]
	table.scroll_to_item(row)
	await process_frame
	await process_frame
	var rect := table.get_item_area_rect(row, column)
	for x in range(ceili(rect.position.x + 2), floori(rect.end.x - 1)):
		var point := Vector2(x, rect.get_center().y)
		if table.get_item_at_position(point) != row or table.get_column_at_position(point) != column: continue
		if (table.get_button_id_at_position(point) == column) != gear: continue
		F.click_at(self, table.global_position + point)
		await process_frame
		await process_frame
		return true
	return false

func run() -> void:
	var world=F.create(self)
	var pc=world.player_control
	var window=world.settlement_panel
	var ui=world.game_ui
	var camera: Camera3D=world.get_node("World/Camera3D")
	var transform: Transform3D=camera.global_transform
	var zoom: float=camera.get_zoom_distance()
	var no_view=Resident.new("no_view","Алексей Очень Длинное Имя Жителя Поселения",42,P.NONE)
	var twin=Resident.new("twin","Алексей Очень Длинное Имя Жителя Поселения",42,P.NONE)
	pc.register_resident(no_view);pc.register_resident(twin)
	world.residents[1].activity=preload("res://scripts/resident_activity.gd").Type.SLEEPING
	world.resident_runtimes[2].view.hide()
	await process_frame
	await process_frame
	F.click(self,ui.residents_button)
	await process_frame
	await process_frame
	check(window.visible and window.rows.size()==pc.get_residents().size() and window.rows.has(no_view.id),"All registered residents, including invisible/sleeping/no 3D view")
	check(window.table.columns==11 and window.rows[no_view.id].get_metadata(0)==no_view.id,"Eleven columns and stable resident ID, no nodes per cell")
	check(window.visible_ids.find(no_view.id)<window.visible_ids.find(twin.id),"Equal names tie by stable ID")
	var original_row: TreeItem=window.rows[world.residents[0].id]
	window.search.text="сТеПаН";flush(window)
	check(window.visible_ids==[world.residents[0].id],"Case-insensitive substring search")
	window.search.text="";flush(window)
	for role in P.values():
		window.eligibility_filter.select(role+1);flush(window)
		check(window.visible_ids.size()==pc.get_residents().size(),"Profession eligibility independent of absent buildings/vacancy: %d" % role)
	window.eligibility_filter.select(0)
	var area=AreaFixture.create(world.work_areas, Vector2(-700,-250),375)
	pc.assign_profession(world.residents[1].id,P.LUMBERJACK)
	pc.assign_work_area(world.residents[1].id,area.id)
	pc.clear_work_assignment(world.residents[0].id)
	pc.assign_profession(world.residents[2].id,P.BUILDER)
	window._flush()
	check(window.rows[world.residents[0].id]==original_row,"Assignment updates existing row, no full table rebuild")
	check(window.workplace_label(world.residents[1]) == area.display_name and window.has_work_assignment(world.residents[1]),"WorkArea counted as assignment, never displayed as building")
	check(window.workplace_label(world.residents[0])=="—","Unassigned Porter displayed honestly")
	check(window.workplace_label(world.residents[2]) == "—" and not window.has_work_assignment(world.residents[2]),"Builder world work is not a fictional workplace")
	window.employment_filter.select(1);flush(window)
	check(window.visible_ids==[world.residents[1].id],"Assignment filter includes area and excludes empty workplaces")
	window.profession_filter.select(P.LUMBERJACK+1)
	window.search.text="ан";flush(window)
	check(window.visible_ids==[world.residents[1].id],"Search/current profession/eligibility/assignment combine")
	window.employment_filter.select(2);flush(window)
	check(window.visible_ids.is_empty(),"Conflicting independent filters produce empty list")
	window.preset_profession(-1);window._flush()
	var original_widths: Array = C.values().map(func(column): return window.table.get_column_width(column))
	var original_headers: Array = window.column_header_buttons.map(func(button): return button.get_global_rect())
	for criterion in C.values():
		for direction in range(2):
			F.click(self, window.column_header_buttons[criterion])
			await process_frame
			window._flush()
			check(C.values().map(func(column): return window.table.get_column_width(column)) == original_widths and window.column_header_buttons.map(func(button): return button.get_global_rect()) == original_headers, "Sorting leaves column and header geometry unchanged")
			check(window.sort_column == criterion and window.column_header_buttons[criterion].text == window.HEADINGS[criterion] and window.column_header_buttons[criterion].button_pressed and window._sort_markers[criterion].visible, "Header shows the current sort direction")
			for index in range(window.visible_ids.size() - 1):
				check(window._less(window.visible_ids[index], window.visible_ids[index + 1]), "Every column sorts in both directions")
	var first = world.residents[0]
	var second = world.residents[1]
	first.hunger = 31
	second.hunger = 38
	window._set_sort(C.HUNGER, false)
	window._flush()
	check(window.visible_ids.find(first.id) < window.visible_ids.find(second.id), "Numeric hunger sorts within the same icon tier")
	var order: Array = window.visible_ids.duplicate()
	var old_icon: Texture2D = window.rows[first.id].get_icon(C.HUNGER)
	var old_mood: Texture2D = window.rows[first.id].get_icon(C.MOOD)
	var minute: int = world.game_time.total_minutes
	first.moodlets.add_or_refresh({"id":"roster_mood", "type":"roster_mood", "created_minute":minute,
		"expires_at_minute":minute+120, "source_occurrence_id":"roster_mood", "tags":[],
		"context":{}, "modifiers":[{"channel":"mood.offset", "value":-35}]})
	first.hunger = 80
	window._poll_visible()
	window._flush()
	check(window.visible_ids == order and window.rows[first.id] == original_row, "Changing hunger preserves row identity and the current order")
	check(window.rows[first.id].get_icon(C.HUNGER) != old_icon and window.rows[first.id].get_tooltip_text(C.HUNGER) == Icon.need_hint(0, 80) and window.rows[first.id].get_text(C.HUNGER).is_empty(), "Live hunger uses the same qualitative presentation and no number")
	check(window.rows[first.id].get_icon(C.MOOD) != old_mood and window.rows[first.id].get_tooltip_text(C.MOOD) == Icon.mood_hint(first.mood) and window.rows[first.id].get_text(C.MOOD).is_empty(), "Live mood uses the card icon and qualitative hint")
	window.table.column_title_clicked.emit(C.HUNGER, MOUSE_BUTTON_LEFT)
	window._flush()
	check(window.visible_ids.find(first.id) < window.visible_ids.find(second.id) and window.descending, "Explicit descending sort uses the new actual hunger")
	window.search.text = "не совпадает"
	window.profession_filter.select(P.COOK + 1)
	window.eligibility_filter.select(P.MINER + 1)
	window.employment_filter.select(1)
	F.click(self, window.reset_filters)
	await process_frame
	check(window.search.text.is_empty() and window.profession_filter.selected == 0 and window.eligibility_filter.selected == 0 and window.employment_filter.selected == 0 and window.visible_ids.size() == window.rows.size() and window.sort_column == C.HUNGER, "Reset clears search and filters and keeps the current sort")
	var saw=F.building(world,T.SAWMILL,Vector3(-15,0,10))
	pc.assign_workplace(world.residents[3].id,saw.id,P.SAWYER)
	world.resident_selection.select_building(saw)
	world.game_ui.info_panel.set_expanded(true)
	world.building_card_view().staffing_buttons[P.SAWYER].pressed.emit()
	await process_frame
	await process_frame
	check(window==world.settlement_panel and window.visible and window.visible_ids.size()==pc.get_residents().size(),"Same window worker preset does not exclude anyone when target full")
	check(window.eligibility_filter.get_selected_metadata()==P.SAWYER and window.sort_column==C.WORKPLACE,"Worker entry presets eligibility and unassigned-first sort")
	var rect: Rect2=window.get_global_rect()
	world.game_ui.info_panel.set_expanded(false)
	check(window.get_global_rect()==rect,"Blue collapse never moves/resizes window")
	world.game_ui.info_panel.set_expanded(true)
	check(not window.get_global_rect().intersects(world.game_ui.info_panel.get_global_rect()),"Residents window never overlaps expanded Blue")
	world.resident_selection.clear()
	window.preset_profession(-1);window._flush()
	await process_frame
	await process_frame
	await F.row_click(self,window,world.residents[0].id)
	check(window.visible and world.resident_selection.selected_resident==world.residents[0],"Actual GUI row without building selects resident and keeps window")
	check(window._highlighted_ids == [first.id], "Current resident card highlights the entire corresponding row")
	world.resident_selection.select_building(saw)
	await process_frame
	await F.row_click(self,window,world.residents[0].id)
	check(world.assignment_dialog.visible and world.resident_selection.selected_building==saw,"Actual GUI same row with building opens dialog without selection change")
	F.key(self,KEY_ESCAPE)
	var home = F.building(world, T.HOME, Vector3(8, 0, -18))
	pc.assign_home(second.id, home.id)
	await process_frame
	check(await click_cell(window, second.id, C.WORKPLACE) and world.resident_selection.selected_work_area == area and not world.assignment_dialog.visible and not world.area_departure_dialog.visible, "Area link opens its card without activating contextual assignment")
	check(await click_cell(window, second.id, C.HOME) and world.resident_selection.selected_building == home and not world.assignment_dialog.visible and not world.area_departure_dialog.visible, "Home link opens its building directly")
	check(await click_cell(window, world.residents[3].id, C.WORKPLACE) and world.resident_selection.selected_building == saw and not world.assignment_dialog.visible, "Building link opens the workplace directly")
	check(await click_cell(window, second.id, C.PROFESSION, true), "Profession gear has a distinct clickable area")
	var card = world.resident_card_view()
	check(card.profession_choice.get_popup().visible and world.resident_selection.selected_resident == second and not world.assignment_dialog.visible, "Profession gear opens the existing chooser without activating the row")
	card.profession_choice.get_popup().hide()
	world.resident_selection.select_building(saw)
	check(await click_cell(window, second.id, C.WORKPLACE, true), "Workplace gear has a distinct clickable area")
	check(world.resident_selection.selected_resident == second and ui.info_panel.active_tab == &"work" and card.workplace_menu.get_popup().visible and not world.assignment_dialog.visible, "Workplace gear opens the existing Work menu")
	card.workplace_menu.get_popup().hide()
	F.click(self,window.search)
	check(ui.input_context.text_editing(),"Search focus uses existing UIInputContext")
	var held:=InputEventKey.new()
	held.pressed=true;held.keycode=KEY_W;held.physical_keycode=KEY_W;held.unicode=119
	Input.parse_input_event(held.duplicate());Input.flush_buffered_events()
	camera._process(0.25)
	check(camera.global_transform==transform,"Camera polling ignores held W during actual text focus")
	held.pressed=false;Input.parse_input_event(held.duplicate());Input.flush_buffered_events()
	world._select_building_definition(preload("res://scripts/building_definition.gd").for_type(T.HOME))
	var turns: int=world.placement.quarter_turns
	F.key(self,KEY_R);F.key(self,KEY_SPACE);F.key(self,KEY_4)
	check(world.placement.quarter_turns==turns and not paused and world.game_time.speed_multiplier==1,"Focused text does not rotate/pause/change game speed")
	window.search.release_focus()
	var wheel:=InputEventMouseButton.new()
	wheel.pressed=true;wheel.button_index=MOUSE_BUTTON_WHEEL_DOWN;wheel.position=window.table.get_global_rect().get_center()
	root.push_input(wheel,true)
	wheel.pressed=false;root.push_input(wheel.duplicate(),true)
	check(camera.get_zoom_distance()==zoom,"Table wheel never zooms camera")
	world._cancel_active_world_tool()
	F.click(self,window.search)
	check(ui.input_context.text_editing(),"Search can regain text focus before closing")
	window.hide()
	check(not ui.input_context.text_editing(),"Hiding window releases text focus and restores game controls")
	var hidden_count: int=window.rows.size()
	var later=Resident.new("hidden_added","Скрытый",24)
	pc.register_resident(later)
	await process_frame
	check(window.rows.size()==hidden_count and window._roster_dirty,"Closed window defers registry scans/row creation")
	ui.open_window(&"residents")
	check(window.rows.has(later.id),"Reopening refreshes current registry")
	pc.unregister_resident(later.id)
	await process_frame
	check(not window.rows.has(later.id),"Removed resident releases stale TreeItem")
	root.size = Vector2i(1024, 768)
	await process_frame
	await process_frame
	var final_column: Rect2 = window.table.get_item_area_rect(window.rows[first.id], C.HOME)
	check(final_column.end.x <= window.table.size.x and not window.table.is_h_scroll_enabled(), "All columns fit without horizontal scrolling at the smaller viewport")
	check(camera.global_transform==transform and camera.get_zoom_distance()==zoom,"All window/dialog/selection transitions preserve camera")
	world.free()
	print("E4 residents window: %d checks, %d failures" % [checks,failures])
	quit(1 if failures else 0)
