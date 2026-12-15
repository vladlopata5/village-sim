extends RefCounted
## A local seeded random stream, independent of the game's global RNG.
const Factory = preload("res://scripts/resident_factory.gd")
const Profession = preload("res://scripts/resident_profession.gd")
const NAMES = ["Анна", "Фёдор", "Марина", "Иван", "Дарья"]
const Trait = preload("res://scripts/trait_type.gd")
const NAME_SEXES = [Trait.Sex.Type.FEMALE, Trait.Sex.Type.MALE, Trait.Sex.Type.FEMALE, Trait.Sex.Type.MALE, Trait.Sex.Type.FEMALE]
const Balance = preload("res://scripts/balance_config.gd")
const Skill = preload("res://scripts/skill_type.gd")
var _preference_random = RandomNumberGenerator.new()
var _random = RandomNumberGenerator.new()
var _sequence: int = 0
var _namespace: String

func _init(seed_value: int, id_namespace: String = "generated") -> void:
	_random.seed = seed_value
	_preference_random.seed = seed_value ^ 0x50524546
	_namespace = id_namespace

func generate(display_name: String = "", sex: int = -1, initial_xp: Dictionary = {}):
	_sequence += 1
	var resident_id := "%s_%d_%04d" % [_namespace, _random.seed, _sequence]
	var generated_name: String = NAMES[_random.randi_range(0, NAMES.size() - 1)]
	# Explicit name metadata, never infer gender from spelling. Unknown custom names default masculine.
	var name_index := NAMES.find(generated_name if display_name.is_empty() else display_name)
	var resident_sex: Trait.Sex.Type = NAME_SEXES[name_index] if name_index >= 0 else Trait.Sex.Type.MALE
	if sex in Trait.Sex.Type.values(): resident_sex = sex as Trait.Sex.Type
	var traits := generate_traits()
	var preferences := generate_preferences()
	var age := _random.randi_range(18,65)
	var hunger := _random.randi_range(10,30)
	var fatigue := _random.randi_range(5,35)
	_random.randi_range(45,80) # Preserve the established generator stream, without storing random mood.
	var resident = Factory.create(resident_id, generated_name if display_name.is_empty() else display_name, age, Profession.Type.NONE, traits, hunger, fatigue, &"", &"", preferences.liked, preferences.disliked, resident_sex)
	for skill in Skill.Type.values():
		var xp: Variant = initial_xp.get(skill, 0)
		if xp is int and xp > 0: resident.add_skill_xp(skill, xp)
	return resident

func generate_traits() -> Array:
	var available: Array = Trait.GENERATION_POOL.duplicate()
	var first: int = available[_random.randi_range(0, available.size() - 1)]
	available.erase(first)
	available.erase(Trait.conflict(first))
	return [first, available[_random.randi_range(0, available.size() - 1)]]

func generate_preferences() -> Dictionary:
	# Own RNG stream preserves the existing character generation sequence.
	var available: Array = Trait.GENERATION_POOL.duplicate()
	var liked: Array = []
	var disliked: Array = []
	for category in range(2):
		var list: Array = liked if category == 0 else disliked
		var count: int = Balance.LIKED_TRAITS_PER_RESIDENT if category == 0 else Balance.DISLIKED_TRAITS_PER_RESIDENT
		for _index in range(count):
			if available.is_empty(): break
			var index := _preference_random.randi_range(0, available.size() - 1)
			list.append(available.pop_at(index))
	return {"liked": liked, "disliked": disliked}
