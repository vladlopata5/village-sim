extends SceneTree

const F = preload("res://tests/residents_ui_fixture.gd")
const Area = preload("res://tests/work_area_fixture.gd")
const Data = preload("res://scripts/resident_data.gd")
const C = preload("res://scripts/world_3d/world_coordinates.gd")
const Profession = preload("res://scripts/resident_profession.gd")
const Role = Profession.Type
const Building = preload("res://scripts/building_type.gd").Type
const Intent = preload("res://scripts/resident_intent.gd")
var checks := 0
var failures := 0
var shots := ""

func _initialize() -> void: run.call_deferred()

func check(ok: bool, description: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(description)

func settle() -> void:
	for frame in 4: await process_frame

func mark(name: String) -> void:
	if shots.is_empty(): return
	await settle()
	await RenderingServer.frame_post_draw
	check(root.get_texture().get_image().save_png("%s/%d-%s.png" % [shots,root.size.x,name])==OK,"Capture "+name)

func hover(point: Vector2) -> void:
	if not shots.is_empty(): root.warp_mouse(point)
	var event := InputEventMouseMotion.new()
	event.position = point
	root.push_input(event,true)

func rows(table: Tree) -> Array:
	var data := []
	for item: TreeItem in table.get_root().get_children():
		data.append([item.get_text(0),item.get_text(1),item.get_metadata(0)])
	return data

func click_header(table: Tree, column: int) -> void:
	var row := table.get_item_area_rect(table.get_root().get_first_child(),column)
	F.click_at(self,table.global_position+Vector2(row.get_center().x,row.position.y*0.5))

func popup_point(menu: PopupMenu, index: int) -> Vector2:
	var font := menu.get_theme_font("font")
	var height := font.get_height(menu.get_theme_font_size("font_size"))+menu.get_theme_constant("v_separation")
	var y := menu.get_theme_stylebox("panel").get_content_margin(SIDE_TOP)+height*(index+0.5)
	return Vector2(menu.position)+Vector2(menu.size.x*0.5,y)

func appointment(people: Array) -> Array:
	return people.map(func(p): return [p.profession,p.work_location_id,p.work_area_id,p.work_assignment_revision,p.profession_revision])

func run() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--profession-shots="): shots = argument.trim_prefix("--profession-shots=")
	if not shots.is_empty(): DirAccess.make_dir_recursive_absolute(shots)
	for resolution in [Vector2i(1600,900),Vector2i(1920,1080)]:
		root.size = resolution
		await scenario()
	print("Group profession card: %d checks, %d failures" % [checks,failures])
	quit(int(failures>0))

func scenario() -> void:
	var world := F.create(self)
	var pc: RefCounted = world.player_control
	var selection: Node = world.resident_selection
	var panel: Control = world.game_ui.info_panel
	var group: Control = panel.group_details
	var table: Tree = group.table
	var choice: OptionButton = group.profession_choice
	var popup := choice.get_popup()
	var kitchen = F.building(world,Building.FOOD,Vector3(-12,0,-18))
	var hut = F.building(world,Building.LUMBERJACK_HUT,Vector3(-24,0,-20))
	var area := Area.create(world.work_areas,Vector2(-700,-250),375)
	var people: Array = world.residents.slice(0,4)
	var ids := people.map(func(p): return p.id)
	check(pc.assign_workplace(ids[0],kitchen.id,Role.COOK) and pc.assign_workplace(ids[1],hut.id,Role.LUMBERJACK),"Two members have initial building jobs")
	check(pc.assign_profession(ids[2],Role.FARMER) and pc.assign_work_area(ids[2],area.id),"Farmer still has a free work area without a farm")
	check(pc.assign_profession(ids[3],Role.NONE),"The fourth resident has no profession")
	var working := Intent.new(Intent.Type.MOVE_TO,&"work_fixture",C.to_sim(Vector3(-21,0,10)),1,false)
	var actor: Node = world.resident_runtimes[1]
	check(actor.intents.submit(working),"A current work intent was accepted")
	var skill := Profession.professional_skill(Role.LUMBERJACK)
	people[1].add_skill_xp(skill,51)
	var xp: int = people[1].get_skill_xp(skill)
	selection.set_residents(ids)
	check(panel.size.x==320 and not panel.expanded and not group.visible,"Collapsed group card keeps its original presentation")
	panel.set_expanded(true)
	await settle()
	check(panel.size==Vector2(320,568) and table.columns==2 and table.column_titles_visible,"Group card keeps fixed size with two scrollable data columns")
	var expected_names := people.map(func(p): return p.resident_name)
	expected_names.sort()
	check(rows(table).map(func(row): return row[0])==expected_names,"Default order is alphabetical")
	check(table.get_root().get_first_child().get_icon(1)!=null and rows(table).any(func(row): return row[2]==ids[3] and row[1]=="Без профессии"),"Profession is separate, with existing artwork for professional rows")
	await mark("01-mixed-professions")
	click_header(table,0)
	await settle()
	expected_names.reverse()
	check(rows(table).map(func(row): return row[0])==expected_names,"Click name header reverses order")
	click_header(table,1)
	await settle()
	var expected_roles := ["Без профессии","Лесоруб","Повар","Фермер"]
	check(rows(table).map(func(row): return row[1])==expected_roles,"Profession header sorts the displayed profession names")
	click_header(table,1)
	await settle()
	expected_roles.reverse()
	check(rows(table).map(func(row): return row[1])==expected_roles and selection.resident_ids==ids,"Reverse profession sorting preserves selected residents")
	click_header(table,0)
	await settle()

	F.click(self,choice)
	await settle()
	check(popup.visible and choice.item_count==world.resident_card_view().profession_choice.item_count,"Group uses the individual profession list")
	for i in choice.item_count:
		check(choice.get_item_id(i)==world.resident_card_view().profession_choice.get_item_id(i),"Matching profession slot %d" % i)
	await mark("03-profession-dropdown")
	var cook := choice.get_item_index(Role.COOK)
	var before := appointment(people)
	pc._unregistering_residents[ids[2]]=true
	check(not pc.assign_group_profession(ids,Role.COOK) and before==appointment(people),"An unavailable member blocks the whole group without staged changes")
	choice.item_selected.emit(cook)
	check(before==appointment(people) and choice.selected==-1,"A stale popup click is revalidated and resets its caption")
	popup.hide()
	await settle()
	F.click(self,choice)
	await settle()
	check(popup.visible and popup.is_item_disabled(cook) and people[2].resident_name in popup.get_item_tooltip(cook) and "удаляется" in popup.get_item_tooltip(cook),"Unavailable profession uses the individual denial as a tooltip")
	if not shots.is_empty():
		hover(popup_point(popup,cook))
		await create_timer(1.0,true).timeout
		await mark("04-unavailable-profession")
	popup.hide()
	pc._unregistering_residents.erase(ids[2])

	world.game_ui.open_window(&"residents")
	await settle()
	var seen: Array = []
	var observer := func(_id):
		seen.append(people.map(func(p): return p.profession))
	pc.profession_changed.connect(observer)
	F.click(self,choice)
	await settle()
	check(popup.visible and not popup.is_item_disabled(cook),"Eligible group can select cook")
	await create_timer(0.25,true).timeout
	F.click_at(self,popup_point(popup,cook))
	await settle()
	pc.profession_changed.disconnect(observer)
	check(not popup.visible and seen.size()==3 and seen.all(func(snapshot): return snapshot==[Role.COOK,Role.COOK,Role.COOK,Role.COOK]),"Popup selection commits all changed professions before any notification")
	check(appointment(people)[0]==before[0] and people[0].work_location_id==kitchen.id,"Resident already in the target profession keeps the assignment and revisions")
	check(people[1].work_location_id.is_empty() and people[2].work_area_id.is_empty(),"Individual compatibility rules clear the prior building and direct area")
	check(actor.intents.current_intent==working and people[1].get_skill_xp(skill)==xp,"Current work intent and earned skill XP survive")
	check(rows(table).all(func(row): return row[1]=="Повар") and selection.resident_ids==ids and choice.selected==-1 and choice.text=="Сменить профессию","Group card updates in place and resets its dropdown")
	var roster: Control = world.settlement_panel
	check(ids.all(func(id): return roster.rows[id].get_text(roster.Column.PROFESSION)=="Повар") and "Кухня" in roster.rows[ids[0]].get_text(roster.Column.WORKPLACE),"Open roster updates professions and retains the existing workplace")
	await mark("05-professions-changed")
	F.click(self,choice)
	await settle()
	await create_timer(0.25,true).timeout
	F.click_at(self,popup_point(popup,choice.get_item_index(Role.NONE)))
	await settle()
	check(people.all(func(p): return p.profession==Role.NONE and p.work_location_id.is_empty() and p.work_area_id.is_empty()),"No profession is selectable and clears incompatible assignments")
	world.game_ui.close_window()

	var menu: Control = world.interaction_menu
	for selected in [ids, [ids[0]]]:
		menu.open_for(selected,kitchen.id,Vector2(325,210))
		await settle()
		var option = menu.options.filter(func(item): return item.id==&"employment").front()
		var button: Button = menu._column.get_child(menu.options.find(option))
		# The single member is initially eligible. Occupy the only job to show the same compact denial.
		if selected.size()==1:
			pc.assign_workplace(ids[1],kitchen.id,Role.COOK)
			menu.open_for(selected,kitchen.id,Vector2(325,210))
			await settle()
			option = menu.options.filter(func(item): return item.id==&"employment").front()
			button = menu._column.get_child(menu.options.find(option))
		check(button.disabled and button.text==option.label and button.tooltip_text==option.disabled_reason,"Disabled context action shows its reason only as a tooltip")
		var tooltip: StyleBoxFlat = button.get_theme_stylebox("panel","TooltipPanel")
		check(tooltip.bg_color.a==1.0,"Context action uses the opaque Buildings tooltip")
		if selected.size()>1 and not shots.is_empty():
			await mark("06-compact-actions")
			hover(button.get_global_rect().get_center())
			await create_timer(1.0,true).timeout
			await mark("07-context-tooltip")
		menu.hide()

	var large := ids.duplicate()
	for index in 30:
		var data := Data.new("batch_profession_%02d" % index,"Житель %02d" % index,34)
		var runtime: Node = world.register_spawned_resident(data,Vector3(-43+(index%6)*3.5,0,6+floorf(index/6.0)*3.5))
		runtime.decision._deciding = true
		runtime.view.set_physics_process(false)
		pc.assign_profession(data.id,[Role.FARMER,Role.COOK,Role.LUMBERJACK,Role.GATHERER][index%4])
		large.append(data.id)
	selection.set_residents(large)
	await settle()
	check(table.get_root().get_child_count()==34 and panel.size==Vector2(320,568),"A 34-resident group fits a fixed card")
	table.scroll_to_item(table.get_root().get_child(22))
	await settle()
	check(table.get_scroll().y>0.0 and table.column_titles_visible,"Vertical scroll leaves both sort headers available")
	await mark("02-large-group")
	world.free()
	await process_frame
