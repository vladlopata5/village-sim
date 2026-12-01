extends "res://tests/test_day_simple_social.gd"
const Thresholds=preload("res://scripts/balance_config.gd").SKILL_RANK_XP

func _run() -> void:
	await all_skills()
	await lifecycle_and_nested()
	await live_builder_cycle()
	await competition_priority()
	print("Skill narration migration: %d checks, %d failures" % [checks,failures]);quit(int(failures!=0))

func all_skills() -> void:
	for gender in [Traits.GrammaticalGender.MASCULINE,Traits.GrammaticalGender.FEMININE]:
		var world:=prepare_main();var person: RefCounted=world.residents[0]
		person.grammatical_gender=gender
		var messages: Array=[];var receipts: Array=[]
		world.day_events.event_committed.connect(func(context,_receipt):messages.append(preload("res://tests/day_effect_test_setup.gd").row(context)))
		var record := func(_id,_skill,_previous,_new):receipts.append(person.skill_result())
		person.skill_raised.connect(record)
		var history: Array=world.chronicle.entries()
		var moods: Array=world.residents.map(func(p):return p.moodlets.find())
		for skill in Skill.Type.values():
			for rank in range(1,Thresholds.size()):
				var before: int=messages.size();var amount: int=Thresholds[rank]-person.get_skill_xp(skill)
				var expected:=RandomNumberGenerator.new();expected.seed=rank;expected.randf()
				if rank>=2:expected.randf()
				world.day_events.rng.seed=rank
				check(person.add_skill_xp(skill,amount),"Actual XP crosses each rank")
				check(messages.size()==before+int(rank>=2) and world.day_events.rng.state==expected.state,"Rank1 has no background; rank2+ uses one100% gate and one selection")
				if rank>=2:
					check(messages.back()[3].definition_id=="personal.skill_progress_advanced" and messages.back()[3].context.new_rank==rank and messages.back()[3].participants[0].name==person.resident_name,"Skill context identifies the advancing resident and confirmed rank")
				var fact: RefCounted=receipts.back();var state: int=world.day_events.rng.state
				check(world.day_events.handle(fact,1.0,[],world._day_background).status=="duplicate" and world.day_events.rng.state==state,"Canonical result cannot run twice")
				check(person.get_skill_xp(skill)==Thresholds[rank] and person.get_skill_rank(skill)==rank,"Narration adds neither XP nor changes rank")
		check(world.chronicle.entries()==history and world.residents.map(func(p):return p.moodlets.find())==moods,"No removed personal pride, well-fed narrative or chronicle side effects")
		person.skill_raised.disconnect(record)
		world.free();await process_frame

func lifecycle_and_nested() -> void:
	var world:=prepare_main();var messages: Array=[]
	world.day_events.event_committed.connect(func(context,_receipt):messages.append(preload("res://tests/day_effect_test_setup.gd").row(context)))
	var person:=Data.new("extra","Анна",25);world.player_control.register_resident(person)
	check(person.add_skill_xp(Skill.Type.GATHERING,1000) and messages.size()==1 and messages[0][0]==person.id,"New residents use the existing rank subscription")
	world.player_control.unregister_resident(person.id)
	person.add_skill_xp(Skill.Type.GATHERING,Thresholds[3]-1000)
	check(messages.size()==1,"Departed identity stays silent")
	var replacement:=Data.new(person.id,"Иван",30);world.player_control.register_resident(replacement)
	person.add_skill_xp(Skill.Type.LOGISTICS,1000)
	check(messages.size()==1,"Old object cannot narrate for a replacement sharing its ID")
	replacement.add_skill_xp(Skill.Type.LOGISTICS,1000)
	check(messages.size()==2,"Replacement has its own valid subscription")
	var trace: Array=[]
	var callback:=func(_id,skill,_previous,_new):
		trace.append(replacement.skill_result().snapshot())
		if skill==Skill.Type.CONSTRUCTION:replacement.add_skill_xp(Skill.Type.COOKING,1000)
	replacement.skill_raised.connect(callback)
	replacement.add_skill_xp(Skill.Type.CONSTRUCTION,1000)
	check(trace.size()==2 and trace[0].context.skill=="construction" and trace[1].context.skill=="cooking" and trace[0].id!=trace[1].id,"Nested committed rank results preserve source identity and order")
	replacement.skill_raised.disconnect(callback)
	check(messages.size()==4,"Each independent queued rank fact produces one mandatory chat")
	world.free();await process_frame

func live_builder_cycle() -> void:
	var scene := Setup.make_scene(self, false)
	scene.game_time.debug_next_phase()
	var actor: Node = scene.resident_runtimes[1]
	scene.player_control.assign_profession(actor.data.id, Profession.Type.BUILDER)
	actor.data.add_skill_xp(Skill.Type.CONSTRUCTION, 380)
	var definition: RefCounted = Definition.for_type(BuildingType.Type.HOME)
	definition.construction_requirements = {Resources.Type.PLANK: 1}
	preload("res://tests/construction_recipe_expectations.gd").single_stage(definition)
	scene.placement.select(definition)
	scene.placement.update_position(Vector2(-500, 200))
	var site: RefCounted = scene.placement.confirm()
	site.add_delivered_material(Resources.Type.PLANK, 1)
	check(actor.builder.request_work(), "Actual Builder controller accepts a real site")
	preload("res://tests/handling_test_step.gd").move_domain(actor, 100)
	check(actor.data.get_skill_xp(Skill.Type.CONSTRUCTION) == 380, "Starting work grants neither XP nor achievement")
	scene.game_time.debug_skip_minutes(59)
	check(actor.data.get_skill_xp(Skill.Type.CONSTRUCTION) == 380, "59 minutes of direct construction do not yet award XP")
	scene.game_time.debug_skip_minutes(1)
	check(actor.data.get_skill_xp(Skill.Type.CONSTRUCTION) == 400 and actor.data.get_skill_rank(Skill.Type.CONSTRUCTION) == 1, "60 accumulated construction minutes award 20 XP and raise the rank")
	check(actor.data.moodlets.get_entry("pride").is_empty(), "Rank1 work completion grants no removed narrative pride")
	var stranger := Data.new("not-registered", "Неизвестный", 20)
	stranger.add_skill_xp(Skill.Type.GATHERING, 400)
	actor.queue_free()
	actor.data.add_skill_xp(Skill.Type.CONSTRUCTION, 600)
	scene.free()
	await process_frame
