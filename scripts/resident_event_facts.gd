extends RefCounted
## Temporary read-only projections of this pair, not a second resident/state store.
const Facts = preload("res://scripts/event_facts.gd")
const Skill = preload("res://scripts/skill_type.gd")
const Trait = preload("res://scripts/trait_type.gd")
const Modifiers = preload("res://scripts/resident_modifiers.gd")

static func snapshot(first: RefCounted, second: RefCounted, minute: int, social_links: RefCounted = null, maintain: bool = true) -> RefCounted:
	return snapshot_many([first] if second==null or second==first else [first,second],minute,social_links,{},maintain)

static func wanted(requested: Dictionary, key: String, id: String) -> bool:
	return requested.is_empty() or id in requested.get(key,[]) or "*" in requested.get(key,[])

static func snapshot_many(people: Array, minute: int, social_links: RefCounted = null, requested: Dictionary = {}, maintain: bool = true) -> RefCounted:
	if maintain and (requested.is_empty() or requested.has("memories")):
		preload("res://scripts/memory_store.gd").advance_all(people.filter(func(p):return wanted(requested,"memories",p.id)).map(func(p):return p.memories),minute)
	var facts:=Facts.new()
	var schema:=snapshot_schema()
	for key in schema:facts.register_fact(key,"resident",schema[key][0],schema[key][1])
	for person in people:facts.register_entity({"kind":"resident","id":person.id})
	for person in people:
		var ref: Dictionary={"kind":"resident","id":person.id}
		if wanted(requested,"traits",person.id):
			facts.set_value(ref,"traits",person.traits.map(func(t):return Trait.Type.keys()[t].to_lower()))
		if wanted(requested,"mood",person.id):
			var mood: float=person.mood if maintain else Modifiers.mood_from_offset(Modifiers.moodlet_numeric_state(person.moodlets.active(minute),minute).mood_offset)
			facts.set_value(ref,"mood",mood)
		if wanted(requested,"moodlets.active",person.id):facts.set_value(ref,"moodlets.active",person.moodlets.active(minute))
		if wanted(requested,"memories",person.id):assert(facts.set_collection(ref,"memories",person.memories.find()))
		if wanted(requested,"activity",person.id):facts.set_value(ref,"activity",preload("res://scripts/resident_activity.gd").Type.keys()[person.activity])
		if wanted(requested,"need.value",person.id):
			var needs=preload("res://scripts/need_type.gd").Type
			for type in needs.values():facts.set_value(ref,"need.value",person.get_need(type).value,needs.keys()[type].to_lower())
		if social_links!=null and wanted(requested,"link.counts",person.id):
			var counts: Dictionary=social_links.counts_for(person)
			if not counts.is_empty():facts.set_value(ref,"link.counts",counts)
		for other in people:
			if other==person:continue
			var target: Dictionary={"kind":"resident","id":other.id}
			if wanted(requested,"opinion",person.id):facts.set_value(ref,"opinion",person.get_opinion(other.id),target)
			if social_links==null:continue
			if not ["link.level","link.revision","link.normal_transition_ready"].any(func(k):return wanted(requested,k,person.id)):continue
			var link: Dictionary=social_links.get_link(person,other)
			if link.is_empty():continue
			if wanted(requested,"link.level",person.id):facts.set_value(ref,"link.level",link.link_level,target)
			if wanted(requested,"link.revision",person.id):facts.set_value(ref,"link.revision",link.revision,target)
			if wanted(requested,"link.normal_transition_ready",person.id):facts.set_value(ref,"link.normal_transition_ready",social_links.normal_transition_ready(person,other,minute),target)
		for type in Skill.Type.values():
			var key: String=Skill.Type.keys()[type].to_lower()
			if wanted(requested,"skill.rank",person.id):facts.set_value(ref,"skill.rank",person.get_skill_rank(type),key)
			if wanted(requested,"skill.name",person.id):facts.set_value(ref,"skill.name",Skill.display_name(type),key)
			if wanted(requested,"skill.xp",person.id):facts.set_value(ref,"skill.xp",person.get_skill_xp(type),key)
	return facts

static func snapshot_schema() -> Dictionary:
	return {
		"need.value":["number","string"], "skill.xp":["number","string"], "activity":["string","none"], "presence":["collection","none"],
		"mood": ["number", "none"], "traits": ["array", "none"], "opinion": ["number", "entity"],
		"skill.rank": ["number", "string"], "skill.name": ["string", "string"],
		"moodlets.active": ["array", "none"], "memories": ["collection", "none"],
		"link.level": ["number", "entity"], "link.normal_transition_ready": ["bool", "entity"],
		"link.revision": ["number", "entity"],
		"link.counts": ["record", "none"],
	}
