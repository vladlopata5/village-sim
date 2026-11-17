extends RefCounted
## Read-only context assembled at an operation boundary. No action ownership.
const Activity=preload("res://scripts/resident_activity.gd").Type
const Snapshot=preload("res://scripts/resident_event_facts.gd")
var presence_provider: Callable
var full_snapshots := 0

func minimal(runtime: Node, kind: String, parameters: Dictionary) -> Dictionary:
	var place: Dictionary=presence_provider.call(runtime) if presence_provider.is_valid() else {}
	return {"kind":kind,"parameters":parameters.duplicate(true),"place":place.get("place",{}),"people":place.get("people",[])}

func build(context: Dictionary, source: RefCounted, people: Array, catalog: RefCounted, minute: int, links: RefCounted) -> RefCounted:
	full_snapshots+=1
	var participants: Array=[source]
	for person in people:
		if person!=source and person not in participants:participants.append(person)
	var requested: Dictionary=catalog.requested_facts(context.trigger,context)
	# Empty plan explicitly requests no heavy resident data, unlike legacy snapshot().
	requested["__projection_only"]=[]
	var result: RefCounted=Snapshot.snapshot_many(participants,minute,links,requested)
	var present: Array=[]
	for person in participants:
		present.append({"id":person.id,"resident":{"kind":"resident","id":person.id},"activity":Activity.keys()[person.activity]})
	if requested.has("presence"):
		result.set_collection(context.actor,"presence",present)
	if context.has("object"):
		result.register_entity(context.object)
		result.register_fact("building.type","building","string")
		result.register_fact("building.built","building","bool")
		result.register_fact("building.state","building","string")
		result.set_value(context.object,"building.type",context.payload.place.type)
		if context.payload.place.has("built"):result.set_value(context.object,"building.built",context.payload.place.built)
		if context.payload.place.has("state"):result.set_value(context.object,"building.state",context.payload.place.state)
	return result
