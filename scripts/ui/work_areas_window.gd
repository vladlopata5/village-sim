extends "res://scripts/ui/settlement_list_window.gd"
## Fixed table projection of the area registry and current assignments.
signal context_requested(area_id: StringName)
signal area_selected(area_id: StringName)
signal focus_requested(area_id: StringName)
signal create_requested
signal show_all_changed(enabled: bool)

const Details = preload("res://scripts/ui/work_area_details.gd")
const Icons = preload("res://scripts/ui/work_area_icons.gd")
const BuildingArea = preload("res://scripts/building_work_area.gd")
enum Column { NAME, AREA, RESIDENTS, BUILDINGS, FOCUS }
const HEADINGS := ["Название", "Площадь", "Жители", "Здания", ""]
const WIDTHS := [140, 90, 82, 82, 40]

var areas: RefCounted
var control: RefCounted
var selection: Node
var empty_label: Label
var create_button: Button
var search: LineEdit
var show_all: CheckButton
var column_header_buttons: Array[Button] = []
var sort_column := Column.NAME
var descending := false
var rows: Dictionary = {}
var refresh_count := 0
var row_creation_count := 0
var _dirty := true
var _pending := false
var _pressed_id: StringName = &""
var _pressed_column := -1
var _heading_margin: MarginContainer
var _markers: Array[Control] = []
var _sources: Array[Signal] = []

func _ready() -> void:
	super._ready()
	title_label.text = "Рабочие области"
	table.name = "AreasTable"
	table.columns = Column.size()
	table.column_titles_visible = false
	search = LineEdit.new()
	search.placeholder_text = "Поиск по названию"
	search.text_changed.connect(func(_value): _changed())
	header.add_child(search)
	empty_label = Label.new()
	header.add_child(empty_label)
	_setup_headings()
	table.gui_input.connect(_table_input)
	create_button = Button.new()
	create_button.text = "Создать область"
	create_button.pressed.connect(create_requested.emit)
	add_footer_action(create_button)
	show_all = CheckButton.new()
	show_all.text = "Показать все области на карте"
	show_all.toggled.connect(show_all_changed.emit)
	add_footer_action(show_all)
	visibility_changed.connect(_shown)
	hide()

func _setup_headings() -> void:
	_heading_margin = MarginContainer.new()
	mount_table_headings(_heading_margin)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation",0)
	_heading_margin.add_child(buttons)
	for index in Column.size():
		table.set_column_expand(index,false)
		table.set_column_clip_content(index,true)
		var button := Button.new()
		button.text = HEADINGS[index]
		button.clip_text = true
		button.focus_mode = Control.FOCUS_NONE
		button.toggle_mode = true
		button.disabled = index == Column.FOCUS
		if index == Column.FOCUS: button.icon = Icons.target()
		button.tooltip_text = "Показать на карте" if index == Column.FOCUS else HEADINGS[index] + " · сортировать"
		button.pressed.connect(_sort.bind(index))
		buttons.add_child(button)
		column_header_buttons.append(button)
		var marker := Control.new()
		marker.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.add_child(marker)
		marker.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		marker.draw.connect(_draw_arrow.bind(marker))
		_markers.append(marker)
	resized.connect(_layout_columns,CONNECT_DEFERRED)
	_layout_columns()
	_update_headings()

func _layout_columns() -> void:
	var box := table.get_theme_stylebox("panel")
	var left := ceili(box.get_margin(SIDE_LEFT))
	_heading_margin.add_theme_constant_override("margin_left",left)
	var gutter := 16
	for child in table.get_children(true):
		if child is VScrollBar:
			gutter = ceili(child.get_combined_minimum_size().x) + 4
			break
	var usable := maxi(0,floori(table_content_width()) - gutter)
	var minimum := 0
	for width in WIDTHS: minimum += width
	var factor := minf(1.0,float(usable)/minimum)
	for index in Column.size():
		var width := maxi(24,floori(WIDTHS[index] * factor) + (maxi(0,usable-minimum) if index == Column.NAME else 0))
		table.set_column_custom_minimum_width(index,width)
		column_header_buttons[index].custom_minimum_size.x = width
	table.update_minimum_size()

func _draw_arrow(marker: Control) -> void:
	draw_sort_triangle(marker,descending)

func _update_headings() -> void:
	for index in Column.size():
		column_header_buttons[index].set_pressed_no_signal(index == sort_column)
		_markers[index].visible = index == sort_column
	_markers[sort_column].queue_redraw()

func _sort(index: int) -> void:
	descending = not descending if sort_column == index else false
	sort_column = index
	_update_headings()
	_changed()

func setup(registry: RefCounted, player: RefCounted, selected: Node) -> void:
	areas = registry
	control = player
	selection = selected
	_sources.assign([areas.changed,areas.presentation_changed,control.residents_changed])
	for signal_source in _sources: signal_source.connect(_changed)
	for signal_source in [control.work_assignment_changed,control.building_work_area_changed,control.building_registered,control.building_unregistered]:
		signal_source.connect(_assignment_changed)
	selection.selection_changed.connect(_selection_changed)

func _shown() -> void:
	_pressed_id = &""
	if is_visible_in_tree():
		_layout_columns()
		_flush()

func _assignment_changed(_id: Variant) -> void: _changed()
func _changed() -> void:
	_dirty = true
	if not is_visible_in_tree() or _pending: return
	_pending = true
	_flush.call_deferred()

func _flush() -> void:
	_pending = false
	if not _dirty or areas == null or not is_visible_in_tree(): return
	_dirty = false
	refresh_count += 1
	var people := {}
	var places := {}
	for resident in control.get_residents():
		if not resident.work_area_id.is_empty(): people[resident.work_area_id] = people.get(resident.work_area_id,0)+1
	for building in control.get_buildings():
		if not building.work_area_override_id.is_empty() and BuildingArea.supports(building):
			var id: StringName = building.work_area_override_id
			places[id] = places.get(id,0)+1
	for id in rows.keys():
		if areas.get_area(id) == null:
			rows[id].free()
			rows.erase(id)
	var keys := {}
	var visible_rows: Array[TreeItem] = []
	var query := search.text.strip_edges().to_lower()
	for area in areas.all():
		if not rows.has(area.id):
			rows[area.id] = create_list_row(area.id)
			row_creation_count += 1
		var row: TreeItem = rows[area.id]
		var caption: String = area.display_name
		var count: int = area.region.cells.size()
		row.set_icon(Column.NAME, Icons.dot(area.color_index))
		row.set_text(Column.NAME,caption)
		row.set_tooltip_text(Column.NAME,caption)
		row.set_text(Column.AREA,Details.format_area(count) + " м²")
		row.set_text(Column.RESIDENTS,str(people.get(area.id,0)))
		row.set_text(Column.BUILDINGS,str(places.get(area.id,0)))
		row.set_icon(Column.FOCUS,Icons.target())
		row.set_tooltip_text(Column.FOCUS,"Показать на карте")
		for index in range(Column.AREA,Column.size()): row.set_text_alignment(index,HORIZONTAL_ALIGNMENT_CENTER)
		row.visible = query.is_empty() or caption.to_lower().contains(query)
		if row.visible:
			keys[area.id] = [caption.to_lower(),count,people.get(area.id,0),places.get(area.id,0)][sort_column]
			visible_rows.append(row)
	visible_rows.sort_custom(func(a,b):
		var first: StringName = a.get_metadata(0)
		var second: StringName = b.get_metadata(0)
		if keys[first] == keys[second]: return first < second
		return keys[first] > keys[second] if descending else keys[first] < keys[second])
	var previous: TreeItem
	for row in visible_rows:
		if previous != null and previous.get_next() != row: row.move_after(previous)
		previous = row
	empty_label.visible = visible_rows.is_empty()
	empty_label.text = "Областей пока нет." if rows.is_empty() else "Совпадений нет."
	_selection_changed()

func _selection_changed() -> void:
	table.deselect_all()
	if selection == null: return
	var area: RefCounted = selection.selected_work_area
	if area != null and rows.has(area.id) and rows[area.id].visible: rows[area.id].select(0)

func activate_row(id: StringName) -> void:
	if areas.get_area(id) == null: return
	if selection.has_group or selection.selected_resident!=null or selection.selected_building!=null: context_requested.emit(id)
	else: area_selected.emit(id)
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
			if column == Column.FOCUS:
				focus_requested.emit(id)
				_selection_changed()
			else: activate_row(id)
		_pressed_id = &""

func _exit_tree() -> void:
	for source in _sources:
		if source.is_connected(_changed): source.disconnect(_changed)
	if control != null:
		for source in [control.work_assignment_changed,control.building_work_area_changed,control.building_registered,control.building_unregistered]:
			if source.is_connected(_assignment_changed): source.disconnect(_assignment_changed)
	if is_instance_valid(selection) and selection.selection_changed.is_connected(_selection_changed): selection.selection_changed.disconnect(_selection_changed)
	super._exit_tree()
