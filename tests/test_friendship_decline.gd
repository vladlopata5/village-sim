extends "res://tests/test_become_acquaintances.gd"

func _run() -> void:
	verify_disabled("social.friendship_decline",2,55)
	print("Disabled social.friendship_decline: %d checks, %d failures" % [checks,failures])
	quit(int(failures!=0))
