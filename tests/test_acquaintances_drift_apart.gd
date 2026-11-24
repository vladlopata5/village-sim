extends "res://tests/test_become_acquaintances.gd"

func _run() -> void:
	verify_disabled("social.acquaintances_drift_apart",1,40)
	print("Disabled social.acquaintances_drift_apart: %d checks, %d failures" % [checks,failures])
	quit(int(failures!=0))
