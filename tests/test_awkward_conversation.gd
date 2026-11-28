extends "res://tests/test_event_catalog_content.gd"

func _run() -> void:
	retired_social("social.awkward_conversation")
	print("Archived social.awkward_conversation: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))
