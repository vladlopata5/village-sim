extends Node
const EventLog = preload("res://scripts/game_logger.gd")
var logger: EventLog
## Shared membership and available actions; positions come from an injected world adapter.
const Group = preload("res://scripts/conversation_group.gd")
const Activity = preload("res://scripts/resident_activity.gd")
const Modifiers = preload("res://scripts/resident_modifiers.gd")
const Need = preload("res://scripts/need_type.gd").Type
const Trait = preload("res://scripts/trait_type.gd").Type
const BASE_OPTION_WEIGHT := 500.0
const DISTANCE_PENALTY := 0.5
var conversation_weight: Callable
signal conversation_joined(resident_id: String)
signal membership_changing
signal membership_changed
signal availability_changed
var venues: RefCounted # Optional canonical 3D meeting adapter; no change to street groups.
var position_provider: Callable
var resident_active: Callable
var residents: Dictionary = {}
var groups: Dictionary = {}
var _next_group_id := 1
var _leaving: Dictionary = {}
func register(runtime: Node) -> void:
	residents[runtime.data.id] = runtime
	runtime.intents.intent_changed.connect(_on_action_changed)
	runtime.data.activity_changed.connect(_on_activity_changed)
func unregister(id: String) -> void:
	var runtime = residents.get(id)
	residents.erase(id)
	if is_instance_valid(runtime):
		runtime.social.cancel_departed_contact(id)
		runtime.intents.intent_changed.disconnect(_on_action_changed)
		runtime.data.activity_changed.disconnect(_on_activity_changed)
	cancel_contacts(id)
func cancel_contacts(id: String) -> void:
	# PlayerControl has already made this identity inactive. The loaded node can remain.
	leave(id)
	for runtime in residents.values():
		if is_instance_valid(runtime) and is_instance_valid(runtime.social):
			runtime.social.cancel_departed_contact(id)
	availability_changed.emit()
func get_runtime(id: String):
	var runtime = residents.get(id)
	if not is_instance_valid(runtime) or runtime.is_queued_for_deletion(): return null
	if resident_active.is_valid() and (not runtime.is_inside_tree() or not resident_active.call(runtime.data)): return null
	return runtime
func position_of(id: String) -> Vector2:
	return position_provider.call(id) if position_provider.is_valid() else Vector2.ZERO
func group_of(id: String):
	for group in groups.values():
		if id in group.participants: return group
	return null
func has_caring_partner(id: String) -> bool:
	var recipient = get_runtime(id)
	if recipient == null or recipient.data.activity != Activity.Type.TALKING: return false
	var group = group_of(id)
	if group == null: return false
	for member_id in group.participants:
		if member_id == id: continue
		var member = get_runtime(member_id)
		if member != null and is_instance_valid(member.social) and member.data.activity == Activity.Type.TALKING and member.data.has_trait(Trait.CARING): return true
	return false
func options_for(id: String) -> Array:
	if residents.has(id) and get_runtime(id) == null: return []
	var options: Array = []
	var seen_groups: Array = []
	for other_id in residents:
		if other_id == id: continue
		var other = get_runtime(other_id)
		if other == null: continue
		if other.social == null or not is_instance_valid(other.social): continue
		var group = group_of(other_id)
		if other.data.activity == Activity.Type.TALKING and group != null:
			if venues!=null and not venues.can_join(group,id):continue
			if group.id in seen_groups: continue
			seen_groups.append(group.id)
		elif not _idle_available(other): continue
		var distance := position_of(id).distance_to(position_of(other_id))
		var distance_weight := BASE_OPTION_WEIGHT / (1.0 + distance * DISTANCE_PENALTY / BASE_OPTION_WEIGHT)
		options.append({"target_id": other_id, "group_id": group.id if group != null else 0,
			"option_weight": distance_weight * _partner_multiplier(id, other_id, group)})
	return options
func _partner_multiplier(id: String, other_id: String, group: RefCounted) -> float:
	var chooser = get_runtime(id)
	if chooser == null: return 1.0 # Read-only observers have no personal opinion or traits.
	var opinions: Array[int] = []
	var deficits: Array[int] = []
	var story_weight := 1.0
	if group == null:
		opinions.append(chooser.data.get_opinion(StringName(other_id)))
		var other = get_runtime(other_id)
		if conversation_weight.is_valid() and other != null:
			story_weight = conversation_weight.call(chooser.data, other.data)
		deficits.append(other.data.get_need(Need.SOCIAL).value if other != null else 0)
	else:
		for member_id in group.participants:
			if member_id == id: continue
			var member = get_runtime(member_id)
			if member == null or member.data.activity != Activity.Type.TALKING: continue
			if not is_instance_valid(member.social): continue
			if conversation_weight.is_valid():
				var member_weight: float = conversation_weight.call(chooser.data, member.data)
				if not is_equal_approx(member_weight, 1.0): story_weight = member_weight
			opinions.append(chooser.data.get_opinion(StringName(member_id)))
			deficits.append(member.data.get_need(Need.SOCIAL).value)
	return Modifiers.social_partner_weight(chooser.data, opinions, deficits) * story_weight
func target_option(id: String, target_id: String) -> Dictionary:
	if id == target_id or not position_provider.is_valid(): return {}
	if resident_active.is_valid() and get_runtime(id) == null: return {}
	var target = get_runtime(target_id)
	if target == null or not position_of(target_id).is_finite(): return {}
	var group = group_of(target_id)
	if not _idle_available(target) and not (target.data.activity == Activity.Type.TALKING and group != null): return {}
	if group!=null and venues!=null and not venues.can_join(group,id):return {}
	return {"target_id": target_id, "group_id": group.id if group != null else 0, "exact_target": true}
func _on_action_changed(_intent: RefCounted) -> void:
	# Notify after synchronous action cleanup/arrival, not while state is half changed.
	call_deferred("_emit_availability")
func _on_activity_changed() -> void:
	call_deferred("_emit_availability")
func _emit_availability() -> void:
	availability_changed.emit()
func _idle_available(runtime: Node) -> bool:
	# A stationary fallback can yield to an invitation, even with SOCIAL=0.
	return runtime.data.activity == Activity.Type.IDLE and (not runtime.intents.has_current_action() or runtime.intents.current_intent.reason_id == &"wander")
func valid_option(option: Dictionary) -> bool:
	if option.has("venue_group"):return venues!=null and venues.valid_option(option)
	var target = get_runtime(option.target_id)
	if target == null: return false
	if option.group_id == 0: return _idle_available(target)
	if not groups.has(option.group_id): return false
	return not option.get("exact_target", false) or (option.target_id in groups[option.group_id].participants and target.data.activity == Activity.Type.TALKING)
func option_position(option: Dictionary) -> Vector2:
	if option.has("venue_point"):return option.venue_point
	if option.group_id != 0 and groups.has(option.group_id):
		return groups[option.group_id].center
	return position_of(option.target_id)
func arrive(id: String, option: Dictionary) -> bool:
	var actor = get_runtime(id)
	if actor == null or not valid_option(option): return false
	if option.has("venue_group"): return venues != null and venues.arrive(id, option)
	var intent = actor.social._active
	membership_changing.emit()
	if get_runtime(id) != actor or actor.social._active != intent or not valid_option(option): return false
	var group
	if option.group_id != 0:
		group = groups[option.group_id]
	else:
		var target = get_runtime(option.target_id)
		if target.intents.current_intent.reason_id == &"wander": target.intents.cancel_current(target.intents.current_intent)
		if get_runtime(id) != actor or actor.social._active != intent or not valid_option(option): return false
		group = create_group(position_of(option.target_id))
		group.add_participant(option.target_id)
	group.add_participant(id)
	if option.group_id == 0:
		_start_member(group, option.target_id)
	_start_member(group, id)
	membership_changed.emit()
	# Both members exist before start notifications; joining only notifies the newcomer.
	if option.group_id == 0 and _has_member(group, option.target_id): conversation_joined.emit(option.target_id)
	if _has_member(group, id): conversation_joined.emit(id)
	return _has_member(group, id)

func _has_member(group: RefCounted, id: String) -> bool:
	return groups.get(group.id) == group and id in group.participants and get_runtime(id) != null

func _start_member(group: RefCounted, id: String) -> void:
	if not _has_member(group, id): return
	var runtime = get_runtime(id)
	runtime.social.begin_talking()
	if _has_member(group, id): runtime.social.position_in_conversation(group.positions[id])
func leave(id: String) -> void:
	if _leaving.has(id): return
	_leaving[id] = true
	_leave(id)
	_leaving.erase(id)

func _leave(id: String) -> void:
	if venues != null and venues.leave(id): return
	var group = group_of(id)
	if group == null: return
	membership_changing.emit()
	if groups.get(group.id) != group: return
	group.remove_participant(id)
	var departing = get_runtime(id)
	if logger != null and departing != null: logger.info(EventLog.SOCIAL, "%s: вышел из разговора" % departing.data.resident_name)
	if group.participants.size() < 2:
		groups.erase(group.id)
		for remaining in group.participants.duplicate():
			var runtime = get_runtime(remaining)
			if runtime != null:
				if logger != null: logger.info(EventLog.SOCIAL, "%s: разговор закончился — группа распалась" % runtime.data.resident_name)
				runtime.social.call_deferred("group_dissolved")
		group.participants.clear()

	membership_changed.emit()

func create_group(center: Vector2):
	var group=Group.new(_next_group_id,center)
	_next_group_id+=1
	groups[group.id]=group
	return group
