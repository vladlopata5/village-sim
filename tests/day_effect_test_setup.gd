extends RefCounted
## Test-only fixed effects; real result production is covered by live integration tests.
static var sequence := 0
static func apply(world: Node, person: RefCounted, effects: Array, receipt: RefCounted = null) -> Dictionary:
	const Result = preload("res://scripts/confirmed_game_result.gd")
	sequence += 1
	if receipt == null: receipt = Result.new(world,"test.effect",str(sequence),world.game_time.total_minutes,[Result.resident(person,"actor")],{})
	var definition := {"id":"test.fixed","trigger":"test.effect","weight":1,"conditions":[],"effects":effects}
	var outcome: Dictionary = world.day_events.handle(receipt,1.0,[],[definition])
	outcome["receipt"] = receipt
	return outcome
static func mood(type: String = "angry", context: Dictionary = {}) -> Dictionary:
	return {"op":"moodlet.add","owner":"actor","definition":type,"duration_minutes":120,"modifiers":[],"context":context}

# Passive technical rows keep old test counters compact; production publishes only context.
static func row(context: Dictionary) -> Array:
	var person: Dictionary=context.participants[0]
	return [person.id,person.name,preload("res://scripts/chat_controller.gd").new().format_context(context),context]

static func notice(person: RefCounted,minute: int) -> Dictionary:
	return {"event_id":"test.ui","definition_id":"test.ui","source":"background","result_type":"test.ui","result_id":"test.ui","minute":minute,"execution_minute":minute,"participants":[{"role":"actor","id":person.id,"instance":person.get_instance_id(),"name":person.resident_name}],"context":{},"story":{}}

static func emit_notice(world: Node) -> void:
	const Result=preload("res://scripts/confirmed_game_result.gd")
	sequence+=1
	var receipt:=Result.new(world,"test.ui",str(sequence),world.game_time.total_minutes,[Result.resident(world.residents[0],"actor")],{})
	var packet:=notice(world.residents[0],world.game_time.total_minutes)
	packet["result_id"]=receipt.snapshot().id
	packet["event_id"]=JSON.stringify(["day",receipt.snapshot().id,"test.ui"])
	Result._freeze(packet)
	world.day_events.event_committed.emit(packet,receipt)
