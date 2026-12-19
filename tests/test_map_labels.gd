extends SceneTree

const F = preload("res://tests/residents_ui_fixture.gd")
const MapLabels = preload("res://scripts/world_3d/map_labels.gd")
const D = preload("res://scripts/building_definition.gd")
const T = preload("res://scripts/building_type.gd").Type
const C = preload("res://scripts/world_3d/world_coordinates.gd")
var checks := 0
var failures := 0
var world: Node
var labels: MapLabels
var camera: Camera3D

func _initialize() -> void: run.call_deferred()

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)

func zoom(distance: float) -> void:
	camera.set_zoom_distance(distance)
	labels._process(0.0)

func wait_hover(point: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	root.push_input(motion,true)
	for i in 5: await physics_frame
	labels._process(0.0)

func alt(pressed: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = KEY_ALT
	event.pressed = pressed
	event.alt_pressed = pressed
	root.push_input(event,true)
	labels._process(0.0)

func shown(view: Node3D) -> bool:
	return labels._visible.has(labels._by_view.get(view))

func set_selection(ids: Array) -> void:
	world.resident_selection.set_residents(ids)
	labels._process(0.0)

func run() -> void:
	root.size = Vector2i(1600,900)
	world = F.create(self)
	labels = world.map_labels
	camera = world.get_node("World/Camera3D")
	world._focus_work_area(C.to_sim(Vector3(-7,0,8)),false)
	var first: Node = world.resident_runtimes[0]
	var second: Node = world.resident_runtimes[1]
	var third: Node = world.resident_runtimes[2]
	var a: Node3D = first.view.view
	var b: Node3D = second.view.view
	var c: Node3D = third.view.view
	first.view.global_position = Vector3(-8,0,8)
	second.view.global_position = Vector3(-4,0,12)
	third.view.global_position = Vector3(49,0,37)
	var home = F.building(world,T.HOME,Vector3(10,0,2))
	var building: Node3D = world.world_locations.get_view(home.id)
	for i in 4: await process_frame

	await wait_hover(Vector2.ZERO)
	for distance in [25.0,46.0,110.0]:
		zoom(distance)
		check(labels._visible.is_empty(),"Ordinary play hides all names at zoom %.0f" % distance)
		set_selection([first.data.id])
		check(shown(a) and labels._visible.size()==1 and a.indicator.visible,"Single selection shows a name and ring at zoom %.0f" % distance)
		set_selection([])

	zoom(46.0)
	await wait_hover(camera.unproject_position(a.global_position+Vector3.UP*0.62))
	check(shown(a) and labels._visible.size()==1,"Real pointer ray reveals one resident")
	set_selection([second.data.id])
	check(shown(a) and shown(b) and labels._visible.size()==2,"Hover and a different single selection show both names")
	set_selection([first.data.id])
	check(shown(a) and labels._visible.size()==1,"A hovered and selected resident appears once")
	await wait_hover(Vector2.ZERO)
	check(shown(a) and not shown(b),"Hover loss keeps the selected resident's name")
	await wait_hover(camera.unproject_position(b.global_position+Vector3.UP*0.62))
	set_selection([])
	check(not shown(a) and shown(b),"Clearing selection keeps the hovered resident's name")
	await wait_hover(Vector2.ZERO)
	check(labels._visible.is_empty(),"Leaving the resident hides the hover name")

	set_selection([first.data.id,second.data.id])
	check(labels._visible.is_empty() and a.indicator.visible and b.indicator.visible,"Group selection keeps both rings without raising names")
	await wait_hover(camera.unproject_position(b.global_position+Vector3.UP*0.62))
	check(not shown(a) and shown(b),"Hover shows only the pointed member of a group")
	await wait_hover(Vector2.ZERO)
	world.resident_selection.toggle_resident(second.data)
	labels._process(0.0)
	check(shown(a) and not shown(b),"Removing the other group member reveals the remaining selected resident's name")

	camera.global_position = a.global_position.lerp(building.global_position,0.5) + camera.global_basis.z * 50.0
	await wait_hover(camera.unproject_position(building.global_position+Vector3.UP*0.9))
	check(shown(building) and shown(a) and labels._by_view[building].text==home.display_name,"Hover reveals the full building name alongside the selected resident")
	await wait_hover(Vector2.ZERO)
	world.resident_selection.select_building(home)
	labels._process(0.0)
	check(labels._visible.is_empty(),"Selecting a building does not reveal its name")
	await wait_hover(camera.unproject_position(building.global_position+Vector3.UP*0.9))
	check(shown(building),"A selected building is still revealed by hover")
	await wait_hover(Vector2.ZERO)
	check(not shown(building),"Leaving a selected building hides the name")
	world.resident_selection.clear()

	camera.global_position = Vector3(0,0,6) + camera.global_basis.z * 105.0
	alt(true)
	check(labels.alt_held and shown(building) and shown(a) and shown(b),"Alt reveals multiple residents and full building names from far away")
	zoom(52.0)
	check(shown(building) and shown(a) and shown(b),"Alt reveal is independent of zoom")
	camera.global_position = Vector3(-7,0,8) + camera.global_basis.z * 25.0
	second.view.global_position = first.view.global_position
	labels._process(0.0)
	var left: MapLabels.Entry = labels._by_view[a]
	var right: MapLabels.Entry = labels._by_view[b]
	check(shown(a) and shown(b) and not shown(c),"Alt keeps both overlapping names and skips the offscreen resident")
	if shown(a) and shown(b):
		var rect_a := Rect2(labels._visible[left],left.size)
		var rect_b := Rect2(labels._visible[right],right.size)
		check(rect_a.intersects(rect_b),"Overlapping names remain over their original anchors")
	second.view.global_position = Vector3(-4,0,12)
	set_selection([first.data.id])
	alt(false)
	check(not labels.alt_held and shown(a) and labels._visible.size()==1,"Alt release restores the selected name without keeping other names")
	set_selection([])
	alt(true)
	root.focus_exited.emit()
	labels._process(0.0)
	check(not labels.alt_held and labels._visible.is_empty(),"Window focus loss clears Alt without a key release")
	alt(true)
	var chord := InputEventKey.new()
	chord.keycode = KEY_TAB
	chord.alt_pressed = true
	chord.pressed = true
	root.push_input(chord,true)
	labels._process(0.0)
	check(not labels.alt_held and labels._visible.is_empty(),"Alt key chords leave reveal mode")
	alt(false)
	world.game_ui.open_window(&"residents")
	world.settlement_panel.search.grab_focus()
	alt(true)
	check(not labels.alt_held,"Alt in a focused text field never enters the reveal mode")
	world.settlement_panel.search.release_focus()
	world.game_ui.close_window()
	await wait_hover(Vector2.ZERO)

	var sheep: Node3D = world.animal_executors[0].view
	alt(true)
	check(not sheep.label.visible and sheep.label.text.is_empty(),"Alt leaves animal debug text hidden in ordinary play")
	alt(false)
	F.key(self,KEY_F10)
	check(sheep.label.visible and sheep.data.id in sheep.label.text,"The developer panel reveals technical animal captions")
	alt(true)
	check(not sheep.label.visible,"Alt hides technical captions even while debugging")
	alt(false)
	check(sheep.label.visible,"Releasing Alt restores debug captions while the developer panel is open")
	F.key(self,KEY_F10)
	check(not sheep.label.visible,"Closing the developer panel hides technical captions")

	camera.global_position = Vector3(-7,0,8) + camera.global_basis.z * 26.0
	set_selection([first.data.id])
	var a_entry: MapLabels.Entry = labels._by_view[a]
	var before: TextLine = a_entry.line
	labels._process(0.0)
	check(a_entry.line==before,"Unchanged text reuses its shaped line and metrics")
	first.data.resident_name = "Смотритель тихой заводи"
	labels._process(0.0)
	check(a_entry.text==first.data.resident_name and a_entry.line!=before,"A resident rename invalidates the cached text")
	camera.global_position = building.global_position + camera.global_basis.z * 36.0
	world.resident_selection.clear()
	alt(true)
	check(world.player_control.rename_building(home.id,"Пруд у камышей"),"Production API accepts the new building name")
	labels._process(0.0)
	check(shown(building) and labels._by_view[building].text==home.display_name,"Building rename retains type, level and proper name")
	world.game_ui.open_window(&"areas")
	labels._process(0.0)
	check(not shown(building),"The already visible building name is kept clear of the open list and cards")
	world.game_ui.close_window()
	alt(false)
	camera.global_position = Vector3(-7,0,8) + camera.global_basis.z * 26.0

	world._select_building_definition(D.for_type(T.HOME))
	await wait_hover(camera.unproject_position(a.global_position+Vector3.UP*0.6))
	check(world.placement.is_active() and labels._hovered==null and is_instance_valid(world.building_ghost),"Placement keeps the real preview and takes precedence over hover")
	world._cancel_building_placement()
	world._start_work_area()
	await wait_hover(camera.unproject_position(a.global_position+Vector3.UP*0.6))
	check(world.work_area_tool.active() and labels._hovered==null,"Work area editing retains the pointer")
	world._cancel_work_area()

	zoom(27.0)
	var from := camera.unproject_position(a.global_position+Vector3.UP*0.6)-Vector2(18,18)
	var to := camera.unproject_position(a.global_position+Vector3.UP*0.6)+Vector2(18,18)
	var press := InputEventMouseButton.new()
	press.position = from
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	root.push_input(press,true)
	var drag := InputEventMouseMotion.new()
	drag.position = to
	drag.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(drag,true)
	check(world._selection_box.visible,"Labels do not intercept a map selection drag")
	var release := press.duplicate() as InputEventMouseButton
	release.position = to
	release.pressed = false
	root.push_input(release,true)
	check(not world._selection_box.visible and world.resident_selection.contains_resident(first.data.id),"The real selection gesture still selects the resident")

	world.player_control.unregister_resident(first.data.id)
	labels._process(0.0)
	check(not labels._by_view.has(a) and not shown(a),"Unregistering a resident removes its label immediately")
	building.queue_free()
	await process_frame
	check(not labels._buildings.has(home.id),"Building view removal drops its registration and cached text")
	world.free()
	await process_frame
	print("Map labels: %d checks, %d failures" % [checks,failures])
	quit(int(failures>0))
