extends VBoxContainer
## A catalogue chooses existing tools. It neither places nor purchases buildings.
signal definition_selected(definition: RefCounted)
signal road_selected
const Data = preload("res://scripts/ui/construction_catalog_data.gd")
const Style = preload("res://scripts/ui/building_card_style.gd")
const TILE_SIZE := Vector2(112,82)
const NEW_COLOR := Color("#ffc981")
var _new_types := {}
var unlocks = preload("res://scripts/building_unlocks.gd").new()
func bind_unlocks(state: RefCounted) -> void:
	if unlocks.unlocked.is_connected(_unlocked):unlocks.unlocked.disconnect(_unlocked)
	if unlocks != state: _new_types.clear()
	unlocks=state;unlocks.unlocked.connect(_unlocked)
	if is_node_ready():select_category(category_id)
func _unlocked(type: int) -> void:
	if type not in unlocks.INITIAL: _new_types[type] = true
	if is_node_ready(): _apply_category()
var categories: Array = Data.categories()
var category_id: StringName = &"extraction"
var category_buttons: Dictionary = {}
var tiles: Dictionary = {}
var entries: Dictionary = {}
var _categories: HBoxContainer
var _scroll: ScrollContainer
var _grid: GridContainer
func _ready() -> void:
	_categories = HBoxContainer.new()
	add_child(_categories)
	for category in categories:
		var button := Button.new()
		button.theme_type_variation = &"GreenTab"
		button.text = category.title
		button.add_theme_font_size_override("font_size", 14)
		button.toggle_mode = true
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(select_category.bind(category.id))
		_categories.add_child(button)
		category_buttons[category.id] = button
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_RESERVE
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.mouse_force_pass_scroll_events = false
	add_child(_scroll)
	_grid = GridContainer.new()
	_grid.columns = 6
	_scroll.resized.connect(_layout_grid)
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_grid)
	for category in categories:
		for entry in category.entries:
			entries[entry.id] = entry
			var tile := Button.new()
			tile.theme_type_variation = &"GreenTab"
			tile.custom_minimum_size = TILE_SIZE
			tile.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			tile.focus_mode = Control.FOCUS_NONE
			tile.toggle_mode = true
			tile.pressed.connect(_activate.bind(entry.id))
			tile.set_meta("category",category.id)
			_grid.add_child(tile)
			var column := VBoxContainer.new()
			column.name="Content"
			tile.add_child(column)
			column.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			column.offset_left=6; column.offset_right=-6
			column.offset_top=4; column.offset_bottom=-3
			column.add_theme_constant_override("separation", 1)
			column.mouse_filter=Control.MOUSE_FILTER_IGNORE
			var icon := TextureRect.new()
			icon.name="Icon"
			icon.texture=load("res://assets/ui/catalog/%s.svg" % entry.icon)
			icon.expand_mode=TextureRect.EXPAND_IGNORE_SIZE
			icon.stretch_mode=TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			icon.custom_minimum_size=Vector2(20,20)
			icon.mouse_filter=Control.MOUSE_FILTER_IGNORE
			column.add_child(icon)
			var title := Label.new()
			title.name="Title"
			title.text=entry.name
			title.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
			title.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
			title.size_flags_vertical=Control.SIZE_EXPAND_FILL
			title.add_theme_font_size_override("font_size",12)
			title.add_theme_constant_override("line_spacing",0)
			title.mouse_filter=Control.MOUSE_FILTER_IGNORE
			column.add_child(title)
			var cost := HBoxContainer.new()
			cost.name = "Cost"
			cost.alignment = BoxContainer.ALIGNMENT_CENTER
			cost.add_theme_constant_override("separation",2)
			cost.mouse_filter = Control.MOUSE_FILTER_IGNORE
			column.add_child(cost)
			Style.construction_cost(cost,entry.definition.construction_requirements)
			var badge := Label.new()
			badge.name = "New"
			badge.text = "●"
			badge.add_theme_color_override("font_color",NEW_COLOR)
			badge.add_theme_font_size_override("font_size",12)
			badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
			tile.add_child(badge)
			badge.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
			badge.offset_left = -16
			badge.hide()
			tiles[entry.id]=tile
	select_category(category_id)
func select_category(id: StringName) -> void:
	if not category_buttons.has(id): return
	if category_id != id: _scroll.scroll_vertical = 0
	category_id = id
	_apply_category()

func _layout_grid() -> void:
	var gap := _grid.get_theme_constant("h_separation")
	_grid.columns = clampi(floori((_scroll.size.x + gap) / (TILE_SIZE.x + gap)),1,8)

func _apply_category() -> void:
	var marked := {}
	for entry_id in tiles:
		var tile: Button = tiles[entry_id]
		var type: int = entries[entry_id].definition.type
		var category: StringName = tile.get_meta("category")
		tile.visible = category == category_id and unlocks.is_unlocked(type)
		tile.get_node("New").visible = _new_types.has(type)
		if _new_types.has(type): marked[category] = true
	for category in categories:
		var button: Button = category_buttons[category.id]
		button.set_pressed_no_signal(category.id == category_id)
		button.text = category.title + (" •" if marked.has(category.id) else "")
func _activate(id: StringName) -> void:
	var entry: Dictionary=entries[id]
	if not unlocks.is_unlocked(entry.definition.type):return
	if _new_types.erase(entry.definition.type): _apply_category()
	if entry.action==&"building": definition_selected.emit(entry.definition)
	else: road_selected.emit()
func sync_tool(definition: RefCounted, road_active: bool) -> void:
	for id in entries:
		var entry: Dictionary=entries[id]
		tiles[id].set_pressed_no_signal(entry.get("definition")==definition if entry.action==&"building" else road_active)
func description(definition: RefCounted) -> String:
	for entry in entries.values():
		if entry.action==&"building" and entry.definition.type==definition.type: return entry.description
	return ""
func tile_for_type(type: int) -> Button:
	return tiles.get(StringName("building_%d" % type))
