extends SceneTree

const F = preload("res://tests/residents_ui_fixture.gd")
const Data = preload("res://scripts/resident_data.gd")
const C = preload("res://scripts/world_3d/world_coordinates.gd")
const D = preload("res://scripts/building_definition.gd")
const T = preload("res://scripts/building_type.gd").Type
const P = preload("res://scripts/resident_profession.gd").Type
const A = preload("res://scripts/resident_assignment.gd")
var world: Node
var camera: Camera3D
var checks := 0
var failures := 0
var shots := ""

func _initialize() -> void: call_deferred("run")

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)

func settle() -> void:
	for frame in 3: await process_frame

func mark(label: String) -> void:
	if shots.is_empty(): return
	await settle()
	await RenderingServer.frame_post_draw
	check(root.get_texture().get_image().save_png("%s/%d-%s.png" % [shots,root.size.x,label]) == OK,"Capture "+label)

func button(at: Vector2, down: bool, shift := false, which := MOUSE_BUTTON_LEFT) -> void:
	var event := InputEventMouseButton.new()
	event.position = at
	event.button_index = which
	event.pressed = down
	event.shift_pressed = shift
	root.push_input(event,true)

func click(at: Vector2, shift := false, which := MOUSE_BUTTON_LEFT) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = at
	root.push_input(motion,true)
	button(at,true,shift,which)
	button(at,false,shift,which)
	world._physics_process(0)

func drag(from: Vector2, to: Vector2, shift := false) -> void:
	button(from,true,shift)
	var motion := InputEventMouseMotion.new()
	motion.position = to
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	motion.shift_pressed = shift
	root.push_input(motion,true)

func actor_point(runtime: Node) -> Vector2:
	return camera.unproject_position(runtime.view.get_world_position()+Vector3.UP*0.55)

func option_for(id: StringName, target: StringName, ids: Array) -> RefCounted:
	for option in world.interactions.get_interactions(ids,target):
		if option.id == id: return option
	return null

func run() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--group-shots="): shots = argument.trim_prefix("--group-shots=")
	if not shots.is_empty(): DirAccess.make_dir_recursive_absolute(shots)
	for resolution in [Vector2i(1600,900),Vector2i(1920,1080)]:
		root.size = resolution
		await scenario()
	print("Resident group selection: %d checks, %d failures" % [checks,failures])
	quit(int(failures>0))

func scenario() -> void:
	world = F.create(self)
	world.set_process(false)
	world.set_physics_process(false)
	camera = world.get_node("World/Camera3D")
	camera.set_process(false)
	camera.set_physics_process(false)
	var pc = world.player_control
	var selection = world.resident_selection
	var panel = world.game_ui.info_panel
	var table = world.settlement_panel
	var actors: Array = world.resident_runtimes.duplicate()
	var positions := [Vector3(-9,0,15),Vector3(-6,0,17),Vector3(-3,0,14),Vector3(2,0,18),Vector3(-8,0,21)]
	var fifth = world.register_spawned_resident(Data.new("group_5","Илья",34),positions[4])
	fifth.decision._deciding = true
	fifth.view.set_physics_process(false)
	actors.append(fifth)
	for i in actors.size(): actors[i].view.global_position = positions[i]
	world._focus_work_area(C.to_sim(Vector3(-4,0,16)),false)
	camera.set_zoom_distance(44.0)
	await physics_frame
	await settle()
	var ids: Array = actors.map(func(actor): return actor.data.id)
	click(actor_point(actors[0]))
	check(selection.selected_resident == actors[0].data,"Ordinary click selects one")
	click(actor_point(actors[1]),true)
	check(selection.has_group and selection.resident_ids == ids.slice(0,2),"Shift click adds another resident")
	click(actor_point(actors[0]),true)
	check(selection.selected_resident == actors[1].data and panel.resident_details.visible,"Shift toggles back to the individual card")
	F.key(self,KEY_ESCAPE)
	check(selection.resident_ids.is_empty(),"Escape clears the existing selection")

	var bounds := Rect2(actor_point(actors[0]),Vector2.ZERO)
	for i in range(1,4): bounds = bounds.expand(actor_point(actors[i]))
	bounds = bounds.grow(4.0)
	drag(bounds.position,bounds.end)
	check(world._selection_box.visible and selection.resident_ids.is_empty(),"Drag shows frame before committing selection")
	await mark("01-frame")
	button(bounds.end,false)
	check(selection.has_group and ids.slice(0,4).all(func(id): return selection.contains_resident(id)),"Screen rectangle selects all enclosed residents")
	check(actors.slice(0,4).all(func(actor): return actor.view.view.indicator.visible),"World marks every selected resident")
	await mark("02-selected")
	await mark("03-collapsed-card")
	panel.set_expanded(true)
	await settle()
	var group_table: Tree = panel.group_details.table
	check(group_table.is_visible_in_tree() and group_table.get_root().get_child_count() == selection.resident_ids.size() and panel.size == Vector2(320,568),"Expanded card lists the group in the ordinary right panel")
	await mark("04-expanded-card")
	var previous_count: int = selection.resident_ids.size()
	var row: Rect2 = group_table.get_item_area_rect(group_table.get_root().get_first_child(),0)
	click(group_table.global_position + Vector2(18.0,row.get_center().y),true)
	await settle()
	check(group_table.get_root().get_child_count() == previous_count-1 and selection.resident_ids.size() == previous_count-1,"Shift in the group card removes exactly one member")
	row = group_table.get_item_area_rect(group_table.get_root().get_first_child(),0)
	click(group_table.global_position + Vector2(18.0,row.get_center().y))
	await settle()
	check(selection.selected_resident != null and panel.resident_details.visible,"Ordinary group row click opens individual card")
	var add := actor_point(actors[4])
	drag(add-Vector2(8,8),add+Vector2(8,8),true)
	button(add+Vector2(8,8),false,true)
	check(selection.has_group and selection.contains_resident(ids[4]),"Shift drag adds residents")

	world.game_ui.open_window(&"residents")
	await settle()
	var matched_name: String = fifth.data.resident_name
	table.search.text = matched_name
	table.search.text_changed.emit(matched_name)
	await settle()
	check(selection.has_group,"Search preserves selected IDs")
	var all_button: Vector2 = table.select_all.get_global_rect().get_center()
	click(all_button)
	check(selection.resident_ids == [ids[4]],"Select all replaces selection with filtered rows")
	table.search.text = ""
	table.search.text_changed.emit("")
	await settle()
	click(all_button,true)
	check(selection.resident_ids.size() == 5 and table._highlighted_ids.size() == 5,"Shift Select all adds every matching row")
	await mark("05-table")
	world.game_ui.close_window()
	check(selection.resident_ids.size() == 5,"Closing the roster preserves the group")
	await settle()
	var kitchen = F.building(world,T.FOOD,Vector3(7,0,20))
	world._focus_work_area(kitchen.position,false)
	await physics_frame
	await settle()
	var kitchen_screen := camera.unproject_position(C.to_world(kitchen.position)+Vector3.UP)
	click(kitchen_screen,false,MOUSE_BUTTON_RIGHT)
	var meals: Array = world.interaction_menu.options.filter(func(row): return row.id == &"eat")
	check(meals.size()==1 and meals[0].enabled and world.interaction_menu.visible,"Group context menu offers an ordinary meal order")
	if meals.is_empty():
		world.free()
		return
	var eat = meals[0]
	await settle()
	check(not world.interaction_menu.get_global_rect().intersects(panel.get_global_rect()),"Group action menu fits beside the resident card")
	await mark("06-meal")
	var work = world.interaction_menu.options.filter(func(row): return row.id == &"employment").front()
	check(not work.enabled and "вакансий" in work.disabled_reason,"Too few positions disable assignment for the whole group")
	await mark("07-unavailable")
	world.interaction_menu.hide()
	var event_count: Array = []
	actors[0].data.assignments_changed.connect(func():
		event_count.append(actors.map(func(actor): return actor.data.assignments.size())),CONNECT_ONE_SHOT)
	check(world.interactions.execute(ids,eat) and event_count == [[1,1,1,1,1]],"All five orders exist before the first notification; seats can be shared over time")
	check(actors.all(func(actor): return actor.data.assignments[0].state == A.State.QUEUED and actor.commands.active_command == null),"Ordinary assignments remain queued without interrupting")
	check(not world.interactions.execute(ids,work) and pc.get_workplace_workers(kitchen.id).is_empty(),"Invalid group employment changes nobody")
	var talk = option_for(&"talk",StringName(ids[4]),ids)
	check(not talk.enabled and not world.interactions.execute(ids,talk),"The group cannot order a conversation with one of its own members")
	var chat_pair: Array = ids.slice(0,2)
	var external_talk = option_for(&"talk",StringName(ids[4]),chat_pair)
	check(external_talk.enabled and world.interactions.execute(chat_pair,external_talk) and actors[0].data.assignments.back().type==A.TALK_TO and actors[1].data.assignments.back().type==A.TALK_TO,"Group conversation with an external resident queues each personal assignment")

	var storage = F.building(world,T.STORAGE,Vector3(-13,0,23))
	var pair: Array = ids.slice(0,2)
	var porter = option_for(&"employment",storage.id,pair)
	check(porter.enabled and pc.assign_workplace(ids[2],storage.id),"A single worker can take a vacancy after the menu has opened")
	check(not world.interactions.execute(pair,porter) and pc.get_porters(storage.id).size()==1,"Click-time vacancy check prevents any partial group assignment")
	pc.clear_work_assignment(ids[2])
	var worker_events: Array = []
	pc.work_assignment_changed.connect(func(_id): worker_events.append(pc.get_porters(storage.id).size()),CONNECT_ONE_SHOT)
	check(world.interactions.execute(pair,porter) and worker_events == [2],"Automatic profession and workplace changes commit before observers")
	var home = F.building(world,T.HOME,Vector3(3,0,25))
	var move_in = option_for(&"assign_home",home.id,pair)
	check(move_in.enabled and world.interactions.execute(pair,move_in) and pc.get_home_occupants(home.id).size()==2,"Group housing fits the available household")
	var leave = option_for(&"clear_home",home.id,pair)
	check(leave.enabled and world.interactions.execute(pair,leave) and pc.get_home_occupants(home.id).is_empty(),"Group move-out preserves the individual restrictions")

	var point := Vector3(-7,0,24)
	var destinations: Dictionary = world._plan_group_move(ids,C.to_sim(point))
	check(destinations.size() == 5 and pc.move_group(destinations),"Group movement accepts five individual destinations")
	panel._close()
	check(actors.all(func(actor): return actor.commands.active_command != null),"Closing selection does not cancel the individual commands")
	for actor in actors: F.walk(world,actor)
	check(actors.all(func(actor): return actor.commands.active_command == null),"All residents finish through their usual movement controllers")
	selection.set_residents(ids)
	world._focus_work_area(C.to_sim(point),false)
	camera.set_zoom_distance(34.0)
	await mark("08-arrival")

	world._select_building_definition(D.for_type(T.HOME))
	check(world.placement.is_active() and selection.resident_ids.is_empty(),"Construction takes exclusive ownership of map input")
	var construction_point := camera.unproject_position(C.to_world(kitchen.position))
	drag(construction_point-Vector2(5,0),construction_point+Vector2(12,8))
	button(construction_point+Vector2(12,8),false)
	check(not world._selection_box.visible and selection.resident_ids.is_empty(),"Dragging with the placement tool does not draw a group rectangle")
	world._cancel_building_placement()
	world._start_work_area()
	check(world.work_area_tool.active(),"Existing area tool can start")
	drag(Vector2(450,290),Vector2(540,340))
	button(Vector2(540,340),false)
	check(not world._selection_box.visible and selection.resident_ids.is_empty(),"Area editing reserves the pointer for its own tool")
	world._cancel_work_area()
	selection.set_residents(ids.slice(0,2))
	pc.unregister_resident(ids[1])
	check(selection.selected_resident == actors[0].data,"Roster removal collapses the surviving group to one resident")
	pc.unregister_resident(ids[0])
	check(selection.resident_ids.is_empty() and panel.day_summary.visible,"Removing the final resident closes the card")
	world.free()
	await process_frame
