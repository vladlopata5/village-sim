extends RefCounted
## Mechanical fixtures may explicitly remove ambient conversation candidates.
## Real social controllers, direct player commands, reactions and LEISURE stay wired.
class NoConversationChoices extends Node:
	var controller: Node
	func has_social_action() -> bool: return false
	func try_social(_priority: int) -> bool: return false
	func try_leisure(priority: int) -> bool: return controller.try_leisure(priority)

static func disable(scene: Node) -> void:
	for runtime in scene.resident_runtimes:
		var choices := NoConversationChoices.new()
		choices.controller = runtime.social
		runtime.add_child(choices)
		runtime.decision.social = choices
