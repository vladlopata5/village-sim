extends SceneTree
const MoodSetup = preload("res://tests/mood_test_setup.gd")
const ResidentData = preload("res://scripts/resident_data.gd")
const StateText = preload("res://scripts/resident_state_text.gd")
var failures: int = 0

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error(message)

func _run() -> void:
	# Test both ends of every text band, including the complete 0–100 range.
	var boundaries := [0, 24, 25, 49, 50, 74, 75, 100]
	var hunger_texts := ["Сыт", "Немного голоден", "Голоден", "Очень голоден"]
	var fatigue_texts := ["Отдохнувший", "Немного устал", "Устал", "Очень устал"]
	var mood_texts := ["Очень плохое", "Плохое", "Хорошее", "Отличное"]
	for index in range(boundaries.size()):
		var band := int(index / 2.0)
		var value: int = boundaries[index]
		check(StateText.hunger_description(value) == hunger_texts[band], "Hunger boundary %d" % value)
		check(StateText.fatigue_description(value) == fatigue_texts[band], "Fatigue boundary %d" % value)
		check(StateText.mood_description(value) == mood_texts[band], "Mood boundary %d" % value)
	var independent = ResidentData.new("test", "Тест", 25)
	for property in ["hunger", "fatigue"]:
		independent.set(property, -1)
		check(independent.get(property) == 0, "Clamp lower bound: " + property)
		independent.set(property, 101)
		check(independent.get(property) == 100, "Clamp upper bound: " + property)
		independent.set(property, 49)
		check(independent.get(property) == 49, "Preserve valid value: " + property)
	var scene = preload("res://tests/domain_world.gd").instantiate()
	root.add_child(scene)
	preload("res://tests/resident_test_setup.gd").isolate_first(scene)
	# Test this subsystem alone; need/schedule interaction has its own suite.
	scene.resident_runtimes[0].decision.free()
	scene.resident_runtimes[0].needs.free()
	await process_frame
	await process_frame
	var data = scene.residents[0]
	var selection = scene.get_node("ResidentSelection")
	var card = scene.resident_card_view()
	var clock = scene.get_node("GameTime")
	check(data.hunger == 20 and data.fatigue >= 0 and data.fatigue <= 100 and data.mood == MoodSetup.expected(data), "Stepan starts with explicit test values")
	selection.select(data)
	check(card._need_icons[0].tooltip_text == "Голод: Сыт", "Initial hunger display")
	check(card._need_icons[1].tooltip_text == "Усталость: Немного устал", "Initial fatigue display")
	check(card.get_node("%Mood").tooltip_text == "Настроение: Обычное", "Initial mood display: " + card.get_node("%Mood").tooltip_text)
	clock.set_process(false)
	for speed in [1, 2, 4]:
		clock.set_speed(speed)
		clock.advance(1440.0)
	check(data.hunger == 100 and data.fatigue >= 0 and data.fatigue <= 100 and data.mood == MoodSetup.expected(data), "Passing time grows hunger to cap with bounded fatigue and unchanged mood")
	data.set_traits([])
	check(data.hunger == 100 and data.fatigue >= 0 and data.fatigue <= 100 and data.mood == MoodSetup.expected(data), "Traits do not affect states")
	data.hunger = 75
	data.fatigue = 50
	MoodSetup.set_value(data, 0)
	card._process(0.25) # Mood is polled every 250ms, not on an arbitrary two render frames.
	paused = true
	await process_frame
	await process_frame
	check(card._need_icons[0].tooltip_text == "Голод: Очень голоден", "Card reads updated hunger on pause")
	check(card._need_icons[1].tooltip_text == "Усталость: Устал", "Card reads updated fatigue on pause")
	check(card.get_node("%Mood").tooltip_text == "Настроение: Очень плохое", "Card reads updated mood on pause: " + card.get_node("%Mood").tooltip_text)
	card._process(0.25)
	await process_frame
	await process_frame
	check(card._need_bars[0].value == 25 and card._need_bars[1].value == 50, "Bars show satisfaction as inverse deficit")
	check(card._need_icons[1].tooltip_text == "Усталость: Устал" and card.get_node("%Mood").tooltip_text == "Настроение: Очень плохое", "Description-only display")
	check(data.hunger == 75 and data.fatigue == 50 and data.mood == 0, "UI only reads state data")
	selection.select(independent)
	await process_frame
	await process_frame
	check(card._need_icons[0].tooltip_text == "Голод: Немного голоден", "Switching resident reads its own states")
	selection.select(data)
	await process_frame
	await process_frame
	check(scene.get_node("HUD/GameUI").info_panel.get_global_rect().encloses(card.close_button.get_global_rect()), "Close button fits expanded card")
	check(root.get_visible_rect().encloses(card.get_global_rect()), "Card fits viewport")
	selection.clear()
	check(not card.visible, "Card still closes")
	paused = false
	scene.queue_free()
	print("State checks: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(0 if failures == 0 else 1)
