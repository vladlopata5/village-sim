extends "res://tests/test_event_catalog_content.gd"
## Synthetic transaction coverage remains separate from disabled production stories.
func _run() -> void:
	for sign_value in [-1,1]:
		for boundary in [false,true]:
			var f := fixture()
			var definition := opinion_definition(sign_value)
			load_content(f,{"definitions":[definition]})
			if boundary:
				f.a.set_opinion("b",24*sign_value); f.b.set_opinion("a",24*sign_value)
			f.social.rng.rolls = [100,100] if sign_value>0 else [0,0]
			var notices: Array = []
			f.a.relationship_changed.connect(func(_id):
				if f.a.get_opinion("b") == (25 if boundary else 2)*sign_value: notices.append([f.a.get_opinion("b"),f.b.get_opinion("a"),f.service.chronicle.size()]))
			var result := fire(f)
			check(result.status == "completed" and f.a.get_opinion("b") == (25 if boundary else 2)*sign_value and f.b.get_opinion("a") == (25 if boundary else 2)*sign_value, "Synthetic fixed opinion transaction preserves directed limits")
			check(f.control.social_links.get_level(f.a,f.b) == 0 and f.a.moodlets.size()+f.b.moodlets.size() == 0, "Universal opinion transaction does not create a link or retired moodlet")
			if not boundary: check(notices.back() == [2*sign_value,2*sign_value,1], "Post-commit notification sees both opinion writes and chronicle")
			for connection in f.a.relationship_changed.get_connections(): f.a.relationship_changed.disconnect(connection.callable)
			cleanup(f)
		var failed := fixture(); var invalid := opinion_definition(sign_value)
		invalid.effects.append({"op":"moodlet.add","owner":{"role":"other"},"definition":"test_invalid","duration_minutes":-1,"modifiers":[],"chance":1.0})
		load_content(failed,{"definitions":[invalid]})
		failed.social.rng.rolls = [100,100] if sign_value>0 else [0,0]
		check(fire(failed).status == "prepare_failed" and failed.a.get_opinion("b") == sign_value and failed.b.get_opinion("a") == sign_value and failed.service.chronicle.size() == 0, "Failed mandatory write leaves only already-confirmed base reactions")
		cleanup(failed)
	for context in SocialResult.Context.values():
		for rolls in [[100,100],[0,0],[100,0],[50,100]]:
			var f := fixture(); f.social.rng.rolls = rolls
			var source: RefCounted = f.social.resolve(f.a,f.b,context)
			var confirmed: Dictionary = source.confirmed_result().snapshot().context
			check(f.a.get_opinion("b") == confirmed.opinion_after_1 and f.b.get_opinion("a") == confirmed.opinion_after_2 and f.service.completed_events().is_empty(), "Production archived social definitions never add an opinion delta")
			cleanup(f)
	print("Opinion transaction and retired social bonuses: %d checks, %d failures" % [checks,failures])
	quit(int(failures != 0))

func opinion_definition(amount: int) -> Dictionary:
	return {"schema_version":1,"revision":1,"id":"test.opinion_transaction", "trigger":"social.resolved", "main_role":"actor", "enabled":true, "weight":1,
		"roles":{"actor":{"type":"resident","from":"ctx.actor","active_required":true},"other":{"type":"resident","from":"ctx.other","active_required":true}},
		"when":true, "text":{"chronicle":"Тестовая транзакция мнений."},
		"effects":[{"op":"opinion.add","owner":{"role":"actor"},"target":{"role":"other"},"amount":amount,"chance":1.0},{"op":"opinion.add","owner":{"role":"other"},"target":{"role":"actor"},"amount":amount,"chance":1.0}]}
