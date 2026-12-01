extends SceneTree
const Store = preload("res://scripts/social_link_store.gd")
const Data = preload("res://scripts/resident_data.gd")
const PlayerRegistry = preload("res://scripts/player_control.gd")
const Social = preload("res://scripts/social_event_service.gd")
const Event = preload("res://scripts/social_event.gd")
const Trait = preload("res://scripts/trait_type.gd")
const Mood = preload("res://tests/mood_test_setup.gd")
const Clock = preload("res://scripts/game_time.gd")
const SocialWorld = preload("res://scripts/social_world.gd")

class Rolls extends RefCounted:
	var values: Array[float] = [100.0, 0.0]
	var draws := 0
	func randf_range(_minimum: float, _maximum: float) -> float:
		var value := values[draws]
		draws += 1
		return value

var checks := 0
var failures := 0
func _initialize() -> void: call_deferred("_run")
func check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		push_error(message)

func _run() -> void:
	transitions()
	opinions()
	lifecycle_and_facts()
	reactions()
	natural_transitions()
	cumulative_limits()
	explicit_limit_overrides()
	multi_stage_limits()
	competing_transitions()
	print("Social links: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))

func transitions() -> void:
	var links := Store.new()
	var a := Data.new("a:b", "A", 25)
	var b := Data.new("c", "B", 25)
	check(links.register_resident(a) and links.register_resident(b), "Registers distinct identities")
	check(not links.register_resident(Data.new(" ", "Invalid", 25)), "Whitespace-only IDs rejected")
	check(links.get_link(a, a).is_empty() and links.get_link(a, Data.new("c", "Impostor", 25)).is_empty(), "Self and unregistered identities rejected")
	check(links.get_level(a, b) == 0 and links.get_link(b, a).revision == 0 and links._pairs.is_empty(), "Default level read allocates no pair")
	check(links.prepare_transition(a, b, 2, 0).is_empty() and links.prepare_transition(a, b, 4, 0, true).is_empty(), "Normal transition adjacent, all levels valid")
	check(links.prepare_transition(a, b, 1.5, 0, true).is_empty(), "Fractional levels rejected")
	var first := links.prepare_transition(a, b, 1, 7)
	var stale := links.prepare_transition(b, a, -1, 7)
	check(links.commit_transition(first, 12), "First transition commits at a later minute")
	check(links.get_level(b, a) == 1, "Level is symmetric")
	check(not links.commit_transition(first, 12) and not links.commit_transition(stale, 12), "Replay and competing stale preparation rejected")
	var normal := links.prepare_transition(b, a, 0, 12)
	check(not normal.is_empty() and not links.commit_transition(normal, -1), "Commit validates the minute")
	check(links.commit_transition(normal, 12) and links.get_level(a, b)==0, "Separate adjacent changes can commit in the same minute")
	check(links.prepare_transition(b, a, 0, 12, true).is_empty(), "No same-level change")
	check(links.commit_transition(links.prepare_transition(a, b, -3, 12, true), 12), "Explicit special transition can bypass adjacency")
	var projected := links.counts_after_transition(a, b, -2)
	check(projected.negative_1 == 1 and projected.negative_2 == 1 and projected.negative_3 == 0, "Projection replaces old contribution once")
	var neighbors: Array = []
	var fixture_levels := [3, 3, 2, 2, 1, 1, -2]
	for index in fixture_levels.size():
		var person := Data.new("neighbor-%d" % index, "Neighbor", 25)
		neighbors.append(person)
		links.register_resident(person)
		var level: int = fixture_levels[index]
		check(links.commit_transition(links.prepare_transition(a, person, level, 15, true), 15), "Domain counts build a legal mix of levels")
	check(links.counts_for(a) == {"positive_1": 6, "positive_2": 4, "positive_3": 2, "negative_1": 2, "negative_2": 2, "negative_3": 1}, "Nested counts cover all six categories")

func opinions() -> void:
	for level in range(-3, 4):
		check_level_bounds(level)
	var links := Store.new()
	var a := Data.new("a", "A", 25)
	var b := Data.new("b", "B", 25)
	links.register_resident(a)
	links.register_resident(b)
	check(links.commit_transition(links.prepare_transition(a, b, 2, 0, true), 0), "Raise pair")
	a.set_opinion("b", 65)
	check(links.commit_transition(links.prepare_transition(a, b, -2, 1, true), 1), "Change level across zero")
	b.set_opinion("a", -65)
	check(links.commit_transition(links.prepare_transition(a, b, 0, 2, true), 2), "Return to level zero")
	check(a.get_opinion("b") == -25 and b.get_opinion("a") == -25, "The shared commit primitive clamps both opinions across scripted changes")
	check(not a.change_opinion("b", -1) and not b.change_opinion("a", -1), "Outward writes rejected after the clamp")
	check(a.apply_opinion_change("b", 1) == {"before": -25, "after": -24} and b.set_opinion("a", -24), "Small opinion changes retain their regular magnitude")
	check(a.set_opinion("b", -1000) and a.get_opinion("b") == -25 and b.change_opinion("a", 1000) and b.get_opinion("a") == 25, "Overshoot clamps at the opposite edge")
	check(not a.set_opinion("missing", 15), "Bound resident cannot create a stale opinion for an unknown ID")

func check_level_bounds(level: int) -> void:
	var links := Store.new()
	var a := Data.new("a", "A", 25)
	var b := Data.new("b", "B", 25)
	links.register_resident(a)
	links.register_resident(b)
	if level != 0: check(links.commit_transition(links.prepare_transition(a, b, level, 0, true), 0), "Fixture level")
	a.set_opinion("b", 25 * level)
	b.set_opinion("a", 25 * level)
	a.set_opinion("b", 1000)
	b.set_opinion("a", -1000)
	check(a.get_opinion("b") == 25 * level + 25 and b.get_opinion("a") == 25 * level - 25, "Level %d bounds both independent directions" % level)
	check(not a.change_opinion("b", 1) and not b.change_opinion("a", -1), "Reached edges block outward delta")
	check(a.change_opinion("b", -1000) and a.get_opinion("b") == 25 * level - 25, "Large delta ends at the far edge")
	check(b.change_opinion("a", 1000) and b.get_opinion("a") == 25 * level + 25, "Reverse direction can reach the opposite edge")

func lifecycle_and_facts() -> void:
	var control := PlayerRegistry.new()
	var a := Data.new("a", "A", 25)
	var b := Data.new("b", "B", 25)
	control.setup([a, b], [])
	var links := control.social_links
	check(links.get_level(a,b)==0,"Default pair data available without old fact projections")
	check(links.commit_transition(links.prepare_transition(a, b, 1, 0), 0), "Live registry connects pair")
	a.set_opinion("b", 22)
	b.set_opinion("a", 11)
	var pending := links.prepare_transition(a, b, 2, 10080)
	control.unregister_resident("b")
	control.register_resident(b)
	check(links.get_level(b, a) == 1 and a.get_opinion("b") == 22 and b.get_opinion("a") == 11, "Same object after temporary absence keeps state")
	var replacement := Data.new("b", "Replacement", 25)
	control.setup([replacement], [])
	check(links.get_level(a, replacement) == 0 and a.get_opinion("b") == 0 and b.get_opinion("a") == 0, "Setup replacement clears both old directions and shared link")
	check(not links.commit_transition(pending, 10080) and not b.set_opinion("a", 9), "Old generation cannot commit or write opinion")
	var service := Social.new()
	check(service.resolve(a, b, Event.Context.WORK) == null and a.get_opinion("b") == 0, "Late interaction with replaced object cannot write opinion on its successor")
	service.free()
	check(links.commit_transition(links.prepare_transition(a, replacement, -1, 10081), 10081), "New identity can form its own link")
	a.set_opinion("b", -17)
	control.unregister_resident("b")
	control.unregister_resident("b", true)
	check(a.get_opinion("b") == 0 and links.counts_for(a).negative_1 == 0, "Permanent removal also works after temporary absence")
	control.register_resident(replacement)
	check(links.get_level(a, replacement) == 0, "Re-registration after deletion starts clean")
	control.unregister_resident("b")
	a.set_opinion("b", 18)
	control.register_resident(Data.new("b", "Third identity", 25))
	check(a.get_opinion("b") == 0, "Registration of different object after absence clears opinion")

func reactions() -> void:
	for example in [[-100, 80.0, 10.0, 10.0], [-50, 80.0, 10.0, 10.0], [0, 35.0, 30.0, 35.0], [50, 10.0, 10.0, 80.0], [100, 10.0, 10.0, 80.0]]:
		var probabilities := Social.reaction_probabilities(example[0])
		check(probabilities == example.slice(1), "Approved B distribution %d" % example[0])
		check(Social.reaction(example[0], probabilities[0] - 0.001) == Event.Reaction.NEGATIVE and Social.reaction(example[0], probabilities[0]) == Event.Reaction.NEUTRAL, "Exact negative cutoff")
		check(Social.reaction(example[0], 100.0 - probabilities[2]) == Event.Reaction.POSITIVE and Social.reaction(example[0], 0.0) == Event.Reaction.NEGATIVE, "Exact positive cutoff and opposite reaction")
	var a := Data.new("a", "A", 25)
	var b := Data.new("b", "B", 25)
	for example in [[0, -25], [25, -25], [50, 0], [75, 25], [100, 25]]:
		Mood.set_value(a, example[0])
		check(Social.attitude(a, b) == example[1], "Mood saturation at %d" % example[0])
	Mood.set_value(a, 50.125)
	b.set_traits([Trait.Type.FOOLISH, Trait.Type.CARING, Trait.Type.RESTLESS])
	for type in b.traits: a.add_liked_trait(type)
	check(Social.attitude(a, b) == 30.125 and Social.reaction_probabilities(30.125)[2] == 65.125, "Existing tastes have no new cap and fractional mood reaches probability")
	var service := Social.new()
	var rng := Rolls.new()
	service.rng = rng
	var mutate := func(_target): b.set_opinion("a", 20)
	a.relationship_changed.connect(mutate)
	var result := service.resolve(a, b, Event.Context.MEAL)
	a.relationship_changed.disconnect(mutate)
	var payload: Dictionary = result.confirmed_context().payload
	check(rng.draws == 2 and payload.reaction_1 == "POSITIVE" and payload.reaction_2 == "NEGATIVE", "Independent rolls preserve confirmed payload")
	check(payload.attitude_2_to_1 == 0 and payload.opinion_before_2 == 0 and payload.opinion_after_2 == -1 and b.get_opinion("a") == 20, "Both directions commit before the first opinion notification can edit current state")
	service.free()

func contact_fixture() -> Dictionary:
	var fixture := {"links": Store.new(), "social": Social.new(), "clock": Clock.new(),
		"world": SocialWorld.new(), "facts": []}
	fixture.clock.total_minutes = 635
	fixture.social.setup(fixture.world, fixture.clock, [], Callable(), fixture.links)
	fixture.links.transition_committed.connect(func(receipt): fixture.facts.append(receipt.snapshot()))
	return fixture

func close_fixture(fixture: Dictionary) -> void:
	for connection in fixture.links.transition_committed.get_connections():
		fixture.links.transition_committed.disconnect(connection.callable)
	for node in [fixture.social, fixture.world, fixture.clock]: node.free()

func neutral_contact(service: Node, a: RefCounted, b: RefCounted) -> void:
	var rolls := Rolls.new()
	var people := [a, b]
	for index in 2:
		var chance := Social.reaction_probabilities(Social.attitude(people[index], people[1-index]))
		rolls.values[index] = chance[0] + chance[1] / 2.0
	service.rng = rolls
	var result: RefCounted = service.resolve(a, b, Event.Context.MEAL)
	check(result != null and rolls.draws == 2, "An ordinary contact uses exactly the two existing reaction draws")

func set_level(links: Store, a: RefCounted, b: RefCounted, level: int) -> void:
	check(level == 0 or links.commit_transition(links.prepare_transition(a, b, level, 635, true), 635), "Fixture link level")

func natural_transitions() -> void:
	for direction in [1, -1]:
		for depth in range(3):
			for strengthening in [true, false]:
				var fixture := contact_fixture()
				var a := Data.new("a", "A", 25)
				var b := Data.new("b", "B", 25)
				var links: Store = fixture.links
				links.register_resident(a)
				links.register_resident(b)
				var level: int = direction * (depth if strengthening else depth + 1)
				var next: int = level + (direction if strengthening else -direction)
				set_level(links, a, b, level)
				fixture.facts.clear()
				var threshold: int = [20,45,70][depth] if strengthening else [5,30,55][depth]
				# Try one point short, then exactly at the threshold. On weakening,
				# the second resident remains at the far edge and must be clamped.
				var second: int = direction * (threshold if strengthening else absi(level) * 25 + 25)
				a.set_opinion(b.id, direction * (threshold - 1 if strengthening else threshold + 1))
				b.set_opinion(a.id, second)
				neutral_contact(fixture.social, a, b)
				check(links.get_level(a,b)==level and fixture.facts.is_empty(), "One point short cannot change level %d → %d" % [level,next])
				a.set_opinion(b.id, direction * threshold)
				neutral_contact(fixture.social, a, b)
				check(links.get_level(a,b)==next and fixture.facts.size()==1, "Inclusive threshold commits exactly one tier %d → %d" % [level,next])
				var expected_second: int = second if strengthening else direction * (absi(next) * 25 + 25)
				check(a.get_opinion(b.id)==direction*threshold and b.get_opinion(a.id)==expected_second, "Opinions inside the new range are preserved and only the edge is clamped")
				if not fixture.facts.is_empty():
					var fact: Dictionary = fixture.facts[0]
					check(fact.minute==635 and fact.type=="relationship.changed" and fact.context=={"previous_level":level,"new_level":next,"opinion_1":direction*threshold,"opinion_2":expected_second}, "The transition receipt freezes the final opinions and game time")
				close_fixture(fixture)

func cumulative_limits() -> void:
	for direction in [1, -1]:
		for depth in range(3):
			for block_second in [false, true]:
				var fixture := contact_fixture()
				var links: Store = fixture.links
				var a := Data.new("a", "A", 25)
				var b := Data.new("b", "B", 25)
				var full := b if block_second else a
				links.register_resident(a)
				links.register_resident(b)
				var level: int = direction * depth
				var next: int = level + direction
				set_level(links, a, b, level)
				var neighbors: Array = []
				for index in ([10,4,2] if direction>0 else [5,3,1])[depth]:
					var neighbor := Data.new("neighbor-%d" % index, "Neighbor", 25)
					neighbors.append(neighbor)
					links.register_resident(neighbor)
					set_level(links, full, neighbor, direction * mini(3, depth + (2 if index==0 else 1)))
				fixture.facts.clear()
				a.set_opinion(b.id, direction * [20,45,70][depth])
				b.set_opinion(a.id, direction * [20,45,70][depth])
				neutral_contact(fixture.social, a, b)
				check(links.get_level(a,b)==level and fixture.facts.is_empty(), "A full cumulative tier on either side blocks promotion")
				var before := transition_state(links, a, b)
				for special in [false, true]:
					var prepared := links.prepare_transition(a,b,next,635,special)
					check(not prepared.is_empty() and not links.commit_transition(prepared,635), "Both modes of explicit preparation use soft limits by default")
				check(transition_state(links,a,b)==before and fixture.facts.is_empty(), "Rejected explicit promotion leaves both opinions, the revision, counts and notices intact")
				check(links.get_level(full,neighbors[0])==direction*mini(3,depth+2), "No existing connection is displaced, including a stronger link")
				var last: RefCounted = neighbors.back()
				full.set_opinion(last.id, direction * [5,30,55][depth])
				last.set_opinion(full.id, direction * (depth + 1) * 25)
				neutral_contact(fixture.social, full, last)
				check(links.get_level(full,last)==level, "Weakening succeeds at full capacity and frees the target tier")
				neutral_contact(fixture.social, a, b)
				check(links.get_level(a,b)==next and fixture.facts.size()==2, "The freed tier can be used in another contact at the same minute")
				close_fixture(fixture)

func transition_state(links: Store, a: RefCounted, b: RefCounted) -> Array:
	return [links.get_link(a,b), a.get_opinion(b.id), b.get_opinion(a.id), links.counts_for(a), links.counts_for(b)]

func add_neighbor(links: Store, owner: RefCounted, neighbors: Array, level: int, override_soft: bool = false) -> void:
	var neighbor := Data.new("neighbor-%d" % neighbors.size(), "Neighbor", 25)
	neighbors.append(neighbor)
	links.register_resident(neighbor)
	var prepared := links.prepare_transition(owner,neighbor,level,635,true)
	check(links.commit_transition(prepared,635,override_soft), "Fixture peer occupies an available cumulative slot")

func explicit_limit_overrides() -> void:
	for direction in [1, -1]:
		for depth in range(3):
			for block_second in [false, true]:
				var fixture := contact_fixture()
				var links: Store = fixture.links
				var a := Data.new("a","A",25)
				var b := Data.new("b","B",25)
				var c := Data.new("c","C",25)
				for person in [a,b,c]: links.register_resident(person)
				var full := b if block_second else a
				var spare := a if block_second else b
				var old: int = direction * depth
				var next: int = old + direction
				var soft: int = ([10,4,2] if direction>0 else [5,3,1])[depth]
				var hard: int = ([12,5,3] if direction>0 else [7,4,2])[depth]
				var tier := ("positive_" if direction>0 else "negative_") + str(depth+1)
				set_level(links,a,b,old)
				var neighbors: Array = []
				for index in soft: add_neighbor(links,full,neighbors,next)
				fixture.facts.clear()
				var prepared := links.prepare_transition(a,b,next,635)
				check(links.commit_transition(prepared,635,true) and links.counts_for(full)[tier]==soft+1 and fixture.facts.size()==1, "An explicit adjacent override works without special=true")
				for index in range(soft+1,hard): add_neighbor(links,full,neighbors,next,true)
				var first := c if block_second else full
				var second := full if block_second else c
				set_level(links,first,second,old)
				fixture.facts.clear()
				var before := transition_state(links,first,second)
				for special in [false,true]:
					var blocked := links.prepare_transition(first,second,next,635,special)
					check(not blocked.is_empty() and not links.commit_transition(blocked,635,true), "The hard limit rejects overrides in either preparation mode")
				check(links.counts_for(full)[tier]==hard and transition_state(links,first,second)==before and fixture.facts.is_empty(), "Hard-limit refusal is atomic and silent")
				check(links.commit_transition(links.prepare_transition(full,spare,old,635),635) and links.counts_for(full)[tier]==hard-1 and fixture.facts.size()==1, "Weakening succeeds even when the tier was over its soft limit")
				close_fixture(fixture)

func multi_stage_limits() -> void:
	var fixture := contact_fixture()
	var links: Store = fixture.links
	var a := Data.new("a","A",25)
	var b := Data.new("b","B",25)
	var c := Data.new("c","C",25)
	for person in [a,b,c]: links.register_resident(person)
	var neighbors: Array = []
	for index in 10: add_neighbor(links,a,neighbors,1)
	set_level(links,a,b,-1)
	a.set_opinion(b.id,-40)
	b.set_opinion(a.id,-33)
	fixture.facts.clear()
	var before := transition_state(links,a,b)
	var jump := links.prepare_transition(a,b,3,635,true)
	check(links.prepare_transition(a,b,3,635).is_empty() and not links.commit_transition(jump,635), "A cross-sign jump requires special and also checks the lowest newly added tier")
	check(transition_state(links,a,b)==before and fixture.facts.is_empty(), "A rejected cross-sign jump also preserves the old side and opinions")
	check(links.commit_transition(jump,635,true), "A cross-sign jump succeeds with both independent permissions and room in every hard tier")
	var after := links.counts_for(a)
	check(after.positive_1==11 and after.positive_2==1 and after.positive_3==1 and after.negative_1==0, "A jump accounts for all its additions and removals")
	add_neighbor(links,a,neighbors,1,true)
	fixture.facts.clear()
	check(not links.commit_transition(links.prepare_transition(a,c,3,635,true),635,true), "A jump is blocked by a full lower hard tier even if its target tier is free")
	check(links.commit_transition(links.prepare_transition(a,neighbors[0],2,635),635) and links.counts_for(a).positive_1==12 and fixture.facts.size()==1, "A retained lower tier at its hard limit cannot block strengthening into an available higher tier")
	close_fixture(fixture)

	fixture=contact_fixture()
	links=fixture.links
	a=Data.new("a","A",25)
	b=Data.new("b","B",25)
	c=Data.new("c","C",25)
	for person in [a,b,c]: links.register_resident(person)
	neighbors=[]
	for index in 3: add_neighbor(links,b,neighbors,-2)
	fixture.facts.clear()
	jump=links.prepare_transition(a,b,-3,635,true)
	check(not links.commit_transition(jump,635), "A negative jump also checks the intermediate tier when the deepest and shallowest tiers have room")
	check(links.commit_transition(jump,635,true) and links.counts_for(b).negative_2==4 and fixture.facts.size()==1, "A permitted negative jump fills the intermediate hard tier")
	var middle := transition_state(links,c,b)
	check(not links.commit_transition(links.prepare_transition(c,b,-3,635,true),635,true) and transition_state(links,c,b)==middle and fixture.facts.size()==1, "The intermediate hard tier can reject a permitted jump without changes")
	close_fixture(fixture)

func competing_transitions() -> void:
	for override_soft in [false,true]:
		var fixture := contact_fixture()
		var links: Store = fixture.links
		var a := Data.new("a","A",25)
		var b := Data.new("b","B",25)
		var c := Data.new("c","C",25)
		for person in [a,b,c]: links.register_resident(person)
		var neighbors: Array = []
		var limit := 12 if override_soft else 10
		for index in range(limit-1): add_neighbor(links,a,neighbors,1,override_soft)
		fixture.facts.clear()
		var first := links.prepare_transition(a,b,1,635)
		var second := links.prepare_transition(c,a,1,635)
		check(not first.is_empty() and not second.is_empty() and links.commit_transition(first,635,override_soft), "Two preparations share one remaining slot; the first commit takes it")
		var before := transition_state(links,c,a)
		check(not links.commit_transition(second,635,override_soft) and transition_state(links,c,a)==before and fixture.facts.size()==1 and links.counts_for(a).positive_1==limit, "The competing pair is rejected by live counts at commit")
		check(links.commit_transition(links.prepare_transition(a,b,0,635),635) and links.commit_transition(second,635,override_soft) and fixture.facts.size()==3, "Weakening returns the slot and the unchanged second preparation can then commit")
		close_fixture(fixture)
