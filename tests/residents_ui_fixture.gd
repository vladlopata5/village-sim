extends RefCounted
const Types=preload("res://scripts/building_type.gd").Type
const Definition=preload("res://scripts/building_definition.gd")
static func create(tree: SceneTree, authored_map: bool = false) -> Node:
	var world=load("res://scenes/main_3d.tscn").instantiate()
	tree.root.add_child(world)
	# UI/production fixtures need a dry placement canvas; map integration opts in.
	if not authored_map:
		world.farm_fields.set_terrain(world.test_river_cells(),world.farm_fields.Terrain.GRASS)
	world.game_time.set_process(false)
	world.chat_controller.setup(world.social_feed) # Explicit chat advances only.
	world.game_time.total_minutes=420
	world.game_logger.console_enabled=false
	world.social_events.enabled=false
	world.decision_dispatcher.set_process(false)
	for actor in world.resident_runtimes:
		actor.data.set_traits([]) # Controlled baseline; trait-specific scenarios assign their traits explicitly.
		actor.decision._deciding=true
		actor.intents.abort_current(actor.intents.current_intent)
		actor.view.set_physics_process(false)
		for need in actor.data.needs.values(): need.value=0;need.base_weight=0
	return world
static func unlock_for_scenario(world: Node, type: int) -> void:
	# Existing construction/UI scenarios start in an already-developed settlement.
	# No fake work result, XP bonus or narrative belongs to their fixture setup.
	if world.building_unlocks.is_unlocked(type):return
	world.building_unlocks._opened[type]={"fixture":true}
	world.building_unlocks.unlocked.emit(type)
static func building(world: Node, type: int, point: Vector3):
	var result: Dictionary=world.debug_spawn.spawn_building(point,Definition.for_type(type))
	assert(result.ok,"Production Debug spawn must validate the building")
	return result.objects[0]
static func click(tree: SceneTree, control: Control) -> void:
	click_at(tree,control.get_global_rect().get_center())
static func click_at(tree: SceneTree, point: Vector2, button: MouseButton=MOUSE_BUTTON_LEFT) -> void:
	var motion:=InputEventMouseMotion.new()
	motion.position=point
	tree.root.push_input(motion,true)
	for down in [true,false]:
		var event:=InputEventMouseButton.new()
		event.position=point;event.pressed=down;event.button_index=button
		tree.root.push_input(event,true)
static func choose_work_action(tree: SceneTree, card: Control, action: int) -> bool:
	var button: MenuButton = card.workplace_menu
	click(tree, button)
	await tree.process_frame
	await tree.process_frame
	var menu := button.get_popup()
	var index := menu.get_item_index(action)
	if not menu.visible or index < 0 or menu.is_item_disabled(index):
		menu.hide()
		return false
	var font := menu.get_theme_font("font")
	var row_height := font.get_height(menu.get_theme_font_size("font_size")) + menu.get_theme_constant("v_separation")
	var offset := Vector2(menu.size.x * 0.5, menu.get_theme_stylebox("panel").get_content_margin(SIDE_TOP) + row_height * (index + 0.5))
	await tree.create_timer(0.25, true).timeout
	click_at(tree, Vector2(menu.position) + offset)
	await tree.process_frame
	if menu.visible:
		menu.hide()
		return false
	return true

static func key(tree: SceneTree, code: Key) -> void:
	for down in [true,false]:
		var event:=InputEventKey.new()
		event.keycode=code;event.pressed=down
		tree.root.push_input(event,true)
static func row_click(tree: SceneTree, window: Control, id: String) -> void:
	window.table.scroll_to_item(window.rows[id])
	await tree.process_frame
	await tree.process_frame
	var rect: Rect2=window.table.get_item_area_rect(window.rows[id],0)
	click_at(tree,window.table.global_position+rect.get_center())
static func walk(world: Node, actor: Node) -> void:
	for step in range(12000):
		world.game_time.total_minutes=420
		preload("res://tests/handling_test_step.gd").move_3d(actor,0.05)
		if not actor.view.movement.is_moving(): break

static func widget_text(node: Node) -> String:
	var lines := PackedStringArray()
	if node is Label or node is Button: lines.append(node.text)
	for child in node.get_children(): lines.append(widget_text(child))
	return "\n".join(lines)
