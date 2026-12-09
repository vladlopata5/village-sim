extends RefCounted
## Rules specific to the romance arc. The director still owns slots and commits.
const Family = preload("res://scripts/resident_family.gd")
const Romance = Family.Romance
const Clock = preload("res://scripts/game_time.gd")
const THEMES := {
	"infatuation": ["Влюблённость","Особенный момент","Симпатия","Первое сближение","resolve"],
	"courtship": ["Ухаживание","Шаг навстречу","Взаимность","Отклик на ухаживание","reciprocity"],
	"unrequited_love": ["Безответная любовь","Неоправданная надежда","Сочувствие","Переживания после отказа","distress"],
	"love_triangle": ["Любовный треугольник","Сомнения о выборе","Неопределённость","Сложный выбор","reciprocity"],
	"honeymoon": ["Медовый месяц","Новая пара","Радость","Первые дни вместе",""],
	"serious_intentions": ["Серьёзные намерения","Совместное будущее","Предложение","Планы на брак",""],
	"family_idyll": ["Семейная идиллия","Забота о супруге","Тепло","Семейная поддержка",""],
	"jealousy": ["Ревность","Сомнения в близости","Ревнивая реакция","Повод для ревности","jealousy"],
	"cooling": ["Охлаждение","Потеря близости","Отстранённость","Дистанция в паре",""],
	"family_discord": ["Семейный разлад","Семейное напряжение","Разногласие","Причина конфликта","tension"],
	"reconciliation": ["Примирение","Попытка понять партнёра","Сближение","Восстановление отношений",""],
	"heartbreak": ["Разбитое сердце","Завершившаяся связь","Сочувствие после разрыва","Последствия разрыва","distress"],
}
const ROLES := {
	"infatuation":["hero","beloved"],"courtship":["hero","beloved"],"unrequited_love":["hero"],
	"love_triangle":["hero","beloved","rival"],"honeymoon":["hero","beloved"],
	"serious_intentions":["hero","beloved"],"family_idyll":["hero","beloved"],
	"jealousy":["hero","beloved","rival"],"cooling":["hero","beloved"],"family_discord":["hero","beloved"],
	"reconciliation":["hero","beloved"],"heartbreak":["hero"],
}
const BOND_STORIES := ["honeymoon","serious_intentions","family_idyll","jealousy","cooling","family_discord","reconciliation"]
const COUNTERS := {"infatuation":"resolve","courtship":"reciprocity","unrequited_love":"distress",
	"love_triangle":"reciprocity","serious_intentions":"refused","jealousy":"jealousy",
	"family_discord":"tension","heartbreak":"distress"}

static func thought(id: String, state: Dictionary) -> Dictionary:
	var topic: Array = THEMES[id]
	var data := {"definition_id":id,"topic":topic[1]}
	if not topic[4].is_empty():
		data["counter"] = topic[4]
		data["value"] = state[topic[4]]
	return data

static func resolve(identity: Dictionary, registry: RefCounted) -> RefCounted:
	var person: RefCounted = registry.get_resident(identity.get("id",""))
	return person if person != null and registry.is_resident_active(person) and person.get_instance_id() == identity.get("instance") else null

static func cast_of(story: Dictionary, registry: RefCounted) -> Dictionary:
	var cast := {}
	for role in story.roles:
		cast[role] = resolve(story.roles[role], registry)
	return cast

static func pair(a: RefCounted, b: RefCounted) -> Dictionary:
	return {"hero":a,"beloved":b}

static func triangle(a: RefCounted, b: RefCounted, registry: RefCounted) -> Dictionary:
	if not registry.family.compatible_pair(a,b): return {}
	var attached: bool = registry.family.has_partner(a)
	if attached == registry.family.has_partner(b): return {}
	var third := resolve(registry.family.partner_of(a if attached else b),registry)
	if third == null or third == a or third == b: return {}
	return {"hero":a,"beloved":b,"rival":third}

static func jealous(a: RefCounted, b: RefCounted, c: RefCounted, registry: RefCounted) -> bool:
	return a != c and b != c and registry.social_links.get_level(b,c) >= 1 and registry.family.compatible_pair(b,c)

static func can_start(id: String, cast: Dictionary, registry: RefCounted, minute: int, source: String, saved: Dictionary) -> bool:
	var a: RefCounted = cast.hero
	if id in ["unrequited_love","heartbreak"]:
		return source != "new" and not saved.get("original",{}).is_empty()
	var b: RefCounted = cast.beloved
	var family: Family = registry.family
	var status := family.romantic_status(a,b)
	var level: int = registry.social_links.get_level(a,b)
	match id:
		"infatuation":
			return status == Romance.NONE and level >= 1 and not (family.has_partner(a) and family.has_partner(b)) and family.compatible_pair(a,b)
		"courtship":
			return source != "new" and family.can_set_romantic_status(a,b,Romance.PARTNERS)
		"love_triangle":
			return source != "new" and triangle(a,b,registry) == cast
		"honeymoon":
			return source != "new" and status == Romance.PARTNERS
		"serious_intentions":
			return status == Romance.PARTNERS and level >= 2 and (source != "new" or minute-family.romance_since(a,b) >= 7*Clock.MINUTES_PER_DAY)
		"family_idyll":
			return status == Romance.MARRIED and (source != "new" or level == 3)
		"jealousy":
			return status != Romance.NONE and (jealous(a,b,cast.rival,registry) if source == "new" else a != cast.rival and family.compatible_pair(b,cast.rival))
		"cooling":
			return status != Romance.NONE and (source != "new" or level in [0,1])
		"family_discord":
			return status != Romance.NONE and (source != "new" or level < 0)
		"reconciliation":
			return source != "new" and status != Romance.NONE
	return false

static func candidates(id: String, lead: RefCounted, people: Array, registry: RefCounted, minute: int) -> Array:
	var options: Array = []
	var family: Family = registry.family
	if id == "infatuation":
		for other in people:
			var cast := pair(lead,other)
			if lead != other and can_start(id,cast,registry,minute,"new",{}): options.append(cast)
		return options
	var partner := resolve(family.partner_of(lead),registry)
	if partner == null: return options
	if id != "jealousy":
		var cast := pair(lead,partner)
		if can_start(id,cast,registry,minute,"new",{}): options.append(cast)
		return options
	for other in people:
		if jealous(lead,partner,other,registry): options.append({"hero":lead,"beloved":partner,"rival":other})
	return options

static func initialize(id: String, state: Dictionary, cast: Dictionary, registry: RefCounted, saved: Dictionary) -> void:
	if id in BOND_STORIES:
		state["bond"] = registry.family.romance_bond(cast.hero,cast.beloved)
	if id == "reconciliation": state["link_revision"] = registry.social_links.latest_revision()
	if id == "love_triangle":
		state["attached_role"] = "hero" if registry.family.has_partner(cast.hero) else "beloved"
		state["bond"] = registry.family.romance_bond(cast[state.attached_role],cast.rival)
	if saved.has("original"): state["original"] = saved.original.duplicate(true)
	if saved.has("previous_level"): state["previous_level"] = saved.previous_level

static func _pair_current(story: Dictionary, cast: Dictionary, registry: RefCounted) -> bool:
	var b: RefCounted = cast.rival if story.definition_id == "love_triangle" else cast.beloved
	var a: RefCounted = cast[story.state.get("attached_role","hero")]
	if a == null or b == null or registry.family.romance_bond(a,b) != story.state.bond: return false
	var status: int = registry.family.romantic_status(a,b)
	if story.definition_id in ["honeymoon","serious_intentions"]: return status == Romance.PARTNERS
	return story.definition_id != "family_idyll" or status == Romance.MARRIED

static func live(story: Dictionary, registry: RefCounted) -> bool:
	var cast := cast_of(story,registry)
	if null in cast.values(): return false
	var id: String = story.definition_id
	if id == "love_triangle": return _pair_current(story,cast,registry) and triangle(cast.hero,cast.beloved,registry) == cast
	if id == "serious_intentions" and story.state.refused > 0: return false
	if id in BOND_STORIES: return _pair_current(story,cast,registry)
	if story.state.get("paired_once",false): return false
	if id == "courtship":
		return not story.state.get("foreign_change",false) and not registry.family.has_partner(cast.hero) and not registry.family.has_partner(cast.beloved)
	return true

static func directed(story: Dictionary, first: RefCounted, second: RefCounted, registry: RefCounted) -> Dictionary:
	var id: String = story.definition_id
	var a: int = story.roles.hero.instance
	var b: int = story.roles.get("beloved",story.state.get("original",{})).get("instance",0)
	var f := first.get_instance_id()
	var s := second.get_instance_id()
	var toward := f == a and s == b
	var between := toward or (f == b and s == a)
	if not between and not (id == "jealousy" and f == a and s == story.roles.rival.instance): return {}
	if not live(story,registry): return {}
	match id:
		"infatuation","courtship":
			if toward: return {"weight":3.0,"positive_to_negative":-20.0}
		"love_triangle":
			if toward: return {"weight":3.0}
		"unrequited_love","heartbreak":
			if toward: return {"weight":0.5}
		"honeymoon": return {"weight":3.0,"positive_to_negative":-20.0}
		"family_idyll": return {"weight":2.0,"positive_to_negative":-20.0}
		"jealousy":
			if f == a: return {"positive_to_negative":20.0 if s == b else 25.0}
		"cooling": return {"weight":0.5}
		"family_discord": return {"positive_to_negative":25.0}
		"reconciliation": return {"weight":3.0,"positive_to_negative":-25.0}
	return {}

static func same_members(a: Dictionary, b: Dictionary, people: Array) -> bool:
	return people.size() == 2 and a.instance != b.instance and a.instance in [people[0].instance,people[1].instance] and b.instance in [people[0].instance,people[1].instance]

static func observe(story: Dictionary, packet: Dictionary) -> void:
	var state: Dictionary = story.state
	var own: bool = packet.context.story_instance == story.instance_id
	if own:
		state["romance_result"] = packet
		return
	var id: String = story.definition_id
	var a: Dictionary = story.roles.hero
	var b: Dictionary = story.roles.get("beloved",state.get("original",{}))
	var members: Array = packet.participants
	if b.is_empty(): return
	if same_members(a,b,members) and packet.context.current == Romance.PARTNERS and id in ["infatuation","courtship","unrequited_love"]:
		state["paired_once"] = true
	if packet.context.story_instance.is_empty(): return
	if id == "courtship" and packet.context.current == Romance.PARTNERS:
		if a.instance in [members[0].instance,members[1].instance] or b.instance in [members[0].instance,members[1].instance]:
			state["foreign_change"] = true
	if id == "love_triangle" and packet.context.current == Romance.NONE and same_members(story.roles[state.attached_role],story.roles.rival,members):
		state["foreign_change"] = true

static func night_status(story: Dictionary, cast: Dictionary, registry: RefCounted) -> int:
	if null in cast.values(): return -1
	var id: String = story.definition_id
	if id == "courtship" and not story.state.get("paired_once",false) and not story.state.get("foreign_change",false) and story.state.reciprocity >= 5:
		if registry.family.can_set_romantic_status(cast.hero,cast.beloved,Romance.PARTNERS): return Romance.PARTNERS
	if id == "family_discord" and _pair_current(story,cast,registry):
		if registry.social_links.get_level(cast.hero,cast.beloved) <= -2: return Romance.NONE
	return -1

static func result(reason: String, next: String = "", cast: Dictionary = {}, saved: Dictionary = {}) -> Dictionary:
	return {"reason":reason,"next":next,"cast":cast,"saved":saved}

static func followup(packet: Dictionary, registry: RefCounted, rng: RandomNumberGenerator) -> Dictionary:
	var people: Array = packet.participants
	var a := resolve(people[0],registry)
	var b := resolve(people[1],registry)
	var context: Dictionary = packet.context
	if a == null and b == null: return {}
	if context.current != Romance.NONE and (a == null or b == null): return {}
	var current: int = registry.family.romantic_status(a,b) if a != null and b != null else Romance.NONE
	if current != context.current: return {}
	if current != Romance.NONE and registry.family.romance_revision(a,b) != int(packet.occurrence_id): return {}
	match current:
		Romance.PARTNERS: return result("partnership_formed","honeymoon",pair(a,b))
		Romance.MARRIED: return result("married","family_idyll",pair(a,b))
		Romance.NONE:
			var left: int = context.opinion_first
			var right: int = context.opinion_second
			var left_is_hero := left > right or (left == right and rng.randi_range(0,1) == 0)
			var hero := a if left_is_hero else b
			if hero == null: return {}
			return result("divorced" if context.previous == Romance.MARRIED else "separated","heartbreak",
				{"hero":hero},
				{"original":people[1 if left_is_hero else 0],"previous_level":context.previous_level})
	return {}

static func ending(story: Dictionary, cast: Dictionary, registry: RefCounted, expired: bool, rng: RandomNumberGenerator) -> Dictionary:
	var id: String = story.definition_id
	var state: Dictionary = story.state
	if state.has("romance_result"):
		var owned := followup(state.romance_result,registry,rng)
		return owned if not owned.is_empty() else result("romantic_status_changed")
	if null in cast.values(): return {}
	if state.get("paired_once",false): return result("actors_became_partners")
	var a: RefCounted = cast.hero
	var b: RefCounted = cast.get("beloved")
	var family: Family = registry.family
	if id in BOND_STORIES and not _pair_current(story,cast,registry): return result("external_relationship_end")
	var level: int = registry.social_links.get_level(a,b) if b != null else 0
	match id:
		"infatuation":
			if state.resolve <= -3: return result("affection_lost")
			if state.resolve >= 5:
				if family.can_set_romantic_status(a,b,Romance.PARTNERS): return result("ready_to_court","courtship",cast)
				var next := triangle(a,b,registry)
				return result("one_partner_attached","love_triangle",next) if not next.is_empty() else result("no_valid_triangle")
		"courtship":
			if state.get("foreign_change",false): return result("external_relationship_change")
			if family.has_partner(a) or family.has_partner(b):
				var next := triangle(a,b,registry)
				if not state.get("foreign_change",false) and not next.is_empty(): return result("one_partner_attached","love_triangle",next)
				return result("external_relationship_change")
			if state.reciprocity <= -3: return result("courtship_failed","unrequited_love",{"hero":a},{"original":story.roles.beloved})
			if state.reciprocity >= 5: return result("formation_unavailable")
		"unrequited_love","heartbreak":
			if state.distress <= 0: return result("feelings_resolved")
			if id == "heartbreak" and state.distress >= 10:
				var original: Dictionary = state.original.duplicate()
				original["previous_level"] = state.get("previous_level",0)
				return result("embitterment","embitterment",{"hero":a},original)
		"love_triangle":
			if not family.has_partner(a) and not family.has_partner(b):
				if not state.get("foreign_change",false): return result("both_free","courtship",pair(a,b))
				return result("external_relationship_end")
			if triangle(a,b,registry) != cast or not _pair_current(story,cast,registry): return result("invalid_triangle")
			if state.reciprocity <= -3: return result("triangle_failed","unrequited_love",{"hero":a},{"original":story.roles.beloved})
			if state.reciprocity >= 5:
				var partner: RefCounted = cast[state.attached_role]
				var rival := b if partner == a else a
				return result("jealous_partner","jealousy",{"hero":cast.rival,"beloved":partner,"rival":rival})
		"honeymoon":
			if level <= 0: return result("relationship_cooled","cooling",cast)
			if expired and level >= 2 and rng.randf() < 0.5: return result("intentions","serious_intentions",cast)
		"serious_intentions":
			if state.refused > 0: return result("proposal_rejected")
			if level <= 0: return result("relationship_cooled","cooling",cast)
		"family_idyll":
			if level <= 1: return result("relationship_cooled","cooling",cast)
		"jealousy":
			if state.jealousy <= 0: return result("jealousy_resolved")
			if state.jealousy >= 6: return result("jealousy_escalated","family_discord",pair(a,b))
		"cooling":
			if level >= 2: return result("warmth_returned")
			if level <= -1: return result("discord","family_discord",cast)
		"family_discord":
			if state.tension <= 0: return result("tension_resolved","reconciliation",cast)
		"reconciliation":
			if state.get("new_relapse",false): return result("relapse","family_discord",cast)
			if expired and level == 3 and family.romantic_status(a,b) == Romance.MARRIED: return result("marital_reconciliation","family_idyll",cast)
	return {}
