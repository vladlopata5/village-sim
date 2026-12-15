extends SceneTree
const C = preload("res://scripts/resource_category.gd").Type
const Def = preload("res://scripts/building_definition.gd")
const Types = preload("res://scripts/building_type.gd").Type
const P = preload("res://scripts/resident_profession.gd").Type
const R = preload("res://scripts/resource_type.gd").Type
const Need = preload("res://scripts/need_type.gd").Type
const Skill = preload("res://scripts/skill_type.gd").Type
var checks := 0
var failures := 0
func _initialize() -> void: call_deferred("run")
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)
func quiet(world: Node) -> void:
	world.game_time.set_process(false)
	world.game_logger.console_enabled=false
	world.social_events.enabled=false
	for actor in world.resident_runtimes:
		actor.decision._deciding=true
		actor.intents.abort_current(actor.intents.current_intent)
		actor.view.set_physics_process(false)
		for need in actor.data.needs.values(): need.value=0
func run() -> void:
	var world = load("res://scenes/main_3d.tscn").instantiate()
	root.add_child(world)
	quiet(world)
	await process_frame
	var panel=world.game_ui.info_panel
	var resident=world.resident_card_view()
	var building=world.building_card_view()
	var selection=world.resident_selection
	var a=world.residents[0]
	var b=world.residents[1]
	var camera: Camera3D=world.get_node("World/Camera3D")
	var transform_before:=camera.global_transform
	var zoom_before: float=camera.get_zoom_distance()
	check(world.game_ui.residents_button.text=="↗ Жители: 4","Existing residents caption uses correct UTF-8 text")
	check(panel.visible and panel.day_summary.visible and panel.day_summary.text=="День 1 · Весна" and not panel.expanded,"Initial persistent day card")
	selection.select(a)
	check(resident.visible and not panel.expanded and panel.active_tab==&"bio","First selection compact with default Bio")
	check(resident.name_label.text.contains(a.resident_name) and resident.age_label.text.contains(str(a.age)) and resident.summary_label.text==preload("res://scripts/resident_profession.gd").display_name(a.profession),"Real compact resident fields")
	check(resident.get_node("%NeedIcons").is_visible_in_tree(), "Collapsed card displays all need icons")
	var compact_size: int = resident.summary_label.get_theme_font_size("font_size")
	check(compact_size < resident.name_label.get_theme_font_size("font_size") and not resident.summary_label.has_theme_color_override("font_color"), "Compact profession uses smaller, regular text")
	panel.set_expanded(true)
	check(panel._tabs == [&"bio", &"work", &"inventory"] and not resident.get_node("%NeedIcons").visible and resident.get_node("%NeedBars").is_visible_in_tree(), "Bio shows need bars once")
	check(resident.summary_label.get_theme_font_size("font_size") == compact_size, "Bio keeps the compact profession")
	panel.select_tab(&"inventory")
	check(resident.summary_label.get_theme_font_size("font_size") == compact_size, "Inventory keeps the compact profession")
	panel.select_tab(&"work")
	check(resident.summary_label.get_theme_font_size("font_size") == 20 and resident.summary_label.has_theme_color_override("font_color"), "Work retains the larger highlighted profession")
	panel.set_expanded(false)
	check(resident.summary_label.get_theme_font_size("font_size") == compact_size, "Closing Work restores the compact profession")
	panel.set_expanded(true)
	check(resident.get_node("%NeedIcons").is_visible_in_tree() and not resident.get_node("%NeedBars").is_visible_in_tree(), "Work retains the common compact needs display")
	panel.clear_type_preview()
	check(panel.expanded and panel.active_tab==&"work","Clearing absent preview cannot change selected card state")
	selection.select(b)
	check(panel.expanded and panel.active_tab==&"work","Direct resident change preserves expansion and compatible tab")
	selection.select_building(world.warehouse_data)
	check(panel.expanded and panel.active_tab==&"info" and not resident.visible and building.visible,"Resident to building preserves expansion, falls back to Info")
	check(panel._tabs==[&"info",&"storage"],"Town Center has storage and no production")
	var stocks: String=building.storage_rows[C.SIMPLE_FOOD].amount.text
	world.warehouse_data.resources.reserve_out(R.FOOD,3)
	building._refresh()
	check(building.storage_rows[C.SIMPLE_FOOD].amount.text==stocks and stocks=="20 /" and building.storage_rows[C.SIMPLE_FOOD].editor.text=="20" and building.storage_rows[C.PLANK].amount.text=="0 /" and building.storage_rows[C.PLANK].editor.text=="50","Storage rows show actual stock and quotas, reserves not subtracted")
	world.warehouse_data.resources.release_out(R.FOOD,3)
	world.warehouse_data.resources.add(R.STONE,2)
	check(building.storage_rows[C.STONE].amount.text=="2 /" and building.storage_rows[C.STONE].editor.text=="10","ResourceContainer.changed updates immediately")
	var demolish: Button=building.get_node("%Demolish")
	check(not demolish.disabled and demolish.pressed.get_connections().size()==1 and demolish.text=="Демонтировать","D1 command enabled once for an operational building")
	selection.select(a)
	check(panel.expanded and panel.active_tab==&"bio","Building to resident falls back to Bio")
	a.get_need(Need.HUNGER).value=73
	check(resident._need_icons[0].state == 2 and resident._need_bars[0].value == 27,"Need.changed immediately updates Bio")
	a.add_skill_xp(Skill.CONSTRUCTION,400)
	check(resident.get_node("%Skills").get_child(0).get_child(1).get_child(0).text == "Строительство · Новичок","Skill signal updates rank-only presentation")
	resident.get_node("%SkillsToggle").button_pressed=true
	check(resident.get_node("%FullSkills").visible and not resident.get_node("%Skills").visible,"Skills foldout operates")
	check(resident.find_child("Diary",true,false)==null and resident.find_child("DiaryToggle",true,false)==null,"Personal diary controls are absent")
	world.game_time.total_minutes=2880;world.game_time.minute_changed.emit(2880)
	check(panel.day_summary.text=="День 3 · Весна","Midnight still updates the day header")
	var old_connections: int=a.relationship_changed.get_connections().size()
	selection.select(b)
	check(a.relationship_changed.get_connections().size()==old_connections and not a.get_need(Need.HUNGER).changed.is_connected(resident._refresh),"Old relationship/need subscriptions disconnected")
	var rows_before: Array=resident.get_node("%FullSkills").get_children()
	a.add_skill_xp(Skill.CONSTRUCTION,2)
	check(resident.get_node("%FullSkills").get_children()==rows_before,"Old object callbacks cannot change current skills")
	check(resident.get_node("%RelationshipLinks").get_child_count()==0 and b.relationships.is_empty(),"No neutral records synthesized")
	b.set_opinion(StringName(a.id),23)
	a.set_opinion(StringName(b.id),-9)
	check(resident.get_node("%RelationshipLinks").get_child_count()==0,"Directed opinions alone stay hidden")
	var links = world.player_control.social_links
	check(links.commit_transition(links.prepare_transition(b, a, 1, 420), 420),"Create a mutual acquaintance for the UI")
	check(resident.get_node("%RelationshipLinks").get_child_count()==1 and resident.get_node("%RelationshipLinks").get_child(0).text == a.resident_name + " · Приятели","Shows the shared link level without either opinion")
	panel.select_tab(&"bio")
	resident.get_node("%RelationshipLinks").get_child(0).pressed.emit()
	check(selection.selected_resident==a and panel.expanded and panel.active_tab==&"bio","Relationship name selects resolved resident without clear")
	selection.clear()
	check(panel.day_summary.visible and not panel.expanded,"Full clear resets compact day state")
	selection.select(b)
	check(not panel.expanded and panel.active_tab==&"bio","Selection after clear starts compact")
	# Real buildings through the normal debug spawn API; no UI-only instances.
	var house_result: Dictionary=world.debug_spawn.spawn_building(Vector3(-15,0,15),Def.for_type(Types.HOME))
	check(house_result.ok,"Real built house registration")
	var house=house_result.objects[0]
	world.player_control.assign_home(b.id,house.id)
	selection.select_building(house)
	panel.set_expanded(true)
	check(panel._tabs==[&"info"] and not building.get_node("%BuildingTabs").visible and building.housing_count.text.contains("1 / 4"),"Home uses Info and its actual household")
	building.show_household(house.households[0].id)
	var home_row=building.household_views[house.households[0].id].places.get_child(0)
	home_row.get_child(0).pressed.emit()
	check(selection.selected_resident==b,"Home occupant name link")
	var coordinates = preload("res://scripts/world_3d/world_coordinates.gd")
	resident.home_label.pressed.emit()
	check(selection.selected_resident == b and camera.get_focus_position().is_equal_approx(coordinates.to_world(house.position)), "Home focuses the camera and preserves selection")
	camera.global_transform = transform_before
	resident.get_node("%ClearHome").pressed.emit()
	check(b.household_id.is_empty() and resident.home_label.text=="Без жилья","Housing clear uses existing PlayerControl API")
	var saw_result: Dictionary=world.debug_spawn.spawn_building(Vector3(-15,0,-14),Def.for_type(Types.SAWMILL))
	check(saw_result.ok,"Real Sawmill registration")
	var saw=saw_result.objects[0]
	world.player_control.assign_workplace(b.id,saw.id,P.SAWYER)
	selection.select_building(saw)
	check(panel._tabs==[&"info",&"production"],"Sawmill has production without storage")
	panel.select_tab(&"production")
	check(preload("res://tests/residents_ui_fixture.gd").widget_text(building.recipe_views[&"sawmill_plank"].details).contains("Бревно") and preload("res://tests/residents_ui_fixture.gd").widget_text(building.recipe_views[&"sawmill_plank"].details).contains("Доски") and preload("res://tests/residents_ui_fixture.gd").widget_text(building.get_node("%Buffers")).contains("Сырьё") and preload("res://tests/residents_ui_fixture.gd").widget_text(building.get_node("%Buffers")).contains("Продукция"),"Recipe inputs/outputs and actual distinct buffers")
	check(not building.get_node("%Info").visible,"Inactive Info remains hidden")
	saw.resources.add(R.LOG,1)
	check(not building.get_node("%Info").visible and building.get_node("%ProductionTab").visible,"Resource callback cannot reopen a hidden tab")
	world.placement.select(Def.for_type(Types.STORAGE))
	world.placement.update_world_position(Vector3(29,0,24))
	var site=world.placement.confirm()
	check(site!=null,"Real placement creates construction instance")
	selection.select_building(site)
	check(panel.active_tab==&"info" and panel._tabs==[&"info"] and building.construction_section.visible,"UC has Info/materials/work, no production/storage")
	check(not world.player_control.set_warehouse_category_quota(site.id,C.LOG,1).ok,"Unfinished Storage cannot edit quotas")
	for resource in site.current_construction_stage().materials: site.add_delivered_material(resource,site.get_missing_amount(resource))
	site.add_construction_work(10)
	check(is_equal_approx(building.structural_progress.value, 100.0 * 10 / 240),"Actual incremental construction signal reaches card")
	preload("res://tests/construction_recipe_expectations.gd").complete(site,false)
	site.complete_construction()
	check(selection.selected_building==site and site.is_built() and panel._tabs==[&"info",&"storage"] and not building.construction_section.visible,"Same instance UC to BUILT changes applicable tabs")
	check(site.resources.is_warehouse() and site.resources.get_capacity(R.LOG)==40 and site.resources.get_capacity(R.STONE)==20,"Construction completion activates approved Storage quotas on the same instance")
	selection.clear()
	var count_before: int=world.buildings.size()
	check(panel.show_type_preview(Def.for_type(Types.SAWMILL)),"Standalone real definition preview available")
	panel.set_expanded(true)
	var costs := {}
	for row in panel.preview._materials.get_children():
		costs[row.get_child(1).text] = int(row.get_child(2).text)
	check(panel.preview.get_node("Footprint").text == "Размер: 6 × 4 м" and costs == {"Бревно":8,"Камень":4,"Солома":4} and world.buildings.size()==count_before and selection.selected_entity==null,"Preview shows exact dimensions and cost without creating or selecting a building")
	panel.clear_type_preview()
	check(panel.day_summary.visible,"Clearing preview returns to day")
	selection.select(b)
	resident.bind_selection(selection)
	resident.bind_control(world.player_control)
	check(world.player_control.social_links.transition_committed.get_connections().filter(func(c): return c.callable==resident._on_link_transition).size()==1,"Repeated binding never duplicates selected subscriptions")
	world.player_control.unregister_resident(b.id)
	check(selection.selected_entity==null and panel.day_summary.visible,"Unregister selected resident clears stale selection")
	selection.select_building(house)
	world.player_control.unregister_building(house.id)
	check(selection.selected_entity==null,"Unregister selected building clears stale selection")
	check(camera.global_transform==transform_before and camera.get_zoom_distance()==zoom_before,"All card transitions leave camera transform/zoom unchanged")
	var control=world.player_control
	world.free()
	check(a.relationship_changed.get_connections().all(func(c): return c.callable.get_object()!=resident),"Destroyed card leaves no relationship callbacks")
	check(control.profession_changed.get_connections().is_empty(),"Destroyed panel removes PlayerControl subscriptions")
	print("E2 InfoPanel: %d checks, %d failures" % [checks,failures])
	quit(1 if failures else 0)
