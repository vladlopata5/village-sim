extends RefCounted
## The settlement uses its own random stream for names.
const Types = preload("res://scripts/building_type.gd")
const CATALOG_PATH := "res://assets/building_names.json"

var _rng := RandomNumberGenerator.new()
var _candidates: Dictionary = {}

func _init(seed: int) -> void:
	_rng.seed = seed
	var catalog: Variant = JSON.parse_string(FileAccess.get_file_as_string(CATALOG_PATH))
	if not catalog is Dictionary:
		push_error("Invalid building names catalog: " + CATALOG_PATH)
		return
	for kind in catalog:
		_candidates[kind] = _expand_definition(catalog[kind])

func generate(kind: Types.Type, buildings: Array) -> String:
	var used := {}
	for building in buildings:
		used[building.proper_name.to_lower()] = true
	var candidates: Array = _candidates.get(Types.Type.keys()[kind], ["У заводи"])
	if candidates.is_empty(): candidates = ["У заводи"]
	var available: Array = candidates.filter(func(candidate): return not used.has(candidate.to_lower()))
	if not available.is_empty(): return available[_rng.randi_range(0, available.size() - 1)]
	var base: String = candidates[_rng.randi_range(0, candidates.size() - 1)]
	var suffix := 2
	while used.has(("%s %d" % [base, suffix]).to_lower()): suffix += 1
	return "%s %d" % [base, suffix]

func _expand_definition(entry: Dictionary) -> Array:
	var distinct := {}
	for name in entry.get("ready", []): _add_candidate(name, distinct)
	var words: Dictionary = entry.get("words", {})
	for pattern in entry.get("templates", []): _expand_template(pattern, words, distinct)
	return distinct.values()

func _expand_template(pattern: String, words: Dictionary, distinct: Dictionary) -> void:
	var start := pattern.find("{")
	if start == -1:
		_add_candidate(pattern, distinct)
		return
	var end := pattern.find("}", start + 1)
	if end == -1: return
	var slot := pattern.substr(start + 1, end - start - 1)
	var token := pattern.substr(start, end - start + 1)
	for word in words.get(slot, []):
		if "{" in word or "}" in word: continue
		_expand_template(pattern.replace(token, word), words, distinct)

func _add_candidate(candidate: String, distinct: Dictionary) -> void:
	var clean := candidate.strip_edges()
	if clean.is_empty() or "{" in clean or "}" in clean: return
	clean = clean.left(1).to_upper() + clean.substr(1)
	distinct[clean.to_lower()] = clean
