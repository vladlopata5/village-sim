extends "res://tests/test_event_catalog_content.gd"
## Shared regression for disabled production stories, not a second story dispatcher.
const DISABLED_TRANSITIONS = ["social.become_acquaintances","social.become_friends","social.friendship_decline","social.acquaintances_drift_apart","social.mutual_dislike","social.find_common_ground","social.become_enemies","social.enmity_weakens"]
const LINK_COOLDOWN = preload("res://scripts/social_link_store.gd").TRANSITION_COOLDOWN_MINUTES

func has_link_effect(value: Variant) -> bool:
	if value is Dictionary:
		if value.get("op")=="link.transition":return true
		for child in value.values():
			if has_link_effect(child):return true
	elif value is Array:
		for child in value:
			if has_link_effect(child):return true
	return false

func inventory() -> void:
	var f:=fixture()
	var disabled: Array=[]
	var active:=0
	for trigger in f.service.catalog._by_trigger:
		for definition in f.service.catalog.definitions_for(trigger):
			if definition.enabled:
				active+=1
				check(not has_link_effect(definition),"No active production definition can change a link")
			else:
				disabled.append(definition.id)
				if definition.id in DISABLED_TRANSITIONS:check(has_link_effect(definition),"Archived level transition remains explicit")
	disabled.sort()
	var expected: Array=DISABLED_TRANSITIONS+["social.success_envy","social.success_admiration","social.warm_sympathy","social.character_contrast","social.awkward_conversation","social.bad_conversation","social.empty_conversation","social.one_sided_interest","social.misunderstood_conversation","social.work_pleasant_encounter","social.work_kind_word","social.work_failed_praise","social.work_argument","social.meal_pleasant_company","social.meal_treat","social.meal_persistent_host","social.meal_last_piece","personal.construction_finished","building.open.farm","building.open.sawmill","building.open.pottery_workshop","building.open.stonemason_workshop","building.open.windmill","building.open.shepherd_hut","building.open.weaver_workshop","building.open.tailor_workshop","social.rough_conversation","social.old_grudge","social.work_business_chat","social.work_useful_hint","social.work_extra_questions","social.work_ill_timed_joke","social.work_in_the_way","social.meal_funny_story","social.meal_quiet_lunch","social.meal_awkward_question","social.meal_failed_joke","social.meal_bad_manners"];expected.sort()
	check(disabled==expected and active==3 and f.service.catalog.definition_count==49,"All forty-six archived definitions remain disabled; three remain active")
	cleanup(f)

func seed_link(f: Dictionary, level: int) -> void:
	var links: RefCounted=f.control.social_links
	if level!=0:check(links.commit_transition(links.prepare_transition(f.a,f.b,level,0,true),0),"Programmatic fixture transition")
	f.clock.total_minutes=LINK_COOLDOWN+635

func verify_disabled(id: String, level: int, opinion: int) -> void:
	for context in LEGACY_STORY_CONTEXTS:
		for reverse in [false,true]:
			var f:=fixture()
			var definition:=definition_for(f,id)
			check(not definition.is_empty() and not definition.enabled and has_link_effect(definition),"Disabled production definition "+id)
			only(f,id)
			seed_link(f,level)
			var notices: Array=[]
			f.service.resident_message.connect(func(_id,_name,text):notices.append(text))
			for first_roll in [0,50,100]:
				for second_roll in [0,50,100]:
					f.a.set_opinion("b",opinion);f.b.set_opinion("a",opinion)
					f.social.rng.rolls=[first_roll,second_roll];f.social.rng.cursor=0
					var before: Dictionary=f.control.social_links.get_link(f.a,f.b)
					var a_before: int=f.a.get_opinion("b");var b_before: int=f.b.get_opinion("a")
					var actor: RefCounted=f.b if reverse else f.a
					var partner: RefCounted=f.a if reverse else f.b
					var result: RefCounted=f.social.resolve(actor,partner,context)
					check(result!=null and not result.confirmed_context().is_empty(),"Contact still commits "+id)
					var occurrence: Dictionary=result.confirmed_context()
					check(f.service.replay(occurrence.occurrence_id).status=="no_match" and f.control.social_links.get_link(f.a,f.b)==before,"No automatic level/revision/cooldown change "+id)
					var da: int=SocialService.delta(result.reaction_2 if reverse else result.reaction_1)
					var db: int=SocialService.delta(result.reaction_1 if reverse else result.reaction_2)
					check(f.a.get_opinion("b")==a_before+da and f.b.get_opinion("a")==b_before+db,"Both directed opinions keep normal reactions "+id)
					var opinions: Array=[f.a.get_opinion("b"),f.b.get_opinion("a")]
					var draws: int=f.social.rng.cursor
					f.service._on_social_committed(result)
					check(f.service.replay(occurrence.occurrence_id).duplicate and [f.a.get_opinion("b"),f.b.get_opinion("a")]==opinions and f.social.rng.cursor==draws,"Duplicate notification never reapplies a contact")
			check(f.service.completed_events().is_empty() and f.service.cooldown_history().is_empty() and f.service.chronicle.size()==0 and notices.is_empty(),"Disabled story has no narrative/cooldown consequences "+id)
			check(f.a.moodlets.size()==0 and f.b.moodlets.size()==0,"Disabled story adds no memory or moodlet "+id)
			cleanup(f)

func full_catalog_contacts() -> void:
	for level in range(-3,4):
		for context in LEGACY_STORY_CONTEXTS:
			var f:=fixture();seed_link(f,level)
			var before: Dictionary=f.control.social_links.get_link(f.a,f.b)
			for first_roll in [0,50,100]:
				for second_roll in [0,50,100]:
					f.a.set_opinion("b",level*25);f.b.set_opinion("a",level*25)
					f.social.rng.rolls=[first_roll,second_roll];f.social.rng.cursor=0
					var contact: RefCounted=f.social.resolve(f.a,f.b,context)
					check(contact!=null and f.control.social_links.get_link(f.a,f.b)==before,"Full production catalog keeps the current link at every level/context/reaction")
					for value in [f.a.get_opinion("b"),f.b.get_opinion("a")]:check(value>=level*25-25 and value<=level*25+25,"Current level opinion bounds stay intact")
			for outcome in f.service.completed_events().values():check(outcome.definition_id not in DISABLED_TRANSITIONS,"Other stories may run, old transitions cannot")
			cleanup(f)

func generic_transition_effect() -> void:
	# Explicit test-only call preserves the general transaction API; never re-enables production content.
	for invalid_text in [false,true]:
		var f:=fixture()
		var definition: Dictionary=preload("res://tests/event_test_setup.gd").definition("test.explicit.link","social.resolved")
		definition.roles["other"]={"type":"resident","from":"ctx.other"}
		definition.effects=[{"op":"link.transition","owner":{"role":"actor"},"target":{"role":"other"},"level":1}]
		if invalid_text:definition.text.chronicle="{actor.missing}"
		load_content(f,{"definitions":[definition]})
		var outcome:=fire(f)
		check(f.control.social_links.get_level(f.a,f.b)==(0 if invalid_text else 1),"Explicit generic transition remains atomic")
		check(f.service.chronicle.size()==(0 if invalid_text else 1) and outcome.status==("text_failed" if invalid_text else "completed"),"Explicit transaction validates before writing")
		var before: Dictionary=f.control.social_links.get_link(f.a,f.b)
		f.service.replay(f.service.last_occurrence().occurrence_id)
		check(f.control.social_links.get_link(f.a,f.b)==before,"Generic transaction replay is idempotent")
		cleanup(f)

func _run() -> void:
	inventory()
	verify_disabled("social.become_acquaintances",0,9)
	full_catalog_contacts()
	generic_transition_effect()
	print("Disabled link transitions: %d checks, %d failures" % [checks,failures])
	quit(int(failures!=0))
