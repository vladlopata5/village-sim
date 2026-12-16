extends VBoxContainer
## Expanded group card. The selection and profession rules belong to their usual owners.
const Profession = preload("res://scripts/resident_profession.gd")
const Artwork = preload("res://scripts/ui/building_card_style.gd")
const PROMPT := "Сменить профессию"
const ICONS := {
	Profession.Type.PORTER: "storage", Profession.Type.GATHERER: "basket",
	Profession.Type.BUILDER: "home", Profession.Type.LUMBERJACK: "tree",
	Profession.Type.SAWYER: "saw", Profession.Type.MINER: "rock",
	Profession.Type.COOK: "kitchen", Profession.Type.SHEPHERD: "home",
	Profession.Type.WEAVER: "loom", Profession.Type.TAILOR: "needle",
	Profession.Type.FARMER: "wheat", Profession.Type.MILLER: "windmill",
	Profession.Type.CLAY_DIGGER: "clay", Profession.Type.POTTER: "pottery",
	Profession.Type.STONEMASON: "rock"
}
enum Column { NAME, PROFESSION }

var table := Tree.new()
var profession_choice := OptionButton.new()
var _selection: Node
var _control: RefCounted
var _ids: Array = []
var _choice_ids: Array = []
var _sort_column := Column.NAME
var _descending := false
var _refresh_pending := false

func _ready() -> void:
	profession_choice.fit_to_longest_item = false
	profession_choice.clip_text = true
	profession_choice.focus_mode = Control.FOCUS_NONE
	for profession in Profession.Type.values():
		profession_choice.add_item(Profession.display_name(profession),profession)
	profession_choice.get_popup().about_to_popup.connect(_refresh_choice)
	profession_choice.item_selected.connect(_change_profession)
	add_child(profession_choice)
	_reset_choice()
	table.columns = Column.size()
	table.hide_root = true
	table.column_titles_visible = true
	table.size_flags_vertical = Control.SIZE_EXPAND_FILL
	table.scroll_horizontal_enabled = false
	table.mouse_force_pass_scroll_events = false
	table.add_theme_constant_override("icon_max_width", 17)
	for column in Column.values():
		table.set_column_clip_content(column,true)
		table.set_column_custom_minimum_width(column,86)
	table.set_column_expand_ratio(Column.PROFESSION,3)
	table.set_column_expand_ratio(Column.NAME,2)
	table.column_title_clicked.connect(_sort_by)
	table.gui_input.connect(_row_input)
	add_child(table)

func setup(selection: Node, control: RefCounted) -> void:
	_selection = selection
	_control = control

func refresh_group() -> void:
	var ids: Array = _selection.resident_ids if _selection.has_group else []
	if ids == _ids: return
	_ids = ids
	profession_choice.get_popup().hide()
	_reset_choice()
	_rebuild()

func resident_updated(id: String) -> void:
	if id not in _ids or _refresh_pending: return
	_refresh_pending = true
	_rebuild.call_deferred()

func _reset_choice() -> void:
	profession_choice.select(-1)
	profession_choice.text = PROMPT

func _refresh_choice() -> void:
	_choice_ids = _ids.duplicate()
	var menu := profession_choice.get_popup()
	for index in profession_choice.item_count:
		var error: String = _control.group_profession_error(_choice_ids,profession_choice.get_item_id(index))
		profession_choice.set_item_disabled(index,not error.is_empty())
		menu.set_item_tooltip(index,error)

func _change_profession(index: int) -> void:
	if _selection.has_group and _choice_ids == _selection.resident_ids:
		_control.assign_group_profession(_choice_ids,profession_choice.get_item_id(index))
	_reset_choice()

func _sort_by(column: int, button: int) -> void:
	if button != MOUSE_BUTTON_LEFT: return
	_descending = not _descending if _sort_column == column else false
	_sort_column = column
	_rebuild()

func _rebuild() -> void:
	_refresh_pending = false
	for column in Column.values():
		var title := "Имя" if column == Column.NAME else "Профессия"
		if column == _sort_column: title += "  ▼" if _descending else "  ▲"
		table.set_column_title(column,title)
	var people: Array = []
	for id: String in _ids:
		var person: RefCounted = _control.get_resident(id)
		if person != null: people.append(person)
	people.sort_custom(_less)
	table.clear()
	var rows := table.create_item()
	for person in people:
		var row := table.create_item(rows)
		row.set_metadata(Column.NAME,person.id)
		_set_cell(row,Column.NAME,person.resident_name)
		_set_cell(row,Column.PROFESSION,Profession.display_name(person.profession))
		if ICONS.has(person.profession):
			row.set_icon(Column.PROFESSION,Artwork.texture(ICONS[person.profession]))

func _set_cell(row: TreeItem, column: int, caption: String) -> void:
	row.set_text(column,caption)
	row.set_tooltip_text(column,caption)
	row.set_selectable(column,false)

func _less(a: RefCounted, b: RefCounted) -> bool:
	if _sort_column == Column.PROFESSION:
		var comparison := _compare_text(Profession.display_name(a.profession),Profession.display_name(b.profession))
		if comparison != 0: return comparison > 0 if _descending else comparison < 0
	var names := _compare_text(a.resident_name,b.resident_name)
	if names == 0: return a.id < b.id
	return names > 0 if _descending and _sort_column == Column.NAME else names < 0

func _compare_text(a: String, b: String) -> int:
	return a.to_lower().replace("ё","е").naturalnocasecmp_to(b.to_lower().replace("ё","е"))

func _row_input(event: InputEvent) -> void:
	if not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT or event.pressed: return
	var row := table.get_item_at_position(event.position)
	if row == null or not _ids.has(row.get_metadata(Column.NAME)): return
	var person: RefCounted = _control.get_resident(row.get_metadata(Column.NAME))
	if person == null: return
	if event.shift_pressed: _selection.toggle_resident(person)
	else: _selection.select(person)
