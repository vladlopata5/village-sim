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

func zoom_boundaries() -> void:
	zoom(95.0)
	check(labels.mode==MapLabels.ZoomMode.FAR,"95 m uses the far mode")
	zoom(75.0)
	check(labels.mode==MapLabels.ZoomMode.FAR,"Inward movement retains the far mode in its dead band")
	zoom(73.0)
	check(labels.mode==MapLabels.ZoomMode.MIDDLE,"Below 74 m enters middle")
	zoom(77.0)
	check(labels.mode==MapLabels.ZoomMode.MIDDLE,"Outward movement retains middle in the same dead band")
	zoom(79.0)
	check(labels.mode==MapLabels.ZoomMode.FAR,"Above 78 m enters far")
	zoom(31.0)
	check(labels.mode==MapLabels.ZoomMode.MIDDLE,"Near boundary has its own dead band")
	zoom(29.0)
	check(labels.mode==MapLabels.ZoomMode.NEAR,"Below 30 m enters near")
	zoom(33.0)
	check(labels.mode==MapLabels.ZoomMode.NEAR,"Small outward movement retains near")
	zoom(35.0)
	check(labels.mode==MapLabels.ZoomMode.MIDDLE,"Above 34 m enters middle")
	zoom(90.0)
	zoom(24.0)
	check(labels.mode==MapLabels.ZoomMode.NEAR,"A direct jump can cross both thresholds")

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
	zoom_boundaries()

	zoom(110.0)
	await wait_hover(Vector2.ZERO)
	set_selection([first.data.id])
	check(not shown(a) and a.indicator.visible,"Far selection preserves the ring without revealing a name")
	await wait_hover(camera.unproject_position(a.global_position+Vector3.UP*0.62))
	check(shown(a),"Real pointer ray reveals a resident in far mode")
	await wait_hover(Vector2.ZERO)
	zoom(46.0)
	check(shown(a) and not shown(b) and not shown(building),"Middle shows only the selected resident by default")
	set_selection([first.data.id,second.data.id])
	check(shown(a) and shown(b) and a.indicator.visible and b.indicator.visible,"Middle shows separated group members and existing rings")
	set_selection([])
	check(not shown(a) and not shown(b),"Middle without selection or hover hides residents")
	zoom(25.0)
	check(shown(a) and shown(b) and not shown(c) and not shown(building),"Near shows visible residents and skips offscreen residents and ordinary building names")

	second.view.global_position = first.view.global_position
	labels._process(0.0)
	check(shown(a) and not shown(b),"Equal-priority overlap is resolved in stable registration order")
	set_selection([second.data.id])
	check(shown(b) and not shown(a),"Selected resident outranks a regular resident")
	labels.set_hover(a)
	labels._process(0.0)
	check(shown(a) and not shown(b),"Hovered resident outranks the selected resident")
	labels.set_hover(null)
	set_selection([second.data.id,first.data.id])
	var winner := shown(a)
	set_selection([first.data.id,second.data.id])
	check(shown(a)==winner and shown(a)!=shown(b),"Group ordering does not affect an overlapping selected pair")
	second.view.global_position = Vector3(-4,0,12)
	labels._process(0.0)
	check(shown(a) and shown(b),"The hidden label returns when its screen space is clear")

	set_selection([])
	camera.global_position = building.global_position + camera.global_basis.z * 36.0
	await wait_hover(camera.unproject_position(building.global_position+Vector3.UP*0.9))
	check(shown(building),"Hover shows the building's full name with the canonical collider")
	await wait_hover(Vector2.ZERO)
	world.resident_selection.select_building(home)
	labels._process(0.0)
	check(shown(building),"Selected building remains labelled without hover")
	world.resident_selection.clear()
	camera.global_position = Vector3(0,0,6) + camera.global_basis.z * 105.0
	alt(true)
	check(labels.alt_held and shown(building) and shown(a),"Alt ignores the zoom rules for residents and buildings")
	alt(false)
	check(not labels.alt_held and not shown(building) and not shown(a),"Alt release restores the defaults")
	alt(true)
	root.focus_exited.emit()
	labels._process(0.0)
	check(not labels.alt_held and not shown(building),"Window focus loss clears the Alt state without a key release")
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
	labels._process(0.0)
	var a_entry: MapLabels.Entry = labels._by_view[a]
	var before: TextLine = a_entry.line
	labels._process(0.0)
	check(a_entry.line==before,"Unchanged text reuses its shaped line and metrics")
	first.data.resident_name = "Смотритель тихой заводи"
	labels._process(0.0)
	check(a_entry.text==first.data.resident_name and a_entry.line!=before,"A resident rename invalidates the cached text")
	camera.global_position = building.global_position + camera.global_basis.z * 36.0
	world.resident_selection.select_building(home)
	check(world.player_control.rename_building(home.id,"Пруд у камышей"),"Production API accepts the new building name")
	labels._process(0.0)
	check(labels._by_view[building].text==home.display_name,"Building rename retains type, level and proper name")
	world.game_ui.open_window(&"areas")
	labels._process(0.0)
	check(not shown(building),"The already visible building name is kept clear of the open list and cards")
	world.game_ui.close_window()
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
