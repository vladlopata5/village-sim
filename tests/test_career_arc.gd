extends "res://tests/test_understanding_arc.gd"

const WorkExperience = preload("res://scripts/work_operation_skills.gd")
const SkillRank = preload("res://scripts/skill_type.gd").Rank

class ExperienceRoll extends RefCounted:
	var value := 0.0
	var calls := 0

	func randf() -> float:
		calls += 1
		return value

func _run() -> void:
	await casting()
	await recent_experience()
	await inactivity()
	await production_social_gate()
	await work_events()
	await social_and_leisure_events()
	await routes()
	await professional_progress()
	await professional_xp()
	print("Career arc: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func career_world(natural_weight: int = 0, retain_pride: bool = false, keep_social_chance: bool = false) -> Node:
	var world := prepare_main(true,true,true)
	var definitions: Array = world.story_director._definitions.values().duplicate(true)
	for definition in definitions:
		if not keep_social_chance and definition.has("social_event_chance"): definition.social_event_chance = 1.0
		if definition.id == "insecurity": definition.weight = natural_weight
		elif not retain_pride or definition.id != "pride": definition.weight = 0
	check(world.story_director.configure(definitions), "The production career definitions load in Main3D")
	return world

func advance_night(world: Node, number: int, employed: Callable = Callable()) -> Dictionary:
	world.game_time.total_minutes = 1380 + (number-1)*1440
	var result: Dictionary = world.story_director.process_night(employed)
	world.game_time.total_minutes += 480
	return result

func start_career(world: Node, id: String, hero: RefCounted, saved: Dictionary = {}) -> String:
	var director: RefCounted = world.story_director
	var source := "new" if id == "insecurity" else "continuation"
	world.game_time.total_minutes = maxi(world.game_time.total_minutes,1380)
	if id in ["insecurity","perseverance"] and hero.last_professional_xp_minute < 0:
		var skill: int = preload("res://scripts/resident_profession.gd").professional_skill(hero.profession)
		check(hero.add_skill_xp(skill,1), "The hero received a real professional XP award")
	@warning_ignore("integer_division")
	var night: int = (world.game_time.total_minutes + 60) / 1440
	check(director._start(director._definitions[id],{"hero":hero},world.player_control,night,
		{"started":[]},source,"",saved),"Start a fixture with the actual authored definition")
	world.game_time.total_minutes = maxi(world.game_time.total_minutes,1860)
	return story_of(world,hero,id).instance_id

func casting() -> void:
	var world := career_world(1)
	var hero: RefCounted = world.residents[0]
	var experienced: RefCounted = world.residents[1]
	var idle: RefCounted = world.residents[2]
	for person in [hero,experienced,idle]: cook(world,person)
	hero.add_skill_xp(Skills.COOKING,1)
	idle.add_skill_xp(Skills.COOKING,1)
	experienced.add_skill_xp(Skills.COOKING,400)
	# The finite nightly attempts can miss the only eligible resident with a random seed.
	world.story_director.rng.seed = 1
	var result := advance_night(world,1,func(person): return person in [hero,experienced])
	var story := story_of(world,hero,"insecurity")
	check(result.started.size() == 1 and not story.is_empty() and story.state.career_skill == Skills.COOKING
		and story.state.confidence == 0, "Only the employed resident at the starting rank can be cast")
	check(world.story_director.thought_for(hero).value == 0, "The technical thought uses the current confidence")
	check(world.story_director.contact_modifiers(hero,idle).is_empty()
		and world.story_director.professional_xp_bonus(hero,Skills.COOKING) == 0.0,
		"Insecurity has no social or XP modifier")
	world.free()
	await process_frame

func personal(world: Node, kind: String, key: String, context: Dictionary, admit: bool = true) -> RefCounted:
	var runtime: Node = world.resident_runtimes[0]
	var producer: Node = runtime.recipe_work if kind == "production.completed" else runtime.social
	var fact := Receipt.new(producer,kind,key,world.game_time.total_minutes,
		[Receipt.resident(runtime.data,"actor")],context)
	world.day_events.rng.seed = gate_seed(admit)
	world._on_personal_result(fact,producer)
	return fact

func batch(world: Node, key: String, recipe_id: String = "fried_mushroom", admit: bool = true) -> RefCounted:
	return personal(world,"production.completed",key,{"recipe_id":recipe_id,"building_id":"fixture"},admit)

func career_commits(world: Node) -> Array:
	var commits: Array = []
	world.day_events.event_committed.connect(func(context, _fact):
		if context.story.get("definition_id") in ["insecurity","perseverance","disappointment","inspiration"]:
			commits.append(context))
	return commits

func work_events() -> void:
	var world := career_world()
	var hero: RefCounted = world.residents[0]
	cook(world,hero)
	start_career(world,"insecurity",hero)
	var commits := career_commits(world)
	batch(world,"wrong-skill","sawmill_plank")
	batch(world,"failed-gate","fried_mushroom",false)
	check(commits.is_empty() and story_of(world,hero,"insecurity").state.last_work_day == -1,
		"A batch for another skill or a denied result cannot consume the daily slot")
	var observed: Dictionary = {}
	for day in range(1,13):
		world.game_time.total_minutes = day * 1440 + 600
		var fact := Receipt.new(world.resident_runtimes[0].recipe_work,"production.completed","batch-%d" % day,
			world.game_time.total_minutes,[Receipt.resident(hero,"actor")],{"recipe_id":"fried_mushroom"})
		world.day_events.rng.seed = career_work_seed(day%2)
		world._on_personal_result(fact,world.resident_runtimes[0].recipe_work)
		if not commits.is_empty():
			observed[commits.back().definition_id] = true
		var score: int = story_of(world,hero,"insecurity").state.confidence
		world._on_personal_result(fact,world.resident_runtimes[0].recipe_work)
		batch(world,"second-%d" % day)
		check(story_of(world,hero,"insecurity").state.confidence == score and commits.size() == day,
			"Both work variants share the daily slot, and replay cannot reapply the state transaction")
	check(observed.has("insecurity.win") and observed.has("insecurity.doubt"),
		"The two equal-weight production events both take part in the choice")
	world.free()
	await process_frame

func career_work_seed(index: int) -> int:
	var probe := RandomNumberGenerator.new()
	for candidate in 100:
		probe.seed = candidate
		if probe.randf() < 0.5 and int(probe.randf()*2.0) == index: return candidate
	return -1

func social_and_leisure_events() -> void:
	for scenario in ["insecurity","disappointment","perseverance","inspiration"]:
		var world := career_world()
		var hero: RefCounted = world.residents[0]
		var other: RefCounted = world.residents[1]
		cook(world,hero)
		start_career(world,scenario,hero)
		var commits := career_commits(world)
		meet(world,other,hero,"POSITIVE","POSITIVE")
		if scenario == "inspiration":
			var now: int = world.game_time.total_minutes
			check(hero.moodlets.is_active("career_pleasant",now) and other.moodlets.is_active("career_pleasant",now)
				and not hero.moodlets.is_active("career_pleasant",now+120), "Pleasant exchange gives both participants 120 minutes of mood bonus")
			personal(world,"leisure.completed","reflect",{"mood":50})
			check(hero.moodlets.is_active("career_reflection",now),"Inspiration reflection applies to the hero")
			batch(world,"productive")
			check(hero.moodlets.is_active("career_productive_work",now),"Inspiration work moodlet is applied")
		elif scenario == "perseverance":
			var now: int = world.game_time.total_minutes
			meet(world,hero,other,"POSITIVE","NEGATIVE")
			check(hero.moodlets.is_active("career_support",now) and hero.moodlets.is_active("career_condemnation",now),
				"Positive support and condemnation use the hero's perspective")
			for day in [1,2]:
				world.game_time.total_minutes = day*1440+600
				world.day_events.rng.seed = career_work_seed(day%2)
				var runtime: Node = world.resident_runtimes[0].recipe_work
				var fact := Receipt.new(runtime,"production.completed","pers-%d"%day,world.game_time.total_minutes,
					[Receipt.resident(hero,"actor")],{"recipe_id":"fried_mushroom"})
				world._on_personal_result(fact,runtime)
			check(commits.any(func(row): return row.definition_id == "perseverance.work")
				and commits.any(func(row): return row.definition_id == "perseverance.doubt"),
				"Both work mood effects can be selected")
		else:
			var field := "confidence" if scenario == "insecurity" else "motivation"
			check(story_of(world,hero,scenario).state[field] == 1,"Support works when the hero is the second participant")
			meet(world,other,hero,"NEGATIVE","POSITIVE")
			check(story_of(world,hero,scenario).state[field] == 0,"Condemnation also respects the hero's perspective")
			if scenario == "insecurity":
				personal(world,"leisure.completed","reflect",{"mood":50})
				check(story_of(world,hero,scenario).state[field] == 1,"Insecurity reflection needs only completed leisure")
			else:
				meet(world,hero,other,"NEGATIVE","POSITIVE")
				batch(world,"small-win")
				personal(world,"leisure.completed","middle",{"mood":50})
				check(story_of(world,hero,scenario).state[field] == 3,"Kindness and a batch build motivation, neutral mood has no leisure event")
				personal(world,"leisure.completed","pity",{"mood":30})
				check(story_of(world,hero,scenario).state[field] == 2,"Self-pity uses the inclusive lower threshold")
				personal(world,"leisure.completed","reflect",{"mood":70})
				check(story_of(world,hero,scenario).state[field] == 3,"Reflection uses the inclusive upper threshold")
		world.free()
		await process_frame

func routes() -> void:
	for branch in ["perseverance","mentorship","no_mentor","cycle","fallback","lost_interest","expired","departed","profession"]:
		var world := career_world()
		var hero: RefCounted = world.residents[0]
		var mentor: RefCounted = world.residents[1]
		cook(world,hero)
		if branch in ["perseverance","mentorship"]:
			cook(world,mentor)
			mentor.add_skill_xp(Skills.COOKING,1000)
			var probe := RandomNumberGenerator.new()
			for value in 100:
				probe.seed = value
				if probe.randi_range(0,1) == int(branch == "perseverance"):
					world.story_director.rng.seed = value
					break
		var instance := start_career(world,"insecurity",hero)
		var confidence := -3 if branch in ["cycle","fallback","lost_interest"] else (0 if branch == "expired" else 3)
		if confidence != 0: set_counter(world,instance,"confidence",confidence)
		if branch == "departed": world.player_control.unregister_resident(hero.id)
		if branch == "profession":
			world.player_control.assign_profession(hero.id,ProfessionType.SAWYER)
			cook(world,hero)
		var result := advance_night(world,11 if branch == "expired" else 2)
		check(result.finished.size() == 1, "The prior stage concludes at the night boundary")
		if branch in ["perseverance","no_mentor","mentorship"]:
			var expected := "mentorship" if branch == "mentorship" else "perseverance"
			check(result.started.size() == 1 and result.started[0].definition_id == expected,"Continuation chooses a valid option with the authored odds")
			if branch == "mentorship":
				check(story_of(world,hero,"mentorship").roles.student.id == hero.id,"Hero keeps the student role in ordinary Mentorship")
		elif branch in ["cycle","fallback","lost_interest"]:
			var setback := story_of(world,hero,"disappointment")
			check(not setback.is_empty() and setback.state.career_arc == instance, "Discouragement starts Disappointment in the same arc")
			if branch == "lost_interest":
				set_counter(world,setback.instance_id,"motivation",-3)
				var terminal := advance_night(world,3)
				check("career_lost_interest" in terminal.finished[0].reasons and terminal.started.is_empty()
					and hero.profession == ProfessionType.COOK, "Loss of interest is terminal without forced career change")
			else:
				set_counter(world,setback.instance_id,"motivation",3)
				advance_night(world,3)
				check(story_of(world,hero,"perseverance").state.career_retry_used,"One return consumes the arc's retry")
				for work_night in [7,11,15]:
					world.game_time.total_minutes = (work_night-1)*1440+600
					hero.add_skill_xp(Skills.COOKING,1)
					check(advance_night(world,work_night).finished.is_empty(),"Recent awards keep the stage active")
				advance_night(world,18)
				var repeated := story_of(world,hero,"disappointment")
				check(repeated.state.career_retry_used and repeated.state.career_arc == instance,"A new setback preserves the exhausted retry")
				if branch == "fallback":
					cook(world,mentor)
					mentor.add_skill_xp(Skills.COOKING,1000)
				set_counter(world,repeated.instance_id,"motivation",3)
				var outcome := advance_night(world,19)
				check(story_of(world,hero,"perseverance").is_empty() and outcome.started.size() == int(branch == "fallback"),
					"After the retry, the arc can only use a valid mentor")
		else:
			check(result.started.is_empty(),"Expiry, departure and changing the original profession suppress continuation")
		world.free()
		await process_frame

func professional_progress() -> void:
	for scenario in ["insecurity","perseverance","disappointment"]:
		var world := career_world(0,true)
		var hero: RefCounted = world.residents[0]
		cook(world,hero)
		link(world,hero,world.residents[1],1)
		var instance := start_career(world,scenario,hero)
		if scenario != "perseverance":
			set_counter(world,instance,"confidence" if scenario == "insecurity" else "motivation",-3)
		hero.add_skill_xp(Skills.CRAFTING,1000)
		check(not story_of(world,hero,scenario).state.get("career_rank_raised",false),"Other skills never advance the professional arc")
		var roll := ExperienceRoll.new()
		roll.value = 0.99
		hero.xp_rng = roll
		var final_night := 16 if scenario == "perseverance" else 11
		world.game_time.total_minutes = (final_night-1)*1440+1379
		hero.add_skill_xp(Skills.COOKING,400)
		check(story_of(world,hero,scenario).state.career_rank_raised,"The ordinary rank receipt records the original professional promotion")
		var result := advance_night(world,16 if scenario == "perseverance" else 11)
		check("career_rank_raised" in result.finished[0].reasons and not story_of(world,hero,"inspiration").is_empty(),
			"Rank takes precedence over score and duration")
		check(not story_of(world,hero,"pride").is_empty(),
			"Pride remains independently registered for the same skill-confirmation channel")
		hero.add_skill_xp(Skills.COOKING,3000)
		var ending := advance_night(world,17 if scenario == "perseverance" else 12)
		check(ending.finished.any(func(row): return row.definition_id == "inspiration" and "career_mastered" in row.reasons),
			"Inspiration closes at the master rank")
		world.free()
		await process_frame

func professional_xp() -> void:
	var world := career_world()
	var hero: RefCounted = world.residents[0]
	check(world.player_control.assign_profession(hero.id,ProfessionType.SAWYER),"The fixture starts working as a sawyer")
	start_career(world,"perseverance",hero)
	var roll := ExperienceRoll.new()
	hero.xp_rng = roll
	var award := WorkExperience.for_operation(&"sawmill_plank")
	roll.value = 0.19
	check(hero.award_skill_xp(award) and hero.get_skill_xp(Skills.WOODWORKING) == 7
		and hero.get_skill_xp(Skills.CRAFTING) == 1 and roll.calls == 1,"One ordinary roll doubles only the professional part of the work award")
	roll.value = 0.21
	hero.award_skill_xp(award)
	check(hero.get_skill_xp(Skills.WOODWORKING) == 10 and hero.get_skill_xp(Skills.CRAFTING) == 2,
		"Outside the extra interval the same batch gains its ordinary XP")
	start_career(world,"inspiration",hero)
	roll.value = 0.29
	check(hero.add_skill_xp(Skills.WOODWORKING,10,26) and hero.get_skill_xp(Skills.WOODWORKING) == 26,
		"The more recent Inspiration wins among overlapping career bonuses and still respects the training cap")
	check(not hero.add_skill_xp(Skills.WOODWORKING,10,26) and roll.calls == 3,"An already reached cap does not consume a random roll")
	roll.value = 0.31
	hero.add_skill_xp(Skills.WOODWORKING,10)
	check(hero.get_skill_xp(Skills.WOODWORKING) == 36,"The overlapping 20 and 30 percentage points do not sum")
	var director: RefCounted = world.story_director
	world.game_time.total_minutes = 1380+5*1440-1
	hero.add_skill_xp(Skills.WOODWORKING,1)
	check(advance_night(world,8).finished.any(func(row): return row.definition_id == "inspiration")
		and director.professional_xp_bonus(hero,Skills.WOODWORKING) == 0.20,
		"The earlier bonus resumes after the newer story expires")
	world.player_control.assign_profession(hero.id,ProfessionType.COOK)
	world.player_control.assign_profession(hero.id,ProfessionType.SAWYER)
	check(world.story_director.professional_xp_bonus(hero,Skills.WOODWORKING) == 0.0,
		"Changing the profession stops the original story bonus even after returning to it")
	advance_night(world,9)
	start_career(world,"inspiration",hero)
	start_career(world,"perseverance",hero)
	check(director.professional_xp_bonus(hero,Skills.WOODWORKING) == 0.20,
		"The newest modifier wins even when it is smaller")
	world.free()
	await process_frame

func recent_experience() -> void:
	var world := career_world()
	var hero: RefCounted = world.residents[0]
	var director: RefCounted = world.story_director
	cook(world,hero)
	var definitions := [director._definitions.insecurity,director._definitions.perseverance]
	var start_minute: int = world.game_time.total_minutes
	for definition in definitions:
		check(not director._fits(hero,definition,"hero",world.player_control),"No award means no professional story")
	hero.add_skill_xp(Skills.CRAFTING,15)
	check(hero.last_professional_xp_minute == -1, "Secondary XP cannot satisfy professional eligibility")
	hero.add_skill_xp(Skills.COOKING,1)
	check(hero.last_professional_xp_minute == start_minute,"The ordinary award records the confirmed clock time")
	world.game_time.total_minutes = start_minute + 3*1440
	for definition in definitions:
		check(director._fits(hero,definition,"hero",world.player_control),"Exactly three days old is still within the window")
	world.game_time.total_minutes += 1
	hero.add_skill_xp(Skills.COOKING,1,1)
	for definition in definitions:
		check(not director._fits(hero,definition,"hero",world.player_control),"A capped award cannot refresh an expired window")
	hero.award_skill_xp(WorkExperience.for_operation(&"fried_mushroom"))
	check(hero.last_professional_xp_minute == world.game_time.total_minutes,"A successful production award refreshes the window")
	world.player_control.assign_profession(hero.id,ProfessionType.SAWYER)
	cook(world,hero)
	check(hero.last_professional_xp_minute == -1,"A profession change ends the previous period of employment")
	var instance := start_career(world,"disappointment",hero)
	set_counter(world,instance,"motivation",3)
	var ending := advance_night(world,5)
	check(ending.finished.size() == 1 and ending.started.is_empty(),
		"A ready Disappointment hero without current professional XP cannot start Perseverance")
	world.free()
	await process_frame

func inactivity() -> void:
	for refreshed in [false,true]:
		var world := career_world()
		var hero: RefCounted = world.residents[0]
		cook(world,hero)
		world.game_time.total_minutes = 420 # The admission award predates the active story.
		hero.add_skill_xp(Skills.COOKING,1)
		start_career(world,"perseverance",hero)
		check(advance_night(world,5).finished.is_empty(),"Four full days do not end Perseverance")
		if refreshed:
			world.game_time.total_minutes = 1380+5*1440-1
			hero.award_skill_xp(WorkExperience.for_operation(&"fried_mushroom"))
		else:
			hero.add_skill_xp(Skills.CRAFTING,1)
		var outcome := advance_night(world,6)
		if refreshed:
			check(outcome.finished.is_empty(),"A confirmed award restarts the inactivity interval")
			check(advance_night(world,10).finished.is_empty(),"The refreshed timer holds for nearly five days")
			outcome = advance_night(world,11)
		check(outcome.finished.size() == 1 and outcome.finished[0].reasons == ["career_inactivity"]
			and outcome.started.is_empty(),"Five active days without professional XP end the story without disappointment")
		check(world.story_director.professional_xp_bonus(hero,Skills.COOKING) == 0.0,
			"The bonus ends with the story")
		world.free()
		await process_frame
	var expired := career_world()
	var hero: RefCounted = expired.residents[0]
	cook(expired,hero)
	start_career(expired,"perseverance",hero)
	var late := advance_night(expired,16)
	check(late.finished[0].reasons.has("duration") and late.finished[0].reasons.has("career_inactivity")
		and late.started.is_empty(),"A skipped night cannot turn inactivity into Disappointment at the deadline")
	expired.free()
	await process_frame

func production_social_gate() -> void:
	var world := career_world(0,false,true)
	var director: RefCounted = world.story_director
	var hero: RefCounted = world.residents[0]
	var partner: RefCounted = world.residents[1]
	var authored := ["insecurity","perseverance","disappointment","inspiration"]
	var counts := [0,0]
	for id in director._definitions:
		if id in authored:
			check(is_equal_approx(director._definitions[id].social_event_chance,0.2),"The production career story has 20 percent social admission")
			counts[0] += 1
		else:
			check(not director._definitions[id].has("social_event_chance"),"Other stories retain the ordinary probability")
			counts[1] += 1
	check(counts == [4,12],"All sixteen production definitions were verified")
	var probe := RandomNumberGenerator.new()
	var seeds := [-1,-1]
	for candidate in 100:
		probe.seed = candidate
		if probe.randf() >= 0.5: continue
		probe.randf()
		seeds[int(probe.randf()<0.2)] = candidate
		if not -1 in seeds: break
	check(not -1 in seeds,"Both outcomes exist after the ordinary gate")
	# Only the newer story's gate is considered. The older story is admitted
	# at 100 percent but may not be retried after the newer offer is declined.
	director._definitions.insecurity.social_event_chance = 1.0
	cook(world,hero)
	start_career(world,"insecurity",hero)
	start_career(world,"disappointment",hero)
	var committed: Array = []
	world.day_events.event_committed.connect(func(context, _receipt): committed.append(context))
	for passes in [false,true]:
		world.day_events.rng.seed = seeds[int(passes)]
		world.social_events.rng.cursor = 0
		world.social_events.rng.rolls = [100,100]
		var contact_result: RefCounted = world.social_events.resolve(hero,partner,SocialResult.Context.CONVERSATION)
		var expected := "disappointment.support_actor" if passes else "social.conversation_pleasant"
		check(committed.size() == 1 + int(passes) and committed.back().definition_id == expected,
			"The chosen story either commits or falls back to the existing background")
		var rng_state: int = world.day_events.rng.state
		world.social_events.interaction_committed.emit(contact_result)
		check(committed.size() == 1 + int(passes) and world.day_events.rng.state == rng_state,
			"A repeated receipt cannot generate another gate or background")
	check(story_of(world,hero,"insecurity").state.confidence == 0,"A rejected newer story cannot retry the older story")
	personal(world,"leisure.completed","unchecked-social",{"mood":70})
	check(story_of(world,hero,"disappointment").state.motivation == 2,"Personal events retain the ordinary 50 percent gate")
	world.free()
	await process_frame
