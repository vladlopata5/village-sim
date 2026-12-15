extends VBoxContainer
## Work area card. Committed data and the editing preview are displayed separately.
signal focus_requested(center: Vector2)
signal edit_requested(area_id: StringName)
signal delete_requested(area_id: StringName)
signal assign_building_requested(area_id: StringName)
signal assign_resident_requested(area_id: StringName)
signal resident_requested(resident_id: String)
signal building_requested(building_id: StringName)
signal save_requested
signal cancel_requested
signal discard_requested
signal name_requested(label: String)
signal color_requested(index: int)
signal tool_requested(tool: int)
signal brush_requested(amount: int)

const Area = preload("res://scripts/work_area.gd")
const Balance = preload("res://scripts/balance_config.gd")
const Grid = preload("res://scripts/build_grid.gd")
const Tool = preload("res://scripts/world_3d/work_area_tool_3d.gd").Tool
const Icons = preload("res://scripts/ui/work_area_icons.gd")
const Profession = preload("res://scripts/resident_profession.gd")

var selection: Node
var control: RefCounted
var title: Label
var name_editor: LineEdit
var rename_button: Button
var focus_button: Button
var header_content: HBoxContainer
var compact: Label
var size_label: Label
var assignments_label: Label
var buildings_label: Label
var assign_building_button: Button
var assign_resident_button: Button
var delete_button: Button
var _resident_rows: VBoxContainer
var _building_rows: VBoxContainer
var body: ScrollContainer
var editor: ScrollContainer
var editing := false
var is_new := false
var _editing_name := false
var _draft_name := ""
var _draft_palette := 0
var _brush_controls: VBoxContainer
var _brush_label: Label
var _tool_buttons: Array[Button] = []
var _palette: Array[Button] = []
var _draft_size: Label
var _draft_area: Label
var _meter: ProgressBar
var _feedback: Label
var _save: Button
var _cancel: Button
var _actions: HBoxContainer
var _discard: VBoxContainer
var _dot: TextureRect
var refresh_count := 0
var _snapshot: Array = []

func bind_header(header: HBoxContainer) -> void:
	header_content = HBoxContainer.new()
	header_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(header_content)
	header.move_child(header_content, 0)
	_dot = TextureRect.new()
	_dot.custom_minimum_size = Vector2(14,14)
	_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header_content.add_child(_dot)
	title = _label(header_content)
	title.autowrap_mode = TextServer.AUTOWRAP_OFF
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	title.mouse_filter = Control.MOUSE_FILTER_PASS
	name_editor = LineEdit.new()
	name_editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_editor.keep_editing_on_text_submit = true
	name_editor.text_submitted.connect(func(_text): finish_name_edit(true))
	name_editor.focus_exited.connect(finish_name_edit.bind(true))
	header_content.add_child(name_editor)
	name_editor.hide()
	focus_button = _make_button(header_content,"","Показать область на карте",_focus,false)
	focus_button.icon = Icons.target()
	rename_button = _make_button(header_content,"✎","Переименовать область",_start_name_edit,false)
	header_content.hide()

func _ready() -> void:
	compact = _label(self)
	body = _scroll()
	var column := _content(body)
	size_label = _label(column)
	var residents := HBoxContainer.new()
	column.add_child(residents)
	assignments_label = _label(residents)
	assignments_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	assign_resident_button = _action(residents,"＋","Назначить жителя",assign_resident_requested,false)
	_resident_rows = VBoxContainer.new()
	column.add_child(_resident_rows)
	var buildings := HBoxContainer.new()
	column.add_child(buildings)
	buildings_label = _label(buildings)
	buildings_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	assign_building_button = _action(buildings,"＋","Назначить здание",assign_building_requested,false)
	_building_rows = VBoxContainer.new()
	column.add_child(_building_rows)
	delete_button = _action(column,"Удалить область","Удалить область с подтверждением",delete_requested)
	_build_editor()

func _scroll() -> ScrollContainer:
	var result := ScrollContainer.new()
	result.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	result.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(result)
	return result

func _content(scroll: ScrollContainer) -> VBoxContainer:
	var result := VBoxContainer.new()
	result.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(result)
	return result

func _make_button(parent: Container, caption: String, tooltip: String, action: Callable, expand := true) -> Button:
	var button := Button.new()
	button.text = caption
	button.tooltip_text = tooltip
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL if expand else Control.SIZE_FILL
	if not expand: button.custom_minimum_size.x = 30
	button.focus_mode = Control.FOCUS_NONE
	button.pressed.connect(action)
	parent.add_child(button)
	return button

func _build_editor() -> void:
	editor = _scroll()
	var column := _content(editor)
	_label(column).text = "Цвет области"
	var colors := HBoxContainer.new()
	colors.add_theme_constant_override("separation",2)
	column.add_child(colors)
	for index in Area.PALETTE.size():
		var button := _make_button(colors,"",Area.COLOR_NAMES[index],color_requested.emit.bind(index))
		button.icon = Icons.dot(index)
		button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		button.toggle_mode = true
		_palette.append(button)
	_label(column).text = "Инструменты"
	var tools := HBoxContainer.new()
	column.add_child(tools)
	var labels := ["↔", "▣ +", "▣ −"]
	var hints := ["Трансформация — потяните за маркер размера или за центр", "Кисть + — добавляет клетки", "Кисть − — удаляет клетки"]
	for index in Tool.size():
		var button := _make_button(tools, labels[index], hints[index], tool_requested.emit.bind(index))
		button.toggle_mode = true
		_tool_buttons.append(button)
	_brush_controls = VBoxContainer.new()
	column.add_child(_brush_controls)
	_label(_brush_controls).text = "Размер кисти"
	var brush := HBoxContainer.new()
	_brush_controls.add_child(brush)
	_make_button(brush, "−", "Уменьшить кисть · Ctrl + колесо", brush_requested.emit.bind(-1))
	_brush_label = _label(brush)
	_brush_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_brush_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_make_button(brush, "+", "Увеличить кисть · Ctrl + колесо", brush_requested.emit.bind(1))
	_draft_size = _label(column)
	_draft_area = _label(column)
	_meter = ProgressBar.new()
	_meter.show_percentage = false
	_meter.custom_minimum_size.y = 10
	_meter.max_value = Balance.WORK_AREA_MAX_CELLS
	column.add_child(_meter)
	_feedback = _label(column)
	_feedback.add_theme_color_override("font_color", Color("#ffbd97"))
	_actions = HBoxContainer.new()
	column.add_child(_actions)
	_save = _make_button(_actions, "Сохранить", "Применить изменения области", save_requested.emit)
	_cancel = _make_button(_actions, "Отменить", "Отбросить временную копию", cancel_requested.emit)
	_discard = VBoxContainer.new()
	column.add_child(_discard)
	_label(_discard).text = "Несохранённые изменения будут потеряны."
	_make_button(_discard, "Отбросить изменения", "Закрыть редактор", discard_requested.emit)
	_make_button(_discard, "Продолжить редактирование", "", cancel_discard)
	_discard.hide()
	editor.hide()

func update_editor(draft: RefCounted, mode: int, brush: int, message: String, new_area: bool, name: String, palette_index: int) -> void:
	editing = draft != null
	is_new = editing and new_area
	if not editing:
		finish_name_edit(false)
		editor.hide()
		cancel_discard()
		refresh()
		return
	_draft_name = name
	_draft_palette = palette_index
	if editor.visible: _set_header(name,palette_index)
	for index in _palette.size(): _palette[index].set_pressed_no_signal(index == palette_index)
	for index in _tool_buttons.size(): _tool_buttons[index].set_pressed_no_signal(index == mode)
	_brush_controls.visible = mode != Tool.TRANSFORM
	_brush_label.text = "%d × %d кл." % [brush, brush]
	_draft_size.text = format_size(draft.bounds.size)
	_draft_area.text = "Площадь: %s / %s м²" % [format_area(draft.cells.size()), format_area(Balance.WORK_AREA_MAX_CELLS)]
	_meter.value = draft.cells.size()
	_feedback.text = message
	_feedback.visible = not message.is_empty()
	_save.text = "Создать" if is_new else "Сохранить"
	_save.disabled = draft.cells.size() < Balance.WORK_AREA_MIN_CELLS

func _set_header(name: String, palette_index: int) -> void:
	title.text = name
	title.tooltip_text = name
	_dot.texture = Icons.dot(palette_index)

func _start_name_edit() -> void:
	if not editing or _editing_name or confirming_discard(): return
	_editing_name = true
	rename_button.tooltip_text = "Переименовать область"
	name_editor.text = title.text
	title.hide()
	name_editor.show()
	name_editor.grab_focus()
	name_editor.select_all()

func cancel_name_edit() -> bool:
	if not _editing_name: return false
	finish_name_edit(false)
	return true

func finish_name_edit(save: bool) -> void:
	if not _editing_name: return
	_editing_name = false
	var value := name_editor.text.strip_edges()
	name_editor.release_focus()
	name_editor.hide()
	title.show()
	if not save: return
	if Area.valid_name(value): name_requested.emit(value)
	else: rename_button.tooltip_text = "Введите непустое название области"

func prompt_discard() -> void:
	_discard.show()
	_actions.hide()
	editor.ensure_control_visible(_discard)

func confirming_discard() -> bool: return _discard.visible

func cancel_discard() -> void:
	_discard.hide()
	_actions.show()

static func format_area(count: int) -> String:
	return String.num(count * Grid.CELL_SIZE * Grid.CELL_SIZE, 2).trim_suffix(".0")

static func format_size(size: Vector2i) -> String:
	return "Размер: %s × %s м" % [String.num(size.x * Grid.CELL_SIZE, 1).trim_suffix(".0"), String.num(size.y * Grid.CELL_SIZE, 1).trim_suffix(".0")]

func _action(parent: Container, caption: String, tip: String, event: Signal, expand := true) -> Button:
	return _make_button(parent,caption,tip,func():
		var area: RefCounted = selection.selected_work_area
		if area != null and control.work_areas.get_area(area.id) == area: event.emit(area.id),expand)

func _label(parent: Node) -> Label:
	var label := Label.new()
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(label)
	return label

func setup(selected: Node, player: RefCounted) -> void:
	selection = selected
	control = player
	selection.selection_changed.connect(refresh)
	if control.work_areas != null: control.work_areas.changed.connect(refresh)
	if control.work_areas != null: control.work_areas.presentation_changed.connect(refresh)
	control.residents_changed.connect(refresh)
	control.work_assignment_changed.connect(_assignment_changed)
	control.profession_changed.connect(_assignment_changed)
	control.building_work_area_changed.connect(_building_changed)
	control.building_name_changed.connect(_building_changed)
	control.building_unregistered.connect(_building_changed)
	refresh()

func _assignment_changed(_resident_id: String) -> void: refresh()
func _building_changed(_building_id: StringName) -> void: refresh()
func refresh() -> void:
	var area: RefCounted = selection.selected_work_area
	if area == null:
		_snapshot.clear()
		return
	if control.work_areas.get_area(area.id) != area:
		selection.clear()
		return
	if not editing: _set_header(area.display_name,area.color_index)
	var people: Array = control.get_work_area_residents(area.id)
	var buildings: Array = control.get_work_area_buildings(area.id)
	var snapshot: Array = [area.id,area.revision,
		people.map(func(person): return [person.get_instance_id(), person.resident_name, person.profession]),
		buildings.map(func(building): return [building.get_instance_id(), building.display_name])]
	if snapshot == _snapshot: return
	_snapshot = snapshot
	refresh_count += 1
	size_label.text = "Площадь: %s м²" % format_area(area.region.cells.size())
	compact.text = "%s\nЖители: %d · Здания: %d" % [size_label.text, people.size(), buildings.size()]
	assignments_label.text = "Жители: %d" % people.size()
	buildings_label.text = "Здания: %d" % buildings.size()
	for rows in [_resident_rows,_building_rows]:
		for row in rows.get_children():
			rows.remove_child(row)
			row.queue_free()
	for person in people:
		var caption: String = person.resident_name + " · " + Profession.display_name(person.profession)
		_add_assignment_row(_resident_rows,caption,_open_resident.bind(person),_clear_resident.bind(person,area))
	for building in buildings:
		_add_assignment_row(_building_rows,building.display_name,_open_building.bind(building),_clear_building.bind(building,area))

func _add_assignment_row(parent: VBoxContainer, label: String, view: Callable, clear: Callable) -> void:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var link := _make_button(row,label,label,view)
	link.alignment = HORIZONTAL_ALIGNMENT_LEFT
	link.clip_text = true
	link.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	link.flat = true
	_make_button(row,"×","Снять назначение",clear,false)

func _open_resident(person: RefCounted) -> void:
	if control.get_resident(person.id) == person: resident_requested.emit(person.id)

func _open_building(building: RefCounted) -> void:
	if control.get_building(building.id) == building: building_requested.emit(building.id)

func _clear_resident(person: RefCounted, area: RefCounted) -> void:
	if selection.selected_work_area == area and control.get_resident(person.id) == person and person.work_area_id == area.id:
		control.clear_work_assignment(person.id)

func _clear_building(building: RefCounted, area: RefCounted) -> void:
	if selection.selected_work_area == area and control.get_building(building.id) == building and building.work_area_override_id == area.id:
		control.reset_building_work_area(building.id)

func apply_presentation(visible_area: bool, expanded: bool, tab: StringName) -> void:
	header_content.visible = visible_area
	var show_edit := visible_area and expanded and tab == &"edit" and editing
	if show_edit: _set_header(_draft_name,_draft_palette)
	else:
		finish_name_edit(true)
		if visible_area and selection.selected_work_area != null:
			_set_header(selection.selected_work_area.display_name,selection.selected_work_area.color_index)
	focus_button.visible = visible_area and not show_edit
	rename_button.visible = show_edit
	compact.visible = visible_area and not expanded and not is_new
	body.visible = visible_area and expanded and tab == &"info"
	editor.visible = show_edit

func _focus() -> void:
	var area: RefCounted = selection.selected_work_area
	if area != null and control.work_areas.get_area(area.id) == area: focus_requested.emit(area.center)

func _exit_tree() -> void:
	if is_instance_valid(selection) and selection.selection_changed.is_connected(refresh): selection.selection_changed.disconnect(refresh)
	if control != null:
		if control.work_areas != null and control.work_areas.changed.is_connected(refresh): control.work_areas.changed.disconnect(refresh)
		if control.work_areas != null and control.work_areas.presentation_changed.is_connected(refresh): control.work_areas.presentation_changed.disconnect(refresh)
		if control.residents_changed.is_connected(refresh): control.residents_changed.disconnect(refresh)
		for source in [control.work_assignment_changed,control.profession_changed]:
			if source.is_connected(_assignment_changed): source.disconnect(_assignment_changed)
		for source in [control.building_work_area_changed,control.building_unregistered,control.building_name_changed]:
			if source.is_connected(_building_changed): source.disconnect(_building_changed)
