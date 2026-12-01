extends "res://tests/test_competition_main.gd"

class GuaranteedDouble extends RefCounted:
	func randf() -> float: return 0.0

func _run() -> void:
	await eligibility()
	await weights_and_contexts()
	await reaction_matrix()
	await teaching_rank_and_reentrancy()
	await endings()
	print("Mentorship: %d checks, %d failures" % [checks,failures])
	quit(int(failures!=0))

func prepare_mentorship(mentor_xp: int = 1000, student_xp: int = 0, condition: String = "") -> Node:
	var world := prepare_competition_world()
	var mentor: RefCounted = world.residents[0]
	var student: RefCounted = world.residents[1]
	var kitchens: Array = world.buildings.filter(func(b):return b.type==Type.FOOD and b.is_built())
	check(world.player_control.assign_workplace(mentor.id,kitchens[0].id,ProfessionType.COOK),"Mentor fixture has work")
	check(world.player_control.assign_workplace(student.id,kitchens[1].id,ProfessionType.COOK),"Student fixture has work")
	mentor.add_skill_xp(Skills.COOKING,mentor_xp)
	if student_xp>0: student.add_skill_xp(Skills.COOKING,student_xp)
	if condition=="unassigned": world.player_control.clear_work_assignment(student.id)
	if condition=="other_profession": world.player_control.assign_profession(student.id,ProfessionType.FARMER)
	if condition=="dislike":
		var links: RefCounted = world.player_control.social_links
		check(links.commit_transition(links.prepare_transition(mentor,student,-1,420),420),"Fixture begins with a negative shared link")
	var rng := RandomNumberGenerator.new()
	for value in 100:
		rng.seed=value
		if rng.randi_range(0,world.residents.size()-1)==0:
			world.story_director.rng.seed=value
			break
	world.game_time.total_minutes=1380
	world._on_story_phase_changed("Ночь")
	world.game_time.total_minutes=1860
	# Keep event assertions scoped to the authored story.
	world._day_background=[]
	return world

func eligibility() -> void:
	for scenario in ["ordinary","master","unassigned","other_profession","dislike","equal"]:
		var world := prepare_mentorship(3000 if scenario=="master" else 1000,1000 if scenario=="equal" else 0,scenario)
		var stories: Array = world.story_director.active_stories().filter(func(s):return s.definition_id=="mentorship")
		var eligible: bool = scenario in ["ordinary","master"]
		check(stories.size()==int(eligible),"Professional advancement, work context, nonnegative link and distinct ranks: "+scenario)
		if eligible and not stories.is_empty():
			check(stories[0].roles.mentor.id==world.residents[0].id and stories[0].roles.student.id==world.residents[1].id and stories[0].duration_days==10,"The rank determines the mentor and both actors are reserved for one story")
			check(world.story_director.active_stories().size()==1,"The same residents cannot be enrolled in multiple stories")
		world.free()
		await process_frame

func option_for(world: Node, chooser: RefCounted, other: RefCounted) -> Dictionary:
	for option in world.social_world.options_for(chooser.id):
		if option.target_id==other.id: return option
	return {}

func weights_and_contexts() -> void:
	var world := prepare_mentorship()
	var mentor: RefCounted=world.residents[0]
	var student: RefCounted=world.residents[1]
	var stranger: RefCounted=world.residents[2]
	for person in [mentor,student,stranger]: person.activity=Activity.Type.IDLE
	var story_weight: Callable=world.social_world.conversation_weight
	world.social_world.conversation_weight=Callable()
	var base: Dictionary=option_for(world,mentor,student)
	var reverse: Dictionary=option_for(world,student,mentor)
	var third: Dictionary=option_for(world,mentor,stranger)
	world.social_world.conversation_weight=story_weight
	check(not base.is_empty() and not reverse.is_empty() and is_equal_approx(option_for(world,mentor,student).get("option_weight",0.0),3.0*base.get("option_weight",0.0)) and is_equal_approx(option_for(world,student,mentor).get("option_weight",0.0),3.0*reverse.get("option_weight",0.0)), "Existing world weights are multiplied by three both ways")
	check(not third.is_empty() and option_for(world,mentor,stranger)==third,"An ordinary interlocutor retains the same option")
	student.activity=Activity.Type.SLEEPING
	check(option_for(world,mentor,student).is_empty(),"The multiplier cannot make an unavailable resident eligible")
	student.activity=Activity.Type.IDLE
	for kind in ["CONVERSATION","MEAL","RECIPE"]:
		var chosen:=0
		for sample in 100:
			if world.social_contacts._pick_participant(mentor,[student,stranger],kind,(sample+0.5)/100.0)==student:chosen+=1
		check(chosen==(75 if kind=="CONVERSATION" else 50),"Weighted choice uses the same one draw on the existing eligible pool: "+kind)
	for context in [SocialResult.Context.MEAL,SocialResult.Context.WORK,SocialResult.Context.LEISURE]:
		var result:=resolve_contact(world,mentor,student,[100,100],context)
		check(result!=null and result.context==context,"Other contact contexts stay unchanged")
	var ordinary:=resolve_contact(world,mentor,stranger,[100,100])
	check(ordinary!=null and ordinary.context==SocialResult.Context.CONVERSATION and student.get_skill_xp(Skills.COOKING)==0,"No substitutions or XP outside the teaching pair")
	world.free()
	await process_frame

func resolve_contact(world: Node, a: RefCounted, b: RefCounted, rolls: Array, context: int = SocialResult.Context.CONVERSATION) -> RefCounted:
	world.social_events.rng.rolls=rolls.duplicate()
	world.social_events.rng.cursor=0
	world.social_events.rng.neutral_participants=[a,b]
	return world.social_events.resolve(a,b,context)

func has_effect(person: RefCounted, id: String, delta: int, now: int) -> bool:
	var moodlet: Dictionary=person.moodlets.get_entry(id)
	return not moodlet.is_empty() and moodlet.expires_at_minute==now+120 and moodlet.modifiers==[{"channel":"mood.offset","value":float(delta)}]

func reaction_matrix() -> void:
	for inverse in [false,true]:
		for mentor_roll in [0,50,100]:
			for student_roll in [0,50,100]:
				var world:=prepare_mentorship()
				var mentor: RefCounted=world.residents[0]
				var student: RefCounted=world.residents[1]
				var events: Array=[]
				world.day_events.event_committed.connect(func(context,_fact):events.append(context))
				# The default social admission would fail with this seed.
				world.day_events.rng.seed=gate_seed(false)
				var rolls := [student_roll,mentor_roll] if inverse else [mentor_roll,student_roll]
				var result:=resolve_contact(world,student if inverse else mentor,mentor if inverse else student,rolls)
				check(result!=null and result.context==SocialResult.Context.WORK_QUESTIONS and world.social_events.rng.cursor==2,"A lesson replaces the one original contact and consumes its two reaction rolls")
				var receipt: Dictionary=result.confirmed_result().snapshot()
				check(receipt.context.lesson.student==("actor" if inverse else "other"),"Lesson receipt preserves the learner's identity in either orientation")
				var xp := 0 if 0 in rolls else 20 if rolls==[100,100] else 10
				var expected := "mentorship.both_frustrated" if rolls==[0,0] else "mentorship.unclear" if student_roll==0 else "mentorship.foolish" if mentor_roll==0 else "mentorship.explained" if rolls==[100,100] else ""
				check(student.get_skill_xp(Skills.COOKING)==xp and mentor.get_skill_xp(Skills.COOKING)==1000,"Only the learner receives the correct ordinary professional XP")
				check(events.size()==int(expected!="") and (expected=="" or events[0].definition_id==expected),"All nine reactions select the right single event or none")
				var now: int=world.game_time.total_minutes
				check(has_effect(mentor,"good_teacher",10,now)==(rolls==[100,100]) and has_effect(mentor,"foolish_student",-10,now)==(mentor_roll==0) and has_effect(student,"unclear_explanation",-10,now)==(student_roll==0),"Moodlet ownership, strength and duration match the reactions")
				check(mentor.get_opinion(student.id)==signi(mentor_roll-50) and student.get_opinion(mentor.id)==signi(student_roll-50),"The ordinary directed reaction changes opinion only once")
				world.social_events.interaction_committed.emit(result)
				check(student.get_skill_xp(Skills.COOKING)==xp and events.size()==int(expected!=""),"Replaying the canonical contact cannot award XP or effects twice")
				world.free()
				await process_frame

func teaching_rank_and_reentrancy() -> void:
	var world := prepare_mentorship(1000,380)
	var mentor: RefCounted=world.residents[0]
	var student: RefCounted=world.residents[1]
	var now: int=world.game_time.total_minutes
	student.xp_rng=GuaranteedDouble.new()
	check(student.moodlets.add({"id":"progress_driver","type":"progress_driver","created_minute":now,"expires_at_minute":now+1440,
		"source_occurrence_id":"test-lesson","modifiers":[{"channel":"xp_double_chance","chance":0.5}]}),"The standard XP modifier is active")
	world._day_background=JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/day_background.json"))
	var observed: Array=[]
	var rank_receipts: Array=[]
	var on_rank := func(_id,_skill,_old,_next):rank_receipts.append(student.skill_result())
	student.skill_raised.connect(on_rank)
	var nested := func(context,_receipt):
		observed.append(context)
		if context.definition_id=="personal.skill_progress_advanced":
			check(world.day_events.is_processing(),"Fixture starts a live contact within the ordinary daytime callback")
			resolve_contact(world,mentor,student,[100,100])
	world.day_events.event_committed.connect(nested)
	mentor.add_skill_xp(Skills.COOKING,800)
	check(student.get_skill_xp(Skills.COOKING)==420 and rank_receipts.size()==1,"Learning doubles through the standard modifier and preserves its rank receipt")
	check(observed.map(func(entry):return entry.definition_id)==["personal.skill_progress_advanced","mentorship.explained","mentorship.pride"],"The nested lesson and subsequent student rank each reach the daytime channel once")
	check(has_effect(mentor,"pride_for_student",10,now),"The learner's professional promotion rewards the assigned mentor")
	if observed.size()==3:
		check(observed[2].participants.size()==2 and observed[2].participants[1].id==mentor.id,"Rank context includes both real identities without replacing the skill receipt")
	world.day_events.event_committed.disconnect(nested)
	student.skill_raised.disconnect(on_rank)
	world.free()
	await process_frame

func endings() -> void:
	for reason in ["student_caught_up","profession_changed:mentor","became_enemies","participant_unavailable:student","duration"]:
		var world := prepare_mentorship()
		var mentor: RefCounted=world.residents[0]
		var student: RefCounted=world.residents[1]
		match reason:
			"student_caught_up":
				mentor.add_skill_xp(Skills.COOKING,800)
				student.add_skill_xp(Skills.COOKING,1000)
				world.game_time.total_minutes=2820
				var prior: Dictionary=world.story_director.process_night(func(_p):return false)
				check(prior.finished.is_empty(),"The learner must reach the mentor's current rank rather than the starting rank")
				student.add_skill_xp(Skills.COOKING,800)
			"profession_changed:mentor": world.player_control.assign_profession(mentor.id,ProfessionType.FARMER)
			"became_enemies":
				var links: RefCounted=world.player_control.social_links
				check(links.commit_transition(links.prepare_transition(mentor,student,-2,1860,true),1860),"Fixture forms a real enemy link")
			"participant_unavailable:student": world.player_control.unregister_resident(student.id,false)
		check(world.story_director.active_stories().size()==1,"The existing story awaits the next night")
		world.game_time.total_minutes=1380+1440*(10 if reason=="duration" else 2)
		var outcome: Dictionary=world.story_director.process_night(func(_p):return false)
		check(outcome.finished.size()==1 and reason in outcome.finished[0].reasons,"Real nightly ending reason: "+reason)
		check(is_equal_approx(world.story_director.conversation_weight(mentor,student),1.0) and world.story_director.lesson_for(mentor,student).is_empty(),"Finished stories immediately release their conversational behavior")
		if reason!="participant_unavailable:student":
			var result:=resolve_contact(world,mentor,student,[100,100])
			check(result!=null and result.context==SocialResult.Context.CONVERSATION,"The pair speaks normally after the story finishes")
		world.free()
		await process_frame
