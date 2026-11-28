extends "res://tests/test_moodlet_lifecycle.gd"
func _run() -> void:
	await event_cycle()
	print("Focused moodlet event lifecycle: %d checks, %d failures" % [checks,failures])
	quit(int(failures != 0))
