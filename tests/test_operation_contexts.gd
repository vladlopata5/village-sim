extends "res://tests/test_event_catalog_content.gd"

func _run() -> void:
	for context in SocialResult.Context.values():
		if context in LEGACY_STORY_CONTEXTS:continue
		for positive in [true,false]:
			var f:=fixture()
			f.social.rng.rolls=[100,100] if positive else [0,0]
			if not positive:MoodSetup.set_value(f.a,19)
			var result: Dictionary=fire(f,context)
			var selection: Dictionary=f.service.selector.run(f.service.last_occurrence())
			var expected: Array=["social.warm_sympathy"] if positive else []
			check(result.status==("completed" if positive else "no_match") and selection.eligible==expected,"A new context retains its own type and only matches genuinely context-independent existing stories")
			check(not selection.eligible.any(func(id):return id.begins_with("social.work_") or id.begins_with("social.meal_")),"LEISURE/REST and other new contexts are never disguised as WORK/MEAL")
			cleanup(f)
	print("Operation contexts: %d checks, %d failures"%[checks,failures]);quit(1 if failures else 0)
