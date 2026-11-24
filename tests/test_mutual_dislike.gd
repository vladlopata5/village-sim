extends "res://tests/test_become_acquaintances.gd"

func _run() -> void:
	verify_disabled("social.mutual_dislike",0,-9)
	print("Disabled social.mutual_dislike: %d checks, %d failures" % [checks,failures])
	quit(int(failures!=0))
