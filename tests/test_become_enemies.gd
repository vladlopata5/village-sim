extends "res://tests/test_become_acquaintances.gd"

func _run() -> void:
	verify_disabled("social.become_enemies",-1,-44)
	print("Disabled social.become_enemies: %d checks, %d failures" % [checks,failures])
	quit(int(failures!=0))
