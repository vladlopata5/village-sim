extends SceneTree
const TextRenderer = preload("res://scripts/event_text_renderer.gd")
const Facts = preload("res://scripts/event_facts.gd")
var checks := 0
var failures := 0

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)

func _initialize() -> void:
	var values := {"actor": {"name": "Анна"}, "other": {"name": "Борис"}, "payload": {"amount": 0, "flag": false}, "facet": {"label": "новому жилью"}}
	check(TextRenderer.render("{actor.name}: {payload.amount}, {payload.flag} — {facet.label}", values).text == "Анна: 0, false — новому жилью", "Allowed names, scalar context and bound record fields")
	check(TextRenderer.render("{other.name} / {actor.name}", values).text == "Борис / Анна", "Participant-specific template")
	check(TextRenderer.render("", values).ok and TextRenderer.render("", values).text == "", "Empty optional channel remains empty")
	for template in ["{missing.name}", "{actor.unknown}", "{actor}"]:
		var result := TextRenderer.render(template, values)
		check(not result.ok and result.text.is_empty() and not result.errors.is_empty(), "Unknown or composite value rejected: " + template)
	values.payload.absent = null
	check(not TextRenderer.render("{payload.absent}", values).ok, "Known null is not an invented display name/zero")
	values.actor.name = "{other.name} %B%"
	check(TextRenderer.render("{actor.name}", values).text == "{other.name} %B%", "Inserted name is literal, never another template")
	check(not TextRenderer.render("{actor.get_tree()} %A%", values).ok, "Malformed reference is rejected, never executed")
	var node := Node.new()
	check(not TextRenderer.render("{actor.name}", {"actor": node}).ok, "Live Godot objects are not read")
	node.free()
	var projection: Dictionary=preload("res://scripts/resident_data.gd").new("a","Анна",25).event_text_projection()
	var values_before: String=JSON.stringify(projection)
	check(TextRenderer.render("{actor.name}",{"actor":projection}).text=="Анна" and JSON.stringify(projection)==values_before,"Current direct resident projection renders without changing caller data")
	print("Event text renderer: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)
