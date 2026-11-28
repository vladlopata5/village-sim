extends "res://tests/test_event_catalog_content.gd"

func _run() -> void:
	retired_social("social.empty_conversation")
	print("Archived social.empty_conversation: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))
