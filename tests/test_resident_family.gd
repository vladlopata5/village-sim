extends "res://tests/test_day_work_business_chat.gd"

const Person = preload("res://scripts/resident_data.gd")
const Season = preload("res://scripts/season.gd")
const Registry = preload("res://scripts/player_control.gd")
const Sex = preload("res://scripts/resident_sex.gd").Type
const Family = preload("res://scripts/resident_family.gd")
const Romance = Family.Romance
const Kin = Family.Kin
const Processor = preload("res://scripts/day_event_processor.gd")
const Result = preload("res://scripts/confirmed_game_result.gd")
const JOIN := "social.became_partners"
const BREAK := "social.broke_up"

var _receipt := 0

func _run() -> void:
	age_and_grammar()
	pedigree_and_status()
	event_candidates()
	await main_route()
	print("Resident family: %d checks, %d failures" % [checks, failures])
	quit(int(failures > 0))

func age_and_grammar() -> void:
	var clock := Clock.new()
	root.add_child(clock)
	clock.set_process(false)
	clock.total_minutes = 80 * Clock.MINUTES_PER_DAY + 600
	var hatchling := Person.new("young", "Анна", 0)
	hatchling.sex = Sex.FEMALE
	hatchling.bind_result_clock(clock)
	var original := clock.total_minutes
	var year := Season.DAYS_PER_YEAR
	check(year == Season.DAYS_PER_SEASON * Season.Type.size(), "Calendar year follows the existing seasons")
	for row in [[0, Person.AgeStage.EGG], [year-1, Person.AgeStage.EGG], [year, Person.AgeStage.TADPOLE],
			[3*year-1, Person.AgeStage.TADPOLE], [3*year, Person.AgeStage.ADOLESCENT],
			[5*year-1, Person.AgeStage.ADOLESCENT], [5*year, Person.AgeStage.ADULT]]:
		clock.total_minutes = original + int(row[0]) * Clock.MINUTES_PER_DAY
		check(hatchling.age_days() == row[0] and hatchling.age_stage() == row[1], "Exact boundary in calendar days %s" % row[0])
		check(hatchling.is_adult() == (row[1] == Person.AgeStage.ADULT), "Adult status uses the same boundary")
	hatchling.bind_result_clock(clock)
	check(hatchling.age == 5, "Rebinding does not reset the birthday")
	var late := Person.new("late", "Иван", 30)
	late.bind_result_clock(clock)
	check(late.age_days() == 30*year and late.is_adult(), "New resident starts at the supplied age on a later day")
	var trait_id := Person.Trait.Type.FOOLISH
	hatchling.set_traits([trait_id])
	late.set_traits([trait_id])
	check(hatchling.event_text_projection().gender == "feminine" and late.event_text_projection().gender == "masculine" and hatchling.trait_description() != late.trait_description(), "Sex drives both kinds of grammatical projection")
	check(hatchling.event_text_projection().name_forms.gen == "Анны", "Feminine name keeps the existing inflection")
	clock.free()

func make_person(registry: Registry, id: String, sex: Sex = Sex.MALE, years: int = 20) -> Person:
	var person := Person.new(id, id.capitalize(), years)
	person.sex = sex
	registry.register_resident(person)
	return person

func pedigree_and_status() -> void:
	var registry := Registry.new()
	var family := registry.family
	var grand := make_person(registry, "grand")
	var gm := make_person(registry, "gm", Sex.FEMALE)
	var parent := make_person(registry, "parent", Sex.FEMALE)
	var uncle := make_person(registry, "uncle")
	var half := make_person(registry, "half", Sex.FEMALE)
	var girl := make_person(registry, "girl", Sex.FEMALE)
	var boy := make_person(registry, "boy")
	var cousin := make_person(registry, "cousin")
	var unrelated := make_person(registry, "unrelated")
	var minor := make_person(registry, "minor", Sex.FEMALE, 4)
	for edge in [[grand,parent], [gm,parent], [grand,uncle], [gm,uncle], [grand,half],
			[parent,girl], [parent,boy], [uncle,cousin]]:
		check(family.add_parent(edge[0],edge[1]), "Valid direct parent edge")
	check(not family.add_parent(grand,parent) and not family.add_parent(girl,grand) and not family.add_parent(parent,parent), "Reject duplicates, indirect cycles and self")
	for row in [[girl,parent,Kin.PARENT], [parent,girl,Kin.CHILD], [girl,grand,Kin.ANCESTOR], [grand,girl,Kin.DESCENDANT],
			[parent,uncle,Kin.FULL_SIBLING], [uncle,half,Kin.HALF_SIBLING], [girl,uncle,Kin.AUNT_UNCLE],
			[uncle,girl,Kin.NIECE_NEPHEW], [girl,cousin,Kin.COUSIN]]:
		check(family.kinship(row[0], row[1]) == row[2], "Kinship identifies direction and degree")
		check(not family.can_set_romantic_status(row[0], row[1], Romance.PARTNERS), "Kinship prohibits pair formation")
	check(family.relatives_of(girl).size() == 7, "Card projection includes extended family without duplicates")
	check(not family.set_romantic_status(boy,unrelated,Romance.PARTNERS), "Same sex excluded")
	check(not family.set_romantic_status(unrelated,minor,Romance.PARTNERS), "Minor excluded")
	check(not family.set_romantic_status(girl,unrelated,Romance.MARRIED), "Marriage starts from an existing pair")
	var house := girl.household_id
	check(family.set_romantic_status(girl,unrelated,Romance.PARTNERS), "Partnership starts independently of opinion and household")
	check(family.romantic_status(unrelated,girl) == Romance.PARTNERS and family.partner_of(girl).id == unrelated.id and girl.household_id == house, "Single mutual status and no moving")
	check(not family.set_romantic_status(half,unrelated,Romance.PARTNERS), "One partner only in both orientations")
	check(not family.add_parent(parent,unrelated), "Pedigree edit cannot introduce kinship inside an existing couple")
	check(family.kinship(girl,unrelated) == Kin.NONE, "Failed pedigree edit leaves graph unchanged")
	girl.sex = Sex.MALE
	check(girl.sex == Sex.FEMALE, "An existing pair cannot become invalid via a sex update")
	check(family.set_romantic_status(unrelated,girl,Romance.MARRIED) and family.romantic_status(girl) == Romance.MARRIED, "Marriage operation changes the single mutual record")
	check(family.set_romantic_status(girl,unrelated,Romance.NONE) and not family.has_partner(unrelated), "Divorce clears both sides")
	check(family.set_romantic_status(girl,unrelated,Romance.PARTNERS), "Vacancy can be reused after divorce")
	registry.unregister_resident(unrelated.id)
	check(not family.set_romantic_status(unrelated,girl,Romance.NONE) and family.has_partner(girl), "Temporary absence preserves identified partnership")
	var replacement := make_person(registry, unrelated.id)
	check(not family.has_partner(girl) and not family.has_partner(replacement), "Reused ID cannot inherit partner")
	registry.unregister_resident(parent.id,true)
	check(family.kinship(girl,boy) == Kin.HALF_SIBLING, "Absent shared parent still determines kinship")
	var new_parent := make_person(registry,parent.id,Sex.FEMALE)
	check(family.kinship(girl,new_parent) == Kin.NONE and family.relatives_of(girl).any(func(row): return row.id == parent.id and row.instance == parent.get_instance_id()), "Archived kin belongs to the original identity")
	check(family.add_parent(uncle,girl), "Pedigree can contain more than one path to a relative")
	check(family.relatives_of(girl).all(func(row): return row.instance != girl.get_instance_id()), "No derived path lists a resident as their own relative")

func set_level(registry: Registry, first: Person, second: Person, level: int, minute: int) -> void:
	var links := registry.social_links
	if links.get_level(first, second) == level: return
	check(links.commit_transition(links.prepare_transition(first,second,level,minute,true),minute), "Test scenario sets ordinary link through the real store")

func make_fact(person: Person, other: Person, minute: int, reaction: String) -> Result:
	_receipt += 1
	return Result.new(self, "social.resolved", str(_receipt), minute, [Result.resident(person, "actor"), Result.resident(other, "other")],
		{"reaction_1": reaction, "reaction_2": reaction, "interaction": "CONVERSATION"})

func event_candidates() -> void:
	var registry := Registry.new()
	var a := make_person(registry,"a")
	var b := make_person(registry,"b",Sex.FEMALE)
	var rival := make_person(registry,"rival",Sex.FEMALE)
	var clock := Clock.new()
	var minute := clock.total_minutes
	var processor := Processor.new()
	processor.setup(registry,clock)
	var backgrounds: Array = JSON.parse_string(FileAccess.get_file_as_string("res://assets/events/day_background.json"))
	var join: Dictionary = backgrounds.filter(func(row): return row.id == JOIN)[0]
	var breakup: Dictionary = backgrounds.filter(func(row): return row.id == BREAK)[0]
	check(join.weight < 1 and breakup.weight == 1, "Formation is the rare weighted candidate")
	check(processor.handle(make_fact(a,b,minute,"POSITIVE"),1.0,[],[join]).status == "no_match", "Positive reaction alone is not enough")
	set_level(registry,a,b,1,minute)
	check(processor.handle(make_fact(a,b,minute,"NEUTRAL"),1.0,[],[join]).status == "no_match", "Mutual positive reactions required")
	var joining := make_fact(a,b,minute,"POSITIVE")
	check(processor.handle(joining,1.0,[],[join]).status == "completed" and registry.family.romantic_status(b,a) == Romance.PARTNERS, "Event commits one shared pair")
	check(processor.handle(joining,1.0,[],[join]).status == "duplicate", "Pair receipt is consumed only once")
	set_level(registry,a,rival,1,minute)
	check(processor.handle(make_fact(a,rival,minute,"POSITIVE"),1.0,[],[join]).status == "no_match", "Occupied residents eliminated at candidate stage")
	set_level(registry,a,b,-1,minute)
	check(registry.family.set_romantic_status(a,b,Romance.MARRIED), "Test reaches married state independently of ordinary link")
	check(processor.handle(make_fact(b,a,minute,"NEGATIVE"),1.0,[],[breakup]).status == "no_match", "Ordinary breakup does not divorce spouses")
	check(registry.family.set_romantic_status(a,b,Romance.NONE) and registry.family.set_romantic_status(a,b,Romance.PARTNERS), "Restore regular partnership")
	var ending := make_fact(b,a,minute,"NEGATIVE")
	check(processor.handle(ending,1.0,[],[breakup]).status == "completed" and not registry.family.has_partner(a) and not registry.family.has_partner(b), "Mutual negative on a negative link breaks either orientation")
	check(processor.handle(ending,1.0,[],[breakup]).status == "duplicate", "Breakup receipt cannot be replayed")
	var invalid := join.duplicate(true)
	invalid.conditions = []
	check(registry.family.add_parent(a,b), "Set up close relatives")
	check(processor.handle(make_fact(a,b,minute,"POSITIVE"),1.0,[],[invalid]).status == "prepare_failed", "Commit enforces kinship even without event conditions")
	var mixed := join.duplicate(true)
	mixed.id = "test.atomic"
	mixed.conditions = []
	mixed.effects.append({"op":"moodlet.add","owner":"missing","definition":"broken","duration_minutes":120})
	check(processor.handle(make_fact(a,rival,minute,"POSITIVE"),1.0,[],[mixed]).status == "prepare_failed" and not registry.family.has_partner(a), "Another effect's failure rolls back a prepared romance")
	clock.free()

func main_route() -> void:
	var world := prepare_main()
	var registry: Registry = world.player_control
	var a: Person = world.residents[0]
	var b: Person = world.residents[1]
	check(world.residents.all(func(person): return person.is_adult()), "Main3D starting residents are adults")
	var outcomes: Array[String] = []
	world.day_events.event_committed.connect(func(context,_fact): outcomes.append(context.definition_id))
	world._day_background = world._day_background.filter(func(event): return event.id in [JOIN, BREAK])
	set_level(registry,a,b,1,world.game_time.total_minutes)
	a.set_opinion(b.id,19)
	b.set_opinion(a.id,19)
	world.day_events.rng.seed = gate_seed(true)
	var result := contact(world,SocialResult.Context.CONVERSATION,[100,100])
	check(result != null and outcomes == [JOIN], "A real social contact joins the pair through Main3D")
	if result == null or outcomes.is_empty():
		world.free()
		await process_frame
		return
	world.resident_selection.select(a)
	var card: Control = world.resident_card_view()
	check(card.name_label.text.contains("♂") and card.age_label.tooltip_text == "Взрослый" and card.family_label.text.contains("В паре") and _relation_labels(card).contains(b.resident_name), "Card reads sex, age and partner")
	check(_relation_labels(card).count(b.resident_name) == 1 and _relation_labels(card).contains("Приятели"), "Partner and friendship appear in one row")
	var child := make_person(registry,"child",Sex.FEMALE,0)
	check(registry.family.add_parent(a,child) and _relation_labels(card).contains(child.resident_name + " · Дочь"), "Visible card reacts to pedigree changes")
	set_level(registry,a,b,-1,world.game_time.total_minutes)
	a.set_opinion(b.id,-20)
	b.set_opinion(a.id,-20)
	world.day_events.rng.seed = gate_seed(true)
	var negative := contact(world,SocialResult.Context.CONVERSATION,[0,0])
	check(negative != null and outcomes == [JOIN,BREAK] and card.family_label.text.contains("Нет пары"), "A real negative contact removes partnership and updates the card")
	world.free()
	await process_frame

func _relation_labels(card: Node) -> String:
	return "\n".join(card.get_node("%RelationshipLinks").get_children().map(func(row): return row.text))
