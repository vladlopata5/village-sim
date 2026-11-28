extends "res://tests/test_event_catalog_content.gd"

func _run() -> void:
	retired_social("social.misunderstood_conversation")
	print("Archived social.misunderstood_conversation: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))
