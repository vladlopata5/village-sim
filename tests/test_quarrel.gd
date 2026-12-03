extends "res://tests/test_competition_main.gd"

const QuarrelEvent := "quarrel.conflict"
const Shift := 35.0

class RejectingConflictStore extends "res://scripts/moodlet_store.gd":
	func prepare_add(record: Dictionary) -> Dictionary:
		if record.id == "conflict": return {}
		return super.prepare_add(record)

func _run() -> void:
	probability_transfer()
	await casting()
	await opinion_by_context()
	await conflict_and_weakening()
	await rejected_conflict()
	await nightly_endings()
	print("Quarrel: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func probability_transfer() -> void:
	for attitude in range(-130, 131):
		var ordinary := SocialService.reaction_probabilities(attitude)
		var changed := SocialService.reaction_probabilities(attitude, Shift)
		var transfer := minf(Shift, minf(ordinary[2] - 10, 80 - ordinary[0]))
		check(changed == [ordinary[0] + transfer, ordinary[1], ordinary[2] - transfer], "Only the allowable portion of the positive probability is transferred")
		check(changed[0] >= 10 and changed[0] <= 80 and changed[2] >= 10 and changed[2] <= 80, "Positive and negative probabilities respect their original bounds")
	check(SocialService.reaction_probabilities(0, Shift) == [60.0, 30.0, 10.0], "A neutral attitude has a 25-point transfer capped by the positive floor")
	check(SocialService.reaction_probabilities(45, Shift) == [45.0, 10.0, 45.0], "A favorable attitude permits the full 35-point transfer")
	check(SocialService.reaction_probabilities(-45, Shift) == [80.0, 10.0, 10.0], "An unfavorable attitude at both bounds is unchanged")

func set_link(world: Node, a: RefCounted, b: RefCounted, level: int) -> void:
	var links: RefCounted = world.player_control.social_links
	if level != links.get_level(a,b):
		var minute: int = world.game_time.total_minutes
		check(links.commit_transition(links.prepare_transition(a,b,level,minute,true),minute), "The fixture sets a legal shared link")

func start_pair(world: Node, level: int) -> Dictionary:
	var a: RefCounted = world.residents[0]
	var b: RefCounted = world.residents[1]
	set_link(world,a,b,level)
	if level > 0:
		a.set_opinion(b.id,25 * level)
		b.set_opinion(a.id,25 * level)
	var probe := RandomNumberGenerator.new()
	for value in 1000:
		probe.seed = value
		if probe.randi_range(0,world.residents.size()-1)==0:
			world.story_director.rng.seed = value
			break
	world.game_time.total_minutes = 1380
	var before := [a.get_opinion(b.id), b.get_opinion(a.id), a.mood, b.mood]
	world._on_story_phase_changed("Ночь")
	var story: Dictionary = world.story_director.events_for(a)
	check([a.get_opinion(b.id), b.get_opinion(a.id), a.mood, b.mood] == before, "Night casting leaves opinions and mood unchanged")
	world.game_time.total_minutes = 1860
	return story

func casting() -> void:
	for level in [-1, 0, 1, 2, 3]:
		var world := prepare_main()
		var a: RefCounted = world.residents[0]
		var b: RefCounted = world.residents[1]
		world.player_control.assign_profession(a.id,ProfessionType.COOK)
		check(a.work_location_id.is_empty() and b.profession == ProfessionType.NONE, "Candidates have no work and their professions differ")
		MoodSetup.set_value(a,40)
		MoodSetup.set_value(b,55)
		var story := start_pair(world,level)
		check((story.get("definition_id") == "quarrel") == (level > 0), "Only the positive links start a production Quarrel")
		if level > 0 and not story.is_empty():
			check(story.state.initial_link_level == level and story.instance_id == world.story_director.events_for(b).instance_id, "Both original actors share the same story and it captures the starting level")
			check(world.story_director.active_stories().size() == 1 and world.story_director.active_stories()[0].duration_days == 10, "The initial pair starts one ten-day Quarrel regardless of role order")
			check(world.story_director.conversation_weight(a,b) == 1.0, "The Quarrel does not modify conversation selection")
		world.free()
		await process_frame
	var world := prepare_main()
	var original := start_pair(world,1)
	var first: RefCounted = world.residents[0]
	var outsider: RefCounted = world.residents[2]
	set_link(world,first,outsider,1)
	world.game_time.total_minutes = 2820
	world._on_story_phase_changed("Ночь")
	var overlapping: Array = world.story_director.stories_for(first)
	check(not world.story_director.events_for(outsider).is_empty() and overlapping.size() > 1 and not world.story_director.events_for(first, original.instance_id).is_empty(), "A resident can enter a new Quarrel without ending an existing one")
	world.free()
	await process_frame

func resolve_quarrel(world: Node, a: RefCounted, b: RefCounted, context: SocialResult.Context, rolls: Array, admitted: bool) -> RefCounted:
	world.day_events.rng.seed = gate_seed(admitted)
	world.social_events.rng.rolls = rolls
	world.social_events.rng.cursor = 0
	world.social_events.rng.neutral_participants = []
	return world.social_events.resolve(a,b,context)

func opinion_by_context() -> void:
	var world := prepare_main()
	var a: RefCounted = world.residents[0]
	var b: RefCounted = world.residents[1]
	var outsider: RefCounted = world.residents[2]
	start_pair(world,1)
	a.set_traits([Traits.Type.HOTHEADED])
	b.set_traits([Traits.Type.CALM])
	for context in SocialResult.Context.values():
		a.set_opinion(b.id,25)
		b.set_opinion(a.id,25)
		var chances := SocialService.reaction_probabilities(SocialService.attitude(a,b),Shift)
		var result := resolve_quarrel(world,b,a,context,[0.0,chances[0]+chances[1]/2.0],false)
		check(result != null and result.context == context and result.reaction_1 == SocialResult.Reaction.NEGATIVE and result.reaction_2 == SocialResult.Reaction.NEUTRAL, "Both directions use shifted reactions without changing contact context")
		check(world.social_events.rng.cursor == 2 and a.get_opinion(b.id) == 25 and b.get_opinion(a.id) == 23, "A neutral response is unchanged and a negative response is exactly -2")
		result = resolve_quarrel(world,a,b,context,[0,100],true)
		check(a.get_opinion(b.id) == 23 and b.get_opinion(a.id) == 24 and a.moodlets.get_entry("conflict").is_empty(), "An admitted mixed contact gives -2/+1 without a Conflict")
	check(world.story_director.contact_modifiers(a,outsider).is_empty(),"The modifier does not extend to other partners")
	a.set_traits([])
	outsider.set_traits([])
	a.set_opinion(outsider.id,0)
	outsider.set_opinion(a.id,0)
	MoodSetup.set_value(a,50)
	MoodSetup.set_value(outsider,50)
	var external := resolve_quarrel(world,a,outsider,SocialResult.Context.WORK,[0,40],false)
	check(external.reaction_2 == SocialResult.Reaction.NEUTRAL and a.get_opinion(outsider.id) == -1 and outsider.get_opinion(a.id) == 0, "The same resident has unmodified reactions and deltas with an outsider")
	world.free()
	await process_frame

func conflict_and_weakening() -> void:
	var world := prepare_main()
	var a: RefCounted = world.residents[0]
	var b: RefCounted = world.residents[1]
	var links: RefCounted = world.player_control.social_links
	var story := start_pair(world,1)
	MoodSetup.set_value(a,20)
	var contacts: Array = []
	world.day_events.event_committed.connect(func(context,_fact): contacts.append(context))
	var now: int = world.game_time.total_minutes
	resolve_quarrel(world,a,b,SocialResult.Context.WORK,[0,0],false)
	check(contacts.is_empty() and a.get_opinion(b.id)==23 and b.get_opinion(a.id)==23, "A failed social admission leaves only the two ordinary penalties")
	var feed_before: int = world.social_feed.messages.size()
	var contact := resolve_quarrel(world,b,a,SocialResult.Context.WORK,[0,0],true)
	check(a.get_opinion(b.id)==16 and b.get_opinion(a.id)==16 and links.get_level(a,b)==1, "An admitted Conflict adds exactly -5 to each ordinary -2")
	check(contacts.size()==1 and contacts[0].definition_id==QuarrelEvent and contacts[0].story.instance_id==story.instance_id, "Conflict takes priority over the eligible anger background")
	var chat: String = world.chat_controller.format_context(contacts[0]) if not contacts.is_empty() else ""
	check(world.social_feed.messages.size()==feed_before+1 and chat.contains("Конфликт") and chat.contains("Ссора"), "The technical story message is delivered")
	for person in [a,b]:
		var moodlet: Dictionary = person.moodlets.get_entry("conflict")
		check(not moodlet.is_empty() and moodlet.expires_at_minute==now+120 and moodlet.modifiers==[{"channel":"mood.offset","value":-10.0}], "Each actor receives the 120-minute -10 moodlet")
	world.social_events.interaction_committed.emit(contact)
	check(contacts.size()==1 and a.get_opinion(b.id)==16 and b.get_opinion(a.id)==16 and world.social_feed.messages.size()==feed_before+1, "Replaying the canonical result cannot apply Conflict twice")

	a.set_opinion(b.id,10)
	b.set_opinion(a.id,10)
	var transitions: Array = []
	links.transition_committed.connect(func(receipt):
		transitions.append(receipt.snapshot().context)
		check(a.moodlets.is_active("conflict",now) and b.moodlets.is_active("conflict",now), "Transition callbacks see both committed moodlets"))
	contact = resolve_quarrel(world,a,b,SocialResult.Context.CONVERSATION,[0,0],true)
	var fact: Dictionary = contact.confirmed_result().snapshot().context
	check(fact.opinion_after_1==8 and fact.opinion_after_2==8, "The ordinary social result alone stays above the weakening threshold")
	check(transitions.size()==1 and transitions[0].new_level==0 and links.get_level(a,b)==0 and a.get_opinion(b.id)==3 and b.get_opinion(a.id)==3, "The extra opinion change triggers exactly one natural weakening")
	check(world.story_director.events_for(a).instance_id==story.instance_id, "The story lasts until the night despite the daytime weakening")
	world.game_time.total_minutes=2820
	world._on_story_phase_changed("Ночь")
	check(world.story_director.events_for(a).is_empty() and world.story_director.contact_modifiers(a,b).is_empty(), "After weakening and the next night, the pair is ordinary again")
	resolve_quarrel(world,a,b,SocialResult.Context.CONVERSATION,[0,0],false)
	check(a.get_opinion(b.id)==2 and b.get_opinion(a.id)==2, "Normal -1 penalties return after the story ends")
	world.free()
	await process_frame

func rejected_conflict() -> void:
	var world := prepare_main()
	var a: RefCounted = world.residents[0]
	var b: RefCounted = world.residents[1]
	start_pair(world,1)
	b.moodlets = RejectingConflictStore.new(b.id)
	var commits: Array = []
	world.day_events.event_committed.connect(func(context,_fact): commits.append(context))
	resolve_quarrel(world,a,b,SocialResult.Context.WORK,[0,0],true)
	check(commits.is_empty() and a.get_opinion(b.id)==23 and b.get_opinion(a.id)==23, "A rejected moodlet rolls back both additional opinion changes and story publication")
	check(a.moodlets.get_entry("conflict").is_empty() and b.moodlets.get_entry("conflict").is_empty(), "Opinion rejection never leaves a partial moodlet package")
	set_link(world,a,b,-3)
	a.set_opinion(b.id,-99)
	b.set_opinion(a.id,-99)
	resolve_quarrel(world,a,b,SocialResult.Context.WORK,[0,0],false)
	check(a.get_opinion(b.id)==-100 and b.get_opinion(a.id)==-100, "Ordinary quarrel opinions remain bounded by the link")
	world.free()
	await process_frame

func nightly_endings() -> void:
	for mode in ["duration","departure","below_snapshot","equal_to_snapshot","above_snapshot"]:
		var world := prepare_main()
		var a: RefCounted = world.residents[0]
		var b: RefCounted = world.residents[1]
		var story := start_pair(world,2)
		var clock: Node = world.game_time
		clock.total_minutes = 1380 + (10 if mode == "duration" else 1) * 1440
		if mode == "departure": world.player_control.unregister_resident(b.id)
		if mode == "below_snapshot": set_link(world,a,b,1)
		if mode == "above_snapshot": set_link(world,a,b,3)
		var outcome: Dictionary = world.story_director.process_night()
		var ends: bool = mode in ["duration","departure","below_snapshot"]
		var completed: Array = outcome.finished.filter(func(row): return row.instance_id == story.instance_id)
		check(completed.size()==int(ends), "Night compares the current state with the saved level: " + mode)
		if ends and not completed.is_empty():
			var finish: Dictionary = completed[0]
			var expected_reason: String = {"duration":"duration", "departure":"participant_unavailable:second", "below_snapshot":"link_level_lowered"}[mode]
			check(expected_reason in finish.reasons or (mode == "departure" and "participant_unavailable:first" in finish.reasons), "Night reports the actual completion reason")
			check(finish.instance_id==story.instance_id and outcome.started.all(func(row): return row.source=="new"), "The old ID is retired and there is no continuation")
			check(not world.story_director.active_stories().any(func(row): return row.instance_id==story.instance_id), "An ordinary new start cannot reuse the finished ID")
		world.free()
		await process_frame
