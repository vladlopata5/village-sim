extends "res://tests/test_social_game_events.gd"
const MoodSetup = preload("res://tests/mood_test_setup.gd")

func fixture(people: Array = []) -> Dictionary:
	var f := super.fixture(people)
	f.social.rng.neutral_participants = [f.a, f.b] # Semantic neutral fixture rolls, not a fixed probability.
	f.service._load_catalogs() # Production catalog, not the controlled historical fixture.
	return f

func definition_for(f: Dictionary, id: String) -> Dictionary:
	for trigger in ["social.resolved", "skill.raised"]:
		for definition in f.service.catalog.definitions_for(trigger):
			if definition.id == id: return definition
	return {}

func only(f: Dictionary, id: String) -> void:
	var definition := definition_for(f, id)
	check(not definition.is_empty(), "Production content contains " + id)
	load_content(f, {"definitions": [definition]})


func fire(f: Dictionary, context: int = SocialResult.Context.CONVERSATION) -> Dictionary:
	var source: RefCounted = f.social.resolve(f.a, f.b, context as SocialResult.Context)
	return f.service.replay(source.confirmed_context().occurrence_id)

const RETIRED_SOCIAL := ["social.success_envy", "social.success_admiration", "social.warm_sympathy", "social.character_contrast", "social.awkward_conversation", "social.bad_conversation", "social.empty_conversation", "social.one_sided_interest", "social.misunderstood_conversation"]
func _run() -> void:
	var f := fixture()
	var active: Array = []
	for bucket in f.service.catalog._by_trigger.values():
		for definition in bucket:
			if definition.enabled: active.append(definition.id)
	active.sort()
	check(f.service.catalog.definition_count == 49 and active == ["personal.skill_progress", "personal.skill_progress_advanced", "personal.well_fed"], "Exactly three personal definitions remain active")
	f.a.add_skill_xp(Skill.Type.GATHERING, 1000)
	check(f.service.completed_events().size() == 1 and f.a.moodlets.is_active("pride",f.clock.total_minutes), "The real remaining skill channel still executes")
	cleanup(f)
	for id in RETIRED_SOCIAL: retired_social(id)
	print("Retired social catalog: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func retired_social(id: String) -> void:
	for context in LEGACY_STORY_CONTEXTS:
		for first in [0,50,100]:
			for second in [0,50,100]:
				var f := fixture(); prime(f)
				only(f,id)
				check(not definition_for(f,id).enabled, "Production social definition remains archived: " + id)
				f.social.rng.rolls = [first,second]
				var before: Array = [f.a.moodlets.find(),f.b.moodlets.find(),f.service.chronicle.entries()]
				var messages: Array = []
				f.service.resident_message.connect(func(a,b,text): messages.append([a,b,text]))
				var source: RefCounted = f.social.resolve(f.a,f.b,context,["EATING"],["EATING"])
				var result: Dictionary = f.service.replay(source.confirmed_context().occurrence_id)
				var fact: Dictionary = source.confirmed_result().snapshot().context
				check(result.status == "no_match" and messages.is_empty() and before == [f.a.moodlets.find(),f.b.moodlets.find(),f.service.chronicle.entries()], "Archived definition adds no effects, chat or chronicle in any reaction pair")
				check(f.a.get_opinion(f.b.id) == fact.opinion_after_1 and f.b.get_opinion(f.a.id) == fact.opinion_after_2, "Only the confirmed directed opinion changes remain")
				var draws: int = f.service.executor.rng.draws
				f.social.interaction_committed.emit(source)
				check(f.service.executor.rng.draws == draws and messages.is_empty(), "Repeat cannot revive archived consequences")
				cleanup(f)
