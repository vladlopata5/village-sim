extends SceneTree

const F = preload("res://tests/residents_ui_fixture.gd")
const AreaFixture = preload("res://tests/work_area_fixture.gd")
const Profession = preload("res://scripts/resident_profession.gd")
const Role = Profession.Type
const Type = preload("res://scripts/building_type.gd").Type
const Resident = preload("res://scripts/resident_data.gd")

var checks := 0
var failures := 0

func _initialize() -> void: run.call_deferred()

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)

func settle() -> void:
	for frame in 4: await process_frame

func assignment(person: RefCounted) -> Array:
	return [person.profession, person.work_location_id, person.work_area_id, person.work_assignment_revision, person.profession_revision]

func run() -> void:
	root.size = Vector2i(1600,900)
	var world := F.create(self)
	await settle()
	var control = world.player_control
	var ui = world.game_ui
	var selection = world.resident_selection
	var chooser = world.assignment_dialog
	var mill = F.building(world, Type.SAWMILL, Vector3(-24,0,10))
	var kitchen = F.building(world, Type.FOOD, Vector3(-12,0,-18))
	var hut = F.building(world, Type.LUMBERJACK_HUT, Vector3(-24,0,-20))
	var person = world.residents[0]
	var other = world.residents[1]
	control.assign_profession(person.id, Role.NONE)
	control.assign_profession(other.id, Role.MINER)
	var area = AreaFixture.create(world.work_areas, Vector2(-700,-250),375)
	check(control.assign_work_area(other.id, area.id), "The independent work area still uses the current profession")
	var sawing := Profession.professional_skill(Role.SAWYER)
	var cooking := Profession.professional_skill(Role.COOK)
	person.add_skill_xp(sawing, 55)
	person.add_skill_xp(cooking, 31)
	var skills := [person.get_skill_xp(sawing), person.get_skill_xp(cooking)]

	world._view_registered_building(mill.id)
	await settle()
	F.click(self, world.building_card_view().staffing_buttons[Role.SAWYER])
	await settle()
	check(world.settlement_panel.visible and person.id in world.settlement_panel.visible_ids, "Building card offers eligible residents even without the profession")
	await F.row_click(self,world.settlement_panel,person.id)
	await settle()
	check(chooser.visible and not chooser.buttons[Role.SAWYER].disabled, "Residents list offers a job to an unemployed resident")
	F.click(self,chooser.buttons[Role.SAWYER])
	await settle()
	check(person.profession == Role.SAWYER and person.work_location_id == mill.id and not chooser.visible, "One action gives the role and the workplace")
	check(world.settlement_panel.rows[person.id].get_text(world.settlement_panel.Column.WORKPLACE) == mill.display_name
		and control.get_production_workers(mill.id) == [person] and world.building_card_view().staffing_buttons[Role.SAWYER].disabled,
		"Roster and open building card show the new assignment")
	await F.row_click(self,world.settlement_panel,person.id)
	await settle()
	check(chooser.buttons[Role.SAWYER].disabled and chooser.buttons[Role.SAWYER].tooltip_text == "Уже назначен", "Duplicate appointment is disabled with the canonical reason")
	var committed := assignment(person)
	check(control.assign_workplace(person.id,mill.id,Role.SAWYER) and assignment(person) == committed, "An existing domain caller can repeat an assignment without side effects")
	chooser.close()
	ui.close_window()

	world._view_area_resident(person.id)
	ui.info_panel.select_tab(&"work")
	await settle()
	var resident_card = world.resident_card_view()
	var observed: Array = []
	var observer := func(id: String):
		if id == person.id: observed.append(assignment(person))
	control.profession_changed.connect(observer)
	control.work_assignment_changed.connect(observer)
	check(await F.choose_work_action(self,resident_card,resident_card.WorkAction.ASSIGN_BUILDING), "Resident card opens the workplace picker")
	await F.row_click(self,world.buildings_window,str(kitchen.id))
	await settle()
	check(chooser.visible and not chooser.buttons[Role.COOK].disabled, "Buildings offers an eligible different profession")
	F.click(self,chooser.buttons[Role.COOK])
	await settle()
	control.profession_changed.disconnect(observer)
	control.work_assignment_changed.disconnect(observer)
	check(person.profession == Role.COOK and person.work_location_id == kitchen.id and person.work_area_id.is_empty(), "Changing buildings commits the new role and location")
	check(observed == [assignment(person), assignment(person)], "Both notifications see the same final assignment")
	check(control.get_production_workers(mill.id).is_empty() and control.get_production_workers(kitchen.id) == [person]
		and [person.get_skill_xp(sawing), person.get_skill_xp(cooking)] == skills,
		"Old role is freed and both skills survive")
	check(world.buildings_window._models[kitchen.id].workers.text == "1/1" and world.buildings_window._models[mill.id].workers.text == "0/1",
		"The open Buildings list updates both workplaces")

	var old := assignment(other)
	world._view_area_resident(other.id)
	await F.row_click(self,world.buildings_window,str(kitchen.id))
	await settle()
	check(chooser.buttons[Role.COOK].disabled and "заняты" in chooser.buttons[Role.COOK].tooltip_text
		and not chooser.execute(Role.COOK) and assignment(other) == old,
		"Capacity rejection keeps the old profession, free area and revisions")
	chooser.close()
	var options: Array = world.interactions.get_interactions([other.id],hut.id)
	var job = options.filter(func(option): return option.id == &"employment").front()
	check(job.enabled and world.interactions.execute([other.id],job), "Map context uses the same automated job assignment")
	check(other.profession == Role.LUMBERJACK and other.work_location_id == hut.id and other.work_area_id.is_empty(), "Successful transfer clears the old independent area")
	var duplicate = world.interactions.get_interactions([other.id],hut.id).filter(func(option): return option.id == &"employment").front()
	check(not duplicate.enabled and duplicate.disabled_reason == "Уже назначен" and not world.interactions.execute([other.id],duplicate), "Map context also rejects already assigned roles")

	var guest := Resident.new("workplace_guest","Гость",25,Role.NONE)
	check(control.register_visitor(guest), "Visitor registered for social identity")
	selection.select(guest)
	await F.row_click(self,world.buildings_window,str(mill.id))
	await settle()
	check(chooser.visible and chooser.buttons[Role.SAWYER].disabled and "пригласите" in chooser.buttons[Role.SAWYER].tooltip_text
		and not chooser.execute(Role.SAWYER) and guest.profession == Role.NONE and guest.work_location_id.is_empty(),
		"An unavailable profession explains how the visitor can become eligible and performs no write")
	chooser.close()
	control.unregister_visitor(guest)
	check(control.assign_profession(other.id,Role.MINER) and other.work_location_id.is_empty() and other.profession == Role.MINER,
		"Manual profession changes remain available and do not choose a new building")
	world.free()
	print("Automatic workplace profession: %d checks, %d failures" % [checks,failures])
	quit(1 if failures else 0)
