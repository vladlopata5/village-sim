extends PanelContainer
## Owns only presentation state. Selection and simulation objects remain external.
signal preview_close_requested
signal presentation_changed # Read-only map overlays; never an action request.
const Profession = preload("res://scripts/resident_profession.gd")
const BuildingReadout = preload("res://scripts/ui/building_readout.gd")
const TITLES = {&"bio":"Био",&"work":"Работа",&"inventory":"Инвентарь",&"info":"Инфо",&"edit":"Редактирование",&"production":"Производство",&"storage":"Склад"}
var tab_rebuild_count := 0
var selection: Node
var clock: Node
var control: RefCounted
var expanded := false
var active_tab: StringName = &""
var _tabs: Array[StringName] = []
var _preview_definition: RefCounted
var area_close_request: Callable
var _last_day := -1
var _group_title := Label.new()
var group_list := ItemList.new()
var _group_ids: Array = []
@onready var resident_details: PanelContainer = $Column/Body/ResidentDetails
@onready var building_details: PanelContainer = $Column/Body/BuildingDetails
@onready var area_details: VBoxContainer = $Column/Body/WorkAreaDetails
@onready var preview: VBoxContainer = $Column/Body/PreviewScroll/BuildingTypePreview
@onready var day_summary: Label = $Column/Body/DaySummary
func _ready() -> void:
	area_details.bind_header($Column/Header)
	_group_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	$Column/Header.add_child(_group_title)
	$Column/Header.move_child(_group_title,0)
	group_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	group_list.gui_input.connect(_group_input)
	$Column/Body.add_child(group_list)
	group_list.hide()
	_group_title.hide()
	$Column/Tabs.add_theme_constant_override("separation",2)
	$Column/Header/Expand.pressed.connect(func(): set_expanded(not expanded))
	$Column/Header/Close.pressed.connect(_close)
	building_details.get_node("%Expand").pressed.connect(func(): set_expanded(not expanded))
	building_details.close_button.pressed.connect(_close)
	building_details.presentation_changed.connect(_sync_tabs)
	building_details.minimum_size_changed.connect(_layout_compact_building.call_deferred)
	_layout()
func setup(time: Node, selected: Node, player: RefCounted, job_provider: Callable, visitors_provider: Callable, natural_progress: Callable = Callable()) -> void:
	clock = time
	selection = selected
	control = player
	resident_details.clock = clock
	resident_details.job_provider = job_provider
	building_details.visitors_provider = visitors_provider
	building_details.natural_progress_provider = natural_progress
	area_details.setup(selection,control)
	clock.minute_changed.connect(_minute)
	selection.selection_changed.connect(_selection_changed)
	control.resident_unregistered.connect(_resident_removed)
	control.building_unregistered.connect(_building_removed)
	control.profession_changed.connect(_profession_changed)
	control.work_assignment_changed.connect(_work_changed)
	control.residents_changed.connect(_staff_changed)
	_minute(clock.total_minutes)
	_selection_changed()
func _selection_changed() -> void:
	_preview_definition = null
	if selection.selected_entity == null and not selection.has_group and not area_details.editing: expanded = false
	_refresh_group()
	_sync_tabs()
	_apply()
func _sync_tabs() -> void:
	if selection == null: return
	var tabs: Array[StringName] = []
	if _new_area_draft(): tabs.assign([&"edit"])
	elif selection.selected_resident != null:
		if not selection.selected_resident.is_visitor: tabs.assign([&"bio",&"work",&"inventory"])
	elif selection.selected_building != null: tabs = building_details.available_tabs()
	elif selection.selected_work_area != null: tabs.assign([&"info",&"edit"])
	if active_tab not in tabs: active_tab = tabs[0] if not tabs.is_empty() else &""
	if tabs != _tabs:
		tab_rebuild_count += 1
		_tabs = tabs
		var container := _tabs_container()
		for holder in [$Column/Tabs, resident_details.get_node("%ResidentTabs"), building_details.get_node("%BuildingTabs")]:
			for child in holder.get_children():
				holder.remove_child(child)
				child.queue_free()
		for id in (_tabs if _new_area_draft() or selection.selected_building == null or _tabs.size() > 1 else []):
			var button := Button.new()
			button.text = TITLES[id]
			button.add_theme_font_size_override("font_size",14)
			button.toggle_mode = true
			button.focus_mode = Control.FOCUS_NONE
			button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			button.pressed.connect(select_tab.bind(id))
			button.set_meta("tab_id",id)
			container.add_child(button)
			if _tabs.size()>3:
				for state in ["normal","hover","pressed","hover_pressed","disabled"]:
					var style: StyleBox=button.get_theme_stylebox(state).duplicate()
					style.content_margin_left=3;style.content_margin_right=3
					button.add_theme_stylebox_override(state,style)
		var width := 0.0
		for button in container.get_children(): width = maxf(width,button.get_minimum_size().x)
		if _tabs.size()<4:
			for button in container.get_children(): button.custom_minimum_size.x = width
	_apply()
func _new_area_draft() -> bool:
	return area_details.is_new

func _tabs_container() -> HBoxContainer:
	if _new_area_draft(): return $Column/Tabs
	if selection != null and selection.selected_resident != null: return resident_details.get_node("%ResidentTabs")
	if selection != null and selection.selected_building != null: return building_details.get_node("%BuildingTabs")
	return $Column/Tabs

func select_tab(id: StringName) -> void:
	if id not in _tabs: return
	if id == &"edit" and not area_details.editing and selection.selected_work_area != null:
		area_details.edit_requested.emit(selection.selected_work_area.id)
		return
	active_tab = id
	resident_details.get_node("%Scroll").scroll_vertical = 0
	building_details.get_node("%Scroll").scroll_vertical = 0
	_apply()
func set_expanded(value: bool) -> void:
	expanded = _new_area_draft() or (value and selection != null and (selection.selected_entity != null or selection.has_group or _preview_definition != null or area_details.editing))
	_apply()
func _apply() -> void:
	var resident: bool = selection != null and selection.selected_resident != null and not _new_area_draft()
	var building: bool = selection != null and selection.selected_building != null and not _new_area_draft()
	var area: bool = selection != null and (selection.selected_work_area != null or area_details.editing)
	var is_preview := _preview_definition != null
	var group: bool = selection != null and selection.has_group and not area_details.editing
	_group_title.visible = group
	group_list.visible = group and expanded
	resident_details.visible = resident
	building_details.visible = building
	area_details.visible = area
	$Column/Body/PreviewScroll.visible = is_preview
	$Column/Header/PreviewTitle.visible = is_preview
	$Column/PreviewControls.visible = is_preview
	day_summary.visible = not resident and not building and not area and not is_preview and not group
	$Column/Header.visible = not day_summary.visible and not building
	$Column/Tabs.visible = not resident and not building and expanded and not _tabs.is_empty()
	$Column/Header/Expand.visible = not _new_area_draft()
	$Column/Header/Expand.text = "▼" if expanded else "▲"
	$Column/Header.move_child($Column/Header/Expand, $Column/Header/Close.get_index() - 1 if area or is_preview or group else 1)
	$Column/Header/Spacer.visible = not area and not is_preview and not group
	building_details.get_node("%Expand").text = $Column/Header/Expand.text
	for button in _tabs_container().get_children(): button.set_pressed_no_signal(button.get_meta("tab_id")==active_tab)
	resident_details.apply_presentation(expanded,active_tab)
	building_details.apply_presentation(expanded,active_tab)
	preview.apply_presentation(expanded)
	area_details.apply_presentation(area, expanded, active_tab)
	_layout()
	presentation_changed.emit()
func _layout_compact_building() -> void:
	if not expanded and selection != null and selection.selected_building != null:
		_layout()

func _layout() -> void:
	var height := 52.0 if day_summary.visible else (568.0 if expanded else 208.0)
	if selection != null and selection.has_group and not expanded:
		height = 52.0
	elif selection != null and selection.selected_resident != null and not _new_area_draft():
		height = (252.0 if expanded else 146.0) if selection.selected_resident.is_visitor else (568.0 if expanded else 145.0)
	elif not expanded and selection != null and selection.selected_work_area != null:
		height = 108.0
	elif not expanded and selection != null and selection.selected_building != null:
		var minimum := building_details.get_combined_minimum_size().y + get_theme_stylebox("panel").get_minimum_size().y
		height = minf(568.0, minimum + 2.0)
	reset_size()
	offset_left = -320.0
	offset_right = 0.0
	offset_top = -height
	offset_bottom = 0.0
func show_type_preview(definition: RefCounted, description: String = "", expansion: Variant = null) -> bool:
	# E3 supplies its authoritative placement definition; no fictitious entity.
	if selection == null or selection.selected_entity != null or selection.has_group or definition == null: return false
	_preview_definition = definition
	preview.show_definition(definition,description)
	$Column/Body/PreviewScroll.scroll_vertical = 0
	$Column/Header/PreviewTitle/Icon.texture = BuildingReadout.building_icon(definition.type)
	$Column/Header/PreviewTitle/Name.text = definition.display_name
	if expansion != null: expanded = bool(expansion)
	preview.apply_presentation(expanded)
	_apply()
	return true
func clear_type_preview() -> void:
	if _preview_definition == null: return
	_preview_definition = null
	expanded = false
	_apply()
func show_area_editor() -> void:
	expanded = true
	active_tab = &"edit"
	_sync_tabs()

func area_editor_closed() -> void:
	if selection.selected_entity == null: expanded = false
	active_tab = &"info"
	_sync_tabs()

func _close() -> void:
	if area_details.editing and area_close_request.is_valid():
		area_close_request.call()
		return
	if _preview_definition != null:
		preview_close_requested.emit()
		clear_type_preview()
	elif selection != null: selection.clear()
func _minute(_minutes: int) -> void:
	resident_details._update_moodlet_times()
	refresh_calendar()

func refresh_calendar() -> void:
	var day: int = clock.get_day()
	if day != _last_day:
		_last_day = day
		day_summary.text = "День %d · %s" % [day,clock.get_season_name()]
func _resident_removed(id: String) -> void:
	selection.remove_resident(id)
func _building_removed(id: StringName) -> void:
	if selection.selected_building != null and selection.selected_building.id == id: selection.clear()
func _profession_changed(id: String) -> void:
	var index := _group_ids.find(id)
	if index >= 0:
		var person: RefCounted = control.get_resident(id)
		if person != null: group_list.set_item_text(index,_group_name(person))
	if selection.selected_resident != null and selection.selected_resident.id == id:
		resident_details._refresh_work_place()
		resident_details._refresh()
func _work_changed(id: String) -> void:
	_profession_changed(id)
	_staff_changed()
func _staff_changed() -> void:
	if selection.selected_building != null: building_details._refresh()
	elif selection.selected_resident != null and _tabs.is_empty() and not selection.selected_resident.is_visitor: _sync_tabs()
func _refresh_group() -> void:
	var ids: Array = selection.resident_ids if selection.has_group else []
	if ids == _group_ids: return
	_group_ids = ids
	_group_title.text = "Выбрано жителей: %d" % ids.size()
	group_list.clear()
	for id: String in ids:
		var person: RefCounted = control.get_resident(id)
		if person == null: continue
		var index := group_list.add_item(_group_name(person))
		group_list.set_item_metadata(index,id)

func _group_name(person: RefCounted) -> String:
	return "%s  ·  %s" % [person.resident_name,Profession.display_name(person.profession)]

func _group_input(event: InputEvent) -> void:
	if not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT or event.pressed: return
	var index := group_list.get_item_at_position(event.position,true)
	if index < 0: return
	group_list.deselect_all()
	var person: RefCounted = control.get_resident(group_list.get_item_metadata(index))
	if person == null: return
	if event.shift_pressed: selection.toggle_resident(person)
	else: selection.select(person)

func _exit_tree() -> void:
	if clock != null and clock.minute_changed.is_connected(_minute): clock.minute_changed.disconnect(_minute)
	if selection != null and selection.selection_changed.is_connected(_selection_changed): selection.selection_changed.disconnect(_selection_changed)
	if control != null:
		for pair in [["resident_unregistered",_resident_removed],["building_unregistered",_building_removed],["profession_changed",_profession_changed],["work_assignment_changed",_work_changed],["residents_changed",_staff_changed]]:
			if control.is_connected(pair[0],pair[1]): control.disconnect(pair[0],pair[1])
