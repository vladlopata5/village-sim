extends VBoxContainer
## Read-only construction definition, using the same artwork as the built card.
const Style = preload("res://scripts/ui/building_card_style.gd")
const Readout = preload("res://scripts/ui/building_readout.gd")
const Profession = preload("res://scripts/resident_profession.gd")
const BuildingArea = preload("res://scripts/building_work_area.gd")
const Grid = preload("res://scripts/build_grid.gd")
const Balance = preload("res://scripts/balance_config.gd")

var _compact: HBoxContainer
var _details: VBoxContainer
var _materials: VBoxContainer

func _ready() -> void:
	_compact = HBoxContainer.new()
	_compact.add_theme_constant_override("separation", 10)
	add_child(_compact)
	_materials = VBoxContainer.new()
	add_child(_materials)
	_details = VBoxContainer.new()
	add_child(_details)

func show_definition(definition: RefCounted, description: String = "") -> void:
	$Description.text = description
	var cells: Vector2i = definition.footprint_cells
	$Footprint.text = "Размер: " + format_dimensions(Vector2(cells) * Grid.CELL_SIZE)
	Style.clear(_compact)
	Style.clear(_materials)
	Style.clear(_details)
	$Cost.visible = not definition.construction_requirements.is_empty()
	Style.construction_cost(_compact,definition.construction_requirements,17)
	for resource in definition.construction_requirements:
		_add_fact(_materials,Style.resource_name(resource),str(definition.construction_requirements[resource]),Style.resource_texture(resource))
	var profession: int = definition.worker_profession
	if profession != Profession.Type.NONE or definition.porter_capacity > 0:
		_heading("Рабочие места")
		if profession != Profession.Type.NONE:
			_add_fact(_details,Profession.display_name(profession),str(definition.worker_capacity) if definition.worker_capacity > 0 else "Без лимита",Readout.building_icon(definition.type))
		if definition.porter_capacity > 0:
			_add_fact(_details,"Носильщик",str(definition.porter_capacity),Style.texture("storage"))
	if definition.production_recipes.is_empty() and not definition.internal_resources.is_empty():
		_heading("Добываемые ресурсы")
		for resource in definition.internal_resources:
			_add_fact(_details,Style.resource_name(resource),"",Style.resource_texture(resource))
	if not definition.production_recipes.is_empty():
		_heading("Рецепты")
		for recipe in definition.production_recipes:
			_add_recipe(recipe,definition.consumable_definitions)
	if definition.is_storage:
		_add_fact(_details,"Вместимость хранилища",str(Balance.WAREHOUSE_SHARED_CAPACITY))
	if definition.housing_capacity > 0:
		_add_fact(_details,"Жильцы",str(definition.housing_capacity))
		_add_fact(_details,"Хозяйства",str(int(definition.housing_capacity / Balance.HOUSEHOLD_RESIDENT_CAPACITY)))
	if definition.visitor_capacity > 0:
		_add_fact(_details,"Посетительские места",str(definition.visitor_capacity))
	if definition.animal_capacity > 0:
		_add_fact(_details,"Места для животных",str(definition.animal_capacity))
	var area_size := BuildingArea.square_size(definition.type)
	if area_size != Vector2i.ZERO:
		_details.add_child(Style.label("Рабочая область: " + format_dimensions(Vector2(area_size) * Grid.CELL_SIZE)))
	elif definition.work_radius > 0.0:
		_details.add_child(Style.label("Рабочая область: радиус %s м" % format_metres(definition.work_radius)))

func apply_presentation(expanded: bool) -> void:
	$Description.visible = expanded and not $Description.text.is_empty()
	_compact.visible = not expanded and _compact.get_child_count() > 0
	_materials.visible = expanded and _materials.get_child_count() > 0
	_details.visible = expanded

func _heading(title: String) -> void:
	var heading := Style.label(title)
	heading.add_theme_color_override("font_color",Style.BLUE)
	_details.add_child(heading)

func _add_fact(parent: Container, name: String, value: String, icon: Texture2D = null) -> void:
	var row := HBoxContainer.new()
	parent.add_child(row)
	if icon != null: row.add_child(Style.image(icon,17))
	var caption := Style.label(name,13)
	caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(caption)
	if not value.is_empty():
		var amount := Style.label(value,13)
		amount.autowrap_mode = TextServer.AUTOWRAP_OFF
		amount.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		row.add_child(amount)

func _add_recipe(recipe: RefCounted, consumables: Dictionary) -> void:
	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation",5)
	row.add_theme_constant_override("v_separation",3)
	_details.add_child(row)
	for resource in recipe.inputs:
		_recipe_amount(row,"" if row.get_child_count() == 0 else "+",Style.resource_texture(resource),recipe.inputs[resource])
	for stock in recipe.consumables:
		var materials: Dictionary = consumables.get(stock,{}).get("materials",{})
		var icon := Style.resource_texture(materials.keys()[0]) if materials.size() == 1 else Style.texture("storage")
		_recipe_amount(row,"" if row.get_child_count() == 0 else "+",icon,recipe.consumables[stock])
	var separator := "→"
	for resource in recipe.outputs:
		_recipe_amount(row,separator,Style.resource_texture(resource),recipe.outputs[resource])
		separator = "+"
	var optional: Dictionary = recipe.optional_outputs
	var index := 0
	for resource in optional:
		_recipe_amount(row,"(возможно" if index == 0 else "+",Style.resource_texture(resource),optional[resource],")" if index == optional.size() - 1 else "")
		index += 1
	row.add_child(_recipe_text("· %d мин" % recipe.work_required))

func _recipe_amount(row: HFlowContainer, prefix: String, icon: Texture2D, amount: int, suffix := "") -> void:
	# Wrap between terms so each icon and quantity stay together.
	var term := HBoxContainer.new()
	term.add_theme_constant_override("separation",3)
	row.add_child(term)
	if not prefix.is_empty(): term.add_child(_recipe_text(prefix))
	term.add_child(Style.image(icon,16))
	term.add_child(_recipe_text(str(amount)))
	if not suffix.is_empty(): term.add_child(_recipe_text(suffix))

func _recipe_text(value: String) -> Label:
	var caption := Style.label(value,13)
	caption.autowrap_mode = TextServer.AUTOWRAP_OFF
	caption.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return caption

static func format_metres(value: float) -> String:
	return String.num(value,2).trim_suffix(".0")

static func format_dimensions(size: Vector2) -> String:
	return "%s × %s м" % [format_metres(size.x),format_metres(size.y)]
