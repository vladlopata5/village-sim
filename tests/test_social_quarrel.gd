extends "res://tests/test_event_catalog_content.gd"
## The archived definition remains readable but cannot grant angry or narrate.
func _run() -> void:
	for context in SocialResult.Context.values():
		var f := fixture()
		MoodSetup.set_value(f.a, 20); f.social.rng.rolls = [0, 0]
		only(f, "social.rough_conversation")
		var definition := definition_for(f, "social.rough_conversation")
		check(not definition.enabled and definition.cooldown.minutes == 120, "Old quarrel is archived with its original data")
		var messages: Array = []
		f.service.resident_message.connect(func(id, name, text): messages.append([id, name, text]))
		var result := fire(f, context)
		check(result.status == "no_match" and f.service.completed_events().is_empty() and f.service.chronicle.size() == 0 and messages.is_empty(), "Archived quarrel never executes in any context")
		check(not f.a.moodlets.is_active("angry", f.clock.total_minutes) and not f.b.moodlets.is_active("angry", f.clock.total_minutes), "No legacy angry source remains")
		cleanup(f)
	print("Archived quarrel: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))
