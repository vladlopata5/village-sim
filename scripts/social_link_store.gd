extends RefCounted
## Shared state for unordered pairs. Directed opinions belong to ResidentData.
const Balance = preload("res://scripts/balance_config.gd")
const Result = preload("res://scripts/confirmed_game_result.gd")
const LEVEL_NAMES := ["Заклятые враги", "Враги", "Неприязнь", "Знакомые / нет выраженной связи", "Приятели", "Друзья", "Близкие друзья"]
signal transition_committed(receipt: Result)

var _residents: Dictionary = {}
var _pairs: Dictionary = {}
var _neighbors: Dictionary = {}
var _sequence := 0

static func valid_level(level: Variant) -> bool:
	return level is int and level >= -3 and level <= 3

static func level_name(level: int) -> String:
	return LEVEL_NAMES[level + 3] if valid_level(level) else ""

static func opinion_range(level: int) -> Vector2i:
	var center := level * Balance.OPINION_LINK_STEP
	return Vector2i(center - Balance.OPINION_LINK_STEP, center + Balance.OPINION_LINK_STEP)

# Use the current commit sequence to distinguish receipts delivered after a story starts.
func latest_revision() -> int:
	return _sequence

func knows_id(id: String) -> bool:
	return _residents.has(id)

func resident_for(id: String) -> RefCounted:
	return _residents[id].reference.get_ref() if knows_id(id) else null

func known_residents() -> Array:
	var residents: Array = []
	for id in _residents:
		var resident := resident_for(id)
		if resident != null: residents.append(resident)
	return residents

func register_resident(resident: RefCounted) -> bool:
	if resident == null or resident.id.strip_edges().is_empty(): return false
	if knows_id(resident.id): return resident_for(resident.id) == resident
	_sequence += 1
	_residents[resident.id] = {"reference": weakref(resident), "generation": _sequence}
	resident.bind_social_links(self)
	return true

func forget_resident(id: String) -> void:
	for other in _neighbors.get(id, {}):
		_pairs.erase(_pair_key(id, other))
		_neighbors[other].erase(id)
		if _neighbors[other].is_empty(): _neighbors.erase(other)
	_neighbors.erase(id)
	_residents.erase(id)

static func _pair_key(first: String, second: String) -> String:
	return JSON.stringify([first, second] if first < second else [second, first])

func _valid_pair(first: RefCounted, second: RefCounted) -> bool:
	return first != null and second != null and first.id != second.id and resident_for(first.id) == first and resident_for(second.id) == second

func get_link(first: RefCounted, second: RefCounted) -> Dictionary:
	if not _valid_pair(first, second): return {}
	return _pairs.get(_pair_key(first.id, second.id), {"link_level": 0, "revision": 0}).duplicate()

func get_level(first: RefCounted, second: RefCounted) -> int:
	if not _valid_pair(first, second): return 0
	return _pairs.get(_pair_key(first.id, second.id), {}).get("link_level", 0)

func advance_from_contact(first: RefCounted, second: RefCounted, minute: int, before: Vector2i) -> bool:
	if not _valid_pair(first, second): return false
	var level := get_level(first, second)
	var depth := absi(level)
	var first_opinion: int = first.get_opinion(second.id)
	var second_opinion: int = second.get_opinion(first.id)
	var direction := signi(level) if level != 0 else signi(first_opinion)
	var mutual := mini(direction * first_opinion, direction * second_opinion)
	if depth > 0 and mutual <= Balance.SOCIAL_LINK_WEAKEN_OPINION[depth - 1]:
		return _commit_transition(prepare_transition(first, second, level - direction, minute), minute, before)
	if direction == 0 or depth >= Balance.SOCIAL_LINK_STRENGTHEN_OPINION.size() or mutual < Balance.SOCIAL_LINK_STRENGTHEN_OPINION[depth]:
		return false
	return _commit_transition(prepare_transition(first, second, level + direction, minute), minute, before)

func _apply_pair_opinions(first: RefCounted, second: RefCounted, minute: int, before: Vector2i, after: Vector2i) -> void:
	first._write_opinion(second.id, after.x, false)
	second._write_opinion(first.id, after.y, false)
	if advance_from_contact(first, second, minute, before): return
	_notify_opinion(first, second, before.x, after.x)
	_notify_opinion(second, first, before.y, after.y)

func prepare_transition(first: RefCounted, second: RefCounted, level: Variant, minute: int, special: bool = false) -> Dictionary:
	var link := get_link(first, second)
	if not _can_transition(link, level, minute, special): return {}
	return {
		"store_id": get_instance_id(),
		"first": first.id, "second": second.id,
		"first_generation": _residents[first.id].generation,
		"second_generation": _residents[second.id].generation,
		"revision": link.revision, "level": level, "special": special,
	}

func commit_transition(prepared: Dictionary, minute: int) -> bool:
	return _commit_transition(prepared, minute)

func _commit_transition(prepared: Dictionary, minute: int, contact_before: Variant = null) -> bool:
	if prepared.get("store_id") != get_instance_id(): return false
	var first_id: Variant = prepared.get("first")
	var second_id: Variant = prepared.get("second")
	if not first_id is String or not second_id is String: return false
	var first := resident_for(first_id)
	var second := resident_for(second_id)
	if not _valid_pair(first, second): return false
	if _residents[first_id].generation != prepared.get("first_generation"): return false
	if _residents[second_id].generation != prepared.get("second_generation"): return false
	var link := get_link(first, second)
	var level: Variant = prepared.get("level")
	var special: Variant = prepared.get("special")
	if not special is bool or link.revision != prepared.get("revision"): return false
	if not _can_transition(link, level, minute, special): return false
	if not _within_limits(first, second, link.link_level, level): return false
	_sequence += 1
	var updated := {"link_level": level, "revision": _sequence}
	if level > 0:
		updated["positive_since_revision"] = link.get("positive_since_revision", _sequence)
	_pairs[_pair_key(first_id, second_id)] = updated
	if not _neighbors.has(first_id): _neighbors[first_id] = {}
	if not _neighbors.has(second_id): _neighbors[second_id] = {}
	_neighbors[first_id][second_id] = true
	_neighbors[second_id][first_id] = true
	var bounds := opinion_range(level)
	var opinions := Vector2i(first.get_opinion(second_id), second.get_opinion(first_id))
	var after := Vector2i(clampi(opinions.x, bounds.x, bounds.y), clampi(opinions.y, bounds.x, bounds.y))
	first._write_opinion(second_id, after.x, false)
	second._write_opinion(first_id, after.y, false)
	var first_identity := Result.resident(first, "first")
	var second_identity := Result.resident(second, "second")
	first_identity["name"] = first.resident_name
	second_identity["name"] = second.resident_name
	var receipt := Result.new(self, "relationship.changed", str(_sequence), minute, [first_identity, second_identity],
		{"previous_level": link.link_level, "new_level": level, "opinion_1": after.x, "opinion_2": after.y})
	# Both directions and the tier counts are committed before any listener runs.
	var before: Vector2i = opinions if contact_before == null else contact_before
	_notify_opinion(first, second, before.x, after.x)
	_notify_opinion(second, first, before.y, after.y)
	transition_committed.emit(receipt)
	return true

func _notify_opinion(first: RefCounted, second: RefCounted, before: int, after: int) -> void:
	if before == after or not _valid_pair(first, second): return
	var opinion: RefCounted = first.get_relationship(second.id)
	if opinion != null and opinion.opinion == after:
		opinion.opinion_changed.emit()

static func _can_transition(link: Dictionary, level: Variant, minute: int, special: bool) -> bool:
	if link.is_empty() or not valid_level(level) or minute < 0 or level == link.link_level: return false
	return special or absi(level - link.link_level) == 1

# Read current capacity without reserving a slot or committing a transition.
func has_capacity_for_transition(first: RefCounted, second: RefCounted, next: int) -> bool:
	var link := get_link(first, second)
	return not link.is_empty() and valid_level(next) and _within_limits(first, second, link.link_level, next)

func _within_limits(first: RefCounted, second: RefCounted, previous: int, next: int) -> bool:
	var retained_depth := absi(previous) if signi(previous) == signi(next) else 0
	var next_depth := absi(next)
	if next_depth <= retained_depth: return true
	# Only newly entered tiers grow. Read live counts here since another pair may
	# have taken a slot after this transition was prepared.
	var first_counts := counts_for(first)
	var second_counts := counts_for(second)
	var prefix := "positive_" if next > 0 else "negative_"
	var limits := Balance.SOCIAL_LINK_POSITIVE_LIMITS if next > 0 else Balance.SOCIAL_LINK_NEGATIVE_LIMITS
	for index in range(retained_depth, next_depth):
		var tier := prefix + str(index + 1)
		var most := maxi(first_counts[tier], second_counts[tier])
		if most >= limits[index]: return false
	return true

## Read only the resident's current non-neutral pairs for the card.
func linked_residents(resident: RefCounted) -> Array:
	var linked: Array = []
	if resident == null or resident_for(resident.id) != resident: return linked
	for id in _neighbors.get(resident.id, {}):
		var other := resident_for(id)
		if get_level(resident, other) != 0: linked.append(other)
	return linked

func has_positive_link(resident: RefCounted) -> bool:
	if resident == null or resident_for(resident.id) != resident: return false
	for other in _neighbors.get(resident.id, {}):
		if get_level(resident, resident_for(other)) > 0: return true
	return false

func first_positive_link_since(resident: RefCounted, revision: int, is_active: Callable) -> RefCounted:
	if resident == null or resident_for(resident.id) != resident: return null
	var earliest := _sequence + 1
	var friend: RefCounted = null
	for id in _neighbors.get(resident.id, {}):
		var pair: Dictionary = _pairs[_pair_key(resident.id, id)]
		var formed: int = pair.get("positive_since_revision", 0)
		if formed <= revision or formed >= earliest: continue
		var candidate := resident_for(id)
		if not is_active.call(candidate): continue
		earliest = formed
		friend = candidate
	return friend

func counts_for(resident: RefCounted) -> Dictionary:
	if resident == null or resident_for(resident.id) != resident: return {}
	var counts := {"positive_1": 0, "positive_2": 0, "positive_3": 0, "negative_1": 0, "negative_2": 0, "negative_3": 0}
	for other in _neighbors.get(resident.id, {}):
		_accumulate(counts, get_level(resident, resident_for(other)), 1)
	return counts

func counts_after_transition(resident: RefCounted, other: RefCounted, level: Variant) -> Dictionary:
	if not _valid_pair(resident, other) or not valid_level(level): return {}
	var counts := counts_for(resident)
	_accumulate(counts, get_level(resident, other), -1)
	_accumulate(counts, level, 1)
	return counts

static func _accumulate(counts: Dictionary, level: int, amount: int) -> void:
	var prefix := "positive_" if level > 0 else "negative_"
	for threshold in range(1, absi(level) + 1):
		counts[prefix + str(threshold)] += amount
