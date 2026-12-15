extends RefCounted
## Read-only values shared by the building card and settlement table.
const Catalog = preload("res://scripts/ui/construction_catalog_data.gd")
const Style = preload("res://scripts/ui/building_card_style.gd")
const Goods = preload("res://scripts/resource_type.gd").Type
const Batch = preload("res://scripts/production_batch.gd")
const Supply = preload("res://scripts/production_supply.gd")
const Activity = preload("res://scripts/resident_activity.gd").Type
const Profession = preload("res://scripts/resident_profession.gd").Type
const Purpose = preload("res://scripts/building_slot_purpose.gd").Type
static var _building_icons: Dictionary = {}

static func building_icon(type: int) -> Texture2D:
	if _building_icons.is_empty():
		for category in Catalog.categories():
			for entry in category.entries:
				_building_icons[entry.definition.type] = Style.texture(entry.icon)
	return _building_icons.get(type, Style.texture("home"))

static func construction_status(building: RefCounted) -> String:
	return building.work_status() + (" · Приостановлено" if building.work_paused else "")

static func natural_progress(building: RefCounted, provider: Callable) -> PackedStringArray:
	if not provider.is_valid() or not building.is_built(): return PackedStringArray()
	var role: int = building.definition.worker_profession
	if role not in [Profession.LUMBERJACK, Profession.MINER, Profession.CLAY_DIGGER]: return PackedStringArray()
	return provider.call(building.id)

static func construction_materials(building: RefCounted) -> Array:
	var materials: Array = []
	if building.previously_built and not building.is_upgrading(): return materials
	var plan = building.construction_definition()
	for resource in plan.construction_requirements:
		materials.append([resource, building.get_delivered_amount(resource), plan.construction_requirements[resource]])
	return materials

static func material_tint(delivered: int, required: int) -> Color:
	return Style.BAD if delivered == 0 else (Style.GOOD if delivered >= required else Style.WARN)

static func meter_tint(key: StringName, amount: int, capacity: int) -> Color:
	var ratio := float(amount) / maxi(1, capacity)
	if key == &"input":
		return Style.BAD if amount == 0 else (Style.GOOD if ratio >= 0.8 else Style.WARN)
	if key == &"output":
		return Style.BAD if ratio >= 1.0 else (Style.WARN if ratio >= 0.8 else Style.GOOD)
	return Style.BLUE

static func visitor_count(visitors: Array) -> int:
	return visitors.filter(func(entry): return entry.purpose == Purpose.VISITOR).size()

static func buffer_groups(building: RefCounted) -> Dictionary:
	var groups := {&"input": [], &"output": [], &"storage": []}
	if building.definition.is_storage or not building.is_built(): return groups
	var definition = building.definition
	for resource in Goods.values():
		if building.resources.get_capacity(resource) <= 0: continue
		var input: bool = definition.production_recipes.any(func(recipe): return recipe.inputs.has(resource))
		var output: bool = resource in definition.internal_resources or definition.production_recipes.any(func(recipe): return recipe.outputs.has(resource) or recipe.optional_outputs.has(resource))
		if input: groups.input.append(resource)
		if output: groups.output.append(resource)
		if not input and not output: groups.storage.append(resource)
	return groups

static func buffer_amounts(building: RefCounted, resources: Array) -> Vector2i:
	var totals := Vector2i.ZERO
	for resource in resources:
		totals.x += building.resources.get_amount(resource)
		totals.y += building.resources.get_capacity(resource)
	return totals

static func production_status(building: RefCounted, producers: Array, active_natural: bool, outputs: Array) -> String:
	if building.work_paused: return "Приостановлено"
	var batches: Array = building.production_batches
	if batches.any(func(batch): return batch.state == Batch.State.RUNNING): return "Работает"
	if batches.any(func(batch): return batch.state == Batch.State.PAUSED): return "Приостановлено"
	var recipes: Array = building.definition.production_recipes
	if recipes.is_empty():
		if producers.is_empty(): return "Ожидает работников"
		for person in producers:
			if person.activity == Activity.WORKING: return "Работает"
		if active_natural: return "Ожидает работников"
		if not outputs.is_empty() and outputs.all(func(resource): return building.resources.get_available_free_capacity(resource) <= 0): return "Склад заполнен"
		return "Нет задач"
	# This probe reads local buffers and recipe policy. No stock or route providers are passed.
	if not building.select_production_work().is_empty() or batches.any(func(batch): return batch.state in [Batch.State.PREPARING, Batch.State.READY]):
		return "Ожидает работников"
	var output_full := false
	for recipe in recipes:
		match building.supply.availability(recipe.id):
			Supply.Availability.AVAILABLE: return "Ожидает сырьё" if not producers.is_empty() else "Ожидает работников"
			Supply.Availability.OUTPUT_FULL: output_full = true
	if output_full: return "Склад заполнен"
	return "Нет задач"
