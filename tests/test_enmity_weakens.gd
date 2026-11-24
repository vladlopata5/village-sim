extends "res://tests/test_become_acquaintances.gd"

func _run() -> void:
	verify_disabled("social.enmity_weakens",-2,-60)
	print("Disabled social.enmity_weakens: %d checks, %d failures" % [checks,failures])
	quit(int(failures!=0))
