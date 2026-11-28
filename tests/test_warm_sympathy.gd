extends "res://tests/test_event_catalog_content.gd"

func _run() -> void:
	retired_social("social.warm_sympathy")
	print("Archived social.warm_sympathy: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))
