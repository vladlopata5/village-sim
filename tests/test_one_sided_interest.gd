extends "res://tests/test_event_catalog_content.gd"

func _run() -> void:
	retired_social("social.one_sided_interest")
	print("Archived social.one_sided_interest: %d checks, %d failures" % [checks, failures])
	quit(int(failures != 0))
