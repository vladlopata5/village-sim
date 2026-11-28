extends RefCounted
## Test-only fixed effects; real result production is covered by live integration tests.
static var sequence := 0
static func apply(world: Node, person: RefCounted, effects: Array, receipt: RefCounted = null) -> Dictionary:
	const Result = preload("res://scripts/confirmed_game_result.gd")
	sequence += 1
	if receipt == null: receipt = Result.new(world,"test.effect",str(sequence),world.game_time.total_minutes,[Result.resident(person,"actor")],{})
	var definition := {"id":"test.fixed","trigger":"test.effect","weight":1,"conditions":[],"effects":effects,"chat":{"speaker":"actor","text":"Тестовая реплика."}}
	var outcome: Dictionary = world.day_events.handle(receipt,1.0,[],[definition])
	outcome["receipt"] = receipt
	return outcome
static func mood(type: String = "angry", context: Dictionary = {}) -> Dictionary:
	return {"op":"moodlet.add","owner":"actor","definition":type,"duration_minutes":120,"modifiers":[],"context":context}
