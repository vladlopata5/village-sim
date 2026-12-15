extends SceneTree
const Stacks=preload("res://tests/ground_stack_fixture.gd")
const Setup = preload("res://tests/behavior_test_setup.gd")
const Data = preload("res://scripts/resident_data.gd")
const Skill = preload("res://scripts/skill_type.gd")
const Profession = preload("res://scripts/resident_profession.gd")
const Definition = preload("res://scripts/building_definition.gd")
const HOME = preload("res://scripts/building_type.gd").Type.HOME
const PLANK = preload("res://scripts/resource_type.gd").Type.PLANK
const FOOD = preload("res://scripts/resource_type.gd").Type.FOOD
const Balance = preload("res://scripts/balance_config.gd")
var checks := 0
var failures := 0
var skill_events := 0
var lines: Array[String] = []
func _initialize() -> void: call_deferred("_run")
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)
func scenario() -> Node:
	var scene = Setup.make_scene(self, false)
	scene.game_time.debug_next_phase()
	scene.resident_runtimes[0].data.work_location_id = scene.warehouse_data.id
	return scene
func site_in(scene: Node):
	var definition = Definition.for_type(HOME)
	# Synthetic one-resource fixture isolates ownership/timing from construction balance.
	definition.construction_requirements = {preload("res://scripts/resource_type.gd").Type.PLANK: 10}
	preload("res://tests/construction_recipe_expectations.gd").single_stage(definition)
	scene.placement.select(definition)
	scene.placement.update_position(Vector2(-500, 200))
	return scene.placement.confirm()
func become(scene: Node, actor: Node, profession: int) -> void:
	scene.player_control.assign_profession(actor.data.id, profession)
func arrive(actor: Node) -> void: preload("res://tests/handling_test_step.gd").move_domain(actor,100)
func _run() -> void:
	check(Balance.MAX_SKILL_XP == 10000 and Skill.Type.size() == 15, "Fifteen skills with bounded XP")
	for pair in [[0,0], [399,0], [400,1], [999,1], [1000,2], [1799,2], [1800,3], [2999,3], [3000,4], [10000,4], [15000,4]]:
		var sample = Data.new("skill_test", "Тест", 30)
		for skill in Skill.Type.values(): check(sample.get_skill_xp(skill) == 0, "Every new skill starts at zero")
		if pair[0] > 0: sample.add_skill_xp(Skill.Type.GATHERING, pair[0])
		check(sample.get_skill_xp(Skill.Type.GATHERING) == mini(pair[0], 10000) and sample.get_skill_rank(Skill.Type.GATHERING) == pair[1], "Rank boundaries and global XP cap")
		check(sample.get_skill_xp(Skill.Type.CONSTRUCTION) == 0 and sample.get_skill_xp(Skill.Type.LOGISTICS) == 0, "Skills are independent")
	var data = Data.new("skill_test", "Тест", 30)
	data.skill_changed.connect(func(_skill, _amount, _previous): skill_events += 1)
	check(not data.add_skill_xp(Skill.Type.GATHERING, -1) and not data.add_skill_xp(Skill.Type.GATHERING, 0), "Non-positive additions rejected")
	check(skill_events == 0 and data.get_skill_xp(Skill.Type.GATHERING) == 0, "Rejected XP produces no mutation or signal")
	data.add_skill_xp(Skill.Type.GATHERING, 1)
	check(skill_events == 1, "Successful XP emits one event")

	var scene = scenario()
	for runtime in scene.resident_runtimes:
		for skill in Skill.Type.values(): check(runtime.data.get_skill_xp(skill) == 0, "Starting residents receive no profession XP")
	var actor = scene.resident_runtimes[2]
	# Physical GATHERING XP is checked on completed/cancelled canonical trips in
	# test_gatherer_physical; virtual indoor production no longer exists.
	check(not scene.production.can_work(actor.data),"No natural stock means no gathering or unearned XP")
	become(scene,actor,Profession.Type.BUILDER)
	actor.data.add_skill_xp(Skill.Type.CONSTRUCTION,4)
	become(scene,actor,Profession.Type.GATHERER)
	check(actor.data.get_skill_xp(Skill.Type.CONSTRUCTION)==4 and actor.data.get_skill_xp(Skill.Type.GATHERING)==0,"Profession changes preserve independent skills")
	scene.free()
	for interrupted in [false, true]:
		scene = scenario()
		var cycle_site = site_in(scene)
		cycle_site.add_delivered_material(PLANK, cycle_site.get_required_amount(PLANK))
		actor = scene.resident_runtimes[1]
		become(scene, actor, Profession.Type.BUILDER)
		check(actor.builder.request_work(), "Builder starts actual task")
		arrive(actor)
		check(actor.data.get_skill_xp(Skill.Type.CONSTRUCTION) == 0, "Work start grants no construction XP")
		scene.game_time.debug_skip_minutes(27 if interrupted else 60)
		if interrupted: actor.commands.move_to(Vector2(200, 0))
		check(cycle_site.construction_progress == (27 if interrupted else 60), "Existing partial/full work progress retained")
		check(actor.data.get_skill_xp(Skill.Type.CONSTRUCTION) == (0 if interrupted else 20), "Sixty credited construction minutes trigger an award")
		scene.free()
	# Multiple workers contribute their own cycles, including the cycle completing the building.
	scene = scenario()
	var site = site_in(scene)
	site.add_delivered_material(PLANK, site.get_required_amount(PLANK))
	var actors = [scene.resident_runtimes[1], scene.resident_runtimes[3]]
	for worker in actors:
		become(scene, worker, Profession.Type.BUILDER)
		worker.builder.request_work()
		arrive(worker)
	scene.game_time.debug_skip_minutes(60)
	check(site.construction_progress == 120, "Two unchanged builder cycles contribute 120 work-minutes")
	for worker in actors: check(worker.data.get_skill_xp(Skill.Type.CONSTRUCTION) == 20, "Each worker receives XP for own completed cycle")
	actors[0].builder.request_work()
	arrive(actors[0])
	scene.game_time.debug_skip_minutes(60)
	check(site.is_built() and actors[0].data.get_skill_xp(Skill.Type.CONSTRUCTION) == 20 and actors[0].data._construction_xp_minutes == 59, "A faster second cycle completes the site without losing its 59 uncredited minutes")
	scene.free()
	# Builder-owned material transport must never award either professional skill.
	scene = scenario()
	site = site_in(scene)
	actor = scene.resident_runtimes[1]
	become(scene, actor, Profession.Type.BUILDER)
	actor.builder.request_work()
	arrive(actor)
	check(actor.data.inventory.amount == 1 and actor.data.get_skill_xp(Skill.Type.CONSTRUCTION) == 0 and actor.data.get_skill_xp(Skill.Type.LOGISTICS) == 0, "PLANK pickup grants no XP")
	become(scene, actor, Profession.Type.NONE)
	arrive(actor)
	check(site.get_delivered_amount(PLANK) == 1 and actor.data.get_skill_xp(Skill.Type.CONSTRUCTION) == 0 and actor.data.get_skill_xp(Skill.Type.LOGISTICS) == 3, "PLANK delivery trains Logistics, not Construction")
	scene.free()

	scene = scenario()
	actor = scene.resident_runtimes[0]
	for index in range(10):
		check(scene._request_haul_work(actor), "Porter claims available committed delivery")
		check(actor.data.get_skill_xp(Skill.Type.LOGISTICS) == index * 3, "Claim grants no XP")
		arrive(actor)
		check(actor.data.get_skill_xp(Skill.Type.LOGISTICS) == index * 3, "Pickup grants no XP")
		arrive(actor)
		check(actor.data.get_skill_xp(Skill.Type.LOGISTICS) == (index + 1) * 3, "Successful delivery grants three XP")
	check(actor.data.get_skill_rank(Skill.Type.LOGISTICS) == Skill.Rank.PROFANE and scene.kitchen_data.resources.get_amount(FOOD) == 10, "Ten deliveries preserve one-XP rewards and physical resources without a premature rank")
	scene.free()
	for after_pickup in [false, true]:
		scene = scenario()
		actor = scene.resident_runtimes[0]
		scene._request_haul_work(actor)
		if after_pickup: arrive(actor)
		actor.commands.move_to(Vector2(200, 0))
		check(actor.data.get_skill_xp(Skill.Type.LOGISTICS) == 0, "Interrupted haul grants no XP")
		check(Stacks.total(scene.ground_resources) == (1 if after_pickup else 0), "Drop/cleanup unchanged and grants no XP")
		scene.free()

	scene = scenario()
	actor = scene.resident_runtimes[1]
	var card = scene.resident_card_view()
	card.set_process(false)
	scene.resident_selection.select(actor.data)
	var compact: VBoxContainer = card.get_node("%Skills")
	var full: VBoxContainer = card.get_node("%FullSkills")
	check(compact.get_child_count() == 0, "Untrained skills are absent from the summary")
	card.get_node("%SkillsToggle").button_pressed = true
	check(full.get_child_count() == Skill.Type.size(), "Full catalog remains available")
	for skill in Skill.Type.values():
		check(_skill_label(full, skill) == "%s · Профан" % Skill.display_name(skill), "Full catalog shows the starting rank")
	card.get_node("%SkillsToggle").button_pressed = false
	actor.data.add_skill_xp(Skill.Type.GATHERING, 400)
	check(_skill_label(compact, 0) == "Собирательство · Новичок", "XP signal updates the rank")
	become(scene, actor, Profession.Type.BUILDER)
	check(_skill_label(compact, 0) == "Собирательство · Новичок", "Profession change preserves skills")
	var displayed_rows := compact.get_children()
	card._refresh()
	check(compact.get_children() == displayed_rows, "Regular refresh does not poll skills")
	actor.data.add_skill_xp(Skill.Type.CONSTRUCTION, 10000)
	check(_skill_label(compact, 0) == "Строительство · Мастер", "Summary sorts by XP and shows the highest rank")
	var second = scene.resident_runtimes[3]
	scene.resident_selection.select(second.data)
	check(compact.get_child_count() == 0, "Selection updates skills for another resident")
	actor.data.add_skill_xp(Skill.Type.GATHERING, 1)
	check(compact.get_child_count() == 0, "Old resident signal is disconnected")
	# Skills have no effect on existing score or production parameters.
	scene.free()
	scene = scenario()
	actor = scene.resident_runtimes[1]
	become(scene, actor, Profession.Type.BUILDER)
	site = site_in(scene)
	var before: float = actor.builder.site_priority(site, actor.view.global_position)
	actor.data.add_skill_xp(Skill.Type.CONSTRUCTION, 10000)
	check(actor.builder.site_priority(site, actor.view.global_position) == before, "Skill rank does not affect construction choice")
	var porter = scene.resident_runtimes[0]
	var candidates: Array = scene.logistics.collect_candidates(porter.data.id)
	porter.data.add_skill_xp(Skill.Type.LOGISTICS, 10000)
	var high: Array = scene.logistics.collect_candidates(porter.data.id)
	check(candidates.size() == high.size() and candidates[0].porter_score == high[0].porter_score, "Skill rank does not affect porter score")
	scene.free()
	# Critical needs interrupt through the same cleanup and never award unfinished work.
	for profession in [Profession.Type.BUILDER, Profession.Type.PORTER]:
		scene = scenario()
		actor = scene.resident_runtimes[1]
		become(scene, actor, profession)
		if profession == Profession.Type.BUILDER:
			site = site_in(scene)
			site.add_delivered_material(PLANK, site.get_required_amount(PLANK))
			actor.builder.request_work()
			arrive(actor)
			scene.game_time.debug_skip_minutes(27)
		else:
			scene._request_haul_work(actor)
			arrive(actor)
		actor.data.fatigue = 100
		for skill in Skill.Type.values(): check(actor.data.get_skill_xp(skill) == 0, "Critical interruption awards no unfinished XP")
		if profession == Profession.Type.BUILDER: check(site.construction_progress == 27, "Critical interrupt keeps partial progress without XP")
		scene.free()
	# Only a rank increase is INFO; each +1 is DEBUG when debugging is enabled.
	scene = scenario()
	scene.game_logger.debug_enabled = true
	scene.game_logger.line_logged.connect(func(line, _level): lines.append(line))
	actor = scene.resident_runtimes[1]
	actor.data.add_skill_xp(Skill.Type.CONSTRUCTION, 390)
	lines.clear()
	for _index in range(10): actor.data.add_skill_xp(Skill.Type.CONSTRUCTION, 1)
	check(lines.filter(func(line): return line.contains("Строительство +1 XP")).size() == 10, "XP gain logged at DEBUG")
	check(lines.filter(func(line): return line.contains("навык «Строительство» повышен")).size() == 1, "INFO emitted only for one rank increase")
	scene.free()
	print("Resident skill checks: %d, failures: %d" % [checks, failures])
	quit(0 if failures == 0 else 1)

func _skill_label(container: VBoxContainer, row: int) -> String:
	return container.get_child(row).get_child(1).get_child(0).text
