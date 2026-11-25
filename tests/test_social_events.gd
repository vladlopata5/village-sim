extends SceneTree
const Service = preload("res://scripts/social_event_service.gd")
const Event = preload("res://scripts/social_event.gd")
const Journal = preload("res://tests/journal_test_setup.gd")
const Data = preload("res://scripts/resident_data.gd")
const Trait = preload("res://scripts/trait_type.gd")
const Balance = preload("res://scripts/balance_config.gd")
const Setup = preload("res://tests/behavior_test_setup.gd")
const Activity = preload("res://scripts/resident_activity.gd")
const Intent = preload("res://scripts/resident_intent.gd")
const Need = preload("res://scripts/need_type.gd")
const Profession = preload("res://scripts/resident_profession.gd")
const Definition = preload("res://scripts/building_definition.gd")
const BuildingType = preload("res://scripts/building_type.gd")
const ResourceType = preload("res://scripts/resource_type.gd")
class FixedRng extends RefCounted:
	var probability := 0.0
	var rolls: Array = [50]
	var cursor := 0
	var draws := 0
	func randf() -> float:
		draws += 1
		return probability
	func randi_range(low: int, _high: int) -> int: return low
	func randf_range(low: float, high: float) -> float:
		var value: float = rolls[cursor % rolls.size()]
		cursor += 1
		return clampf(value, low, high)
var checks := 0
var failures := 0
var debug_lines: Array = []
var event_count := 0
func _initialize() -> void: call_deferred("_run")
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)
func pair() -> Array: return [Data.new("a", "Анна", 25), Data.new("b", "Марина", 30)]
func fixed(service: Node, rolls: Array = [50, 50], probability: float = 0.0) -> FixedRng:
	var random := FixedRng.new()
	random.rolls = rolls
	random.probability = probability
	service.rng = random
	return random
func _run() -> void:
	var service := Service.new()
	root.add_child(service)
	service.logger=preload("res://scripts/game_logger.gd").new()
	service.logger.debug_enabled=true
	service.logger.console_enabled=false
	service.logger.line_logged.connect(func(line,level):
		if level==service.logger.Level.DEBUG: debug_lines.append(line))
	var people := pair()
	var a: RefCounted = people[0]
	var b: RefCounted = people[1]
	b.add_trait(Trait.Type.FOOLISH)
	a.add_liked_trait(Trait.Type.FOOLISH)
	a.set_opinion(b.id, 5)
	b.set_opinion(a.id, -15)
	check(Service.attitude(a,b) == 17.5 and Service.attitude(b,a) == -22.5, "Attitude is directed opinion plus preference")
	a.set_opinion(b.id, 25)
	check(Service.attitude(a,b) == 47.5, "Positive attitude uses the bounded opinion")
	a.remove_liked_trait(Trait.Type.FOOLISH)
	a.add_disliked_trait(Trait.Type.FOOLISH)
	a.set_opinion(b.id, -25)
	check(Service.attitude(a,b) == -47.5, "Negative attitude uses the bounded opinion")
	a.set_opinion(b.id, 5)
	check(Service.attitude(a,b) == -2.5, "Opinion change affects derived attitude")
	a.remove_disliked_trait(Trait.Type.FOOLISH)
	a.add_liked_trait(Trait.Type.FOOLISH)
	check(Service.attitude(a,b) == 17.5, "Preference change affects attitude")
	for roll in [0.0, 34.999, 35.0, 64.999, 65.0, 100.0]:
		var expected := Event.Reaction.NEGATIVE if roll < 35.0 else Event.Reaction.POSITIVE if roll >= 65.0 else Event.Reaction.NEUTRAL
		check(Service.reaction(0.0, roll) == expected, "Exact probability boundaries at neutral attitude")
	fixed(service,[80,70])
	var event := service.resolve(a,b,Event.Context.CONVERSATION)
	check(event.attitude_1_to_2 == 17.5 and event.attitude_2_to_1 == -22.5, "Both attitudes snapshotted")
	check(event.roll_1 == 80 and event.roll_2 == 70, "Independent reaction rolls")
	check(debug_lines[0].contains("attitude=17.500 roll=80.000 P(-/0/+)=17.500/30.000/52.500 reaction=POSITIVE delta=+1"),"Structured DEBUG result logged after mechanics/text")
	print(debug_lines[0])
	check(event.reaction_1 == Event.Reaction.POSITIVE and event.reaction_2 == Event.Reaction.NEUTRAL, "Positive/neutral outcomes independent")
	check(a.get_opinion(b.id) == 6 and b.get_opinion(a.id) == -15, "Only directed positive delta applied")
	fixed(service,[100,0])
	event = service.resolve(a,b,Event.Context.WORK)
	check(event.reaction_1 == Event.Reaction.POSITIVE and event.reaction_2 == Event.Reaction.NEGATIVE, "Positive/negative outcomes")
	check(event.opinion_delta_1 == 1 and event.opinion_delta_2 == -1, "Delta mapping")
	a.set_opinion(b.id,25)
	b.set_opinion(a.id,-25)
	service.resolve(a,b,Event.Context.MEAL)
	check(a.get_opinion(b.id)==25 and b.get_opinion(a.id)==-25,"Existing opinion clamps preserved")
	people=pair(); a=people[0]; b=people[1]
	fixed(service,[50,50]); service.resolve(a,b,Event.Context.CONVERSATION)
	check(a.relationships.is_empty() and b.relationships.is_empty(),"Neutral preserves sparse lazy records")
	check(service.resolve(a,a,Event.Context.WORK)==null,"Self event rejected")
	check(not "social_attitude" in a,"Attitude is not resident stored state")
	fixed(service,[100,0]); event=service.resolve(a,b,Event.Context.MEAL)
	check(a.get_opinion(b.id)==1 and b.get_opinion(a.id)==-1 and a.memories.find().is_empty() and b.memories.find().is_empty(),"Ordinary interaction preserves reactions without inventing narrative output")
	var s2:=Service.new(); root.add_child(s2)
	service.rng=RandomNumberGenerator.new(); service.set_seed(123); s2.set_seed(123)
	var p2:=pair(); people=pair()
	for i in range(25):
		var one:=service.resolve(people[0],people[1],Event.Context.CONVERSATION)
		var two:=s2.resolve(p2[0],p2[1],Event.Context.CONVERSATION)
		var first_context: Dictionary=one.confirmed_context(); var second_context: Dictionary=two.confirmed_context()
		first_context.erase("occurrence_id"); second_context.erase("occurrence_id")
		check(first_context==second_context,"Equal seeds reproduce confirmed mechanics independently of each service's occurrence sequence")
	s2.free(); service.free()
	await _runtime_tests()
	print("Social event checks: %d, failures: %d" % [checks,failures])
	quit(0 if failures==0 else 1)
func _runtime_tests() -> void:
	var scene=Setup.make_scene(self, false)
	var service: Node=scene.social_events
	service.enabled=true
	scene.social_contacts.operation_rng=FixedRng.new();scene.social_contacts.participant_rng=FixedRng.new()
	service.event_resolved.connect(func(_value): event_count+=1)
	var actor=scene.resident_runtimes[1]
	var target=scene.resident_runtimes[3]
	var passer=scene.resident_runtimes[2]
	var random:=fixed(service,[50,50])
	check(service.chance_for(Event.Context.CONVERSATION)==0.30 and service.chance_for(Event.Context.MEAL)==1.00 and service.chance_for(Event.Context.WORK)==0.50,"Configured chances")
	check(service.trigger(actor,Event.Context.CONVERSATION)==null,"No group means no eligible others")
	var starting_draws:=random.draws
	actor.data.get_need(Need.Type.SOCIAL).value=100
	target.data.get_need(Need.Type.SOCIAL).value=100
	check(actor.social.try_social_at(StringName(target.data.id),8000),"Existing conversation starts")
	actor.view._process(100)
	check(scene.social_contacts.operation_statistics.contacts==2 and random.draws==starting_draws,"Two common operation gates do not consume the reaction RNG for admission")
	check(event_count==2,"Both initial participants can trigger independently")
	check(service.participant_pool(actor,Event.Context.CONVERSATION)==[target],"Same group pool excludes self")
	var old_events:=event_count
	actor.social._on_minute(scene.game_time.total_minutes+1)
	check(event_count==old_events,"No per-minute duplicate roll")
	# Meaningful group inside kitchen is VISITOR presence; moving passer excluded.
	var group=scene.social_world.group_of(actor.data.id)
	group.center=scene.kitchen_data.position
	check(service.presence(target).building_id==scene.kitchen_data.id,"Conversation visitor has semantic building presence")
	passer.view.position=scene.kitchen_data.position
	passer.data.activity=Activity.Type.MOVING
	check(passer not in service.participant_pool(actor,Event.Context.MEAL,scene.kitchen_data.id),"Physical passer has no semantic membership")
	check(target in service.participant_pool(actor,Event.Context.WORK,scene.kitchen_data.id),"Worker plus visitor eligible regardless of same activity")
	# MEAL emits only after paid eating begins, not reservation/travel.
	scene.free()
	scene=Setup.make_scene(self, false); service=scene.social_events; service.enabled=true
	actor=scene.resident_runtimes[1]; target=scene.resident_runtimes[3]
	random=fixed(service)
	scene.kitchen_data.resources.add(ResourceType.Type.FOOD,5)
	actor.data.hunger=50
	starting_draws=random.draws
	check(actor.needs.try_eat(8000),"Existing eat starts")
	check(random.draws==starting_draws,"Meal route does not roll")
	actor.view._process(100)
	check(scene.social_contacts.operation_statistics.started==1 and random.draws==starting_draws,"Paid eating starts one common opportunity without a legacy MEAL roll")
	actor.needs._on_arrival(actor.intents.current_intent)
	check(scene.social_contacts.operation_statistics.started==1 and random.draws==starting_draws,"Duplicate eating arrival does not reroll the common opportunity")
	# Stationary committed worker in same kitchen is eligible to eater.
	target.data.activity=Activity.Type.WORKING
	target.decision._work_cycle_active=true
	target.decision._work_assignment={"location_id":scene.kitchen_data.id,"profession":Profession.Type.GATHERER}
	check(target in service.participant_pool(actor,Event.Context.MEAL,scene.kitchen_data.id),"Eater plus worker eligible")
	check(service.presence(target).tags==["WORKING","WORKER"],"Worker state tags")
	# Partial chances reject equality; a full chance accepts even randf endpoint 1.0.
	for context in Event.Context.values():
		random.probability=service.chance_for(context)
		var boundary_event=service.trigger(actor,context,scene.kitchen_data.id)
		check((boundary_event!=null) if context==Event.Context.MEAL else (boundary_event==null),"100% succeeds at inclusive endpoint; partial chance rejects equality")
		random.probability=service.chance_for(context)-0.001
		if context!=Event.Context.CONVERSATION: check(service.trigger(actor,context,scene.kitchen_data.id)!=null,"Roll just below chance accepted")
	for value in [0.0,0.30,0.50,0.999999,1.0]:
		random.probability=value
		var draws_before:=random.draws
		check(service.trigger(actor,Event.Context.MEAL,scene.kitchen_data.id)!=null,"MEAL always succeeds with eligible participant")
		check(random.draws==draws_before+1,"100% MEAL preserves exactly one chance RNG draw")
	target.decision._work_cycle_active=false
	target.data.activity=Activity.Type.IDLE
	check(service.trigger(actor,Event.Context.MEAL,scene.kitchen_data.id)==null,"100% MEAL without eligible participant still creates no event")
	target.data.activity=Activity.Type.WORKING
	target.decision._work_cycle_active=true
	random.probability=0.50
	check(service.trigger(actor,Event.Context.WORK,scene.kitchen_data.id)==null,"WORK threshold is exactly 0.50")
	random.probability=0.499999
	check(service.trigger(actor,Event.Context.WORK,scene.kitchen_data.id)!=null,"WORK roll below 0.50 succeeds")
	# Uniform target selection over three current semantic workers.
	for rt in scene.resident_runtimes:
		if rt==actor: continue
		rt.data.activity=Activity.Type.WORKING
		rt.decision._work_cycle_active=true
		rt.decision._work_assignment={"location_id":scene.kitchen_data.id}
	service.rng=RandomNumberGenerator.new()
	service.set_seed(333)
	var counts: Dictionary={}
	for i in range(3000):
		var outcome=service.trigger(actor,Event.Context.MEAL,scene.kitchen_data.id)
		if outcome!=null: counts[outcome.resident_2_id]=counts.get(outcome.resident_2_id,0)+1
	check(counts.size()==3,"All eligible residents can be chosen")
	check(counts.values().reduce(func(total,value): return total+value,0)==3000,"All 3000 eligible MEAL triggers succeed")
	for amount in counts.values(): check(amount>900 and amount<1100,"Uniform random partner frequencies at 100% MEAL")
	# Feed bounded and expiry does not affect history or opinion.
	for i in range(8): scene.social_feed.add_message("message %d" % i)
	check(scene.social_feed.messages.size()==Balance.SOCIAL_FEED_MAX_MESSAGES,"Feed bounded")
	var label: Label=scene.social_feed.messages.back()
	var timer: Timer=scene.social_feed.get_children().back()
	timer.timeout.emit()
	check(scene.social_feed.messages.size()==3,"Real UI timeout expires message")
	check(not label in scene.social_feed.messages,"Expired message absent")
	for message in scene.social_feed.messages.duplicate(): scene.social_feed.expire_message(message)
	check(not scene.social_feed.visible,"Empty feed hides without game state mutation")
	await process_frame
	await process_frame
	for child in scene.social_feed.get_children():
		if child is Timer: child.timeout.emit()
	check(scene.social_feed.messages.is_empty(),"Timers of evicted/freed labels expire safely")

	var card=scene.resident_card_view()
	scene.resident_selection.select(actor.data)
	actor.data.memories._entries.clear()
	Journal.add(actor.data,"today",scene.game_time.total_minutes,false,5)
	Journal.add(actor.data,"key",scene.game_time.total_minutes,true)
	check(card.get_node("%Diary").text.contains("today"),"Diary signal updates ResidentCard")
	actor.data.memories.advance(scene.game_time.total_minutes)
	check(actor.data.memories.find().size()==2,"Other phases do not expire history")
	scene.game_time.total_minutes+=1440
	actor.data.memories.advance(scene.game_time.total_minutes)
	check(actor.data.memories.find().size()==1 and actor.data.memories.find()[0].text=="key","Next morning expiry signal updates diary")
	check(not card.get_node("%Diary").text.contains("today"),"Card reflects expiry")
	passer=scene.resident_runtimes[2]
	passer.free()
	actor.data.memories.advance(scene.game_time.total_minutes)
	check(actor.data.memories.find().size()==1 and actor.data.memories.find()[0].text=="key","Morning tolerates stale runtime reference and retains key history")
	scene.free()
	# Real gatherer and builder hooks each fire once per started cycle.
	scene=Setup.make_scene(self, false); service=scene.social_events; service.enabled=true
	random=fixed(service)
	actor=scene.resident_runtimes[2]
	actor.data.work_location_id=scene.gatherer_hut_data.id
	scene.game_time.debug_next_phase()
	actor.decision.work_available=func(): return true # Generic work-cycle social hook; natural gathering has its own physical test.
	actor.schedule.request_work()
	actor.view._process(100)
	check(random.draws==0,"A generic WORK shell is not a natural gathering operation")
	actor.view._process(100)
	check(random.draws==0,"Repeated shell frames do not create contacts")

	starting_draws=random.draws
	actor.decision._on_completed(Intent.new(Intent.Type.MOVE_TO,&"unrelated",Vector2.ZERO,0,true))
	check(random.draws==starting_draws,"Unrelated completion not work roll")
	actor.decision._end_work_cycle("test boundary")
	actor.data.activity=Activity.Type.IDLE
	actor.schedule.request_work(); actor.view._process(100)
	check(random.draws==starting_draws,"A new generic shell still does not impersonate a gathering operation")
	scene.free()
	scene=Setup.make_scene(self, false); service=scene.social_events; service.enabled=true
	random=fixed(service)
	actor=scene.resident_runtimes[1]
	scene.game_time.debug_next_phase()
	scene.player_control.assign_profession(actor.data.id,Profession.Type.BUILDER)
	scene.placement.select(Definition.for_type(BuildingType.Type.HOME))
	scene.placement.update_position(Vector2(-500,200))
	var site=scene.placement.confirm()
	for resource in site.definition.construction_requirements:
		site.add_delivered_material(resource,site.get_required_amount(resource))
	check(actor.builder.request_work(),"Builder real task starts")
	actor.view._process(100)
	check(random.draws==0 and scene.social_contacts.operation_statistics.started>=1,"Builder cycle enters the common operation mechanism; exterior construction does not create a random contact")
	scene.free()
