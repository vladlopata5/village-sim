extends SceneTree

const Fixture = preload("res://tests/residents_ui_fixture.gd")
const Generator = preload("res://scripts/building_name_generator.gd")
const Building = preload("res://scripts/building_instance.gd")
const Definition = preload("res://scripts/building_definition.gd")
const Types = preload("res://scripts/building_type.gd").Type
const Professions = preload("res://scripts/resident_profession.gd").Type
const ResidentsTable = preload("res://scripts/settlement_residents_panel.gd")

var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)

func settle() -> void:
	await process_frame
	await process_frame

func generate_set(generator: Generator, interleave_rng: bool = false) -> Array[String]:
	var buildings: Array[Building] = []
	var names: Array[String] = []
	for round_index in range(5):
		for kind in Types.values():
			if interleave_rng: randi()
			var building := Building.new(StringName("fixture_%d_%d" % [round_index, kind]), Definition.for_type(kind))
			building.set_proper_name(generator.generate(kind, buildings))
			buildings.append(building)
			names.append(building.proper_name)
	return names

func names_catalog() -> void:
	var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(Generator.CATALOG_PATH))
	check(catalog.size() == Types.size() and Types.keys().all(func(kind): return catalog.has(kind)), "Every building kind has editable catalog data")
	var generator := Generator.new(104729)
	check(generator._candidates.values().all(func(items): return items.size() >= 20), "Each kind has ready names and usable grammatical combinations")
	var names := generate_set(generator)
	check(names == generate_set(Generator.new(104729), true), "Same seed repeats when the global RNG is used in between")
	check(names != generate_set(Generator.new(130363)), "Different seeds produce different sequences")
	var unique := {}
	for name in names: unique[name.to_lower()] = true
	check(names.size() == unique.size(), "Generated names are settlement-wide unique")
	check(names.all(func(name): return not name.is_empty() and not "{" in name and not "}" in name), "No empty name or unexpanded template slot")
	seed(77)
	var reference := randi()
	seed(77)
	Generator.new(8).generate(Types.FOOD, [])
	check(randi() == reference, "Generation leaves the global RNG untouched")
	var used: Array[Building] = []
	var local_generator := Generator.new(11)
	var pool: Array = local_generator._candidates["FOOD"]
	for index in pool.size() + 2:
		var building := Building.new(StringName("kitchen_%d" % index), Definition.for_type(Types.FOOD))
		var generated := local_generator.generate(Types.FOOD, used)
		check((generated in pool) == (index < pool.size()) and not used.any(func(other): return other.proper_name == generated), "Unused catalog variants come before unique numbered fallbacks")
		building.set_proper_name(generated)
		used.append(building)

func interface() -> void:
	root.size = Vector2i(1600, 900)
	var world = Fixture.create(self)
	var control = world.player_control
	var panel = world.game_ui.info_panel
	var card = world.building_card_view()
	var saw = Fixture.building(world, Types.SAWMILL, Vector3(-15, 0, 10))
	var home = Fixture.building(world, Types.HOME, Vector3(8, 0, -18))
	var person = world.residents[0]
	check(world.warehouse_data.display_name.begins_with("Городской центр I «"), "Fixed map's starting building has a name")
	check(saw.display_name.begins_with("Лесопилка I «") and control.get_building(saw.id) == saw, "Debug placement names a registered building")
	check(control.assign_workplace(person.id, saw.id, Professions.SAWYER) and control.assign_home(person.id, home.id), "Ordinary assignments keep using IDs")
	Fixture.unlock_for_scenario(world, Types.HOME)
	var home_type: Definition = Definition.for_type(Types.HOME)
	world._select_building_definition(home_type)
	check(home_type.display_name == "Дом" and world.placement.selected_definition.display_name == "Дом", "Type preview only shows the ordinary building category")
	world.handle_world_click(MOUSE_BUTTON_LEFT, {"position": Vector3(8, 0, -25)})
	var site = world.buildings.back()
	world._cancel_active_world_tool()
	check(site != home and not site.is_built() and site.display_name.begins_with("Дом I «"), "Actual placement names the construction site immediately")
	var original_id: StringName = saw.id
	var original_name: String = saw.proper_name
	world.game_ui.open_window(&"residents")
	world.resident_selection.select_building(saw)
	panel.set_expanded(true)
	await settle()
	var roster = world.settlement_panel
	var row: TreeItem = roster.rows[person.id]
	var column := ResidentsTable.Column.WORKPLACE
	var before_card: Rect2 = panel.get_global_rect()
	var before_roster: Rect2 = roster.get_global_rect()
	var before_width: int = roster.table.get_column_width(column)
	Fixture.click(self, card.rename_button)
	await settle()
	check(card.name_editor.has_focus() and card.name_editor.text == original_name, "Pencil opens the editor on the proper name alone")
	card.name_editor.text = "Отменённое имя"
	Fixture.key(self, KEY_ESCAPE)
	await settle()
	check(roster.visible and not card.name_editor.visible and saw.proper_name == original_name, "Escape cancels the edit before closing any window")
	Fixture.click(self, card.rename_button)
	card.name_editor.text = "  "
	Fixture.key(self, KEY_ENTER)
	await settle()
	check(saw.proper_name == original_name and not card.name_editor.visible, "Blank submission preserves the name")
	check(not control.rename_building(saw.id, home.proper_name.to_upper()), "Manual rename also rejects a name already in use")
	Fixture.click(self, card.rename_button)
	var long_name := "Старый Дубовый Зуб и Весёлые Опилки за Дальней Переправой"
	card.name_editor.text = "  " + long_name + "  "
	Fixture.key(self, KEY_ENTER)
	await settle()
	check(saw.proper_name == long_name and saw.id == original_id and card.name_label.tooltip_text == saw.display_name, "Enter commits only the trimmed name on the same instance")
	check(row.get_text(column) == saw.display_name and row.get_tooltip_text(column).contains(long_name) and roster.context_label.tooltip_text == saw.display_name, "Open roster updates the workplace cell and selected building title")
	check(card.name_label.tooltip_text == saw.display_name and card.name_label.clip_text and row.get_text_overrun_behavior(column) == TextServer.OVERRUN_TRIM_ELLIPSIS, "Full tooltips and ellipsis for long names")
	check(panel.get_global_rect() == before_card and roster.get_global_rect() == before_roster and roster.table.get_column_width(column) == before_width, "Long names preserve expanded card and table geometry")
	check(world.world_locations.get_location(saw.id).display_name == saw.display_name and world.world_locations.get_view(saw.id).caption.text == saw.display_name, "World location and visible building caption update")
	panel.set_expanded(false)
	await settle()
	var compact_long: Rect2 = panel.get_global_rect()
	check(control.rename_building(saw.id, "Зуб"), "Compact card accepts another name")
	await settle()
	check(panel.get_global_rect() == compact_long, "Long and short names use the same compact geometry")
	panel.set_expanded(true)
	await settle()
	Fixture.click(self, card.rename_button)
	card.name_editor.text = "Песня ясеня"
	roster.search.grab_focus()
	await settle()
	check(saw.proper_name == "Песня ясеня" and not card.name_editor.visible, "Losing focus commits once")
	Fixture.click(self, card.rename_button)
	card.name_editor.text = "Шёпот ясеня"
	world.resident_selection.select_building(home)
	await settle()
	check(saw.proper_name == "Шёпот ясеня" and home.display_name == card.name_label.tooltip_text, "Leaving the card saves on the old building and updates the new card")
	world.game_ui.open_window(&"buildings")
	await settle()
	check(world.buildings_window.rows[saw.id].get_text(0) == saw.display_name and world.buildings_window.rows[saw.id].get_tooltip_text(0) == saw.display_name, "Full name is shown in the building list and its tooltip")
	world.resident_selection.select(person)
	panel.select_tab(&"work")
	await settle()
	check(control.rename_building(saw.id, "Тихие опилки") and world.resident_card_view().work_place_label.text == saw.display_name, "An already visible resident card receives a workplace rename immediately")
	world.resident_selection.select_building(home)
	await settle()
	check(world.start_building_upgrade(home.id), "Named house starts a real upgrade")
	for stage in home.construction_definition().construction_stages:
		for resource in stage.materials: check(home.add_delivered_material(resource, stage.materials[resource]), "Supply actual upgrade stage")
		check(home.add_construction_work(stage.work_minutes), "Complete actual upgrade work")
	var name_before: String = home.proper_name
	check(home.complete_construction() and home.level == 2 and home.proper_name == name_before and home.display_name == "Дом II «%s»" % name_before, "Upgrade retains proper name and refreshes the Roman level")
	await settle()
	check(world.buildings_window.rows[home.id].get_text(0) == home.display_name and card.name_label.tooltip_text == home.display_name, "Both open building views observe the new level")
	world.free()

func run() -> void:
	names_catalog()
	await interface()
	print("Building names: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)
