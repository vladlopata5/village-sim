extends "res://tests/test_become_acquaintances.gd"

func _run() -> void:
	verify_disabled("social.find_common_ground",-1,-40)
	print("Disabled social.find_common_ground: %d checks, %d failures" % [checks,failures])
	quit(int(failures!=0))
