extends PanelContainer
# Presentation counters for focused UI diagnostics; never used by simulation.
var refresh_count := 0
@export var close_path: NodePath
var clock: Node
var _refresh_elapsed := 0.0
func _widget(id: String) -> Node:
	return get_node(close_path) if id == "Close" else get_node("%" + id)

## Presents the selected instance; quota commands use PlayerControl and container rules.
const Selection = preload("res://scripts/resident_selection.gd")
const Instance = preload("res://scripts/building_instance.gd")
const Types = preload("res://scripts/building_type.gd")
const ResourceType = preload("res://scripts/resource_type.gd")
const Categories = preload("res://scripts/resource_category.gd")
const Balance = preload("res://scripts/balance_config.gd")
const Style = preload("res://scripts/ui/building_card_style.gd")
const Profession = preload("res://scripts/resident_profession.gd")
const Purpose = preload("res://scripts/building_slot_purpose.gd").Type
const Activity = preload("res://scripts/resident_activity.gd").Type
const ROLE_ICONS := {
	Profession.Type.PORTER:"storage", Profession.Type.SAWYER:"saw", Profession.Type.COOK:"kitchen",
	Profession.Type.GATHERER:"basket", Profession.Type.LUMBERJACK:"tree", Profession.Type.MINER:"rock",
	Profession.Type.CLAY_DIGGER:"clay", Profession.Type.POTTER:"pottery", Profession.Type.FARMER:"wheat",
	Profession.Type.MILLER:"windmill", Profession.Type.WEAVER:"loom", Profession.Type.TAILOR:"needle",
}
const Batch = preload("res://scripts/production_batch.gd")
const Supply = preload("res://scripts/production_supply.gd")
const RecipeView = preload("res://scripts/ui/production_recipe_view.gd")
var farm_stock_section: VBoxContainer
var farm_stock_editor: LineEdit
var farm_stock_feedback: Label
var _stock_dirty:=false
var _stock_id: StringName
var consumable_rows: Dictionary = {}
var consumable_section: VBoxContainer
var recipe_views: Dictionary = {}
var _recipe_ids: Array = []
var _control: RefCounted
@onready var housing_section: VBoxContainer = _widget("Housing")
@onready var housing_count: Label = _widget("HousingCount")
var _selection: Selection
var _building: Instance
var _materials_snapshot: Array = []
var _buffer_snapshot: Array = []
var _recipe_targets := {}
var _meters := {}
var _construction_confirmation: HBoxContainer
var _confirm_demolition := false
var _allocated_bar: ProgressBar
signal settlement_management_requested
signal staffing_requested(profession: int)
signal household_requested(household_id: StringName)
var household_views: Dictionary = {} # Stable household ID -> local presentation only.
signal work_area_requested(building_id: StringName)
const BuildingArea = preload("res://scripts/building_work_area.gd")
var work_area_section: VBoxContainer
var work_area_label: Label
var assign_area_button: Button
var reset_area_button: Button
var staffing_buttons: Dictionary = {}
var structural_progress: ProgressBar
var management_button: Button
var storage_rows: Dictionary = {}
var _quota_dirty: Dictionary = {}
@onready var name_label: Label = _widget("Name")
@onready var name_editor: LineEdit = _widget("ProperName")
@onready var rename_button: Button = _widget("Rename")
var _renaming_building: RefCounted
@onready var resources_label: Label = _widget("Resources")
@onready var production_section: VBoxContainer = _widget("Production")
@onready var production_label: Label = _widget("Progress")
@onready var construction_section: VBoxContainer = _widget("Construction")
@onready var construction_materials: VBoxContainer = _widget("Materials")
@onready var construction_builders: Label = _widget("Builders")
@onready var close_button: Button = _widget("Close")
func _ready() -> void:
	hide()
	rename_button.pressed.connect(_start_name_edit)
	name_editor.text_submitted.connect(func(_text): _finish_name_edit(true))
	name_editor.focus_exited.connect(_finish_name_edit.bind(true))
	structural_progress = Style.bar()
	_widget("Meters").add_child(structural_progress)
	for key in [&"housing", &"input", &"output", &"storage"]:
		var row := VBoxContainer.new()
		var caption := Style.label("", 12)
		var meter := Style.bar()
		row.add_child(caption)
		row.add_child(meter)
		_widget("Meters").add_child(row)
		_meters[key] = {"row": row, "caption": caption, "bar": meter}
	_allocated_bar = Style.bar()
	_widget("Storage").add_child(_allocated_bar)
	_widget("Storage").move_child(_allocated_bar, 1)
	_widget("Storage").move_child(_widget("StorageError"), 3)
	_widget("UsedOnly").toggled.connect(func(_pressed): _refresh_storage())
	_widget("Demolish").pressed.connect(_request_direction)
	_construction_confirmation = HBoxContainer.new()
	_widget("Actions").add_child(_construction_confirmation)
	var confirm := Style.action("Подтвердить", "Подтвердить разборку здания или проекта")
	var back := Style.action("Назад", "Оставить здание как есть")
	_construction_confirmation.add_child(confirm)
	_construction_confirmation.add_child(back)
	confirm.pressed.connect(_change_construction_direction)
	back.pressed.connect(func(): _confirm_demolition = false; _refresh_construction_command())
	_construction_confirmation.hide()
	_setup_storage_rows()
	_setup_stock_target()
	consumable_section=VBoxContainer.new()
	_info_body().add_child(consumable_section)
	_setup_work_area()
	management_button = Button.new()
	management_button.text = "Управление поселением"
	_info_body().add_child(management_button)
	_info_body().move_child(management_button, _widget("Actions").get_index())
	_info_body().move_child(_widget("Actions"), -1)
	management_button.pressed.connect(func(): settlement_management_requested.emit())
func bind_selection(selection: Selection) -> void:
	if _selection != null and _selection.selection_changed.is_connected(_on_selection_changed): _selection.selection_changed.disconnect(_on_selection_changed)
	_selection = selection
	_selection.selection_changed.connect(_on_selection_changed)
	_on_selection_changed()
func _on_selection_changed() -> void:
	_finish_name_edit(true)
	rename_button.tooltip_text = "Переименовать здание"
	_confirm_upgrade_id=&""
	_stock_dirty = false
	_confirm_demolition = false
	_disconnect_building()
	_clear_recipe_views()
	_quota_dirty.clear()
	for row in storage_rows.values():
		row.editor.release_focus()
		row.expand.set_pressed_no_signal(false)
		row.contents.hide()
		row.expand.text = "▸ " + Categories.display_name(storage_rows.find_key(row))
	_widget("StorageError").hide()
	_widget("StorageError").text = ""
	for row in consumable_rows.values():row.box.free()
	consumable_rows.clear()
	_building = _selection.selected_building
	for id in _recipe_targets.keys():
		if _recipe_targets[id].source.get_ref() == null: _recipe_targets.erase(id)
	_clear_household_views()
	_presented_tabs.clear()
	_materials_snapshot = [null]
	_buffer_snapshot = [null]
	_people_snapshot = [null]
	if _building != null:
		_building.construction_changed.connect(_refresh)
		_building.display_name_changed.connect(_refresh_title)
		_building.production_changed.connect(_refresh_recipes)
	if _building != null and _building.resources != null:
		_building.resources.changed.connect(_on_resources_changed)
		_building.resources.reservations_changed.connect(_on_reservations_changed)
		_building.resources.quotas_changed.connect(_refresh)
	_widget("Scroll").scroll_vertical = 0
	_refresh()
func _on_resources_changed(_resource: ResourceType.Type, _amount: int) -> void: _refresh()
func _on_reservations_changed(_resource: ResourceType.Type) -> void: _refresh()
func _process(delta: float) -> void:
	# Same live-data pattern as ResidentCard; no node/list rebuilding per frame.
	if not is_visible_in_tree(): return
	_refresh_elapsed += delta
	if _refresh_elapsed < 0.25: return
	_refresh_elapsed = 0.0
	_refresh()
func _refresh() -> void:
	refresh_count += 1
	_refresh_recipes()
	_refresh_consumables()
	_refresh_work_area()
	_refresh_construction_command()
	_refresh_upgrade()
	management_button.visible = _building != null and _building.is_built() and _building.type == Types.Type.TOWN_CENTER
	if _building == null: return
	_refresh_title()
	_refresh_image()
	var built := _building.is_built()
	var producers: Array = _control.get_production_workers(_building.id) if built and _control != null else []
	var porters: Array = _control.get_porters(_building.id) if built and _control != null else []
	var visitors: Array = visitors_provider.call(_building.id) if built and visitors_provider.is_valid() else []
	var natural: PackedStringArray = natural_progress_provider.call(_building.id) if built and _building.definition.worker_profession in [Profession.Type.LUMBERJACK, Profession.Type.MINER, Profession.Type.CLAY_DIGGER] and natural_progress_provider.is_valid() else PackedStringArray()
	_widget("NaturalProgress").text = "\n".join(natural)
	_widget("NaturalProgress").visible = not natural.is_empty()
	_refresh_construction()
	_refresh_housing()
	var groups := _buffer_groups()
	_refresh_overview(producers, porters, visitors, not natural.is_empty(), groups)
	_refresh_buffers(groups)
	_refresh_storage()
	_refresh_people(producers, porters, visitors)
	var tabs := available_tabs()
	if tabs != _presented_tabs:
		_presented_tabs = tabs
		presentation_changed.emit()

func _refresh_title() -> void:
	if _building == null: return
	name_label.text = _building.display_name if _building.proper_name.is_empty() else "%s\n«%s»" % [_building.type_and_level(), _building.proper_name]
	name_label.tooltip_text = _building.display_name

func _start_name_edit() -> void:
	if _building == null or _control == null or _renaming_building != null: return
	if _control.get_building(_building.id) != _building: return
	_renaming_building = _building
	rename_button.tooltip_text = "Переименовать здание"
	rename_button.disabled = true
	name_editor.text = _building.proper_name
	name_label.hide()
	name_editor.show()
	name_editor.grab_focus()
	name_editor.select_all()

func cancel_name_edit() -> bool:
	if _renaming_building == null: return false
	_finish_name_edit(false)
	return true

func _finish_name_edit(save: bool) -> void:
	var building := _renaming_building
	if building == null: return
	_renaming_building = null
	var name := name_editor.text.strip_edges()
	name_editor.release_focus()
	name_editor.hide()
	name_label.show()
	rename_button.disabled = false
	if save and _control.get_building(building.id) == building:
		if name.is_empty():
			rename_button.tooltip_text = "Введите непустое имя здания"
		elif not _control.rename_building(building.id, name):
			rename_button.tooltip_text = "Это имя уже занято"

func _refresh_image() -> void:
	if _image_type == _building.type: return
	_image_type = _building.type
	var icon := "home"
	for category in preload("res://scripts/ui/construction_catalog_data.gd").categories():
		for entry in category.entries:
			if entry.action == &"building" and entry.definition.type == _image_type:
				icon = entry.icon
	_widget("Image").texture = Style.texture(icon)

func _refresh_construction() -> void:
	var constructing := not _building.is_built()
	construction_section.visible = constructing
	structural_progress.visible = constructing
	if not constructing: _widget("MiniMaterials").hide()
	if not constructing: return
	var plan := _building.construction_definition()
	var ratio := _building.get_construction_progress_ratio()
	Style.update_bar(structural_progress, ratio, Style.BLUE, "%s · %.0f%%" % [_building.work_status(), ratio * 100])
	construction_builders.text = "Строители: %d / %d" % [_building.active_builder_ids.size(), plan.max_builders]
	var materials: Array = []
	var restoration := _building.previously_built and not _building.is_upgrading()
	if not restoration:
		for resource in plan.construction_requirements:
			materials.append([resource, _building.get_delivered_amount(resource), plan.construction_requirements[resource]])
	var snapshot := [restoration, materials]
	_widget("MiniMaterials").visible = not materials.is_empty()
	if snapshot == _materials_snapshot: return
	_materials_snapshot = snapshot
	Style.clear(construction_materials)
	Style.clear(_widget("MiniMaterials"))
	if restoration:
		construction_materials.add_child(Style.label("Материалы остаются в конструкции."))
	elif not materials.is_empty():
		construction_materials.add_child(Style.label("Материалы"))
	for item in materials:
		var caption := "%d / %d" % [item[1], item[2]]
		var tint := Style.BAD if item[1] == 0 else (Style.GOOD if item[1] >= item[2] else Style.WARN)
		for compact in [true, false]:
			var row := Style.resource_row(item[0], caption, compact)
			row.get_child(1).add_theme_color_override("font_color", tint)
			var target: Node = _widget("MiniMaterials") if compact else construction_materials
			target.add_child(row)

func _set_meter(key: StringName, amount: int, capacity: int, caption: String, reversed: bool = false) -> void:
	var meter: Dictionary = _meters[key]
	meter.row.visible = capacity > 0
	if capacity <= 0: return
	var ratio := float(amount) / capacity
	var color := Style.BLUE
	if key == &"input":
		color = Style.BAD if amount == 0 else (Style.GOOD if ratio >= 0.8 else Style.WARN)
	elif reversed:
		color = Style.BAD if ratio >= 1 else (Style.WARN if ratio >= 0.8 else Style.GOOD)
	meter.caption.text = caption
	Style.update_bar(meter.bar, ratio, color, "%s · %d / %d" % [caption, amount, capacity])
	if key == &"input" and amount == 0:
		meter.bar.get_theme_stylebox("background").bg_color = Style.BAD.darkened(0.45)
	else:
		meter.bar.get_theme_stylebox("background").bg_color = Style.TRACK

func _buffer_groups() -> Dictionary:
	var groups := {&"input": [], &"output": [], &"storage": []}
	if _building.definition.is_storage or not _building.is_built(): return groups
	var definition := _building.definition
	for resource in ResourceType.Type.values():
		if _building.resources.get_capacity(resource) <= 0: continue
		var input := definition.production_recipes.any(func(recipe): return recipe.inputs.has(resource))
		var output: bool = resource in definition.internal_resources or definition.production_recipes.any(func(recipe): return recipe.outputs.has(resource) or recipe.optional_outputs.has(resource))
		if input: groups.input.append(resource)
		if output: groups.output.append(resource)
		if not input and not output: groups.storage.append(resource)
	return groups

func _buffer_amounts(resources: Array) -> Vector2i:
	var totals := Vector2i.ZERO
	for resource in resources:
		totals.x += _building.resources.get_amount(resource)
		totals.y += _building.resources.get_capacity(resource)
	return totals

func _refresh_overview(producers: Array, porters: Array, visitors: Array, active_natural: bool, groups: Dictionary) -> void:
	var definition := _building.definition
	var built := _building.is_built()
	var status := ""
	var counts := PackedStringArray()
	if not built:
		status = _building.work_status()
		if _building.work_paused: status += " · Приостановлено"
		counts.append(construction_builders.text)
	elif definition.worker_profession != Profession.Type.NONE:
		status = _production_status(producers, active_natural, groups.output)
		counts.append("Работники: %d / %s" % [producers.size(), str(definition.worker_capacity) if definition.worker_capacity > 0 else "∞"])
	if built and definition.visitor_capacity > 0:
		var seats := visitors.filter(func(entry): return entry.purpose == Purpose.VISITOR).size()
		counts.append("Места: %d / %d" % [seats, definition.visitor_capacity])
	if built and definition.porter_capacity > 0:
		counts.append("Носильщики: %d / %d" % [porters.size(), definition.porter_capacity])
	if built and _building.animal_housing != null:
		counts.append("Животные: %d / %d" % [_building.animal_housing.count(), definition.animal_capacity])
	_widget("Summary").text = status
	_widget("Summary").visible = not status.is_empty()
	_widget("StaffSummary").text = "   ·   ".join(counts)
	_widget("StaffSummary").visible = not counts.is_empty()
	for key in [&"input", &"output"]:
		var totals := _buffer_amounts(groups[key])
		_set_meter(key, totals.x, totals.y, "Сырьё" if key == &"input" else "Продукция", key == &"output")
	var storage := _buffer_amounts(groups.storage)
	if built and _building.resources.is_warehouse():
		storage = Vector2i(_building.resources.get_total_amount(), _building.resources.shared_capacity)
		var incoming := _building.resources.get_total_reserved_in()
		_set_meter(&"storage", storage.x, storage.y, "Склад: %d / %d  ·  В пути: %d" % [storage.x, storage.y, incoming])
	else:
		_set_meter(&"storage", storage.x, storage.y, "Запасы: %d / %d" % [storage.x, storage.y])

func _production_status(producers: Array, active_natural: bool, outputs: Array) -> String:
	if _building.work_paused: return "Приостановлено"
	var batches := _building.production_batches
	if batches.any(func(batch): return batch.state == Batch.State.RUNNING): return "Работает"
	if batches.any(func(batch): return batch.state == Batch.State.PAUSED): return "Приостановлено"
	var recipes := _building.definition.production_recipes
	if recipes.is_empty():
		if producers.is_empty(): return "Ожидает работников"
		for person in producers:
			if person.activity == Activity.WORKING: return "Работает"
		if active_natural: return "Ожидает работников"
		if not outputs.is_empty() and outputs.all(func(resource): return _building.resources.get_available_free_capacity(resource) <= 0): return "Склад заполнен"
		return "Нет задач"
	if not _building.select_production_work().is_empty() or batches.any(func(batch): return batch.state in [Batch.State.PREPARING, Batch.State.READY]):
		return "Ожидает работников"
	var output_full := false
	for recipe in recipes:
		match _building.supply.availability(recipe.id):
			Supply.Availability.AVAILABLE: return "Ожидает сырьё" if not producers.is_empty() else "Ожидает работников"
			Supply.Availability.OUTPUT_FULL: output_full = true
	if output_full: return "Склад заполнен"
	return "Нет задач"

func _refresh_buffers(groups: Dictionary) -> void:
	var built := _building.is_built()
	var snapshot := []
	for key in groups:
		for resource in groups[key]:
			snapshot.append([key, resource, _building.resources.get_amount(resource), _building.resources.get_capacity(resource)])
	var buffers: VBoxContainer = _widget("Buffers")
	if snapshot != _buffer_snapshot:
		_buffer_snapshot = snapshot
		Style.clear(buffers)
		for key in groups:
			if groups[key].is_empty(): continue
			buffers.add_child(Style.label({&"input": "Сырьё", &"output": "Продукция", &"storage": "Запасы"}[key]))
			for entry in snapshot:
				if entry[0] == key:
					buffers.add_child(Style.resource_row(entry[1], str(entry[2]) if _building.resources.is_warehouse() else "%d / %d" % [entry[2], entry[3]]))
	buffers.visible = built and not snapshot.is_empty()
	resources_label.visible = built and _building.type == Types.Type.WELL
	if resources_label.visible: resources_label.text = "Источник воды · запас неограничен"
	var outputs := PackedStringArray()
	if built and _building.definition.production_recipes.is_empty():
		for resource in _building.definition.internal_resources:
			outputs.append(Style.resource_name(resource))
	_widget("Recipe").text = "Добывает " + ", ".join(outputs)
	_widget("Recipe").visible = not outputs.is_empty()
	production_section.visible = built and _building.type == Types.Type.GATHERER_HUT
	if production_section.visible:
		production_label.text = "По одному грибу за рейс • сбор %d мин • разгрузка %d мин" % [Balance.RESOURCE_LOADING_MINUTES, Balance.RESOURCE_UNLOADING_MINUTES]

func bind_control(control: RefCounted) -> void:
	if _control != null and _control.household_changed.is_connected(_on_household_changed): _control.household_changed.disconnect(_on_household_changed)
	_disconnect_work_area()
	_control = control
	_control.household_changed.connect(_on_household_changed)
	_control.building_work_area_changed.connect(_building_area_changed)
	if _control.work_areas != null:
		_control.work_areas.changed.connect(_refresh_work_area)
		_control.work_areas.presentation_changed.connect(_refresh_work_area)
	_refresh_work_area()
	_refresh_housing()
	_clear_recipe_views()
	_refresh_recipes()

func _setup_work_area() -> void:
	work_area_section = VBoxContainer.new()
	_info_body().add_child(work_area_section)
	_info_body().move_child(work_area_section,0)
	work_area_label = Label.new()
	work_area_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	work_area_section.add_child(work_area_label)
	assign_area_button = Button.new()
	assign_area_button.text = "Назначить область"
	assign_area_button.pressed.connect(func():
		if _building != null: work_area_requested.emit(_building.id))
	work_area_section.add_child(assign_area_button)
	reset_area_button = Button.new()
	reset_area_button.text = "Вернуть стандартную"
	reset_area_button.pressed.connect(func():
		if _building != null and _control != null and _control.get_building(_building.id)==_building: _control.reset_building_work_area(_building.id))
	work_area_section.add_child(reset_area_button)
	work_area_section.hide()
func _building_area_changed(id: StringName) -> void:
	if _building != null and _building.id==id: _refresh_work_area()
func _refresh_work_area() -> void:
	if work_area_section == null: return
	work_area_section.visible = _control != null and BuildingArea.supports(_building) and _control.get_building(_building.id)==_building
	if not work_area_section.visible: return
	var area: RefCounted = _control.work_areas.get_area(_building.work_area_override_id) if _control.work_areas != null else null
	reset_area_button.visible = area != null
	work_area_label.text = "Рабочая область: Пользовательская\n%s\nID: %s" % [area.display_name,area.id] if area != null else "Рабочая область: Стандартная\nРадиус: %.1f мировых единиц" % _building.definition.work_radius
func _disconnect_work_area() -> void:
	if _control == null: return
	if _control.building_work_area_changed.is_connected(_building_area_changed): _control.building_work_area_changed.disconnect(_building_area_changed)
	if _control.work_areas != null:
		for source in [_control.work_areas.changed,_control.work_areas.presentation_changed]:
			if source.is_connected(_refresh_work_area): source.disconnect(_refresh_work_area)

func _on_household_changed(_resident_id: String, previous: StringName, current: StringName) -> void:
	if _building != null and (_building.get_household(previous)!=null or _building.get_household(current)!=null):
		_refresh_housing()

func _clear_household_views() -> void:
	for view in household_views.values():
		view.body.get_parent().remove_child(view.body)
		view.body.queue_free()
	household_views.clear()
	staffing_buttons.erase(&"home")
func _refresh_housing() -> void:
	housing_section.visible = _control != null and _control.is_housing_target(_building)
	var units: Array = _building.households if housing_section.visible else []
	for id in household_views.keys():
		if units.has(household_views[id].unit): continue
		var body: VBoxContainer = household_views[id].body
		body.get_parent().remove_child(body)
		body.queue_free()
		household_views.erase(id)
	staffing_buttons.erase(&"home")
	housing_count.visible = housing_section.visible and _building.is_built()
	if not housing_section.visible:
		_set_meter(&"housing", 0, 0, "")
		return
	var occupants: Array = _control.get_home_occupants(_building.id)
	var capacity := _building.housing_capacity()
	housing_count.text = "Жильцы: %d / %d  ·  Хозяйства: %d" % [occupants.size(), capacity, units.size()]
	_set_meter(&"housing", occupants.size(), capacity if _building.is_built() else 0, "Заселённость")
	for unit in units:
		if not household_views.has(unit.id):
			var body := VBoxContainer.new()
			housing_section.add_child(body)
			var title := Style.action("", "Показать или скрыть жильцов")
			title.toggle_mode = true
			title.alignment = HORIZONTAL_ALIGNMENT_LEFT
			body.add_child(title)
			var details := VBoxContainer.new()
			body.add_child(details)
			details.hide()
			title.toggled.connect(_fold_household.bind(unit.id, details))
			var places := VBoxContainer.new()
			details.add_child(places)
			var vacancy := HBoxContainer.new()
			details.add_child(vacancy)
			var vacancy_text := Style.label()
			vacancy_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			vacancy.add_child(vacancy_text)
			var add := Style.action("+", "Поселить жителя")
			vacancy.add_child(add)
			add.pressed.connect(_request_household.bind(unit.id, weakref(unit), weakref(body)))
			household_views[unit.id] = {"body":body, "title":title, "places":places, "button":add,
				"vacancy":vacancy, "vacancy_text":vacancy_text, "details":details, "unit":unit, "snapshot":[null]}
		var view: Dictionary = household_views[unit.id]
		var residents: Array = occupants.filter(func(person): return person.household_id == unit.id)
		var free: int = unit.capacity - residents.size()
		view.title.text = "%s Хозяйство №%d     %d / %d" % ["▾" if view.title.button_pressed else "▸", unit.local_index, residents.size(), unit.capacity]
		view.vacancy.visible = free > 0
		view.vacancy_text.text = "Свободно: %d" % free
		view.button.disabled = _building.removal_started or _building.is_upgrading()
		view.button.tooltip_text = "Заселение приостановлено до конца улучшения" if _building.is_upgrading() else "Поселить жителя"
		if units.size() == 1: staffing_buttons[&"home"] = view.button
		var snapshot: Array = residents.map(func(person): return [person.get_instance_id(), person.resident_name])
		if snapshot == view.snapshot: continue
		view.snapshot = snapshot
		Style.clear(view.places)
		for person in residents:
			var row := _add_person(view.places, person)
			var clear := Style.action("×", "Выселить")
			row.add_child(clear)
			clear.pressed.connect(_clear_household_person.bind(person.id, unit.id, weakref(person), weakref(row)))

func _fold_household(open: bool, id: StringName, details: VBoxContainer) -> void:
	details.visible = open
	var view: Dictionary = household_views.get(id, {})
	if not view.is_empty():
		view.title.text = ("▾" if open else "▸") + view.title.text.substr(1)
	presentation_changed.emit()

func show_household(id: StringName) -> void:
	if household_views.has(id): household_views[id].title.button_pressed = true

func household_open(id: StringName) -> bool:
	return household_views.has(id) and household_views[id].details.is_visible_in_tree()

func open_household_id() -> StringName:
	var opened := household_views.keys().filter(household_open)
	return opened[0] if opened.size() == 1 else &""

func _request_household(id: StringName, identity: WeakRef, body: WeakRef) -> void:
	if _building == null or _control == null or not household_open(id): return
	if _control.get_household(id)!=identity.get_ref() or household_views[id].body!=body.get_ref():return
	if _control.get_household_home(id)!=_building or not _control.is_housing_target(_building) or _building.removal_started or _building.is_upgrading():return
	household_requested.emit(id)
func _clear_household_person(id: String, household_id: StringName, identity: WeakRef, row: WeakRef) -> void:
	var person: RefCounted=_control.get_resident(id)
	var widget: Node=row.get_ref()
	if person==null or person!=identity.get_ref() or person.household_id!=household_id:return
	if not household_views.has(household_id) or widget==null or widget.get_parent()!=household_views[household_id].places:return
	if _control.get_household_home(household_id)!=_building:return
	_control.clear_household(id)
signal presentation_changed
var _presented_tabs: Array[StringName] = []
var visitors_provider: Callable
var natural_progress_provider: Callable
var _people_snapshot: Array = []
var people_rebuild_count := 0
var _image_type := -1

func _info_body() -> VBoxContainer:
	return _widget("Info")

func available_tabs() -> Array[StringName]:
	var result: Array[StringName] = [&"info"]
	if _building != null and _building.is_built():
		if _building.definition.is_storage: result.append(&"storage")
		elif not _building.definition.production_recipes.is_empty() or _building.stock_targets().has(ResourceType.Type.WHEAT):
			result.append(&"production")
	return result

func apply_presentation(expanded: bool, tab: StringName) -> void:
	_widget("BuildingTabs").visible = expanded and available_tabs().size() > 1
	_widget("Scroll").visible = expanded
	_widget("Info").visible = tab == &"info"
	_widget("ProductionTab").visible = tab == &"production"
	_widget("Storage").visible = tab == &"storage"
	if (not expanded or tab != &"info") and _confirm_demolition:
		_confirm_demolition = false
		_refresh_construction_command()

func _setup_storage_rows() -> void:
	for category in Categories.Type.values():
		if category == Categories.Type.WATER: continue
		var section := VBoxContainer.new()
		_widget("StorageAmounts").add_child(section)
		var row := HBoxContainer.new()
		section.add_child(row)
		var label := Button.new()
		label.text = "▸ " + Categories.display_name(category)
		label.icon = Style.resource_texture(Style.Catalog.types_in_category(category)[0])
		label.expand_icon = true
		label.add_theme_constant_override("icon_max_width", 20)
		label.toggle_mode = true
		label.flat = true
		label.alignment = HORIZONTAL_ALIGNMENT_LEFT
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.tooltip_text = "Показать запасы по видам"
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(label)
		var amount := Style.label()
		amount.autowrap_mode = TextServer.AUTOWRAP_OFF
		amount.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		amount.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(amount)
		var editor := LineEdit.new()
		editor.custom_minimum_size.x = 56
		editor.max_length = 20
		editor.keep_editing_on_text_submit = true
		editor.tooltip_text = "Лимит категории. Применяется при завершении ввода."
		row.add_child(editor)
		editor.text_changed.connect(_on_quota_edited.bind(category))
		editor.text_submitted.connect(_submit_quota.bind(category))
		editor.focus_exited.connect(_finish_quota.bind(category))
		var child_list := VBoxContainer.new()
		child_list.hide()
		section.add_child(child_list)
		label.toggled.connect(_toggle_category.bind(category))
		storage_rows[category] = {"row":section, "amount":amount, "editor":editor, "expand":label, "contents":child_list, "stock":null}

func _toggle_category(expanded: bool, category: int) -> void:
	var row: Dictionary = storage_rows[category]
	row.contents.visible = expanded
	row.expand.text = ("▾ " if expanded else "▸ ") + Categories.display_name(category)
	if expanded: _refresh_storage()

func _on_quota_edited(_text: String, category: int) -> void:
	_quota_dirty[category] = true
	_widget("StorageError").hide()
	_widget("StorageError").text = ""

func _finish_quota(category: int) -> void:
	if _quota_dirty.has(category): _submit_quota(storage_rows[category].editor.text, category)

func _submit_quota(text: String, category: int) -> void:
	if _building == null or _control == null or _control.get_building(_building.id) != _building: return
	_quota_dirty.erase(category)
	var value: Variant = Style.nonnegative_integer(text)
	var error := ""
	if value != null:
		var result: Dictionary = _control.set_warehouse_category_quota(_building.id, category, value)
		error = result.error
	elif not text.strip_edges().is_empty():
		error = "Введите целое неотрицательное число."
	_widget("StorageError").text = error
	_widget("StorageError").visible = not error.is_empty()
	storage_rows[category].editor.text = str(_building.resources.get_category_quota(category))
	_refresh_storage()

func _refresh_storage() -> void:
	if _building == null or not _building.definition.is_storage or not _building.resources.is_warehouse(): return
	var container := _building.resources
	var allocated := container.get_allocated_capacity()
	var capacity := container.shared_capacity
	_widget("StorageSummary").text = "Распределено: %d / %d\nНераспределено: %d" % [allocated, capacity, capacity - allocated]
	Style.update_bar(_allocated_bar, float(allocated) / maxi(1, capacity), Style.BLUE, _widget("StorageSummary").text)
	var used_only: bool = _widget("UsedOnly").button_pressed
	for category in storage_rows:
		var row: Dictionary = storage_rows[category]
		var quantity := container.get_category_amount(category)
		var quota := container.get_category_quota(category)
		row.row.visible = container.supports_category(category) and (not used_only or quantity > 0 or quota > 0 or _quota_dirty.has(category))
		if not row.row.visible: continue
		row.amount.text = "%d /" % quantity
		if row.expand.button_pressed:
			var stock := container.get_category_contents(category)
			if not row.stock is Dictionary or stock != row.stock:
				row.stock = stock
				Style.clear(row.contents)
				if stock.is_empty(): row.contents.add_child(Style.label("Нет запасов", 13))
				for resource in stock:
					row.contents.add_child(Style.resource_row(resource, str(stock[resource])))
		row.editor.editable = _control != null and _building.is_built()
		if not _quota_dirty.has(category) and not row.editor.has_focus():
			row.editor.text = str(quota)

func _refresh_people(producers: Array, porters: Array, visitors: Array) -> void:
	if _control == null: return
	var built := _building.is_built()
	var guests := _people_with_purpose(visitors, Purpose.VISITOR)
	var couriers := _people_with_purpose(visitors, Purpose.COURIER)
	var builders: Array = []
	if not built:
		for id in _building.active_builder_ids:
			var person: RefCounted = _control.get_resident(id)
			if person != null: builders.append(person)
	var names := func(people): return people.map(func(person): return [person.get_instance_id(), person.resident_name])
	var snapshot: Array = [names.call(producers), names.call(porters), names.call(builders), names.call(guests), names.call(couriers),
		built, _building.definition.worker_capacity, _building.definition.porter_capacity, _building.definition.visitor_capacity]
	if snapshot == _people_snapshot: return
	people_rebuild_count += 1
	_people_snapshot = snapshot
	var body: VBoxContainer = _widget("People")
	Style.clear(body)
	var home_button: Button = staffing_buttons.get(&"home")
	staffing_buttons.clear()
	if home_button != null: staffing_buttons[&"home"] = home_button
	if not built:
		if not builders.is_empty():
			body.add_child(Style.label("Строители на площадке"))
			for person in builders: _add_person(body, person)
		return
	for role in _control.get_workplace_roles(_building.id):
		var porter: bool = role == Profession.Type.PORTER
		_add_staff_group(body, role, porters if porter else producers, _building.definition.porter_capacity if porter else _building.definition.worker_capacity)
	if _building.definition.visitor_capacity > 0:
		body.add_child(Style.label("Посетители"))
		if guests.is_empty(): body.add_child(Style.label("Нет посетителей", 13))
		for person in guests: _add_person(body, person)
	if not couriers.is_empty():
		body.add_child(Style.label("Курьерское посещение"))
		for person in couriers: _add_person(body, person)

func _people_with_purpose(visitors: Array, purpose: int) -> Array:
	var people: Array = []
	for entry in visitors:
		if entry.purpose != purpose: continue
		var person: RefCounted = _control.get_resident(entry.id)
		if person != null and not people.has(person): people.append(person)
	return people

func _add_staff_group(body: VBoxContainer, role: int, people: Array, capacity: int) -> void:
	var heading := HBoxContainer.new()
	body.add_child(heading)
	var title := Profession.display_name(role)
	var icon := Style.image(Style.texture(ROLE_ICONS.get(role, "home")))
	icon.tooltip_text = title
	heading.add_child(icon)
	var summary := Style.label("%s  %d / %s" % [title, people.size(), str(capacity) if capacity > 0 else "∞"])
	summary.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	summary.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	heading.add_child(summary)
	for person in people:
		var person_row := _add_person(body, person)
		var clear := Style.action("×", "Снять назначение")
		clear.pressed.connect(_clear_worker.bind(weakref(person), weakref(_building), role))
		person_row.add_child(clear)
	var vacancy := HBoxContainer.new()
	body.add_child(vacancy)
	var label := Style.label("Свободно: %s" % (str(maxi(capacity - people.size(), 0)) if capacity > 0 else "∞"), 13)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vacancy.add_child(label)
	var add := Style.action("+", "Назначить · " + title)
	add.disabled = capacity > 0 and people.size() >= capacity
	vacancy.visible = not add.disabled
	add.pressed.connect(staffing_requested.emit.bind(role))
	vacancy.add_child(add)
	staffing_buttons[role] = add

func _add_person(body: VBoxContainer, person: RefCounted) -> HBoxContainer:
	var row := HBoxContainer.new()
	body.add_child(row)
	var button := Style.action(person.resident_name, person.resident_name)
	button.clip_text = true
	button.flat = true
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.pressed.connect(_select_person.bind(person.id, weakref(person)))
	row.add_child(button)
	return row

func _select_person(id: String, identity: WeakRef) -> void:
	var current: RefCounted = _control.get_resident(id) if _control != null else null
	if current != null and current == identity.get_ref(): _selection.select(current)

func _clear_worker(identity: WeakRef, building_identity: WeakRef, role: int) -> void:
	var person: RefCounted = identity.get_ref()
	var workplace: RefCounted = building_identity.get_ref()
	if _control == null or person == null or workplace == null or workplace != _building: return
	if _control.get_resident(person.id) != person or _control.get_building(workplace.id) != workplace: return
	if person.work_location_id == workplace.id and person.profession == role:
		_control.clear_work_assignment(person.id)
		_refresh()

func _refresh_consumables() -> void:
	if _building==null:return
	# Construction may configure these stocks after this instance was selected.
	for key in _building.consumable_stocks:
		if consumable_rows.has(key):continue
		var stock: RefCounted=_building.consumable_stocks[key]
		var box:=VBoxContainer.new()
		var label:=Label.new()
		var bar:=ProgressBar.new()
		box.add_child(label);box.add_child(bar);consumable_section.add_child(box)
		consumable_rows[key]={"box":box,"label":label,"bar":bar}
		stock.changed.connect(_refresh_consumables)
	for key in consumable_rows:
		var stock: RefCounted=_building.consumable_stocks[key]
		var row: Dictionary=consumable_rows[key]
		row.label.text="%s: %d / %d" % [stock.display_name,stock.amount,stock.capacity]
		row.bar.max_value=stock.capacity;row.bar.value=stock.amount
func _disconnect_building() -> void:
	if _building!=null:
		for stock in _building.consumable_stocks.values():
			if stock.changed.is_connected(_refresh_consumables):stock.changed.disconnect(_refresh_consumables)
	if _building==null: return
	for pair in [
		[_building.construction_changed,_refresh],
		[_building.display_name_changed,_refresh_title],
		[_building.production_changed,_refresh_recipes],
		[_building.resources.changed,_on_resources_changed],
		[_building.resources.reservations_changed,_on_reservations_changed],
		[_building.resources.quotas_changed,_refresh],
	]:
		if pair[0].is_connected(pair[1]): pair[0].disconnect(pair[1])
func _clear_recipe_views() -> void:
	for view in recipe_views.values():
		view.deactivate()
		view.get_parent().remove_child(view)
		view.queue_free()
	recipe_views.clear()
	_recipe_ids.clear()
func _refresh_recipes() -> void:
	_refresh_stock_target()
	var ids: Array = []
	if _building!=null and _building.is_built() and not _building.production_removed:
		ids = _building.definition.production_recipes.filter(func(recipe): return recipe.is_valid()).map(func(recipe): return recipe.id)
	if ids!=_recipe_ids:
		_clear_recipe_views()
		_recipe_ids = ids
		for id in ids:
			var view := RecipeView.new()
			get_node("%RecipeControls").add_child(view)
			var key := _building.get_instance_id()
			if not _recipe_targets.has(key):
				_recipe_targets[key] = {"source": weakref(_building), "recipes": {}}
			var remembered: Dictionary = _recipe_targets[key].recipes
			if not remembered.has(id): remembered[id] = {}
			view.setup(_building, _building.definition.get_production_recipe(id), _control, remembered[id])
			recipe_views[id] = view
	for view in recipe_views.values(): view.refresh()
func _exit_tree() -> void:
	_disconnect_work_area()
	_disconnect_building()
	for view in recipe_views.values(): view.deactivate()
	if _control != null and _control.household_changed.is_connected(_on_household_changed): _control.household_changed.disconnect(_on_household_changed)
	if _selection != null and _selection.selection_changed.is_connected(_on_selection_changed): _selection.selection_changed.disconnect(_on_selection_changed)

func _refresh_construction_command() -> void:
	var button: Button = get_node("%Demolish")
	button.disabled = _building == null or _control == null or not _control.construction_command.is_valid() or _building.removal_started or _building.state == Instance.State.REMOVED
	_construction_confirmation.visible = _confirm_demolition and not button.disabled
	button.visible = not _construction_confirmation.visible
	if _building == null: return
	if _building.is_upgrading():button.text="Демонтировать здание"
	elif _building.is_built(): button.text = "Демонтировать"
	elif _building.work_direction == Instance.WorkDirection.DEMOLISH: button.text = "Отменить демонтаж" if _building.previously_built else "Возобновить строительство"
	else: button.text = "Демонтировать" if _building.previously_built else "Отменить строительство"
func _starts_demolition() -> bool:
	return _building.is_upgrading() or _building.is_built() or _building.work_direction == Instance.WorkDirection.BUILD

func _request_direction() -> void:
	if _building == null or _widget("Demolish").disabled: return
	if _starts_demolition():
		_confirm_demolition = true
		_refresh_construction_command()
	else:
		_change_construction_direction()

func _change_construction_direction() -> void:
	if _building == null or _control == null or _control.get_building(_building.id) != _building or _widget("Demolish").disabled: return
	if _starts_demolition() and not _confirm_demolition: return
	_confirm_demolition = false
	_control.change_construction_direction(_building.id, _starts_demolition())
	_refresh()

func _setup_stock_target() -> void:
	farm_stock_section=VBoxContainer.new();get_node("%RecipeControls").add_child(farm_stock_section)
	var title:=Label.new();title.text="Запас пшеницы";farm_stock_section.add_child(title)
	var row:=HBoxContainer.new();farm_stock_section.add_child(row)
	farm_stock_editor=LineEdit.new();farm_stock_editor.custom_minimum_size.x=72;farm_stock_editor.max_length=3;row.add_child(farm_stock_editor)
	farm_stock_editor.tooltip_text = "Применяется при завершении ввода"
	farm_stock_editor.focus_exited.connect(_apply_stock_target)
	farm_stock_editor.text_submitted.connect(func(_text): _apply_stock_target())
	farm_stock_editor.text_changed.connect(func(_text):_stock_dirty=true;farm_stock_feedback.hide())
	farm_stock_feedback=Label.new();farm_stock_feedback.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART;farm_stock_section.add_child(farm_stock_feedback)
	farm_stock_section.hide()
func _refresh_stock_target() -> void:
	if farm_stock_section==null:return
	farm_stock_section.visible=_building!=null and _building.is_built() and _building.stock_targets().has(ResourceType.Type.WHEAT)
	if not farm_stock_section.visible:_stock_id=&"";return
	if _stock_id!=_building.id:_stock_id=_building.id;_stock_dirty=false;farm_stock_feedback.hide()
	if not _stock_dirty and not farm_stock_editor.has_focus():farm_stock_editor.text=str(_building.get_stock_target(ResourceType.Type.WHEAT))
func _apply_stock_target() -> void:
	if not _stock_dirty or _building == null or _control == null or _building.id != _stock_id:return
	_stock_dirty = false
	var value: Variant = Style.nonnegative_integer(farm_stock_editor.text)
	var error := ""
	if value != null:
		var result: Dictionary = _control.set_production_stock_target(_stock_id, ResourceType.Type.WHEAT, value)
		error = result.error
	elif not farm_stock_editor.text.strip_edges().is_empty():
		error = "Введите целое число от 0 до 50."
	farm_stock_editor.text = str(_building.get_stock_target(ResourceType.Type.WHEAT))
	farm_stock_feedback.text = error
	farm_stock_feedback.visible = not error.is_empty()

var upgrade_section: VBoxContainer
var upgrade_button: Button
var upgrade_cancel: Button
var upgrade_summary: Label
var upgrade_confirm: Button
var upgrade_back: Button
var _confirm_upgrade_id: StringName = &""
func _refresh_upgrade() -> void:
	if upgrade_section==null:
		upgrade_section=VBoxContainer.new();get_node("%Demolish").get_parent().add_child(upgrade_section)
		get_node("%Demolish").get_parent().move_child(upgrade_section, 0)
		upgrade_button=Button.new();upgrade_button.text="Улучшить";upgrade_section.add_child(upgrade_button);upgrade_button.pressed.connect(_preview_upgrade)
		upgrade_summary=Label.new();upgrade_summary.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART;upgrade_section.add_child(upgrade_summary)
		upgrade_confirm=Button.new();upgrade_confirm.text="Подтвердить улучшение";upgrade_section.add_child(upgrade_confirm);upgrade_confirm.pressed.connect(_start_upgrade)
		upgrade_back=Button.new();upgrade_back.text="Назад";upgrade_section.add_child(upgrade_back);upgrade_back.pressed.connect(func():_confirm_upgrade_id=&"";_refresh_upgrade())
		upgrade_cancel=Button.new();upgrade_cancel.text="Отменить улучшение";upgrade_section.add_child(upgrade_cancel);upgrade_cancel.pressed.connect(_cancel_upgrade)
	var plan: RefCounted=_building.next_upgrade() if _building!=null else null
	var active: bool=_building!=null and _building.is_upgrading()
	var preview: bool=_building!=null and _confirm_upgrade_id==_building.id and _building.is_built() and plan!=null
	upgrade_section.visible=active or (_building!=null and _building.is_built() and plan!=null)
	upgrade_button.visible=upgrade_section.visible and not active and not preview
	upgrade_button.disabled=_control==null or not _control.upgrade_command.is_valid()
	upgrade_summary.visible=active or preview
	upgrade_confirm.visible=preview;upgrade_back.visible=preview
	upgrade_cancel.visible=active;upgrade_cancel.disabled=active and _building.work_direction==Instance.WorkDirection.DEMOLISH
	if active:upgrade_summary.text="Улучшение до уровня II" if _building.work_direction==Instance.WorkDirection.BUILD else "Отмена улучшения • разборка проекта"
	elif preview:
		var materials:=PackedStringArray()
		for resource in plan.construction_requirements:materials.append("%s ×%d"%[ResourceType.display_name(resource),plan.construction_requirements[resource]])
		upgrade_summary.text="%s · улучшение до II\n%s\n%d рабочих минут\n%s"%[_building.display_name,", ".join(materials),plan.construction_work_required,plan.description]
func _preview_upgrade() -> void:
	if _building==null:return
	_confirm_upgrade_id=_building.id;_refresh_upgrade()
func _start_upgrade() -> void:
	if _building==null or _control==null or _confirm_upgrade_id!=_building.id:return
	var result: Dictionary=_control.start_building_upgrade(_building.id)
	_confirm_upgrade_id=&"";_refresh()
	if not result.ok:upgrade_summary.text=result.error;upgrade_summary.show()
func _cancel_upgrade() -> void:
	if _building!=null and _control!=null:_control.cancel_building_upgrade(_building.id);_refresh()
