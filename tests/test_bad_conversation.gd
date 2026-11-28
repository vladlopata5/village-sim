extends "res://tests/test_event_catalog_content.gd"

func _run() -> void:
	retired_social("social.bad_conversation")
	print("Archived social.bad_conversation: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))
