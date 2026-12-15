extends "res://scripts/ui/settlement_list_window.gd"
## A Tree projection of PlayerControl's registry with a view-only sort order.
signal assignment_requested(resident_id: String)
signal context_requested(resident_id: String)
signal building_requested(building_id: StringName)
signal area_requested(area_id: StringName)
signal profession_requested(resident_id: String)
signal workplace_menu_requested(resident_id: String)

const Profession = preload("res://scripts/resident_profession.gd")
const Resident = preload("res://scripts/resident_data.gd")
const Sex = preload("res://scripts/resident_sex.gd")
const Need = preload("res://scripts/need_type.gd").Type
const Icon = preload("res://scripts/ui/resident_card_icon.gd")
enum Column { NAME, SEX, AGE, MOOD, HUNGER, FATIGUE, SOCIAL, LEISURE, PROFESSION, WORKPLACE, HOME }
const HEADINGS := ["Имя", "Пол", "Возраст", "☺", "🍎", "☼", "💬", "✿", "Профессия", "Рабочее место", "Дом"]
const WIDTHS := [27, 42, 76, 26, 26, 26, 26, 26, 58, 119, 94]
const EXTRA_WIDTH_SHARE := [0.24, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.16, 0.36, 0.24]
const LINK_COLOR := Color("#a6d9ef")
const SELECTED_COLOR := Color(0.39, 0.68, 0.65, 0.22)

# Presentation counters for focused UI diagnostics.
var refresh_count := 0
var row_creation_count := 0
var poll_count := 0
var registry_scan_count := 0
var control: RefCounted
var selection: Node
var rows: Dictionary = {}
var visible_ids: Array[String] = []
var search: LineEdit
var reset_filters: Button
var select_all: Button
var profession_filter: OptionButton
var eligibility_filter: OptionButton
var employment_filter: OptionButton
var context_label: Label
var count_label: Label
var sort_column: int = Column.NAME
var descending := false
var _sort_dirty := true
var _ordered_ids: Array[String] = []
var _dirty_ids: Dictionary = {}
var _roster_dirty := true
var _projection_dirty := true
var _pending := false
var _connections: Array = []
var _pressed_resident: Resident
var _pressed_column := -1
var _pressed_action := -1
var _highlighted_ids: Array = []
var _poll_elapsed := 0.0
var _display_snapshot: Dictionary = {}
var _icons: Dictionary = {}
var column_header_buttons: Array[Button] = []
var _sort_markers: Array[Control] = []
var _heading_row: HBoxContainer
var _heading_margin: MarginContainer
var _row_highlight: Control
var _scrollbar: VScrollBar

func _ready() -> void:
	super._ready()
	title_label.text = "Жители"
	table.name = "ResidentsTable"
	table.columns = Column.size()
	table.column_titles_visible = false
	table.add_theme_font_size_override("font_size", 14)
	table.add_theme_constant_override("h_separation", 3)
	table.add_theme_constant_override("v_separation", 2)
	_setup_headers()
	for child in table.get_children(true):
		if child is VScrollBar:
			_scrollbar = child
			break
	_row_highlight = Control.new()
	_row_highlight.mouse_filter = Control.MOUSE_FILTER_IGNORE
	table.add_child(_row_highlight)
	_row_highlight.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_row_highlight.draw.connect(_draw_highlight)
	if _scrollbar != null:
		_scrollbar.value_changed.connect(func(_value): _row_highlight.queue_redraw())
	resized.connect(_layout_columns,CONNECT_DEFERRED)
	table.column_title_clicked.connect(_sort_by_heading)
	table.gui_input.connect(_table_input)
	_make_icon_atlas()
	context_label = title_label

	var search_row := HBoxContainer.new()
	header.add_child(search_row)
	search = LineEdit.new()
	search.name = "Search"
	search.placeholder_text = "Поиск по имени"
	search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	search.text_changed.connect(func(_text): _projection_changed())
	search_row.add_child(search)
	reset_filters = Button.new()
	reset_filters.text = "Сбросить фильтры"
	reset_filters.focus_mode = Control.FOCUS_NONE
	reset_filters.pressed.connect(_reset_filters)
	search_row.add_child(reset_filters)
	var filters := HBoxContainer.new()
	header.add_child(filters)
	profession_filter = _profession_options(filters, "Текущая профессия")
	eligibility_filter = _profession_options(filters, "Доступная профессия")
	employment_filter = _options(filters, "Назначение", ["Все", "Есть место / область", "Без места / области"])
	count_label = Label.new()
	count_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_footer_action(count_label)
	select_all = Button.new()
	select_all.text = "Выбрать всех"
	select_all.focus_mode = Control.FOCUS_NONE
	select_all.gui_input.connect(_select_all_input)
	add_footer_action(select_all)
	visibility_changed.connect(_visibility_changed)
	hide()

func _setup_headers() -> void:
	_heading_margin = MarginContainer.new()
	mount_table_headings(_heading_margin)
	_heading_row = HBoxContainer.new()
	_heading_row.add_theme_constant_override("separation", 0)
	_heading_margin.add_child(_heading_row)
	for column in Column.size():
		table.set_column_title(column, HEADINGS[column])
		table.set_column_expand(column, false)
		table.set_column_clip_content(column, true)
		var title: String = HEADINGS[column]
		if column == Column.MOOD: title = "Настроение"
		elif column > Column.MOOD and column <= Column.LEISURE: title = Icon.NEED_TITLES[column - Column.HUNGER]
		var button := Button.new()
		button.text = HEADINGS[column]
		button.tooltip_text = title + " · сортировать"
		button.add_theme_font_size_override("font_size", 13)
		button.clip_text = true
		button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		button.toggle_mode = true
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(_sort_by_heading.bind(column, MOUSE_BUTTON_LEFT))
		_heading_row.add_child(button)
		column_header_buttons.append(button)
		var marker := Control.new()
		marker.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.add_child(marker)
		marker.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		marker.draw.connect(_draw_sort_marker.bind(marker))
		_sort_markers.append(marker)
	_update_headings()
	# GameUI reparents this window before its headers inherit the game theme.
	_compact_icon_headers.call_deferred()

func _compact_icon_headers() -> void:
	for state in [&"normal", &"pressed", &"hover", &"hover_pressed"]:
		var style := column_header_buttons[Column.MOOD].get_theme_stylebox(state).duplicate() as StyleBox
		style.set_content_margin(SIDE_LEFT, 3.0)
		style.set_content_margin(SIDE_RIGHT, 3.0)
		for column in range(Column.MOOD, Column.LEISURE + 1):
			column_header_buttons[column].add_theme_stylebox_override(state, style)

func _layout_columns() -> void:
	var style := table.get_theme_stylebox("panel")
	_heading_margin.add_theme_constant_override("margin_left", ceili(style.get_margin(SIDE_LEFT)))
	var gutter := (_scrollbar.get_combined_minimum_size().x if _scrollbar != null else 12.0) + 4.0
	var usable := maxi(0, floori(table_content_width() - gutter))
	var minimum := 0
	for width in WIDTHS: minimum += width
	var factor := minf(1.0, float(usable) / minimum)
	var extra := maxi(0, usable - minimum)
	for column in Column.size():
		var width := maxi(24, floori(WIDTHS[column] * factor + extra * EXTRA_WIDTH_SHARE[column]))
		table.set_column_custom_minimum_width(column, width)
		column_header_buttons[column].custom_minimum_size.x = width
	table.update_minimum_size()
	_row_highlight.queue_redraw()

func _draw_sort_marker(marker: Control) -> void:
	draw_sort_triangle(marker,descending)

func _make_icon_atlas() -> void:
	# One shared texture uses the same drawing as the resident card, with no row nodes.
	const SIDE := 20
	var kinds: Array = [&"mood"] + Icon.NEED_KINDS + [&"gear", &"female", &"male"]
	var atlas := SubViewport.new()
	atlas.size = Vector2i(SIDE * 5, SIDE * kinds.size())
	atlas.transparent_bg = true
	atlas.disable_3d = true
	add_child(atlas)
	var texture := atlas.get_texture()
	for row in kinds.size():
		var kind: StringName = kinds[row]
		var states := 4 if kind in Icon.NEED_KINDS else (5 if kind == &"mood" else 1)
		var tiles: Array[AtlasTexture] = []
		for level in states:
			var offset := Vector2(level * SIDE, row * SIDE)
			var drawing := Icon.new()
			drawing.position = offset
			drawing.size = Vector2(SIDE, SIDE)
			drawing.configure(kind, level, "")
			atlas.add_child(drawing)
			var tile := AtlasTexture.new()
			tile.atlas = texture
			tile.region = Rect2(offset, Vector2(SIDE, SIDE))
			tile.filter_clip = true
			tiles.append(tile)
		_icons[kind] = tiles
	atlas.render_target_update_mode = SubViewport.UPDATE_ONCE

func _options(parent: Node, title: String, values: Array) -> OptionButton:
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(column)
	var label := Label.new()
	label.text = title
	label.add_theme_font_size_override("font_size", 13)
	column.add_child(label)
	var menu := OptionButton.new()
	menu.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	menu.fit_to_longest_item = false
	menu.clip_text = true
	menu.focus_mode = Control.FOCUS_NONE
	for value in values: menu.add_item(value)
	menu.item_selected.connect(func(_index): _projection_changed())
	column.add_child(menu)
	return menu

func _profession_options(parent: Node, title: String) -> OptionButton:
	var menu := _options(parent, title, ["Все"])
	menu.set_item_metadata(0, -1)
	for role in Profession.Type.values():
		menu.add_item(Profession.display_name(role))
		menu.set_item_metadata(menu.item_count - 1, role)
	return menu

func setup(player: RefCounted, selected: Node) -> void:
	control = player
	selection = selected
	_connect(control, &"residents_changed", _registry_changed)
	_connect(control, &"profession_changed", _row_changed)
	_connect(control, &"work_assignment_changed", _row_changed)
	_connect(control, &"home_changed", _home_changed)
	_connect(control, &"building_unregistered", _building_removed)
	_connect(control, &"building_name_changed", _building_name_changed)
	_connect(selection, &"selection_changed", _selection_changed)
	if control.work_areas != null:
		_connect(control.work_areas, &"changed", _registry_changed)
		_connect(control.work_areas, &"presentation_changed", _registry_changed)
	_selection_changed()

func _connect(source: Object, event: StringName, callback: Callable) -> void:
	source.connect(event, callback)
	_connections.append([source, event, callback])

func _process(delta: float) -> void:
	if not is_visible_in_tree() or control == null: return
	_poll_elapsed += delta
	if _poll_elapsed < 1.0: return
	_poll_elapsed = 0.0
	_poll_visible()

func _poll_visible() -> void:
	if not is_visible_in_tree() or control == null: return
	poll_count += 1
	for id in rows:
		var person: Resident = control.get_resident(id)
		if person == null: continue
		var current := _snapshot(person)
		var previous: Array = _display_snapshot.get(id, [])
		if current == previous: continue
		if previous.is_empty() or previous[Column.NAME] != current[Column.NAME]:
			_projection_dirty = true
		_dirty_ids[id] = current
	if not _dirty_ids.is_empty(): _queue_refresh()
	_selection_changed()

func _registry_changed() -> void:
	_roster_dirty = true
	_projection_changed()

func _row_changed(id: String) -> void:
	_dirty_ids[id] = []
	_projection_changed()

func _home_changed(id: String, _previous: StringName, _current: StringName) -> void: _row_changed(id)
func _building_removed(_id: StringName) -> void: _registry_changed()

func _building_name_changed(_id: StringName) -> void:
	_poll_visible()

func _selection_changed() -> void:
	var building = selection.selected_building
	context_label.text = "Жители" if building == null else "Жители • выбранное здание: " + building.display_name
	context_label.tooltip_text = building.display_name if building != null else ""
	var ids: Array = selection.resident_ids
	if ids == _highlighted_ids: return
	_highlighted_ids = ids
	_row_highlight.queue_redraw()

func _draw_highlight() -> void:
	var style := table.get_theme_stylebox("panel")
	var inset := Vector2(style.get_margin(SIDE_LEFT), style.get_margin(SIDE_TOP))
	var clip := Rect2(inset, table.size - style.get_minimum_size())
	if not clip.has_area(): return
	for id in _highlighted_ids:
		var item: TreeItem = rows.get(id)
		if item == null or not item.visible: continue
		var row := table.get_item_area_rect(item)
		if not row.has_area(): continue
		row.position.x = inset.x
		row.size.x = _heading_row.get_child(column_header_buttons.size() - 1).position.x + column_header_buttons.back().size.x
		var visible_row := row.intersection(clip)
		if visible_row.has_area(): _row_highlight.draw_rect(visible_row, SELECTED_COLOR)

func _select_all_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		select_filtered(event.shift_pressed)

func select_filtered(additive := false) -> void:
	if _projection_dirty or _roster_dirty: _flush()
	selection.set_residents(visible_ids,additive)

func _projection_changed() -> void:
	_projection_dirty = true
	_queue_refresh()

func _queue_refresh() -> void:
	if not is_visible_in_tree() or _pending or control == null: return
	_pending = true
	_flush.call_deferred()

func _visibility_changed() -> void:
	_pressed_resident = null
	if is_visible_in_tree() and control != null:
		_layout_columns()
		_poll_visible()
		_flush()

func has_work_assignment(resident: RefCounted) -> bool:
	return not resident.work_location_id.is_empty() or not resident.work_area_id.is_empty()

func _workplace(person: Resident) -> RefCounted:
	var building: RefCounted = control.get_building(person.work_location_id) if not person.work_location_id.is_empty() else null
	if building != null: return building
	return control.work_areas.get_area(person.work_area_id) if control.work_areas != null and not person.work_area_id.is_empty() else null

func workplace_label(person: Resident) -> String:
	var place := _workplace(person)
	return place.display_name if place != null else "—"

func _matches(resident: RefCounted) -> bool:
	if not search.text.is_empty() and not search.text.to_lower() in resident.resident_name.to_lower(): return false
	var current: int = profession_filter.get_selected_metadata()
	var eligible: int = eligibility_filter.get_selected_metadata()
	if current != -1 and resident.profession != current: return false
	if eligible != -1 and not control.profession_eligibility_error(resident.id, eligible).is_empty(): return false
	if employment_filter.selected == 1 and not has_work_assignment(resident): return false
	if employment_filter.selected == 2 and has_work_assignment(resident): return false
	return true

func _snapshot(person: Resident) -> Array:
	var workplace := _workplace(person)
	var home: RefCounted = control.get_home(person.id)
	return [person.resident_name, person.sex, person.age, person.mood, person.hunger, person.fatigue,
		person.get_need(Need.SOCIAL).value, person.get_need(Need.LEISURE).value, person.profession,
		"" if workplace == null else workplace.display_name, "" if home == null else home.display_name]

func _update_headings() -> void:
	for column in Column.size():
		var active := column == sort_column
		column_header_buttons[column].set_pressed_no_signal(active)
		_sort_markers[column].visible = active
		if active: _sort_markers[column].queue_redraw()

func _sort_by_heading(column: int, mouse_button: int) -> void:
	if mouse_button != MOUSE_BUTTON_LEFT: return
	_set_sort(column, not descending if column == sort_column else false)

func _set_sort(column: int, reversed: bool) -> void:
	sort_column = column
	descending = reversed
	_sort_dirty = true
	_update_headings()
	_projection_changed()

func _sort_value(data: Array) -> Variant:
	if sort_column == Column.PROFESSION:
		return "" if data[Column.PROFESSION] == Profession.Type.NONE else Profession.display_name(data[Column.PROFESSION]).to_lower()
	var value: Variant = data[sort_column]
	return value.to_lower() if value is String else value

func _less(first: String, second: String) -> bool:
	var a: Variant = _sort_value(_display_snapshot[first])
	var b: Variant = _sort_value(_display_snapshot[second])
	if a == b: return first < second
	return a > b if descending else a < b

func _update_row(id: String, data: Array) -> void:
	if not rows.has(id):
		row_creation_count += 1
		var new_item := create_list_row(id)
		new_item.custom_minimum_height = 26
		for column in Column.size(): new_item.set_selectable(column, false)
		for column in range(Column.SEX, Column.LEISURE + 1):
			new_item.set_text_alignment(column, HORIZONTAL_ALIGNMENT_CENTER)
		var gear: Texture2D = _icons[&"gear"][0]
		new_item.add_button(Column.PROFESSION, gear, Column.PROFESSION, false, "Сменить профессию")
		new_item.add_button(Column.WORKPLACE, gear, Column.WORKPLACE, false, "Управление рабочим местом")
		rows[id] = new_item
		_ordered_ids.append(id)
	elif _display_snapshot.get(id) == data:
		return
	_display_snapshot[id] = data
	var item: TreeItem = rows[id]
	item.set_text(Column.NAME, data[Column.NAME])
	item.set_tooltip_text(Column.NAME, data[Column.NAME])
	var sex_icon := &"female" if data[Column.SEX] == Sex.Type.FEMALE else &"male"
	item.set_icon(Column.SEX, _icons[sex_icon][0])
	item.set_tooltip_text(Column.SEX, Sex.display_name(data[Column.SEX]))
	item.set_text(Column.AGE, str(data[Column.AGE]))
	var mood: float = data[Column.MOOD]
	item.set_icon(Column.MOOD, _icons[&"mood"][Icon.mood_level(mood)])
	item.set_tooltip_text(Column.MOOD, Icon.mood_hint(mood))
	for index in Icon.NEED_KINDS.size():
		var column := Column.HUNGER + index
		var value: int = data[column]
		item.set_icon(column, _icons[Icon.NEED_KINDS[index]][Icon.need_level(value)])
		item.set_tooltip_text(column, Icon.need_hint(index, value))
	var profession: String = "—" if data[Column.PROFESSION] == Profession.Type.NONE else Profession.display_name(data[Column.PROFESSION])
	item.set_text(Column.PROFESSION, profession)
	item.set_tooltip_text(Column.PROFESSION, profession)
	_set_link(item, Column.WORKPLACE, data[Column.WORKPLACE], "—")
	_set_link(item, Column.HOME, data[Column.HOME], "Без жилья")

func _set_link(item: TreeItem, column: int, caption: String, default_text: String) -> void:
	item.set_text(column, default_text if caption.is_empty() else caption)
	item.set_tooltip_text(column, default_text if caption.is_empty() else "Открыть карточку · " + caption)
	if caption.is_empty():
		item.clear_custom_color(column)
	else:
		item.set_custom_color(column, LINK_COLOR)

func _flush() -> void:
	_pending = false
	if not is_visible_in_tree() or control == null: return
	refresh_count += 1
	if _roster_dirty:
		registry_scan_count += 1
		var ids: Array = control.get_residents().map(func(resident): return resident.id)
		for id in rows.keys():
			if id not in ids:
				rows[id].free()
				rows.erase(id)
				_display_snapshot.erase(id)
				_ordered_ids.erase(id)
		for id in ids: _dirty_ids[id] = []
		_roster_dirty = false
	for id in _dirty_ids:
		var person: Resident = control.get_resident(id)
		if person == null: continue
		var data: Array = _dirty_ids[id]
		_update_row(id, _snapshot(person) if data.is_empty() else data)
	_dirty_ids.clear()
	if _sort_dirty:
		_sort_dirty = false
		_ordered_ids.sort_custom(_less)
		var previous: TreeItem = null
		for id in _ordered_ids:
			var item: TreeItem = rows[id]
			if previous == null:
				if item != _root.get_first_child(): item.move_before(_root.get_first_child())
			else:
				item.move_after(previous)
			previous = item
	_row_highlight.queue_redraw()
	if not _projection_dirty: return
	_projection_dirty = false
	visible_ids.clear()
	for id in _ordered_ids:
		var item: TreeItem = rows[id]
		item.visible = _matches(control.get_resident(id))
		if item.visible: visible_ids.append(id)
	count_label.text = ("Совпадений нет • " if visible_ids.is_empty() else "") + "Показано: %d / %d" % [visible_ids.size(), rows.size()]

func _reset_filters() -> void:
	search.text = ""
	profession_filter.select(0)
	employment_filter.select(0)
	eligibility_filter.select(0)
	_projection_changed()

func preset_profession(role: int = -1) -> void:
	_reset_filters()
	for index in range(eligibility_filter.item_count):
		if eligibility_filter.get_item_metadata(index) == role: eligibility_filter.select(index)
	_set_sort(Column.NAME if role == -1 else Column.WORKPLACE, false)

func activate_row(id: String, toggle := false) -> void:
	var resident: Resident = control.get_resident(id)
	if resident == null: return
	if toggle: selection.toggle_resident(resident)
	elif selection.selected_work_area != null: context_requested.emit(id)
	elif selection.selected_building != null: assignment_requested.emit(id)
	else: selection.select(resident)

func _table_input(event: InputEvent) -> void:
	if not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT: return
	var item := table.get_item_at_position(event.position)
	var column := table.get_column_at_position(event.position)
	var action := table.get_button_id_at_position(event.position)
	var person: Resident = control.get_resident(item.get_metadata(Column.NAME)) if item != null else null
	if event.pressed:
		_pressed_resident = person
		_pressed_column = column
		_pressed_action = action
		return
	var same_cell := person != null and person == _pressed_resident and column == _pressed_column and action == _pressed_action
	_pressed_resident = null
	if not same_cell: return
	if action == Column.PROFESSION:
		profession_requested.emit(person.id)
		return
	if action == Column.WORKPLACE:
		workplace_menu_requested.emit(person.id)
		return
	if column == Column.WORKPLACE:
		var place := _workplace(person)
		if place != null:
			if not person.work_location_id.is_empty() and control.get_building(person.work_location_id) == place:
				building_requested.emit(place.id)
			else:
				area_requested.emit(place.id)
			return
	if column == Column.HOME:
		var home: RefCounted = control.get_home(person.id)
		if home != null:
			building_requested.emit(home.id)
			return
	activate_row(person.id,event.shift_pressed)

func _exit_tree() -> void:
	for connection in _connections:
		if is_instance_valid(connection[0]) and connection[0].is_connected(connection[1], connection[2]):
			connection[0].disconnect(connection[1], connection[2])
	super._exit_tree()
