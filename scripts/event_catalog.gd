extends RefCounted
## Atomic JSON catalog loading. Only the requested trigger bucket is read at runtime.
const Facts = preload("res://scripts/event_facts.gd")
const TextRenderer = preload("res://scripts/event_text_renderer.gd")
const Evaluator = preload("res://scripts/event_expression.gd")
const MAX_DEFINITIONS := 10000
const MAX_JSON_CHARACTERS := 16000000
const EFFECT_FIELDS := {
	"opinion.add": ["owner", "target", "amount"],
	"skill.add_xp": ["owner", "skill", "amount"],
	"moodlet.add": ["owner", "definition"],
	"memory.add": ["owner", "kind", "text"],
	"memory.reinforce": ["owner", "entry_id", "expected_version", "amount"],
	"link.transition": ["owner", "target", "level"],
	"chat.say": ["owner", "text"],
	"building.unlock": [],
	"none": []
}
var errors: Array = []
var _by_trigger: Dictionary = {}
var _fact_dependencies: Dictionary = {}
var _catalogs: Dictionary = {}
var definition_count := 0

func load_file(path: String, facts: RefCounted) -> bool:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		errors = ["cannot read catalog: " + path]
		return false
	return load_json(file.get_as_text(), facts)

func load_json(text: String, facts: RefCounted) -> bool:
	if text.length() > MAX_JSON_CHARACTERS:
		errors = ["catalog JSON size budget exceeded"]
		return false
	var parser := JSON.new()
	if parser.parse(text) != OK:
		errors = ["JSON line %d: %s" % [parser.get_error_line(), parser.get_error_message()]]
		return false
	return load_data(parser.data, facts)

func load_data(data: Variant, facts: RefCounted) -> bool:
	errors = []
	if not data is Dictionary or not data.get("definitions") is Array:
		errors.append("root requires definitions array")
		return false
	if data.definitions.size() > MAX_DEFINITIONS:
		errors.append("catalog definition budget exceeded")
		return false
	if data.get("schema_version", 1) != 1:
		errors.append("unsupported root schema_version")
		return false
	if not data.get("catalogs", {}) is Dictionary:
		errors.append("catalogs must be an object")
		return false
	var tables: Dictionary = data.get("catalogs", {}).duplicate(true)
	# R2-B0 examples used named tables directly on the root.
	if not data.has("catalogs"):
		for key in data:
			if key not in ["definitions", "coverage", "status", "schema_version"]: tables[key] = data[key]
	if not Facts.plain(tables):
		errors.append("catalog tables require bounded JSON-only data")
		return false
	var names := {"role": {}, "binding": {}, "param": {}, "local": {}, "catalog": {}}
	for key in tables: names.catalog[key] = Facts.value_type(tables[key])
	var index: Dictionary = {}
	var ids: Dictionary = {}
	for raw in data.definitions:
		if not raw is Dictionary or not Facts.plain(raw):
			errors.append("definition must be bounded JSON object")
			continue
		var start := errors.size()
		_validate_definition(raw, names, facts)
		var id: String = raw.get("id", "") if raw.get("id") is String else ""
		if ids.has(id): errors.append(id + ": duplicate definition id")
		ids[id] = true
		if errors.size() == start:
			if not index.has(raw.trigger): index[raw.trigger] = []
			index[raw.trigger].append(raw.duplicate(true))
	if not errors.is_empty(): return false
	for bucket in index.values(): bucket.sort_custom(func(a, b): return a.id < b.id)
	_by_trigger = index
	_fact_dependencies.clear()
	for trigger in index:
		var requests: Dictionary={}
		for definition in index[trigger]:_collect_requests(definition,definition.roles,requests)
		_fact_dependencies[trigger]=requests
	_catalogs = tables.duplicate(true)
	definition_count = data.definitions.size()
	return true

func definitions_for(trigger: String) -> Array:
	return _by_trigger.get(trigger, []).duplicate(true)

func get_tables() -> Dictionary:
	return _catalogs.duplicate(true)

func requested_facts(trigger: String, context: Dictionary) -> Dictionary:
	var result: Dictionary={}
	var requests: Dictionary=_fact_dependencies.get(trigger,{})
	for key in requests:
		var ids: Array=[]
		for path in requests[key]:
			var entity_ref: Variant=context.get(path)
			var id: String=entity_ref.id if Facts.is_ref(entity_ref) else "*"
			if id not in ids:ids.append(id)
		result[key]=ids
	return result

func _collect_requests(value: Variant, roles: Dictionary, result: Dictionary) -> void:
	if value is Dictionary:
		if value.get("op")=="link.transition":result["link.revision"]=["*"]
		if value.size()==1 and value.get("fact") is Array and value.fact.size()>=2 and value.fact[1] is String:
			var key: String=value.fact[1]
			var paths: Array=result.get(key,[])
			var entity: Variant=value.fact[0]
			var path: String=roles.get(entity.get("role",""),{}).get("from","").trim_prefix("ctx.") if entity is Dictionary else "*"
			if path.is_empty():path="*"
			if path not in paths:paths.append(path)
			result[key]=paths
		for item in value.values():_collect_requests(item,roles,result)
	elif value is Array:
		for item in value:_collect_requests(item,roles,result)

func _validate_definition(raw: Dictionary, base_names: Dictionary, facts: RefCounted) -> void:
	var label: String = str(raw.get("id", "<missing id>"))
	for key in ["id", "trigger"]:
		if not raw.get(key) is String or raw[key].strip_edges().is_empty(): errors.append(label + ": invalid " + key)
	for key in ["schema_version", "revision"]:
		if not _integer(raw.get(key), 1): errors.append(label + ": invalid " + key)
	if raw.get("schema_version") != 1: errors.append(label + ": unsupported schema_version")
	if not raw.get("enabled") is bool: errors.append(label + ": enabled must be bool")
	if not _nonnegative(raw.get("weight")): errors.append(label + ": weight must be finite nonnegative number")
	if raw.get("priority", 0) != 0: errors.append(label + ": priority tiers are not supported in R2-B1")
	if raw.has("limits"): errors.append(label + ": use optional cooldown; R2-B0 event count limits are not supported")
	if not raw.get("roles") is Dictionary or raw.roles.size() > 8:
		errors.append(label + ": roles must be bounded object")
		return
	if not raw.get("params", {}) is Dictionary or not raw.get("bind", []) is Array:
		errors.append(label + ": params/bind type mismatch")
		return
	var names := base_names.duplicate(true)
	for key in raw.roles:
		var role: Variant = raw.roles[key]
		if not key.is_valid_identifier() or not role is Dictionary:
			errors.append(label + ": invalid role declaration")
			continue
		if not role.get("type") is String or role.type.is_empty() or not role.get("from") is String or not role.from.begins_with("ctx."):
			errors.append(label + ": role requires entity type and ctx path")
		for flag in ["active_required", "participant"]:
			if role.has(flag) and not role[flag] is bool: errors.append(label + ": role flag must be bool")
		names.role[key] = "entity"
	for key in raw.roles:
		if not raw.roles[key] is Dictionary: continue
		var distinct: Variant = raw.roles[key].get("different_from", [])
		if not distinct is Array:
			errors.append(label + ": different_from must be array")
			continue
		for other in distinct:
			if not other is String or not names.role.has(other) or other == key: errors.append(label + ": invalid distinct role")
	for key in raw.get("params", {}): names.param[key] = Facts.value_type(raw.params[key])
	if raw.get("bind", []).size() > 8: errors.append(label + ": binding budget exceeded")
	for binding in raw.get("bind", []):
		if not binding is Dictionary or not binding.get("as") is String:
			errors.append(label + ": invalid binding")
			continue
		var key: String = binding.as
		if not key.is_valid_identifier() or names.binding.has(key) or names.role.has(key): errors.append(label + ": duplicate/invalid binding name")
		var type := "any"
		var binding_evaluator := Evaluator.new()
		if binding.has("select") and not binding.has("value"):
			binding_evaluator._validate_query(binding.select, names, facts, errors, label + "/bind/" + key, 0)
			if binding.select is Dictionary:
				if binding.select.get("take") != 1 or binding.select.get("order_by") not in ["id", "value"]: errors.append(label + ": select requires take:1 and order_by:id/value")
		elif binding.has("value") and not binding.has("select"):
			type = binding_evaluator.validate(binding.value, names, facts, errors, label + "/bind/" + key)
		else: errors.append(label + ": binding requires exactly one select/value")
		if binding.has("type"):
			if binding.type != "resident_ref": errors.append(label + ": unsupported binding reference type")
			type = "entity"
		for flag in ["active_required", "participant"]:
			if binding.has(flag) and not binding[flag] is bool: errors.append(label + ": binding flag must be bool")
		names.binding[key] = type
	var evaluator := Evaluator.new()
	var condition_type := evaluator.validate(raw.get("when", true), names, facts, errors, label + "/when")
	if condition_type not in ["bool", "any", "invalid"]: errors.append(label + ": when must be boolean")
	var main: Variant = raw.get("main_role")
	if raw.has("diary_importance") or raw.has("secondary_diary"): errors.append(label + ": obsolete separate diary policy")
	if not main is String or (not names.role.has(main) and not names.binding.has(main)):
		errors.append(label + ": main_role requires a declared role/binding")
	var text: Variant = raw.get("text", {})
	if not text is Dictionary or not _required_text(text.get("chronicle")): errors.append(label + ": event requires chronicle template")
	if text is Dictionary and (text.has("diary_main") or text.has("diary_secondary")): errors.append(label + ": personal text belongs to memory.add")
	if raw.has("cooldown"):
		var cooldown: Variant = raw.cooldown
		if not cooldown is Dictionary or not _integer(cooldown.get("minutes"), 0) or not cooldown.get("scope", []) is Array:
			errors.append(label + ": cooldown requires integer minutes and scope array")
		else:
			if not cooldown.get("symmetric", false) is bool or (cooldown.get("symmetric", false) and cooldown.get("scope", []).size() != 2): errors.append(label + ": symmetric cooldown requires two scope values")
			for scope in cooldown.get("scope", []):
				var scope_evaluator := Evaluator.new()
				scope_evaluator.validate(scope, names, facts, errors, label + "/cooldown")
	_validate_descriptions(raw.get("effects", []), names, facts, label, false, raw.get("params", {}), raw.get("trigger") == "social.resolved")
	var bundles: Variant = raw.get("effect_groups", [])
	if not bundles is Array: errors.append(label + ": effect_groups must be array")
	else:
		var bundle_ids := {}
		for bundle in bundles:
			if not bundle is Dictionary or not bundle.get("id") is String or bundle.id.is_empty() or not bundle.get("effects") is Array or bundle.effects.is_empty() or not _probability(bundle.get("chance")):
				errors.append(label + ": invalid effect group")
				continue
			for key in bundle:
				if key not in ["id", "chance", "effects"]: errors.append(label + ": unknown effect group field")
			if bundle_ids.has(bundle.id): errors.append(label + ": duplicate effect group")
			bundle_ids[bundle.id] = true
			_validate_descriptions(bundle.effects, names, facts, label + "/effect_groups/" + bundle.id, false, raw.get("params", {}))
			for effect in bundle.effects:
				if effect is Dictionary and (effect.has("chance") or effect.has("weight")): errors.append(label + ": bundled effects share the group chance and cannot have chance/weight")
	var groups: Variant = raw.get("exclusive_groups", [])
	if not groups is Array:
		errors.append(label + ": exclusive_groups must be array")
	else:
		var group_ids: Dictionary = {}
		for group in groups:
			if not group is Dictionary or not group.get("id") is String or group.id.is_empty() or not group.get("options") is Array:
				errors.append(label + ": invalid exclusive group")
				continue
			if group_ids.has(group.id): errors.append(label + ": duplicate exclusive group")
			group_ids[group.id] = true
			if not _probability(group.get("chance", 1.0)): errors.append(label + ": invalid exclusive group chance")
			_validate_descriptions(group.options, names, facts, label + "/" + group.id, true, raw.get("params", {}))
			for option in group.options:
				if option is Dictionary and not _nonnegative(option.get("weight")): errors.append(label + ": exclusive option requires nonnegative weight")
	_validate_text(raw.get("text", {}), names, label)

func _validate_descriptions(effects: Variant, names: Dictionary, facts: RefCounted, label: String, allow_none: bool = false, params: Dictionary = {}, allow_link: bool = false) -> void:
	if not effects is Array:
		errors.append(label + ": effects must be array")
		return
	var has_link := false
	for effect in effects:
		if not effect is Dictionary or not EFFECT_FIELDS.has(effect.get("op", "")):
			errors.append(label + ": unsupported effect description")
			continue
		if effect.op == "building.unlock" and effect.size()!=1:errors.append(label+": building.unlock takes no arguments")
		if effect.op == "none" and not allow_none: errors.append(label + ": none is an exclusive option only")
		if effect.op == "link.transition":
			if not allow_link or has_link: errors.append(label + ": only one top-level social link transition is supported")
			has_link = true
			for key in effect:
				if key not in ["op", "owner", "target", "level"]: errors.append(label + ": unsupported link transition field " + key)
		if effect.op == "none":
			for key in effect:
				if key not in ["op", "chance", "weight"]: errors.append(label + ": none option cannot contain effect arguments")
		for key in EFFECT_FIELDS[effect.op]:
			if not effect.has(key): errors.append(label + ": missing effect field " + key)
		var text_names := names.duplicate(true)
		var aliases: Variant = effect.get("text_bindings", {})
		if not aliases is Dictionary or aliases.size() > 8: errors.append(label + ": invalid text bindings")
		else:
			for alias in aliases:
				if not alias.is_valid_identifier() or alias in names.role or alias in names.binding or alias == "payload": errors.append(label + ": ambiguous text binding")
				var alias_type := Evaluator.new().validate(aliases[alias], names, facts, errors, label + "/text_bindings")
				if alias_type not in ["entity", "any", "invalid"]: errors.append(label + ": text binding requires participant")
				text_names.binding[alias] = "entity"
		for key in ["owner", "target", "amount", "duration_minutes", "expires_at_minute", "salience", "strength", "skill", "kind", "topic", "definition", "permanent", "text", "entry_id", "expected_version", "level"]:
			if not effect.has(key): continue
			if key == "text":
				var source: Variant = effect[key]
				if source is Dictionary and source.size() == 1 and source.has("param"):
					source = params.get(source.param)
				if source is String or source is Array:
					_validate_template(source, text_names, label + "/effects/text")
					continue
				_validate_conditional_text(source, params, text_names, label + "/effects/text")
			var evaluator := Evaluator.new()
			var type := evaluator.validate(effect[key], names, facts, errors, label + "/effects/" + key)
			var expected := "entity" if key in ["owner", "target"] else "string" if key in ["skill", "kind", "topic", "definition", "text", "entry_id"] else "bool" if key == "permanent" else "number"
			if type not in [expected, "any", "invalid"] and not (key == "text" and type == "array") and not (key in ["target", "expires_at_minute"] and type == "null"): errors.append(label + ": incompatible effect field " + key)
		if not _probability(effect.get("chance", 1.0)): errors.append(label + ": invalid effect chance")
		_validate_payload(effect, names, facts, label + "/effects")

func _validate_payload(value: Variant, names: Dictionary, facts: RefCounted, path: String) -> void:
	if value is Array:
		for item in value: _validate_payload(item, names, facts, path)
	elif value is Dictionary:
		if value.size() == 1 and value.keys()[0] in Evaluator.OPERATORS:
			var evaluator := Evaluator.new()
			evaluator.validate(value, names, facts, errors, path)
		else:
			for item in value.values(): _validate_payload(item, names, facts, path)

# Validate both alternatives even though only one branch runs at execution time.
func _validate_conditional_text(source: Variant, params: Dictionary, names: Dictionary, label: String) -> void:
	if not source is Dictionary or source.size() != 1: return
	if source.has("param"):
		_validate_template(params.get(source.param), names, label)
	elif source.get("if") is Array and source["if"].size() == 3:
		for index in [1, 2]:
			var branch: Variant = source["if"][index]
			if branch is String or branch is Array:
				_validate_template(branch, names, label)
			else:
				_validate_conditional_text(branch, params, names, label)

func _validate_text(text: Variant, names: Dictionary, label: String) -> void:
	if not text is Dictionary:
		errors.append(label + ": text must be object")
		return
	for template in text.values(): _validate_template(template, names, label)

func _validate_template(value: Variant, names: Dictionary, label: String) -> void:
	var roots: Array = names.role.keys() + names.binding.keys() + ["payload"]
	var result := TextRenderer.validate_choice(value, roots)
	if not result.ok:
		for error in result.errors: errors.append(label + ": " + str(error))

static func _required_text(value: Variant) -> bool:
	if value is String: return not value.strip_edges().is_empty()
	return TextRenderer.alternatives(value).ok

static func _integer(value: Variant, minimum: int) -> bool:
	return _nonnegative(value) and float(value) >= minimum and floor(float(value)) == float(value)

static func _nonnegative(value: Variant) -> bool:
	return Facts.value_type(value) == "number" and is_finite(float(value)) and float(value) >= 0.0

static func _probability(value: Variant) -> bool:
	return _nonnegative(value) and float(value) <= 1.0
