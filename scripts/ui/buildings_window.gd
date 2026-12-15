extends "res://scripts/ui/settlement_list_window.gd"

signal resident_assignment_requested(building_id: StringName)
signal building_selected(building_id: StringName)
signal context_requested(building_id: StringName)
signal focus_requested(building_id: StringName)

const Profession = preload("res://scripts/resident_profession.gd").Type
const Icons = preload("res://scripts/ui/work_area_icons.gd")
const Readout = preload("res://scripts/ui/building_readout.gd")
const Style = preload("res://scripts/ui/building_card_style.gd")

enum Tab { ALL, PRODUCTION, STORAGE, HOMES, PUBLIC, CONSTRUCTION }
const TABS := ["Все", "Производство", "Хранилища", "Жильё", "Общественные", "Строительство"]
const COLUMNS := [
	[&"name", &"state", &"workers", &"porters", &"focus"],
	[&"name", &"state", &"workers", &"porters", &"input", &"output", &"focus"],
	[&"name", &"porters", &"storage", &"unallocated", &"focus"],
	[&"name", &"occupants", &"households", &"beds", &"focus"],
	[&"name", &"visitors", &"workers", &"porters", &"focus"],
	[&"name", &"progress", &"materials", &"builders", &"focus"],
]
const CAPTIONS := {
	&"name": "Здание", &"state": "Состояние", &"workers": "Работники", &"porters": "Носильщики",
	&"input": "Сырьё", &"output": "Продукция", &"storage": "Заполненность", &"unallocated": "Не распределено",
	&"occupants": "Жильцы", &"households": "Хозяйства", &"beds": "Свободные места", &"visitors": "Посетители",
	&"progress": "Прогресс", &"materials": "Материалы", &"builders": "Строители", &"focus": "",
}
const WIDTHS := {
	&"name": 135, &"state": 164, &"workers": 95, &"porters": 109, &"input": 74, &"output": 95,
	&"storage": 165, &"unallocated": 155, &"occupants": 80, &"households": 105, &"beds": 156,
	&"visitors": 113, &"progress": 105, &"materials": 320, &"builders": 100, &"focus": 40,
}
const DASH := "—"

var control: RefCounted
var selection: Node
var visitors_provider: Callable
var natural_progress_provider: Callable
var empty_label: Label
var search: LineEdit
var state_filter: OptionButton
var vacancy_filter: OptionButton
var reset_filters: Button
var count_label: Label
var tab_buttons: Array[Button] = []
var column_header_buttons: Array[Button] = []
var current_tab := Tab.ALL
var sort_column: StringName = &"name"
var descending := false
var rows := {}
var refresh_count := 0
var row_creation_count := 0

var _tracked := {}
var _models := {}
var _order: Array = []
var _sort_by_tab := {}
var _states := PackedStringArray()
var _last_projection: Array = []
var _state := ""
var _vacancy := 0
var _pending := false
var _elapsed := 0.0
var _pressed_id: StringName = &""
var _pressed_column := -1
var _heading_margin: MarginContainer
var _headings: HBoxContainer
var _markers: Array[Control] = []
var _scrollbar: VScrollBar
var _details: Control

func _ready() -> void:
	super._ready()
	title_label.text = "Здания поселения"
	table.name = "BuildingsTable"
	table.column_titles_visible = false
	table.add_theme_font_size_override("font_size", 14)
	for child in table.get_children(true):
		if child is VScrollBar:
			_scrollbar = child
			break
	# Draw cell graphics over the Tree selection so the active row retains its details.
	_details = Control.new()
	_details.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_details.clip_contents = true
	table.add_child(_details)
	_details.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_details.draw.connect(_draw_details)
	table.resized.connect(_details.queue_redraw)
	if _scrollbar != null: _scrollbar.value_changed.connect(func(_value): _details.queue_redraw())
	_build_toolbar()
	_heading_margin = MarginContainer.new()
	mount_table_headings(_heading_margin)
	_headings = HBoxContainer.new()
	_headings.add_theme_constant_override("separation", 0)
	_heading_margin.add_child(_headings)
	_build_headings()
	empty_label = Label.new()
	header.add_child(empty_label)
	count_label = Label.new()
	add_footer_action(count_label)
	table.gui_input.connect(_table_input)
	resized.connect(_layout_columns, CONNECT_DEFERRED)
	visibility_changed.connect(_shown)
	set_process(false)
	hide()

func _build_toolbar() -> void:
	var tabs := HBoxContainer.new()
	header.add_child(tabs)
	for index in TABS.size():
		var button := Button.new()
		button.text = TABS[index]
		button.clip_text = true
		button.tooltip_text = TABS[index]
		button.toggle_mode = true
		button.focus_mode = Control.FOCUS_NONE
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.set_pressed_no_signal(index == Tab.ALL)
		button.pressed.connect(select_tab.bind(index))
		tabs.add_child(button)
		tab_buttons.append(button)
	var tools := HBoxContainer.new()
	header.add_child(tools)
	search = LineEdit.new()
	search.placeholder_text = "Поиск по типу и имени"
	search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	search.text_changed.connect(func(_value): _refresh())
	tools.add_child(search)
	state_filter = OptionButton.new()
	state_filter.clip_text = true
	state_filter.custom_minimum_size.x = 158
	state_filter.fit_to_longest_item = false
	state_filter.tooltip_text = "Состояние здания"
	state_filter.add_item("Все состояния")
	state_filter.item_selected.connect(_choose_state)
	tools.add_child(state_filter)
	vacancy_filter = OptionButton.new()
	vacancy_filter.clip_text = true
	vacancy_filter.custom_minimum_size.x = 152
	vacancy_filter.fit_to_longest_item = false
	vacancy_filter.tooltip_text = "Свободные места работников или носильщиков"
	for label in ["Все вакансии", "Есть вакансии", "Без вакансий"]: vacancy_filter.add_item(label)
	vacancy_filter.item_selected.connect(_choose_vacancies)
	tools.add_child(vacancy_filter)
	reset_filters = Button.new()
	reset_filters.text = "Сбросить"
	reset_filters.pressed.connect(_reset_filters)
	tools.add_child(reset_filters)

func fields() -> Array:
	return COLUMNS[current_tab]

func select_tab(index: int) -> void:
	if index < 0 or index >= TABS.size(): return
	if current_tab == index:
		tab_buttons[index].set_pressed_no_signal(true)
		return
	_sort_by_tab[current_tab] = [sort_column, descending, _order]
	current_tab = index as Tab
	var previous: Array = _sort_by_tab.get(index, [&"name", false, []])
	sort_column = previous[0]
	descending = previous[1]
	_order = previous[2]
	_pressed_id = &""
	_models.clear()
	for i in tab_buttons.size(): tab_buttons[i].set_pressed_no_signal(i == index)
	state_filter.visible = &"state" in fields()
	vacancy_filter.visible = &"porters" in fields()
	_build_headings()
	_refresh(_order.is_empty())
	table.scroll_to_item(_root)

func _build_headings() -> void:
	Style.clear(_headings)
	column_header_buttons.clear()
	_markers.clear()
	table.columns = fields().size()
	for index in table.columns:
		var field: StringName = fields()[index]
		table.set_column_expand(index, false)
		table.set_column_clip_content(index, true)
		var button := Button.new()
		button.text = CAPTIONS[field]
		button.add_theme_font_size_override("font_size", 14)
		button.clip_text = true
		button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		button.focus_mode = Control.FOCUS_NONE
		button.toggle_mode = true
		button.disabled = field == &"focus"
		button.tooltip_text = "Показать на карте" if button.disabled else button.text + " · сортировать"
		if button.disabled: button.icon = Icons.target()
		button.pressed.connect(_sort.bind(field))
		_headings.add_child(button)
		column_header_buttons.append(button)
		var marker := Control.new()
		marker.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.add_child(marker)
		marker.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		marker.draw.connect(func(): draw_sort_triangle(marker, descending))
		_markers.append(marker)
	_update_headings()
	_layout_columns()

func _update_headings() -> void:
	for index in fields().size():
		var active: bool = fields()[index] == sort_column
		column_header_buttons[index].set_pressed_no_signal(active)
		_markers[index].visible = active
		if active: _markers[index].queue_redraw()

func _layout_columns() -> void:
	var left := ceili(table.get_theme_stylebox("panel").get_margin(SIDE_LEFT))
	var gutter := ceili(_scrollbar.get_combined_minimum_size().x) + 4 if _scrollbar != null else 16
	var usable := maxi(0, floori(table_content_width()) - gutter)
	var minimum := 0
	for field in fields(): minimum += WIDTHS[field]
	var factor := minf(1.0, float(usable) / minimum)
	_heading_margin.add_theme_constant_override("margin_left", left)
	for index in fields().size():
		var extra := maxi(0, usable - minimum) if index == 0 else 0
		var width := maxi(25, floori(WIDTHS[fields()[index]] * factor) + extra)
		table.set_column_custom_minimum_width(index, width)
		column_header_buttons[index].custom_minimum_size.x = width
	table.update_minimum_size()
	_details.queue_redraw()

func _sort(field: StringName) -> void:
	descending = not descending if sort_column == field else false
	sort_column = field
	_update_headings()
	_refresh(true)

func _choose_state(index: int) -> void:
	_state = state_filter.get_item_text(index) if index > 0 else ""
	_refresh()

func _choose_vacancies(index: int) -> void:
	_vacancy = index
	_refresh()

func _reset_filters() -> void:
	search.clear()
	_state = ""
	_vacancy = 0
	state_filter.select(0)
	vacancy_filter.select(0)
	_refresh()

func setup(player: RefCounted, selected: Node, visits: Callable = Callable(), natural: Callable = Callable()) -> void:
	control = player
	selection = selected
	visitors_provider = visits
	natural_progress_provider = natural
	control.building_registered.connect(_registered)
	control.building_unregistered.connect(_removed)
	control.building_name_changed.connect(_display_changed)
	control.work_assignment_changed.connect(_display_changed)
	control.residents_changed.connect(_queue_refresh)
	control.home_changed.connect(_home_changed)
	selection.selection_changed.connect(_selection_changed)
	for building in control.get_buildings(): observe(building)

func _shown() -> void:
	_pressed_id = &""
	set_process(is_visible_in_tree())
	if not is_visible_in_tree(): return
	_elapsed = 0.0
	_layout_columns()
	_refresh(_order.is_empty())

func _process(delta: float) -> void:
	_elapsed += delta
	if _elapsed < 0.25: return
	_elapsed = 0.0
	_refresh()

func _registered(id: StringName) -> void: observe(control.get_building(id))

func observe(building: RefCounted) -> void:
	if building == null or control.get_building(building.id) != building: return
	var id: StringName = building.id
	if _tracked.get(id) == building: return
	_untrack(id)
	_tracked[id] = building
	building.construction_changed.connect(_queue_refresh)
	_queue_refresh()

func _display_changed(_id: StringName) -> void: _queue_refresh()
func _home_changed(_id: String, _previous: StringName, _current: StringName) -> void: _queue_refresh()

func _removed(id: StringName) -> void:
	_untrack(id)
	if selection.selected_building != null and selection.selected_building.id == id: selection.clear()
	_queue_refresh()

func _untrack(id: StringName) -> void:
	var building: RefCounted = _tracked.get(id)
	if building != null and building.construction_changed.is_connected(_queue_refresh):
		building.construction_changed.disconnect(_queue_refresh)
	_tracked.erase(id)

func _queue_refresh() -> void:
	if not is_visible_in_tree() or _pending: return
	_pending = true
	_deferred_refresh.call_deferred()

func _deferred_refresh() -> void:
	_pending = false
	_refresh()

func _belongs(building: RefCounted) -> bool:
	if current_tab == Tab.ALL: return true
	if not building.is_built(): return current_tab == Tab.CONSTRUCTION
	var definition = building.definition
	match current_tab:
		Tab.PRODUCTION: return definition.worker_profession != Profession.NONE or not definition.production_recipes.is_empty()
		Tab.STORAGE: return definition.is_storage and building.resources.is_warehouse()
		Tab.HOMES: return building.housing_capacity() > 0
		Tab.PUBLIC: return definition.visitor_capacity > 0
	return false

func _cell(value: Variant, caption: String, hint: String = "") -> Dictionary:
	return {"value": value, "text": caption, "tooltip": hint}

func _count(used: int, capacity: int, unlimited := false) -> Dictionary:
	if capacity <= 0 and not unlimited: return _cell(null, DASH)
	return _cell(used, "%d/%s" % [used, "∞" if capacity <= 0 else str(capacity)])

func _meter(key: StringName, amount: int, capacity: int, hint: String, caption: String = "") -> Dictionary:
	if capacity <= 0: return _cell(null, DASH)
	return _cell(float(amount) / capacity, caption, hint).merged({"draw": &"meter",
		"tint": Readout.meter_tint(key, amount, capacity),
		"track": Style.BAD.darkened(0.45) if key == &"input" and amount == 0 else Style.TRACK})

func _buffer(building: RefCounted, key: StringName, resources: Array) -> Dictionary:
	var total := Readout.buffer_amounts(building, resources)
	var details := PackedStringArray()
	for resource in resources:
		details.append("%s · %d/%d" % [Style.resource_name(resource), building.resources.get_amount(resource), building.resources.get_capacity(resource)])
	return _meter(key, total.x, total.y, "\n".join(details))

func _construction_cells(building: RefCounted) -> Dictionary:
	var materials := Readout.construction_materials(building)
	var delivered := 0
	var needed := 0
	var details := PackedStringArray()
	for entry in materials:
		delivered += entry[1]
		needed += entry[2]
		details.append("%s · %d/%d" % [Style.resource_name(entry[0]), entry[1], entry[2]])
	var progress := _cell(building.get_construction_progress_ratio(), "", Readout.construction_status(building))
	progress.merge({"draw": &"meter", "tint": Style.BLUE, "track": Style.TRACK})
	var supplies := _cell(null, DASH)
	if needed > 0:
		supplies = _cell(float(delivered) / needed, "", "\n".join(details))
		supplies.merge({"draw": &"materials", "items": materials})
	var count: int = building.active_builder_ids.size()
	return {&"progress": progress, &"materials": supplies, &"builders": _cell(count, str(count))}

func _model(building: RefCounted, staff: Dictionary, households: Dictionary) -> Dictionary:
	var definition = building.definition
	var built: bool = building.is_built()
	var result := {&"name": _cell(building.display_name.to_lower(), building.display_name, building.display_name)}
	result.name.icon = building.type
	var by_role: Dictionary = staff.get(building.id, {})
	var producers: Array = by_role.get(definition.worker_profession, []) if definition.worker_profession != Profession.NONE else []
	var porters: Array = by_role.get(Profession.PORTER, [])
	result[&"vacancy"] = built and ((definition.worker_profession != Profession.NONE and (definition.worker_capacity <= 0 or producers.size() < definition.worker_capacity)) or porters.size() < definition.porter_capacity)
	result[&"has_work"] = built and (definition.worker_profession != Profession.NONE or definition.porter_capacity > 0)
	var capacity: int = building.housing_capacity()
	var units: Array = building.households
	var occupants := 0
	var occupied_units := 0
	if current_tab in [Tab.ALL, Tab.HOMES]:
		for unit in units:
			var people: int = households.get(unit.id, 0)
			occupants += people
			if people > 0: occupied_units += 1
	if &"workers" in fields():
		result.workers = _count(producers.size(), definition.worker_capacity if built else 0, built and definition.worker_profession != Profession.NONE)
	if &"porters" in fields():
		result.porters = _count(porters.size(), definition.porter_capacity if built else 0)
	if &"state" in fields():
		var status: String = building.work_status()
		if not built:
			status = Readout.construction_status(building)
		elif definition.worker_profession != Profession.NONE:
			var groups := Readout.buffer_groups(building)
			var active := not Readout.natural_progress(building, natural_progress_provider).is_empty() if not producers.is_empty() else false
			status = Readout.production_status(building, producers, active, groups.output)
			if current_tab == Tab.PRODUCTION:
				result.input = _buffer(building, &"input", groups.input)
				result.output = _buffer(building, &"output", groups.output)
		elif capacity > 0:
			status = "Заселён" if occupants > 0 else "Пустует"
		result.state = _cell(status.to_lower(), status, status)
	match current_tab:
		Tab.STORAGE:
			var storage = building.resources
			var summary := "%d/%d" % [storage.get_total_amount(), storage.shared_capacity]
			var left: int = storage.shared_capacity - storage.get_allocated_capacity()
			result.storage = _meter(&"storage", storage.get_total_amount(), storage.shared_capacity, "В наличии: " + summary, summary)
			result.unallocated = _cell(left, str(left), "Общая вместимость за вычетом выделенных лимитов")
		Tab.HOMES:
			var free := maxi(0, capacity - occupants)
			result.occupants = _count(occupants, capacity)
			result.households = _count(occupied_units, units.size())
			result.beds = _cell(free, str(free))
		Tab.PUBLIC:
			var visitors: Array = visitors_provider.call(building.id) if visitors_provider.is_valid() else []
			result.visitors = _count(Readout.visitor_count(visitors), definition.visitor_capacity)
		Tab.CONSTRUCTION:
			result.merge(_construction_cells(building))
	return result

func _refresh(sort_now := false) -> void:
	if not is_visible_in_tree() or control == null: return
	var staff := {}
	var households := {}
	if current_tab != Tab.CONSTRUCTION:
		for person in control.get_residents():
			if not person.work_location_id.is_empty():
				var by_role: Dictionary = staff.get_or_add(person.work_location_id, {})
				by_role.get_or_add(person.profession, []).append(person)
			if not person.household_id.is_empty():
				households[person.household_id] = int(households.get(person.household_id, 0)) + 1
	for id in rows.keys():
		if not _tracked.has(id):
			rows[id].free()
			rows.erase(id)
			_models.erase(id)
	var models := {}
	var states := PackedStringArray()
	for id in _tracked:
		var building: RefCounted = _tracked[id]
		if not _belongs(building): continue
		var model := _model(building, staff, households)
		models[id] = model
		if model.has(&"state") and model.state.text not in states: states.append(model.state.text)
		if not rows.has(id):
			rows[id] = create_list_row(id)
			row_creation_count += 1
		if _models.get(id) != model:
			_paint_row(rows[id], model)
	_set_state_options(states)
	var old_order := _order.duplicate()
	_order = _order.filter(func(id): return models.has(id))
	var existing := {}
	for id in _order: existing[id] = true
	for id in models:
		if not existing.has(id): _order.append(id)
	if sort_now: _order.sort_custom(_less.bind(models))
	var query := search.text.strip_edges().to_lower()
	var projection := [current_tab, query, _state, _vacancy]
	if models == _models and _order == old_order and projection == _last_projection: return
	_last_projection = projection
	var visible_count := 0
	var last: TreeItem
	for id in _order:
		var row: TreeItem = rows[id]
		var model: Dictionary = models[id]
		var matches: bool = query.is_empty() or model.name.value.contains(query) or _tracked[id].definition.display_name.to_lower().contains(query)
		if state_filter.visible and not _state.is_empty(): matches = matches and model.state.text == _state
		if vacancy_filter.visible and _vacancy != 0:
			matches = matches and model.has_work and model.vacancy == (_vacancy == 1)
		row.visible = matches
		if not matches: continue
		visible_count += 1
		if last != null and last.get_next() != row: row.move_after(last)
		last = row
	for id in rows:
		if not models.has(id): rows[id].visible = false
	empty_label.visible = visible_count == 0
	empty_label.text = "Зданий на этой вкладке пока нет." if models.is_empty() else "Совпадений нет."
	count_label.text = "Показано: %d / %d" % [visible_count, models.size()]
	if models != _models or _order != old_order: refresh_count += 1
	_models = models
	_details.queue_redraw()
	_selection_changed()

func _set_state_options(states: PackedStringArray) -> void:
	if not state_filter.visible: return
	if not _state.is_empty() and _state not in states: states.append(_state)
	states.sort()
	if _states == states: return
	_states = states
	state_filter.clear()
	state_filter.add_item("Все состояния")
	for status in states: state_filter.add_item(status)
	state_filter.select(states.find(_state) + 1)

func _less(first: StringName, second: StringName, models: Dictionary) -> bool:
	var a: Variant = models[first].get(sort_column, {}).get("value")
	var b: Variant = models[second].get(sort_column, {}).get("value")
	if a == b: return first < second
	if a == null: return false
	if b == null: return true
	return a > b if descending else a < b

func _paint_row(row: TreeItem, model: Dictionary) -> void:
	for index in fields().size():
		var key: StringName = fields()[index]
		var value: Dictionary = model.get(key, _cell(null, DASH))
		var custom: bool = value.has("draw")
		row.set_cell_mode(index, TreeItem.CELL_MODE_STRING)
		row.set_autowrap_mode(index, TextServer.AUTOWRAP_OFF)
		row.set_text_overrun_behavior(index, TextServer.OVERRUN_TRIM_ELLIPSIS)
		row.set_text_alignment(index, HORIZONTAL_ALIGNMENT_LEFT if key == &"name" else HORIZONTAL_ALIGNMENT_CENTER)
		row.set_icon_max_width(index, 20)
		row.set_icon(index, Readout.building_icon(value.icon) if key == &"name" else null)
		row.set_text(index, "" if custom or key == &"focus" else value.text)
		row.set_tooltip_text(index, "Показать на карте" if key == &"focus" else value.tooltip)

func _draw_details() -> void:
	var keys := fields()
	var target := Icons.target()
	var graphics := current_tab in [Tab.PRODUCTION, Tab.STORAGE, Tab.CONSTRUCTION]
	for id in _order:
		var row: TreeItem = rows.get(id)
		if row == null or not row.visible: continue
		var first := table.get_item_area_rect(row, 0)
		if first.end.y <= 4 or first.position.y >= table.size.y - 4: continue
		var focus := table.get_item_area_rect(row, keys.size() - 1)
		_details.draw_texture(target, focus.get_center() - target.get_size() * 0.5)
		if not graphics: continue
		for index in range(1, keys.size() - 1):
			var value: Dictionary = _models.get(id, {}).get(keys[index], {})
			if value.has("draw"): _draw_cell(table.get_item_area_rect(row, index).grow_individual(-4, 0, 0, 0), value)

func _draw_cell(rect: Rect2, value: Dictionary) -> void:
	var font := table.get_theme_font("font")
	var font_size := table.get_theme_font_size("font_size")
	var text_y := rect.get_center().y + (font.get_ascent(font_size) - font.get_descent(font_size)) * 0.5
	if value.draw == &"meter":
		var width := minf(rect.size.x - 12, 104.0) if value.text.is_empty() else rect.size.x - 76.0
		var x := rect.get_center().x - width * 0.5 if value.text.is_empty() else rect.position.x + 6
		var bar := Rect2(x, rect.get_center().y - 3, maxf(1, width), 6)
		_details.draw_rect(bar, value.track)
		bar.size.x *= clampf(value.value, 0, 1)
		if bar.size.x > 0: _details.draw_rect(bar, value.tint)
		if not value.text.is_empty():
			_details.draw_string(font, Vector2(rect.end.x - 66, text_y), value.text, HORIZONTAL_ALIGNMENT_CENTER, 60, font_size)
	else:
		var x := rect.position.x + 6
		for item in value.items:
			var caption := "%d/%d" % [item[1], item[2]]
			var length := font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
			if x + length + 22 > rect.end.x:
				_details.draw_string(font, Vector2(x, text_y), "…", HORIZONTAL_ALIGNMENT_LEFT, maxi(0, int(rect.end.x - x)), font_size)
				break
			_details.draw_texture_rect(Style.resource_texture(item[0]), Rect2(x, rect.get_center().y - 8, 16, 16), false)
			_details.draw_string(font, Vector2(x + 18, text_y), caption, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Readout.material_tint(item[1], item[2]))
			x += length + 31

func _selection_changed() -> void:
	if selection == null or not is_visible_in_tree(): return
	var building: RefCounted = selection.selected_building
	var preferred: TreeItem = rows.get(building.id) if building != null else null
	if preferred == table.get_selected() and (preferred == null or preferred.visible): return
	table.deselect_all()
	if preferred != null and preferred.visible: preferred.select(0)

func activate_row(id: StringName) -> void:
	if control.get_building(id) == null: return
	if selection.selected_work_area != null: context_requested.emit(id)
	elif selection.selected_resident != null: resident_assignment_requested.emit(id)
	else: building_selected.emit(id)
	_selection_changed()

func _table_input(event: InputEvent) -> void:
	if not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT: return
	var item := table.get_item_at_position(event.position)
	var id: StringName = item.get_metadata(0) if item != null else &""
	var column := table.get_column_at_position(event.position)
	if event.pressed:
		_pressed_id = id
		_pressed_column = column
	else:
		if not id.is_empty() and id == _pressed_id and column == _pressed_column:
			if column == fields().size() - 1:
				focus_requested.emit(id)
				_selection_changed()
			else: activate_row(id)
		_pressed_id = &""

func _exit_tree() -> void:
	for id in _tracked.keys(): _untrack(id)
	super._exit_tree()
