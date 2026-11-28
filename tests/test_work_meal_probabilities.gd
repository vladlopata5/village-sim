extends "res://tests/test_day_work_meal_completion.gd"

func _run() -> void:
	var world := final_world()
	var messages: Array = []
	world.day_events.resident_message.connect(func(id, _name, _text): messages.append(id))
	for index in 3:
		var admitted := 0
		for seed_value in 200:
			clear_company(world)
			var probe := RandomNumberGenerator.new(); probe.seed = seed_value
			var allowed: bool = probe.randf() < 0.5
			if allowed: probe.randf()
			world.day_events.rng.seed = seed_value
			var before: int = messages.size()
			tagged_contact(world, FINAL_CASES[index][0], FINAL_CASES[index][1], ["EATING"], ["EATING"])
			check(messages.size() == before + int(allowed) and world.day_events.rng.state == probe.state, "Exactly one50% admission and one weighted selection; no consequence rolls")
			for person in world.residents.slice(0,2): check(not person.moodlets.get_entry("pleasant_company").is_empty() == (allowed and index != 1), "Paired company is deterministic after selection and absent otherwise")
			admitted += int(allowed)
		check(absf(float(admitted) / 200 - 0.5) < 0.1, "Fixed-seed admission agrees with the shared fifty-percent gate")
		print("WORK_MEAL_NATIVE_GATE ", FINAL_IDS[index], " admitted=", admitted, "/200; selected effects guaranteed")
	world.free(); await process_frame
	print("WORK/MEAL admission: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))
