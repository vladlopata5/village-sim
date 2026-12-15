extends SceneTree

const F = preload("res://tests/residents_ui_fixture.gd")
const B = preload("res://scripts/building_instance.gd")
const Definition = preload("res://scripts/building_definition.gd")
const C = preload("res://scripts/world_3d/world_coordinates.gd")
const Preview = preload("res://scripts/ui/building_type_preview.gd")
const Style = preload("res://scripts/ui/building_card_style.gd")
const Profession = preload("res://scripts/resident_profession.gd").Type
const Types = preload("res://scripts/building_type.gd").Type
var checks := 0
var failures := 0
var shots := ""
var recipe_shots := ""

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
	check(root.get_texture().get_image().save_png(shots + "/" + name + ".png")==OK,"Screenshot written: "+name)

func assert_layout(world: Node, resolution: Vector2i) -> void:
	root.size = resolution
	await settle()
	var ui = world.game_ui
	var catalogue = world.construction_panel.catalogue
	var frame := Rect2(Vector2.ZERO,ui.size)
	var categories = catalogue._categories.get_global_rect()
	check(frame.encloses(categories) and not categories.intersects(ui.info_panel.get_global_rect()),"Category row fits at " + str(resolution))
	var row: Array[Button] = []
	for tile in catalogue.tiles.values():
		if tile.visible and (row.is_empty() or is_equal_approx(tile.global_position.y,row[0].global_position.y)):
			row.append(tile)
	check(row.size() >= 6 and row.size() <= 8,"At least six visible catalog tiles per first row at " + str(resolution))
	for category in catalogue.categories:
		catalogue.select_category(category.id)
		await settle()
		for tile in catalogue.tiles.values():
			if not tile.visible: continue
			var cost: Rect2 = tile.get_node("Content/Cost").get_global_rect()
			var bounds: Rect2 = tile.get_global_rect()
			check(frame.encloses(bounds) and bounds.encloses(cost),"Tile and cost fit at %s, tile %s, cost %s" % [resolution,bounds,cost])
	catalogue.select_category(&"production")
	await settle()

func assert_recipe_rows(world: Node) -> void:
	var panel = world.game_ui.info_panel
	var report := {Types.FOOD:"kitchen",Types.SAWMILL:"sawmill",Types.POTTERY_WORKSHOP:"pottery",Types.FARM:"farm"}
	for resolution in [Vector2i(1600,900),Vector2i(1920,1080)]:
		root.size = resolution
		for type in Types.values():
			var definition = Definition.for_type(type)
			if definition.production_recipes.is_empty(): continue
			world._select_building_definition(definition)
			panel.set_expanded(true)
			await settle()
			var rows: Array = panel.preview._details.get_children().filter(func(node): return node is HFlowContainer)
			check(rows.size() == definition.production_recipes.size() and panel.size == Vector2(320,568),"All recipes rendered in the fixed preview for %s at %s" % [definition.display_name,resolution])
			for i in rows.size():
				assert_recipe(rows[i],definition.production_recipes[i],definition.consumable_definitions)
			if not recipe_shots.is_empty() and report.has(type):
				await RenderingServer.frame_post_draw
				var path := "%s/%d-%s.png" % [recipe_shots,resolution.x,report[type]]
				check(root.get_texture().get_image().save_png(path) == OK,"Recipe screenshot written: " + path)
	world._cancel_building_placement()

func assert_recipe(row: HFlowContainer, recipe: RefCounted, consumables: Dictionary) -> void:
	var textures: Array[Texture2D] = []
	var amounts: Array[String] = []
	for resource in recipe.inputs:
		textures.append(Style.resource_texture(resource))
		amounts.append(str(recipe.inputs[resource]))
	for stock in recipe.consumables:
		var materials: Dictionary = consumables[stock].materials
		textures.append(Style.resource_texture(materials.keys()[0]))
		amounts.append(str(recipe.consumables[stock]))
	for goods in [recipe.outputs,recipe.optional_outputs]:
		for resource in goods:
			textures.append(Style.resource_texture(resource))
			amounts.append(str(goods[resource]))
	check(row.get_child_count() == textures.size() + 1,"Each resource is one term plus a time label")
	for i in textures.size():
		var term: HBoxContainer = row.get_child(i)
		var icons := term.get_children().filter(func(node): return node is TextureRect)
		check(icons.size() == 1 and icons[0].texture == textures[i] and term.get_child(icons[0].get_index()+1).text == amounts[i],"Existing resource icon followed by its quantity")
		check(row.get_global_rect().encloses(term.get_global_rect()) and term.get_children().all(func(node): return node.tooltip_text.is_empty()),"Recipe term fits and has no tooltip")
	var fact := F.widget_text(row)
	check("→" in fact and ("+" in fact) == (recipe.inputs.size()+recipe.consumables.size()>1 or recipe.outputs.size()>1 or recipe.optional_outputs.size()>1),"Visible recipe uses production arrow and addition signs")
	check(row.get_child(-1).text == "· %d мин" % recipe.work_required and ("возможно" in fact) == not recipe.optional_outputs.is_empty(),"Duration remains text and optional outputs stay marked")

func assert_recipe_wrap(world: Node) -> void:
	world._select_building_definition(Definition.for_type(Types.FOOD))
	var row: HFlowContainer = world.game_ui.info_panel.preview._details.get_children().filter(func(node): return node is HFlowContainer).back()
	row.reparent(root,false)
	row.size.x = 108
	await settle()
	check(row.get_line_count() > 1 and row.get_children().all(func(term): return row.get_global_rect().encloses(term.get_global_rect())),"A long recipe wraps between terms without clipping")
	row.free()
	world._cancel_building_placement()

func run() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--shots="): shots = argument.trim_prefix("--shots=")
		if argument.begins_with("--recipe-shots="): recipe_shots = argument.trim_prefix("--recipe-shots=")
	if not shots.is_empty(): DirAccess.make_dir_recursive_absolute(shots)
	if not recipe_shots.is_empty(): DirAccess.make_dir_recursive_absolute(recipe_shots)
	root.size = Vector2i(1920,1080)
	var world = F.create(self)
	world.set_process(false)
	world.set_physics_process(false)
	var ui = world.game_ui
	var panel = ui.info_panel
	var card = panel.building_details
	var tool = world.work_area_tool
	var catalog = world.construction_panel.catalogue
	for type in Types.values():
		if Definition.for_type(type).player_buildable: F.unlock_for_scenario(world,type)
	world.construction_panel.set_collapsed(false)
	catalog.select_category(&"production")
	await assert_layout(world,Vector2i(1600,900))
	await assert_layout(world,Vector2i(1920,1080))
	await capture("01-construction-menu")
	world.construction_panel.set_collapsed(true)
	world.construction_panel.set_collapsed(false)
	check(catalog.category_id==&"production","Reopened catalog remembers the category")
	catalog.select_category(&"extraction")
	await settle()
	F.click(self,catalog.tile_for_type(Types.GATHERER_HUT))
	await settle()
	check(panel._preview_definition.type==Types.GATHERER_HUT and not panel.expanded and panel.preview._compact.visible,"Actual catalog tile opens compact preview")
	check(panel.preview.get_node("Footprint").text == "Размер: " + Preview.format_dimensions(Vector2(panel._preview_definition.footprint_cells) * world.build_grid.CELL_SIZE),"Footprint uses measured metres")
	check(Preview.format_dimensions(Vector2(4.5,3.0))=="4.5 × 3 м","Whole metres omit fractional zero")
	await capture("02-compact-preview")
	catalog.select_category(&"production")
	await settle()
	F.click(self,catalog.tile_for_type(Types.FOOD))
	F.click(self,panel.get_node("Column/Header/Expand"))
	await settle()
	var expanded_size: Vector2 = panel.size
	var footer: Control = panel.get_node("Column/PreviewControls")
	var expanded_text := F.widget_text(panel.preview._details)
	var header: HBoxContainer = panel.get_node("Column/Header")
	check(header.get_node("PreviewTitle").get_global_rect().end.x <= header.get_node("Expand").global_position.x,"Disclosure sits to the right of the preview title")
	var scroll: ScrollContainer = panel.preview.get_parent()
	var first_amount: Label = panel.preview._materials.get_child(0).get_child(2)
	check(first_amount.get_global_rect().end.x <= scroll.get_v_scroll_bar().global_position.x and first_amount.text=="4","Material amounts fit before the scrollbar")
	check(panel.expanded and expanded_size==Vector2(320,568) and "Рецепты" in expanded_text and "Повар" in expanded_text and "Носильщик" in expanded_text,"Fixed expanded recipe and job card")
	check(is_equal_approx(footer.get_global_rect().end.y,panel.get_global_rect().end.y-10.0) or footer.get_global_rect().end.y > panel.get_global_rect().end.y-22.0,"Control instructions remain at the bottom")
	await capture("03-production-preview")
	catalog.select_category(&"settlement")
	await settle()
	F.click(self,catalog.tile_for_type(Types.HOME))
	await settle()
	expanded_text = F.widget_text(panel.preview._details)
	check(panel.size==expanded_size and "Жильцы" in expanded_text and "Хозяйства" in expanded_text and "Рецепты" not in expanded_text,"Housing panel remains fixed with relevant facts")
	await capture("04-housing-preview")
	world._cancel_active_world_tool()
	catalog.select_category(&"extraction")
	await settle()
	F.click(self,catalog.tile_for_type(Types.LUMBERJACK_HUT))
	var camera = world.get_node("World/Camera3D")
	var woods: Vector3 = C.to_world(world.trees[0].position)
	world._focus_work_area(C.to_sim(woods+Vector3(8,0,7)),false)
	camera.set_zoom_distance(80.0)
	world.placement.update_world_position(woods+Vector3(4,0,3))
	world._refresh_building_placement()
	await settle()
	check(world.placement_work_area.visible and not world.placement_work_area._points.is_empty(),"Extraction preview marks trees from the real world")
	await capture("05-placement-area")
	world._cancel_active_world_tool()

	world._select_building_definition(Definition.for_type(Types.HOME))
	world.placement.update_world_position(C.to_world(world.warehouse_data.position))
	world._focus_work_area(world.warehouse_data.position,false)
	world._refresh_building_placement()
	await settle()
	var hint: Control = world.building_ghost._hint
	check(hint.visible and world.building_ghost._hint_text.text == world.placement.validation_reason() and not hint.get_global_rect().intersects(panel.get_global_rect()),"Only the real rejection is shown by the ghost outside the card")
	world._cancel_active_world_tool()
	check(not hint.visible,"Cancelling placement hides the rejection")
	var hut = F.building(world,Types.LUMBERJACK_HUT,Vector3(-24,0,-20))
	var quarry = F.building(world,Types.QUARRY,Vector3(26,0,-20))
	var standard: RefCounted = world.player_control.get_building_work_area(hut.id)
	world._view_registered_building(hut.id)
	panel.select_tab(&"info")
	world._focus_work_area(standard.center,false)
	await settle()
	F.click(self,card.edit_area_button)
	await settle()
	check(tool.active() and panel.active_tab==&"edit" and tool.preview != standard.region and tool.preview.same_cells(standard.region),"Click edits an independent copy of the default area")
	check(tool.draft_name=="Область: "+hut.proper_name and world.work_areas.all().is_empty(),"Draft starts with the proper name; registry is untouched")
	world.construction_panel.set_collapsed(true)
	await capture("06-standard-area-editor")
	tool.rename_draft("Черновик")
	world._request_close_work_area()
	check(panel.area_details.confirming_discard(),"Dirty draft uses existing discard confirmation")
	world._discard_work_area()
	check(world.work_areas.all().is_empty() and hut.work_area_override_id.is_empty() and world.resident_selection.selected_building == hut,"Cancel returns to building and discards the draft")
	await settle()
	F.click(self,card.edit_area_button)
	tool.rename_draft("Общая роща")
	tool.choose_color(3)
	var cut: Array = tool.preview.cells.duplicate()
	cut.pop_back()
	tool._accept(cut)
	check(world.player_control.get_building_work_area(hut.id)==standard and world.work_areas.all().is_empty(),"Draft geometry does not change live work")
	world._confirm_work_area()
	var custom = world.work_areas.get_area(hut.work_area_override_id)
	check(custom != null and custom.region.cells.size()==3599 and custom.display_name=="Общая роща" and custom.color_index==3,"Save creates and assigns the edited area")
	var pc = world.player_control
	check(pc.assign_building_work_area(quarry.id,custom.id),"A second building can share the new area")
	var resident = world.residents[0]
	pc.assign_profession(resident.id,Profession.LUMBERJACK)
	check(pc.assign_work_area(resident.id,custom.id),"A resident can share the same area")
	await settle()
	F.click(self,card.edit_area_button)
	check(tool.edited_area==custom,"Building opens the assigned original area")
	tool.rename_draft("Единая роща")
	tool._accept(cut.slice(0,cut.size()-1))
	world._confirm_work_area()
	check(world.work_areas.all()==[custom] and world.work_areas.get_area(resident.work_area_id)==custom and pc.get_building_work_area(hut.id)==custom and pc.get_building_work_area(quarry.id)==custom and custom.region.cells.size()==3598,"Shared changes preserve identity and assignments")
	world._view_registered_building(hut.id)
	panel.select_tab(&"info")
	await settle()
	F.click(self,card.reset_area_button)
	check(pc.get_building_work_area(hut.id)==standard and world.work_areas.get_area(custom.id)==custom,"Reset restores standard geometry and keeps shared area")
	check(world.change_construction_direction(quarry.id,true),"Canonical demolition accepted")
	quarry.construction_progress = 0
	world._poll_building_work()
	check(quarry.state==B.State.REMOVED and world.work_areas.get_area(custom.id)==custom and resident.work_area_id==custom.id,"Demolition leaves the registered area and its other user intact")

	world._view_registered_building(hut.id)
	panel.select_tab(&"info")
	await settle()
	F.click(self,card.edit_area_button)
	pc.assign_building_work_area(hut.id,custom.id)
	world._confirm_work_area()
	check(world.work_areas.all()==[custom] and pc.get_building_work_area(hut.id)==custom,"A conflicting assignment is preserved and draft save creates no duplicate")
	world._cancel_work_area()
	await assert_recipe_rows(world)
	await assert_recipe_wrap(world)
	world.free()
	print("Construction preview and editor: %d checks, %d failures" % [checks,failures])
	quit(int(failures>0))
