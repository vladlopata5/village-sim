extends "res://tests/test_social_game_events.gd"
class ObservedRepeatStore extends Moodlets:
	var rebuilds := 0
	func _rebuild_numeric_cache(minute: int) -> void:
		rebuilds += 1
		super._rebuild_numeric_cache(minute)

func state(type: String, source: String, minute: int, duration: int = 120, factor: float = 0.5) -> Dictionary:
	return {"id":"instance/"+source,"type":type,"created_minute":minute,"expires_at_minute":minute+duration,"source_occurrence_id":source,"target":{"kind":"resident","id":source},"context":{"reason":source},"tags":["positive"],"modifiers":[{"channel":"need_growth_rate","need":"hunger","multiplier":factor}]}

func _run() -> void:
	all_types()
	cache_and_activation()
	ordinary_events()
	duplicate_slots()
	social_context()
	print("Moodlet repeat: %d checks, %d failures" % [checks,failures])
	quit(1 if failures else 0)

func all_types() -> void:
	for type in ["well_fed","angry","pride","envy","success_envy","admiration","work_satisfaction","future_kind"]:
		var store := ObservedRepeatStore.new("owner"); var notices: Array = []
		var callback := func(id: String):
			var committed: Dictionary = store.get_entry(id)
			notices.append(committed)
			check(store.size() == 1 and store.next_expiry_minute() == committed.expires_at_minute, "Notification sees one complete record and correct deadline")
			check(not store.add(committed), "Reentrant same-source addition is a no-op")
		store.changed.connect(callback)
		check(store.add(state(type,"first",100)), "Ordinary add accepts type: "+type)
		check(store.get_entry(type).id == type and store.get_entry("instance/first").is_empty(), "Canonical type ID is independent of occurrence instance ID")
		check(store.need_growth_factors(100) == {Need.Type.HUNGER:0.5} and store.rebuilds == 1, "Initial numerical contribution")
		var next := state(type,"second",110,90,0.8); next.tags = ["updated"]
		check(store.add(next) and store.size() == 1, "New event refreshes default add for every type")
		var record: Dictionary = store.get_entry(type)
		check(record.created_minute == 110 and record.expires_at_minute == 200 and record.target.id == "second" and record.context.reason == "second" and record.tags == ["updated"], "Whole record is replaced, with new duration, target, context and provenance")
		check(is_equal_approx(store.need_growth_factors(110)[Need.Type.HUNGER],0.8) and store.rebuilds == 2, "New factor replaces old factor rather than multiplying")
		var duplicate := next.duplicate(true); duplicate.id = "another-id"; duplicate.created_minute = 120; duplicate.expires_at_minute = 999
		check(not store.add_or_refresh(duplicate) and store.get_entry(type) == record and notices.size() == 2 and store.rebuilds == 2, "Same source with changed ID/time cannot refresh or invalidate cache")
		check(not store.add(state(type,"stale",109)) and store.get_entry(type) == record, "Older replacement cannot overwrite newer state")
		check(store.is_active(type,199) and not store.is_active(type,200), "Half-open refreshed lifetime")
		store.changed.disconnect(callback)
		check(store.expire(199) == 0 and store.expire(200) == 1 and store.size() == 0 and store.need_growth_factors(200).is_empty(), "Refreshed deadline expires exactly, without stacked remnants")
	var owner := Moodlets.new("owner"); var other := Moodlets.new("other")
	owner.add(state("a","one",10)); owner.add(state("b","one",10)); other.add(state("a","one",10))
	check(owner.size() == 2 and other.size() == 1 and owner.remove("a") and owner.get_entry("b").type == "b" and other.size() == 1, "Types and residents remain independent, even with shared source or supplied ID")

func cache_and_activation() -> void:
	var store := ObservedRepeatStore.new("owner")
	store.add(state("prototype","a",10))
	check(store.need_growth_factors(10) == {Need.Type.HUNGER:0.5}, "Initial active numerical record")
	store.add(state("prototype","future",20,20,0.75))
	check(store.size() == 1 and store.need_growth_factors(10).is_empty() and store.rebuilds == 2, "Future replacement is one inactive record; old active effect is replaced")
	for minute in range(11,20): check(store.need_growth_factors(minute).is_empty() and store.rebuilds == 2, "No scan before future activation")
	check(store.need_growth_factors(20) == {Need.Type.HUNGER:0.75} and store.rebuilds == 3, "Replaced record activates at exact boundary")
	check(store.need_growth_factors(39) == {Need.Type.HUNGER:0.75} and store.rebuilds == 3, "Cached through last active minute")
	check(store.expire(40) == 1 and store.need_growth_factors(40).is_empty() and store.rebuilds == 4, "Expiration removes effect before needs consumer")
	var indefinite := state("prototype","indefinite",40); indefinite.expires_at_minute = null
	store.add(indefinite); check(store.next_expiry_minute() == -1 and store.need_growth_factors(40) == {Need.Type.HUNGER:0.5}, "Indefinite replacement retains existing supported lifetime")
	store.add(state("prototype","timed",50,10))
	check(store.next_expiry_minute() == 60 and store.expire(1000) == 1 and store.need_growth_factors(1000).is_empty(), "Replacement of indefinite record and large time jump use existing cleanup")

func ordinary_events() -> void:
	const Effects=preload("res://tests/day_effect_test_setup.gd")
	var world:=Setup.make_scene(self);configure_world(world)
	var person: RefCounted=world.residents[0]
	var effect:=Effects.mood("pride",{"skill":"gathering"})
	var first:=Effects.apply(world,person,[effect]);var original: Dictionary=person.moodlets.get_entry("pride")
	world.game_time.total_minutes+=10;effect.context.skill="construction"
	check(Effects.apply(world,person,[effect]).status=="completed" and person.moodlets.size()==1,"Distinct fixed result refreshes existing type")
	var refreshed: Dictionary=person.moodlets.get_entry("pride")
	check(refreshed.source_occurrence_id!=original.source_occurrence_id and refreshed.context.skill=="construction" and refreshed.expires_at_minute==world.game_time.total_minutes+120,"New source owns refreshed context and deadline")
	check(Effects.apply(world,person,[effect],first.receipt).status=="duplicate" and person.moodlets.get_entry("pride")==refreshed,"Old receipt cannot overwrite a newer refresh")
	person.moodlets.expire(refreshed.expires_at_minute)
	check(Effects.apply(world,person,[effect],first.receipt).status=="duplicate" and person.moodlets.size()==0,"Replay after expiration cannot resurrect state")
	world.free()

func duplicate_slots() -> void:
	const Effects=preload("res://tests/day_effect_test_setup.gd")
	var world:=Setup.make_scene(self);configure_world(world);var person: RefCounted=world.residents[0]
	check(Effects.apply(world,person,[Effects.mood("prototype"),Effects.mood("prototype")]).status=="prepare_failed" and person.moodlets.size()==0,"Duplicate singleton destinations fail atomically")
	check(Effects.apply(world,person,[Effects.mood("prototype"),Effects.mood("another")]).status=="completed" and person.moodlets.size()==2,"Independent destinations commit together")
	world.free()

func social_context() -> void:
	var f:=fixture();f.b.moodlets.add(state("pride","direct",635))
	var before: Array=f.b.moodlets.find()
	f.social.resolve(f.a,f.b,SocialResult.Context.CONVERSATION)
	check(f.a.moodlets.size()==0 and f.b.moodlets.find()==before,"Base social contact never consumes or replaces pride")
	cleanup(f)
