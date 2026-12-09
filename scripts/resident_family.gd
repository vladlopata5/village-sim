extends RefCounted
## Settlement-owned family links. Object identities keep archived relatives distinct from reused IDs.
const Sex = preload("res://scripts/resident_sex.gd")
enum Romance { NONE, PARTNERS, MARRIED }
enum Kin { NONE, PARENT, CHILD, ANCESTOR, DESCENDANT, FULL_SIBLING, HALF_SIBLING, AUNT_UNCLE, NIECE_NEPHEW, COUSIN }

signal kinship_changed
signal romance_changed(first_id: String, second_id: String, previous: Romance, current: Romance)

var _registry: WeakRef
var _people: Dictionary = {} # Display snapshots only for members of the pedigree.
var _parents: Dictionary = {}
var _children: Dictionary = {} # Reverse index of the parent edges.
var _romance: Dictionary = {} # Both member identities index the same pair record.

func _init(registry: RefCounted) -> void:
	_registry = weakref(registry)

static func _identity(person: RefCounted) -> Dictionary:
	return {"id": person.id, "instance": person.get_instance_id(), "name": person.resident_name, "sex": person.sex}

func _person(record: Dictionary) -> RefCounted:
	var registry: RefCounted = _registry.get_ref()
	var person: RefCounted = registry.get_resident(record.id) if registry != null else null
	return person if person != null and person.get_instance_id() == record.instance else null

func _current_pair(first: RefCounted, second: RefCounted) -> bool:
	var registry: RefCounted = _registry.get_ref()
	return registry != null and first != null and second != null and first != second and registry.is_resident_active(first) and registry.is_resident_active(second)

func add_parent(parent: RefCounted, child: RefCounted) -> bool:
	if not _current_pair(parent, child): return false
	var p := parent.get_instance_id()
	var c := child.get_instance_id()
	if p in _parents.get(c, {}) or _reaches(c, p, _parents): return false
	if not _parents.has(c): _parents[c] = {}
	if not _children.has(p): _children[p] = {}
	_parents[c][p] = true
	_children[p][c] = true
	# Only explicit pedigree edits check existing pairs. Contacts use a single pair query.
	for member in _romance:
		var pair: Dictionary = _romance[member]
		if member != pair.first.instance: continue
		if _kinship(pair.first.instance, pair.second.instance) != Kin.NONE:
			_parents[c].erase(p)
			_children[p].erase(c)
			if _parents[c].is_empty(): _parents.erase(c)
			if _children[p].is_empty(): _children.erase(p)
			return false
	_people[p] = _identity(parent)
	_people[c] = _identity(child)
	kinship_changed.emit()
	return true

static func _ancestors_or_descendants(from: int, edges: Dictionary) -> Dictionary:
	var reached := {}
	var pending: Array = edges.get(from, {}).keys()
	while not pending.is_empty():
		var node: int = pending.pop_back()
		if reached.has(node): continue
		reached[node] = true
		pending.append_array(edges.get(node, {}).keys())
	return reached

static func _reaches(target: int, from: int, edges: Dictionary) -> bool:
	return _ancestors_or_descendants(from, edges).has(target)

func kinship(person: RefCounted, relative: RefCounted) -> Kin:
	if person == null or relative == null or person == relative: return Kin.NONE
	var member := person.get_instance_id()
	var other := relative.get_instance_id()
	if not _people.has(member) or not _people.has(other): return Kin.NONE
	return _kinship(member, other)

func _kinship(person: int, relative: int) -> Kin:
	if person == relative: return Kin.NONE
	var parents: Dictionary = _parents.get(person, {})
	var other_parents: Dictionary = _parents.get(relative, {})
	if parents.has(relative): return Kin.PARENT
	if other_parents.has(person): return Kin.CHILD
	if _reaches(relative, person, _parents): return Kin.ANCESTOR
	if _reaches(person, relative, _parents): return Kin.DESCENDANT
	var shared := 0
	for parent in parents:
		if other_parents.has(parent): shared += 1
	if shared > 0:
		return Kin.FULL_SIBLING if shared >= 2 and shared == parents.size() and shared == other_parents.size() else Kin.HALF_SIBLING
	for parent in parents:
		if _siblings(parent, relative): return Kin.AUNT_UNCLE
	for parent in other_parents:
		if _siblings(parent, person): return Kin.NIECE_NEPHEW
	for first in parents:
		for second in other_parents:
			if _siblings(first, second): return Kin.COUSIN
	return Kin.NONE

func _siblings(first: int, second: int) -> bool:
	if first == second: return false
	var other_parents: Dictionary = _parents.get(second, {})
	for parent in _parents.get(first, {}):
		if other_parents.has(parent): return true
	return false

func relatives_of(person: RefCounted) -> Array:
	if person == null: return []
	var member := person.get_instance_id()
	if not _people.has(member): return []
	var found := _ancestors_or_descendants(member, _parents)
	found.merge(_ancestors_or_descendants(member, _children))
	for parent in _parents.get(member, {}):
		for sibling in _children.get(parent, {}):
			if sibling == member: continue
			found[sibling] = true
			found.merge(_children.get(sibling, {}))
		for grandparent in _parents.get(parent, {}):
			for relative in _children.get(grandparent, {}):
				if relative == parent: continue
				found[relative] = true
				found.merge(_children.get(relative, {}))
	var result: Array = []
	for relative in found:
		var kind := _kinship(member, relative)
		if kind != Kin.NONE:
			result.append(_display_identity(_people[relative]).merged({"kind": kind}))
	result.sort_custom(func(a, b): return a.kind < b.kind if a.kind != b.kind else a.name.naturalnocasecmp_to(b.name) < 0)
	return result

static func kinship_name(kind: Kin, sex: Sex.Type) -> String:
	var female := sex == Sex.Type.FEMALE
	match kind:
		Kin.PARENT: return "Мать" if female else "Отец"
		Kin.CHILD: return "Дочь" if female else "Сын"
		Kin.ANCESTOR: return "Предок"
		Kin.DESCENDANT: return "Потомок"
		Kin.FULL_SIBLING: return "Родная сестра" if female else "Родной брат"
		Kin.HALF_SIBLING: return "Неполнородная сестра" if female else "Неполнородный брат"
		Kin.AUNT_UNCLE: return "Тётя" if female else "Дядя"
		Kin.NIECE_NEPHEW: return "Племянница" if female else "Племянник"
		Kin.COUSIN: return "Двоюродная сестра" if female else "Двоюродный брат"
	return ""

func _display_identity(record: Dictionary) -> Dictionary:
	var person := _person(record)
	return _identity(person) if person != null else record.duplicate()

func has_partner(person: RefCounted) -> bool:
	return person != null and _romance.has(person.get_instance_id())

func romantic_status(first: RefCounted, second: RefCounted = null) -> Romance:
	if not has_partner(first): return Romance.NONE
	var pair: Dictionary = _romance[first.get_instance_id()]
	if second != null and second.get_instance_id() != _other(pair, first.get_instance_id()).instance: return Romance.NONE
	return pair.status

static func _other(pair: Dictionary, member: int) -> Dictionary:
	return pair.second if pair.first.instance == member else pair.first

func partner_of(person: RefCounted) -> Dictionary:
	if not has_partner(person): return {}
	var member := person.get_instance_id()
	return _display_identity(_other(_romance[member], member))

func can_set_romantic_status(first: RefCounted, second: RefCounted, next: Romance) -> bool:
	if not _current_pair(first, second): return false
	var current := romantic_status(first, second)
	if next == Romance.NONE: return current != Romance.NONE
	if next == Romance.MARRIED and current != Romance.PARTNERS: return false
	if next == Romance.PARTNERS and (has_partner(first) or has_partner(second)): return false
	if next not in [Romance.PARTNERS, Romance.MARRIED]: return false
	if first.sex == second.sex or not first.is_adult() or not second.is_adult(): return false
	return kinship(first, second) == Kin.NONE

func set_romantic_status(first: RefCounted, second: RefCounted, next: Romance) -> bool:
	if not can_set_romantic_status(first, second, next): return false
	var previous := romantic_status(first, second)
	_apply_romance(first, second, next)
	romance_changed.emit(first.id, second.id, previous, next)
	return true

func _apply_romance(first: RefCounted, second: RefCounted, next: Romance) -> void:
	if next == Romance.NONE:
		_forget_romance(first.get_instance_id())
		return
	var pair := {"first": _identity(first), "second": _identity(second), "status": next}
	_romance[pair.first.instance] = pair
	_romance[pair.second.instance] = pair

func _forget_resident(id: String) -> void:
	for member in _romance:
		var pair: Dictionary = _romance[member]
		if pair.first.id == id or pair.second.id == id:
			_forget_romance(member)
			return

func _forget_romance(member: int) -> void:
	if not _romance.has(member): return
	var pair: Dictionary = _romance[member]
	_romance.erase(pair.first.instance)
	_romance.erase(pair.second.instance)
