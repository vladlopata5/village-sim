extends SceneTree

const Clock = preload("res://scripts/game_time.gd")
const Person = preload("res://scripts/resident_data.gd")
const Family = preload("res://scripts/resident_family.gd")
const Sex = preload("res://scripts/resident_sex.gd").Type
const Romance = Family.Romance
const Registry = preload("res://scripts/player_control.gd")
const Love = preload("res://scripts/love_arc.gd")
const Director = preload("res://scripts/night_story_director.gd")
const Catalog = preload("res://scripts/story_event_catalog.gd")
const Processor = preload("res://scripts/day_event_processor.gd")
const Receipt = preload("res://scripts/confirmed_game_result.gd")
const Chat = preload("res://scripts/chat_controller.gd")
var checks := 0
var failures := 0
var sequence := 0

func _initialize() -> void: call_deferred("run")

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)

func load_json(path: String) -> Array:
	return JSON.parse_string(FileAccess.get_file_as_string("res://assets/" + path))

func setup() -> Dictionary:
	var clock := Clock.new()
	root.add_child(clock)
	clock.set_process(false)
	clock.total_minutes = 9 * Clock.MINUTES_PER_DAY + Clock.NIGHT_START
	var registry := Registry.new()
	var people: Array[Person] = []
	for i in 5:
		var person := Person.new(str(i),"Житель %d" % i,20)
		person.sex = Sex.MALE if i in [0,2] else Sex.FEMALE
		registry.register_resident(person)
		person.bind_result_clock(clock)
		person.moodlets.bind_clock(clock)
		people.append(person)
	var director := Director.new()
	director.setup(registry,clock)
	director.rng.seed = 42
	registry.family.romance_committed.connect(director.observe_romance)
	registry.social_links.transition_committed.connect(director.observe_relationship)
	var definitions := load_json("stories/love.json") + load_json("stories/embitterment.json")
	for definition in definitions: definition.weight = 0
	check(director.configure(definitions),"All twelve production definitions and existing Embitterment validate")
	var catalog := Catalog.new()
	check(catalog.configure(load_json("events/story_love.json"),load_json("events/story_shared.json")),"Production event applications validate")
	var processor := Processor.new()
	processor.setup(registry,clock,director)
	return {"clock":clock,"registry":registry,"family":registry.family,"director":director,"catalog":catalog,"processor":processor,
		"a":people[0],"b":people[1],"c":people[2],"d":people[3],"e":people[4]}

func clean(f: Dictionary) -> void:
	f.clock.free()

func link(f: Dictionary, a: Person, b: Person, to: int) -> void:
	var store: RefCounted = f.registry.social_links
	if store.get_level(a,b) == to: return
	check(store.commit_transition(store.prepare_transition(a,b,to,f.clock.total_minutes,true),f.clock.total_minutes),"Ordinary link fixture uses normal validation")

func bond(f: Dictionary, a: Person, b: Person, status: Romance, source: String = "", minute: int = -1) -> bool:
	return f.family.set_romantic_status(a,b,status,f.clock.total_minutes if minute < 0 else minute,source)

func pair(f: Dictionary) -> Dictionary: return Love.pair(f.a,f.b)

func start(f: Dictionary, id: String, cast: Dictionary, source: String = "continuation", context: Dictionary = {}) -> Dictionary:
	var outcome := {"started":[]}
	var director: Director = f.director
	var night: int = f.clock.get_day()
	var started := director._start(director._definitions[id],cast,f.registry,night,outcome,source,"",context)
	check(started,"Start %s" % id)
	return director._active.back() if started else {}

func night(f: Dictionary, days: int = 0) -> Dictionary:
	f.clock.total_minutes += Clock.MINUTES_PER_DAY * days
	var result: Dictionary = f.director.process_night()
	check(result.status == "processed","Night uses native director entry")
	check(f.director.active_stories().size() <= Director.MAX_STORIES,"Global limit")
	return result

func active(f: Dictionary, id: String) -> Array:
	return f.director._active.filter(func(story): return story.definition_id == id)

func reason(outcome: Dictionary, id: String, text: String) -> bool:
	return outcome.finished.any(func(row): return row.definition_id == id and text in row.reasons)

func story_fact(f: Dictionary, a: Person, b: Person, kind: String, context: Dictionary) -> Receipt:
	sequence += 1
	var identities := [Receipt.resident(a,"actor")]
	if b != null: identities.append(Receipt.resident(b,"other"))
	return Receipt.new(self,kind,str(sequence),f.clock.total_minutes,identities,context)

func run() -> void:
	candidate_rules()
	pathways()
	pair_receipts_and_causality()
	triangle_and_jealousy()
	discord_and_reconciliation()
	marriage_and_external_end()
	lifetimes_and_thresholds()
	event_matrix()
	await production()
	print("Love and jealousy: %d checks, %d failures" % [checks,failures])
	quit(int(failures != 0))

func candidate_rules() -> void:
	var f := setup()
	link(f,f.a,f.b,1)
	check(Love.candidates("infatuation",f.a,f.registry.get_residents(),f.registry,f.clock.total_minutes).size()==1,"Eligible standalone infatuation")
	check(f.family.add_parent(f.a,f.b),"Build close kin")
	check(Love.candidates("infatuation",f.a,f.registry.get_residents(),f.registry,f.clock.total_minutes).is_empty(),"Direct relation excludes infatuation")
	clean(f)
	f = setup()
	link(f,f.a,f.b,2)
	check(bond(f,f.a,f.b,Romance.PARTNERS,"",f.clock.total_minutes-7*Clock.MINUTES_PER_DAY+1),"Create almost seven-day partnership")
	check(Love.candidates("serious_intentions",f.a,f.registry.get_residents(),f.registry,f.clock.total_minutes).is_empty(),"Serious intentions requires seven completed days")
	f.clock.total_minutes += 1
	check(Love.candidates("serious_intentions",f.a,f.registry.get_residents(),f.registry,f.clock.total_minutes).size()==1,"Seven-day boundary")
	check(Love.candidates("jealousy",f.a,f.registry.get_residents(),f.registry,f.clock.total_minutes).is_empty(),"No compatible rival without positive link")
	link(f,f.b,f.c,1)
	check(Love.candidates("jealousy",f.a,f.registry.get_residents(),f.registry,f.clock.total_minutes).size()==1,"Jealousy can find the compatible rival of the partner")
	bond(f,f.c,f.d,Romance.PARTNERS)
	check(Love.candidates("infatuation",f.b,f.registry.get_residents(),f.registry,f.clock.total_minutes).is_empty(),"A crush cannot start when both actors already have other partners")
	check(f.family.romance_since(f.a,f.b) == f.clock.total_minutes - 7*Clock.MINUTES_PER_DAY,"Initial formation time retained")
	clean(f)

func pathways() -> void:
	var f := setup()
	link(f,f.a,f.b,1)
	var inf := start(f,"infatuation",pair(f),"new")
	check(f.director.conversation_weight(f.a,f.b)==3 and f.director.conversation_weight(f.b,f.a)==1,"Crush weighting directed")
	check(f.director.contact_modifiers(f.a,f.b)=={"actor":{"positive_to_negative":-20.0}},"Crush reaction modifier directed")
	inf.state.resolve = 4
	check(not reason(night(f),"infatuation","ready_to_court"),"Infatuation has no early transition")
	inf.state.resolve = 5
	check(reason(night(f,1),"infatuation","ready_to_court") and active(f,"courtship").size()==1,"At five points free residents begin courtship")
	active(f,"courtship")[0].state.reciprocity = 5
	var out := night(f,1)
	check(reason(out,"courtship","partnership_formed") and active(f,"honeymoon").size()==1,"Courtship owns formation and one honeymoon")
	check(out.started.size()==1 and out.started[0].source=="continuation" and out.started[0].predecessor=="courtship","Formation is not replayed as independent trigger")
	check(f.family.romantic_status(f.b,f.a)==Romance.PARTNERS,"Both sides share one partnership")
	link(f,f.a,f.b,0)
	check(reason(night(f,1),"honeymoon","relationship_cooled") and active(f,"cooling").size()==1,"Honeymoon cools at neutral link")
	link(f,f.a,f.b,-1)
	check(reason(night(f,1),"cooling","discord") and active(f,"family_discord").size()==1,"Deterioration from cooling produces discord")
	clean(f)

func pair_receipts_and_causality() -> void:
	var f := setup()
	link(f,f.a,f.b,1)
	start(f,"infatuation",pair(f),"new")
	start(f,"courtship",pair(f))
	var seen: Array = []
	f.family.romance_committed.connect(func(fact): seen.append(fact))
	var background := load_json("events/day_background.json").filter(func(row): return row.id=="social.became_partners")
	var fact := story_fact(f,f.b,f.a,"social.resolved",{"reaction_1":"POSITIVE","reaction_2":"POSITIVE","interaction":"WORK"})
	check(f.processor.handle(fact,1.0,[],background).status=="completed","Confirmed background forms the couple")
	check(f.processor.handle(fact,1.0,[],background).status=="duplicate" and seen.size()==1,"Replay emits no second romance receipt")
	f.director.observe_romance(seen[0])
	var out := night(f)
	check(reason(out,"infatuation","actors_became_partners") and reason(out,"courtship","actors_became_partners"),"Outside formation ends both prior offers without their own continuation")
	check(out.started.size()==1 and out.started[0].source=="trigger" and active(f,"honeymoon").size()==1,"Exactly one honeymoon for the external receipt")
	clean(f)
	f = setup()
	start(f,"courtship",pair(f))
	check(bond(f,f.b,f.c,Romance.PARTNERS,"other-story"),"Another story commits external formation")
	check(reason(night(f),"courtship","external_relationship_change") and active(f,"love_triangle").is_empty(),"Another story owns the outcome")
	clean(f)
	f = setup()
	start(f,"courtship",pair(f))
	link(f,f.a,f.b,1)
	check(bond(f,f.b,f.c,Romance.PARTNERS),"A spontaneous new third partner")
	check(reason(night(f),"courtship","one_partner_attached") and active(f,"love_triangle").size()==1,"Spontaneous change triggers the requested triangle")
	clean(f)
	f = setup()
	check(bond(f,f.a,f.b,Romance.PARTNERS),"Create seeded pair")
	f.a.set_opinion(f.b.id,-7)
	f.b.set_opinion(f.a.id,-17)
	check(bond(f,f.a,f.b,Romance.NONE),"External breakup")
	out = night(f)
	var hearts := active(f,"heartbreak")
	check(out.started.size()==1 and hearts.size()==1 and hearts[0].roles.hero.id==f.a.id,"Recipient is determined by pre-breakup directed opinions")
	check(hearts[0].state.original.id==f.b.id and f.a.moodlets.mood_offset()==-10,"Ex remains context and scoped heart moodlet is present")
	hearts[0].state.distress = 10
	check(reason(night(f,1),"heartbreak","embitterment"),"Heartbreak at ten continues into Embitterment")
	check(active(f,"embitterment")[0].state.lost_link.id==f.b.id and f.a.moodlets.mood_offset()==0,"Existing Embitterment receives the ex and the old scope ends")
	clean(f)
	f = setup()
	bond(f,f.a,f.b,Romance.PARTNERS)
	f.a.set_opinion(f.b.id,10)
	bond(f,f.a,f.b,Romance.NONE)
	f.registry.unregister_resident(f.b.id,true)
	var departed := night(f)
	check(departed.started.size()==1 and active(f,"heartbreak")[0].state.original.instance==f.b.get_instance_id(),"Departure of the context resident does not suppress the surviving actor's heartbreak")
	clean(f)

func triangle_and_jealousy() -> void:
	for attached in [0,1]:
		var f := setup()
		var a: Person = f.a if attached==0 else f.b
		var b: Person = f.b if attached==0 else f.a
		var third: Person = f.d if attached==0 else f.c
		link(f,a,b,1)
		bond(f,a,third,Romance.PARTNERS)
		var story := start(f,"infatuation",Love.pair(a,b),"new")
		story.state.resolve = 5
		night(f)
		var triangles := active(f,"love_triangle")
		check(triangles.size()==1 and triangles[0].roles.rival.id==third.id,"Triangle preserves the actual partner on either orientation")
		var tri: Dictionary = triangles[0]
		tri.state.reciprocity = 5
		var out := night(f,1)
		check(reason(out,"love_triangle","jealous_partner"),"Triangle at five triggers jealous partner")
		var j: Dictionary = active(f,"jealousy")[0]
		check(j.roles.hero.id==third.id and j.roles.beloved.id==a.id and j.roles.rival.id==b.id,"Jealousy casts actual partner, beloved and rival")
		check(f.director.contact_modifiers(third,a).actor.positive_to_negative==20 and f.director.contact_modifiers(third,b).actor.positive_to_negative==25,"Separate directed shifts")
		var contact := story_fact(f,b,a,"social.resolved",{"reaction_1":"POSITIVE","reaction_2":"POSITIVE","interaction":"CONVERSATION"})
		var offer: Dictionary = f.catalog.prepare(contact,f.director,f.registry)
		offer.story.social_event_chance = 1.0
		var result: Dictionary = f.processor.handle(contact,1.0,offer.definitions,[],offer.guard,offer.story)
		check(result.status=="completed" and result.context.speaker.id==third.id and j.state.jealousy==5,"Absent jealous actor reacts exactly once to B/V")
		check(Chat.new().format_context(result.context).contains("Реакция: "+third.resident_name),"Technical spectator chat names the jealous actor")
		check(f.processor.handle(contact,1.0,offer.definitions,[],offer.guard,offer.story).status=="duplicate","Spectator event cannot replay")
		j.state.jealousy = 6
		check(reason(night(f,1),"jealousy","jealousy_escalated") and active(f,"family_discord").size()==1,"Jealousy at six leads to family discord")
		clean(f)
	var f := setup()
	link(f,f.a,f.b,1)
	bond(f,f.b,f.c,Romance.PARTNERS)
	start(f,"love_triangle",Love.triangle(f.a,f.b,f.registry))
	bond(f,f.b,f.c,Romance.NONE)
	check(reason(night(f),"love_triangle","both_free") and active(f,"courtship").size()==1,"Outside spontaneous breakup frees both courting residents")
	clean(f)
	f = setup()
	bond(f,f.b,f.c,Romance.PARTNERS)
	start(f,"love_triangle",Love.triangle(f.a,f.b,f.registry))
	bond(f,f.a,f.d,Romance.PARTNERS)
	check(reason(night(f),"love_triangle","invalid_triangle") and active(f,"courtship").is_empty(),"A second attachment invalidates the original triangle")
	clean(f)

func discord_and_reconciliation() -> void:
	for status in [Romance.PARTNERS,Romance.MARRIED]:
		var f := setup()
		bond(f,f.a,f.b,Romance.PARTNERS)
		if status==Romance.MARRIED: bond(f,f.a,f.b,Romance.MARRIED)
		link(f,f.a,f.b,-1)
		start(f,"family_discord",pair(f),"new")
		start(f,"cooling",pair(f))
		link(f,f.a,f.b,-2)
		var out := night(f)
		check(reason(out,"family_discord","divorced" if status==Romance.MARRIED else "separated"),"Discord at -2 owns rupture")
		check(reason(out,"cooling","external_relationship_end") and active(f,"heartbreak").size()==1,"Other chapters end without stealing the one next chapter")
		check(f.family.romantic_status(f.a,f.b)==Romance.NONE and out.started.size()==1 and out.started[0].source=="continuation","Rupture flows through the single verified status change")
		clean(f)
	var f := setup()
	bond(f,f.a,f.b,Romance.PARTNERS)
	link(f,f.a,f.b,-2)
	start(f,"reconciliation",pair(f))
	check(not reason(night(f),"reconciliation","relapse"),"Existing hostility before reconciliation is not a new confirmed relapse")
	link(f,f.a,f.b,-3)
	check(reason(night(f,1),"reconciliation","relapse") and active(f,"family_discord").size()==1,"A new decline from -2 to -3 triggers discord")
	clean(f)
	f = setup()
	bond(f,f.a,f.b,Romance.PARTNERS)
	link(f,f.a,f.b,-1)
	var discord := start(f,"family_discord",pair(f))
	discord.state.tension = 0
	check(reason(night(f),"family_discord","tension_resolved") and active(f,"reconciliation").size()==1,"Tension at zero selects reconciliation")
	clean(f)

func marriage_and_external_end() -> void:
	var f := setup()
	bond(f,f.a,f.b,Romance.PARTNERS)
	link(f,f.a,f.b,3)
	start(f,"serious_intentions",pair(f))
	start(f,"serious_intentions",Love.pair(f.b,f.a))
	var fact := story_fact(f,f.a,f.b,"social.resolved",{"reaction_1":"POSITIVE","reaction_2":"POSITIVE","interaction":"MEAL"})
	var offer: Dictionary = f.catalog.prepare(fact,f.director,f.registry)
	offer.story.social_event_chance = 1.0
	check(f.processor.handle(fact,1.0,offer.definitions,[],offer.guard,offer.story).status=="completed","The accepted proposal actually marries the actors")
	check(f.family.romantic_status(f.a,f.b)==Romance.MARRIED,"API commits marriage")
	var out := night(f)
	check(out.started.size()==1 and out.started[0].predecessor=="serious_intentions" and reason(out,"serious_intentions","married") and reason(out,"serious_intentions","external_relationship_end"),"Only causal offer continues")
	check(f.family.romance_since(f.a,f.b)==f.clock.total_minutes,"Marriage preserves the initial link age")
	link(f,f.a,f.b,1)
	check(reason(night(f,1),"family_idyll","relationship_cooled"),"Idyll cools at +1")
	clean(f)
	f = setup()
	bond(f,f.a,f.b,Romance.PARTNERS)
	bond(f,f.a,f.b,Romance.MARRIED)
	link(f,f.a,f.b,3)
	start(f,"reconciliation",pair(f))
	check(reason(night(f,7),"reconciliation","marital_reconciliation") and active(f,"family_idyll").size()==1,"Restored marriage at +3 ends in idyll on duration")
	clean(f)

func lifetimes_and_thresholds() -> void:
	for row in [["infatuation","resolve",-3,"affection_lost"],["courtship","reciprocity",-3,"courtship_failed"],
		["love_triangle","reciprocity",-3,"triangle_failed"],["jealousy","jealousy",0,"jealousy_resolved"],
		["unrequited_love","distress",0,"feelings_resolved"],["heartbreak","distress",0,"feelings_resolved"],
		["serious_intentions","refused",1,"proposal_rejected"]]:
		var f := setup()
		var story := prepared(f,row[0])
		story.state[row[1]] = row[2]
		check(reason(night(f),row[0],row[3]),"Ending threshold %s" % row[0])
		clean(f)
	var honeymoon_results := [false,false]
	for seed_value in [0,1,2,3,4,5,6,7]:
		var f := setup()
		var story := prepared(f,"honeymoon")
		link(f,f.a,f.b,2)
		f.director.rng.seed = seed_value
		var out := night(f,story.duration_days)
		honeymoon_results[int(not active(f,"serious_intentions").is_empty())] = true
		check(reason(out,"honeymoon","duration"),"Honeymoon reaches its configured duration")
		clean(f)
	check(honeymoon_results==[true,true],"Honeymoon lottery can continue or finish")
	for id in Love.THEMES:
		var f := setup()
		var story := prepared(f,id)
		var out := night(f,story.duration_days)
		check(reason(out,id,"duration"),"Duration recorded for %s" % id)
		clean(f)

func prepared(f: Dictionary, id: String, triangle_hero: bool = false) -> Dictionary:
	var cast := pair(f)
	var context := {}
	match id:
		"infatuation": link(f,f.a,f.b,1)
		"love_triangle":
			cast.rival=f.d if triangle_hero else f.c
			bond(f,f.a if triangle_hero else f.b,cast.rival,Romance.PARTNERS)
		"jealousy": bond(f,f.a,f.b,Romance.PARTNERS); link(f,f.b,f.c,1); cast.rival=f.c
		"honeymoon","serious_intentions","family_idyll","cooling","family_discord","reconciliation":
			bond(f,f.a,f.b,Romance.PARTNERS,"fixture")
			if id=="family_idyll": bond(f,f.a,f.b,Romance.MARRIED,"fixture")
			if id=="serious_intentions": link(f,f.a,f.b,2)
		"unrequited_love","heartbreak":
			cast={"hero":f.a}
			context={"original":Receipt.resident(f.b,"former"),"previous_level":1}
	return start(f,id,cast,"continuation",context)

func event_matrix() -> void:
	for definition in load_json("events/story_love.json"):
		var f := setup()
		var id: String = definition.id.get_slice(".",0)
		var story := prepared(f,id,"_hero_" in definition.id)
		var entry: Dictionary = f.catalog._index[definition.id]
		var event: Dictionary = entry.event
		var cast := Love.cast_of(story,f.registry)
		var actor: Person = cast.get(entry.roles.get("actor",""),f.d)
		var other: Person = cast.get(entry.roles.get("other",""),f.d)
		if not entry.pair.is_empty():
			actor=cast[entry.pair[0]]
			other=cast[entry.pair[1]]
		if actor==other:
			if entry.roles.has("actor"): other=f.e
			else: actor=f.e
		if event.trigger!="social.resolved": other=null
		var context := {"interaction":"CONVERSATION"}
		for condition in event.get("conditions",[]):
			if condition.field.begins_with("context."):
				context[condition.field.trim_prefix("context.")] = condition.value
			if condition.field == "pair.link_level": link(f,actor,other,int(condition.value))
		var fact := story_fact(f,actor,other,event.trigger,context)
		var offer: Dictionary = f.catalog.prepare(fact,f.director,f.registry)
		var matched: Array = offer.definitions.filter(func(option):return option.id==definition.id)
		check(matched.size()==1,"Authored event matches in its orientation: "+definition.id)
		if not matched.is_empty():
			var state: Dictionary = story.state.duplicate(true)
			offer.story.social_event_chance=1.0
			var outcome: Dictionary = f.processor.handle(fact,1.0,matched,[],offer.guard,offer.story)
			check(outcome.status=="completed","Commit "+definition.id)
			for effect in event.effects:
				if effect.op=="state.increment":
					check(story.state[effect.field]==state[effect.field]+int(effect.amount),"Counter for "+definition.id)
				if effect.op=="moodlet.add":
					var resident := actor if effect.owner=="actor" else other
					check(resident.moodlets.has_type(effect.definition,f.clock.total_minutes) and resident.moodlets.mood_offset()==10,"Moodlet for "+definition.id)
		clean(f)

func production() -> void:
	var world: Node = load("res://scenes/main_3d.tscn").instantiate()
	root.add_child(world)
	world.game_time.set_process(false)
	check(Love.THEMES.keys().all(func(id):return world.story_director._definitions.has(id)),"Main3D loads all twelve definitions")
	var a: Person = world.residents[0]
	var b: Person = world.residents[1]
	var family: Family = world.player_control.family
	check(family.set_romantic_status(a,b,Romance.PARTNERS),"Actual world family publishes receipt")
	world.game_time.total_minutes = Clock.NIGHT_START
	var out: Dictionary = world.story_director.process_night()
	check(out.started.any(func(entry): return entry.definition_id=="honeymoon" and entry.source=="trigger"),"Production Main3D receives confirmed formation")
	world.free()
	await process_frame
