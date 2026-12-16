extends SceneTree

const F = preload("res://tests/residents_ui_fixture.gd")
const Areas = preload("res://tests/work_area_fixture.gd")
const C = preload("res://scripts/world_3d/world_coordinates.gd")
const T = preload("res://scripts/building_type.gd").Type
const P = preload("res://scripts/resident_profession.gd").Type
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

func capture(name: String) -> void:
	if shots.is_empty(): return
	await settle()
	await RenderingServer.frame_post_draw
	check(root.get_texture().get_image().save_png(shots+"/"+name+".png")==OK,"Screenshot saved: "+name)

func click_area(world: Node, id: StringName) -> void:
	var window: Control = world.work_areas_window
	var row: TreeItem = window.rows[id]
	window.table.scroll_to_item(row)
	await settle()
	F.click_at(self,window.table.global_position + window.table.get_item_area_rect(row,0).get_center())

func run() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--area-shots="): shots = argument.trim_prefix("--area-shots=")
	if not shots.is_empty(): DirAccess.make_dir_recursive_absolute(shots)
	root.size = Vector2i(1920,1080)
	var world := F.create(self)
	var pc: RefCounted = world.player_control
	var a = world.residents[0]
	var b = world.residents[1]
	var c = world.residents[2]
	var ids := [a.id,b.id,c.id]
	var hut = F.building(world,T.LUMBERJACK_HUT,Vector3(-24,0,-20))
	check(pc.assign_workplace(a.id,hut.id,P.LUMBERJACK),"Lumberjack has an actual original workplace")
	check(pc.assign_profession(b.id,P.MINER) and pc.assign_profession(c.id,P.FARMER),"Mixed group with three supported professions")
	var old = Areas.create(world.work_areas,C.to_sim(Vector3(29,0,22)),C.length_to_sim(4.0))
	var common = Areas.create(world.work_areas,C.to_sim(Vector3(-18,0,-14)),C.length_to_sim(8.0))
	pc.rename_work_area(common.id,"Северная общая область")
	pc.rename_work_area(old.id,"Старая область")
	pc.assign_work_area(b.id,old.id)
	var link: RefCounted = world.player_control.get_building_work_area(hut.id)
	var selection = world.resident_selection
	selection.set_residents(ids)
	world.game_ui.open_window(&"areas")
	await settle()
	check(selection.resident_ids==ids and world.work_areas_window.visible,"Opening areas preserves group selection")
	await click_area(world,common.id)
	var dialog = world.area_departure_dialog
	check(dialog.visible and dialog.confirm_button.text=="Назначить область группе" and not dialog.confirm_button.disabled and "сняты" in dialog._caution.text,"Ordinary row opens the group assignment in the existing context menu")
	await capture("09-group-area-menu")

	pc.assign_profession(c.id,P.COOK)
	check(not dialog.visible,"Open offer is invalidated when anyone loses eligibility")
	world._confirm_resident_area()
	check(a.work_location_id==hut.id and b.work_area_id==old.id and c.work_area_id.is_empty(),"Stale click does not change any earlier assignments")
	await click_area(world,common.id)
	check(dialog.visible and dialog.confirm_button.disabled and not dialog._caution.visible and c.resident_name in dialog.confirm_button.tooltip_text,"Ineligible member blocks the entire action with a readable reason")
	check(not pc.assign_group_work_area(ids,common.id) and a.work_location_id==hut.id and b.work_area_id==old.id,"Direct batch API refuses partially eligible groups before changing anyone")
	dialog.close()
	pc.assign_profession(c.id,P.FARMER)

	var complete_state: Array = []
	pc.work_assignment_changed.connect(func(_id):
		complete_state.append(pc.get_work_area_residents(common.id).size()),CONNECT_ONE_SHOT)
	await click_area(world,common.id)
	await settle()
	F.click(self,dialog.confirm_button)
	await settle()
	check(complete_state == [3] and [a.work_area_id,b.work_area_id,c.work_area_id] == [common.id,common.id,common.id],"First notification observes all three committed assignments")
	check([a.profession,b.profession,c.profession]==[P.LUMBERJACK,P.MINER,P.FARMER] and a.work_location_id.is_empty() and pc.get_building_work_area(hut.id)==link,"Direct assignment uses the single-resident workplace rule without changing professions or building geometry")
	var list: Control = world.work_areas_window
	check(selection.resident_ids==ids and list.rows[common.id].get_text(list.Column.RESIDENTS)=="3" and list.rows[old.id].get_text(list.Column.RESIDENTS)=="0","Both counts update and the group stays selected")
	await click_area(world,common.id)
	await settle()
	F.click(self,dialog.view_button)
	await settle()
	var readout := F.widget_text(world.game_ui.info_panel.area_details)
	check(selection.selected_work_area==common and [a,b,c].all(func(person): return person.resident_name in readout),"Existing work area card lists the three assigned residents")
	world._focus_work_area(common.center,false)
	await capture("10-group-area-card")

	world.free()
	await process_frame
	print("Group work area: %d checks, %d failures" % [checks,failures])
	quit(int(failures>0))
