extends "res://tests/test_become_acquaintances.gd"

func _run() -> void:
	verify_disabled("social.become_friends",1,44)
	print("Disabled social.become_friends: %d checks, %d failures" % [checks,failures])
	quit(int(failures!=0))
