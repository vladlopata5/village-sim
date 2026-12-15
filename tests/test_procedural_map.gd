extends SceneTree

const Generator = preload("res://scripts/map_generator.gd")
const Profile = preload("res://scripts/map_generation_profile.gd")
const Properties = preload("res://scripts/map_terrain_properties.gd")
const Map = preload("res://scripts/generated_map.gd")
const Grid = preload("res://scripts/build_grid.gd")
const Definition = preload("res://scripts/building_definition.gd")
const Type = preload("res://scripts/building_type.gd").Type
const Resources = preload("res://scripts/resource_type.gd").Type
const Coordinates = preload("res://scripts/world_3d/world_coordinates.gd")
const Foundation = preload("res://scripts/world_3d/camp_foundation.gd")
const Balance = preload("res://scripts/balance_config.gd")
const TreeData = preload("res://scripts/tree_data.gd")
var checks := 0
var failures := 0

func _initialize() -> void: call_deferred("run")
func check(ok: bool, message: String) -> void:
	checks+=1
	if not ok:
		failures+=1
		push_error(message)

func run() -> void:
	seeds()
	terrain_properties()
	await playing()
	print("Procedural map: %d checks, %d failures" % [checks,failures])
	quit(int(failures>0))

func between(value: int, bounds: Vector2i) -> bool: return value>=bounds.x and value<=bounds.y

func seeds() -> void:
	var profile := Profile.new()
	var generator := Generator.new()
	var footprint: Vector2i = Definition.for_type(Type.TOWN_CENTER).footprint_cells
	var signatures := {}
	var attempts := 0
	var unoccupied_river_patches := 0
	var started_at := Time.get_ticks_usec()
	var seed_values := Array(range(22))+[-81,104729]
	for seed_value in seed_values:
		var map := generator.generate(seed_value,profile,footprint)
		check(map!=null,"Standard seed %d produces a validated map" % seed_value)
		if map==null: continue
		attempts+=map.attempt+1
		signatures[map.signature()]=true
		check(map.bounds.size == Vector2(128,128) and map.size==Vector2i(256,256),"Standard uses 128 m and 0.5 m cells")
		check(map.water.size()>1000 and map.channel.size()==256 and not map.sand.is_empty() and not map.dirt.is_empty(),"River crosses the map, with sand and open ground")
		var cells_left := 0
		var cells_right := 0
		var covered := {}
		for span in map.channel:
			covered[span.y-span.x]=true
			cells_left+=span.x
			cells_right+=256-span.y
		var fraction := float(cells_left if map.large_on_low_side else cells_right)/float(cells_left+cells_right)
		check(fraction>=0.65 and fraction<=0.75 and covered.size()>1 and covered.keys().all(func(width):return width>=6 and width<=12),"Connected river has varied 3–6 m widths and a large bank near 70 percent")
		check(map.camp_sites.size()==profile.min_camp_sites,"Several validated camp areas")
		validate_group_sizes(map,profile)
		check(map.clay_cells().all(func(cell):return cell in map.dirt), "Clay is placed only on DIRT")
		check(map.clay_groups.all(func(group):return group.all(func(cell):return Vector2(cell-group[0]).length()*Grid.CELL_SIZE<=2.5)), "Each clay group is compact")
		var dirt_patches := generator._dirt_patches(map)
		unoccupied_river_patches += validate_river_dirt(map,dirt_patches)
		check(dirt_patches.any(func(patch):return not map.clay_cells().any(func(cell):return cell in patch)), "Some dirt patches remain without clay")
		validate_positions(map)
	check(signatures.size()==seed_values.size(),"Different seeds produce different maps")
	check(unoccupied_river_patches>0,"Exposed riverbank patches can remain without clay")
	var first := generator.generate(104729,profile,footprint)
	var second := generator.generate(104729,profile,footprint)
	check(first!=null and second!=null and first.signature()==second.signature() and first.attempt==second.attempt,"Same seed reproduces every generated layer and retry")
	var stages := ["landscape","dirt","river_dirt","forest","scattered_trees","stone","clay","fungi","animals","grass","residents"]
	var streams := {}
	for stage in stages:
		streams[Generator.stage_seed(104729,0,stage)]=true
	check(streams.size()==stages.size(),"Stages own independent RNG sequences")
	var resource_counts := []
	for size in [Vector2i(64,64),Vector2i(96,144),Vector2i(256,256)]:
		profile.size_metres = size
		var map := generator.generate(104729,profile,footprint)
		check(map!=null and map.size==size*2,"All configured sizes keep the same resolution and validate")
		if map==null: continue
		validate_group_sizes(map,profile)
		validate_river_dirt(map,generator._dirt_patches(map))
		resource_counts.append([map.tree_cells().size(),map.stone_cells().size(),map.mycelium_groups.size()])
	if resource_counts.size()==3:
		for index in 3:
			check(resource_counts[2][index]>3*resource_counts[0][index],"Larger maps add sites without enlarging groups")
	profile.size_metres = Vector2i(4,4)
	check(generator.generate(104729,profile,footprint)==null,"Invalid dimensions fail before sampling")
	print("MAP_STAT ",JSON.stringify({"seeds":seed_values.size(),"signatures":signatures.size(),"attempts":attempts,"elapsed_us":Time.get_ticks_usec()-started_at}))

func validate_river_dirt(map: Map, dirt_patches: Array[Array]) -> int:
	var water := {}
	for cell in map.water: water[cell] = true
	var sand := {}
	for cell in map.sand: sand[cell] = true
	var clay := map.clay_cells()
	var irregular_banks := {}
	var empty := 0
	var disjoint := true
	for patch in dirt_patches:
		var touches := false
		var row_widths := {}
		for cell: Vector2i in patch:
			disjoint = disjoint and not sand.has(cell) and not water.has(cell)
			for offset in [Vector2i.LEFT,Vector2i.RIGHT,Vector2i.UP,Vector2i.DOWN]:
				touches = touches or water.has(cell+offset)
			var along := cell.y if map.vertical else cell.x
			row_widths[along] = row_widths.get(along,0)+1
		if not touches: continue
		if row_widths.values().min()!=row_widths.values().max():
			irregular_banks[map.bank_at(patch[0])] = true
		if not clay.any(func(cell):return cell in patch): empty += 1
	check(irregular_banks.has(Map.Bank.LARGE) and irregular_banks.has(Map.Bank.SMALL),"Irregular DIRT directly adjoins the river on both banks")
	check(disjoint,"River dirt does not erase or overlap sand or water")
	return empty

func validate_group_sizes(map: Map, profile: Profile) -> void:
	check(not map.forest_groups.is_empty() and map.forest_groups.all(func(group):return between(group.size(),profile.trees_per_forest)),"Forest sizes stay within local ranges")
	check(not map.stone_groups.is_empty() and map.stone_groups.all(func(group):return between(group.size(),profile.stones_per_group)),"Stone sizes stay within local ranges")
	check(not map.clay_groups.is_empty() and map.clay_groups.all(func(group):return group.size() in range(1,5)),"Clay forms groups of one to four deposits")
	check(not map.mycelium_groups.is_empty() and map.mycelium_groups.all(func(group):return between(group.size(),profile.mycelium_cells) and group.filter(func(cell):return cell in map.mushrooms).size()>=2),"Mycelium groups keep local sizes and ready mushrooms")
	check(not map.herds.is_empty() and map.herds.all(func(herd):return between(herd.cells.size(),profile.sheep_per_herd)),"Herd sizes stay within local ranges")

func terrain_properties() -> void:
	var profile := Profile.new()
	var small := Map.new(Vector2i(64,64),91,0)
	var large := Map.new(Vector2i(256,256),91,0)
	var fields := Properties.new(91,profile.terrain_wavelengths)
	var repeat := Properties.new(91,profile.terrain_wavelengths)
	var other_seed := Properties.new(92,profile.terrain_wavelengths)
	var point := Generator.world_point(small,Vector2i(72,52))
	var same_point := Generator.world_point(large,Vector2i(264,244))
	check(point==same_point and fields.forest(point)==repeat.forest(same_point) and fields.stone(point)==repeat.stone(same_point),"Fixed world coordinates preserve noise across map sizes")
	check(fields.forest(point)!=fields.stone(point) and fields.forest(point)!=other_seed.forest(point),"Terrain layers have separate seeds")
	check(fields.moisture(point,1.0)>fields.moisture(point,35.0),"A river raises the independently seeded moisture field")
	var river := Map.new(Vector2i(48,48),91,0)
	river.vertical = true
	river.large_on_low_side = true
	river.channel.resize(river.size.y)
	river.channel.fill(Vector2i(64,72))
	var shore: Array[Vector2i] = []
	var inland: Array[Vector2i] = []
	for y in range(36,41):
		for x in range(59,64): shore.append(Vector2i(x,y))
		for x in range(12,17): inland.append(Vector2i(x,y))
	var generator := Generator.new()
	var wet := generator._clay_patch(river,shore,fields,{},1.0)
	var dry := generator._clay_patch(river,inland,fields,{},1.0)
	check(not wet.is_empty() and not dry.is_empty() and wet.shore and not dry.shore and wet.quality>dry.quality,"Clay scores favor moist cells while dry patches remain eligible")

func seed_selection(world: Node) -> void:
	check(world._resolve_map_seed([])!=world._resolve_map_seed([]),"An unset seed is chosen afresh")
	check(world._resolve_map_seed(["--map-seed=0"])==0,"Zero is an explicit command-line seed")
	world.map_seed=-81
	check(world._resolve_map_seed(["--map-seed=invalid"])==-81,"An explicitly assigned seed is preserved")
	check(world._resolve_map_seed(["--map-seed=130363"])==130363,"A valid command-line seed overrides the scene")

func validate_positions(map: Map) -> void:
	var resources := [map.tree_cells(),map.stone_cells(),map.clay_cells(),map.mushrooms]
	for cells in resources:
		check(cells.any(func(cell):return map.bank_at(cell)==Map.Bank.SMALL) and cells.any(func(cell):return map.bank_at(cell)==Map.Bank.LARGE),"Resources on both banks")
	var solids := []
	for cell in map.tree_cells(): solids.append([cell,Balance.TREE_PHYSICAL_RADIUS])
	for cell in map.stone_cells()+map.clay_cells(): solids.append([cell,Balance.ROCK_PHYSICAL_RADIUS])
	for herd in map.herds:
		for cell in herd.cells:
			check(cell not in map.sand and cell not in map.dirt,"Sheep stand on grass")
			solids.append([cell,Balance.SHEEP_NAV_RADIUS])
	var dry := true
	var overlap := false
	for i in solids.size():
		dry = dry and map.bank_at(solids[i][0])!=Map.Bank.WATER
		for j in range(i):
			if Vector2(solids[i][0]).distance_to(Vector2(solids[j][0]))*Grid.CELL_SIZE < solids[i][1]+solids[j][1]:
				overlap=true; break
	check(dry and not overlap,"Generated objects are separate and on land")

func playing() -> void:
	var world: Node = load("res://scenes/procedural_main_3d.tscn").instantiate()
	seed_selection(world)
	world.map_seed=104729
	world.map_profile=Profile.new()
	world.map_profile.transition_seconds=0.35
	root.add_child(world)
	world.game_logger.console_enabled=false
	var map: Map=world.generated_map
	check(map!=null and paused and not world.ready_for_play and world.residents.is_empty(),"Ship scene allows paused inspection with no settlement")
	if map==null: world.free(); return
	check(map.seed_value==104729,"The procedural scene uses the explicit seed")
	world.game_time.set_process(false)
	var ticks: Array[int] = []
	world.game_time.minute_changed.connect(func(minute: int): ticks.append(minute))
	check(world.build_grid.bounds==map.bounds and world.navigation.bounds==map.bounds and world.entrance_zones.bounds==map.bounds and world.roads.geometry.bounds==map.bounds and world.ground_resources._grid.bounds==map.bounds,"Geometry systems share the generated bounds")
	check(world.field.playable_bounds.size==Vector2(3200,3200) and world.get_node("World/Ground/Mesh").mesh.size==map.bounds.size and world.get_node("World/Ground/Collision").shape.size.z==128,"Wandering, floor and ground ray geometry agree")
	var before: int=world.game_time.total_minutes
	await process_frame
	check(world.game_time.total_minutes==before,"Inspection does not tick time")
	var water: Vector3=world.build_grid.cell_to_world(map.water[map.water.size()>>1])
	check(not world.foundation.confirm(water) and not world.navigation.is_world_walkable(water),"Water prevents camp placement and walking")
	var rock: RefCounted=world.rocks.filter(func(row):return map.bank_at(world.build_grid.world_to_cell(Coordinates.to_world(row.position)))==Map.Bank.LARGE)[0]
	check(not world.foundation.confirm(Coordinates.to_world(rock.position)),"Stone blocks founding")
	var small := Vector2i.ZERO
	for cell in map.tree_cells():
		if map.bank_at(cell)==Map.Bank.SMALL: small=cell; break
	var wrong_bank: Vector3=world.build_grid.cell_to_world(small)
	check(not world.foundation.confirm(wrong_bank),"Small bank blocks founding")
	var footprint: Vector2i = Definition.for_type(Type.TOWN_CENTER).footprint_cells
	var point: Vector3 = world.build_grid.snap(world.build_grid.cell_to_world(map.camp_sites[0].get_center()),footprint)
	var edge := point-Vector3.RIGHT*float(footprint.x)*Grid.CELL_SIZE*0.5
	var offsets := {&"inside":0.8,&"clearance":-1.5,&"outside":-2.8}
	for id in offsets:
		world._register_tree(TreeData.new(id,Coordinates.to_sim(edge+Vector3.RIGHT*float(offsets[id]))))
	var proposal: Dictionary = world.foundation._site(point)
	check(not proposal.has("error"),"The camp can be founded amid trees")
	if proposal.has("error"): world.free(); return
	var cleared: Dictionary = proposal.cleared
	check(is_equal_approx(world.map_profile.camp_clearance_metres,2.0) and cleared.has(&"inside") and cleared.has(&"clearance") and not cleared.has(&"outside"),"The default clearance removes the footprint and the surrounding two metres")
	world.map_profile.camp_clearance_metres=0.5
	var custom: Dictionary = world.foundation._site(point).get("cleared",{})
	check(custom.has(&"inside") and not custom.has(&"clearance"),"The map profile controls the width of clearance")
	world.map_profile.camp_clearance_metres=2.0
	var camera: Camera3D=world.get_node("World/Camera3D")
	camera.global_position += point-camera.get_focus_position()
	await physics_frame
	await physics_frame
	var event := InputEventMouseButton.new()
	event.button_index=MOUSE_BUTTON_LEFT
	event.position=camera.unproject_position(point)
	event.pressed=true
	root.push_input(event,true)
	await physics_frame
	await physics_frame
	check(world.foundation.state==Foundation.State.SETTLING and paused and world.residents.is_empty(),"A real left-click begins the visual transition while the simulation is paused")
	check(not world.foundation.confirm(point),"A second confirmation cannot re-found the camp")
	world.game_time.advance(120.0)
	check(world.game_time.total_minutes==before and ticks.is_empty(),"The clock emits no simulation ticks during the transition")
	await create_timer(0.4,true,false,true).timeout
	check(world.ready_for_play and not paused and world.residents.size()==6 and world.residents.all(func(person):return person.is_adult()),"Transition ends with six adults and simulation running")
	check(world.game_time.total_minutes==before and ticks.is_empty(),"Founding leaves the calendar and simulation at their initial time")
	check(world.game_time.get_day()==1 and world.game_ui.info_panel.day_summary.text.begins_with("День 1"),"Ordinary play starts on the first day")
	var center: RefCounted=world.warehouse_data
	check(center!=null and center.is_built() and world.player_control.get_building(&"town_center")==center,"Only one built Town Center enters ordinary registries")
	if center==null: world.free();return
	check(center.display_name.begins_with("Стартовый лагерь I «") and not center.proper_name.is_empty(),"Founding names the same starting building in the settlement registry")
	var expected := Foundation.supply_amounts(world.map_profile.starting_food)
	for resource in expected:
		check(center.resources.get_amount(resource)==expected[resource],"Receives exact authored materials and food, without clearing yield")
	for id in cleared:
		check(not world.tree_views.has(id) and not world.navigation._traversal_sources.has(id) and not world.runtime_placement_blockers.has_blocker(id) and world.trees.all(func(tree):return tree.id!=id),"Cleared trees leave the view, navigation and obstacle registries")
	check(world.tree_views.has(&"outside") and world.runtime_placement_blockers.has_blocker(&"outside"),"The tree beyond the clearance remains")
	check(world.ground_resources.drops.all(func(drop):return drop.resource_type!=Resources.LOG),"Clearing leaves no logs on the ground")
	var start: Vector3=world.resident_runtimes[0].view.global_position
	check(not world.navigation.can_reach_point(start,wrong_bank),"No path crosses the river without a bridge")
	var bank := false
	for source in world.water_sources.banks.values():
		var destination: Variant=world.water_sources.point(source)
		if destination is Vector2 and world.navigation.can_reach_point(start,Coordinates.to_world(destination)): bank=true;break
	check(bank,"Existing water access indexes the generated banks")
	var clay_on_dirt := 0
	var reachable_clay := false
	for deposit in world.rocks:
		if deposit.resource_type != Resources.CLAY: continue
		var cell: Vector2i = world.build_grid.world_to_cell(Coordinates.to_world(deposit.position))
		if world.farm_fields.terrain(cell)==world.farm_fields.Terrain.DIRT: clay_on_dirt+=1
		if map.bank_at(cell)==Map.Bank.LARGE and world.rock_locations.resolve(deposit,Coordinates.to_sim(start)) is Vector2:
			reachable_clay=true
	check(clay_on_dirt==map.clay_cells().size() and reachable_clay,"Main3D registers clay on dirt and preserves access to a deposit from the camp")
	var reachable: Variant=world.rock_locations.resolve(rock,Coordinates.to_sim(start))
	check(reachable is Vector2,"Real mining access resolves a generated deposit")
	if reachable is Vector2:
		check(rock.claim(&"test_miner"),"Generated rock can be claimed")
		var receipt: int=rock.add_work(&"test_miner",rock.work_required)
		var result: Dictionary=world._complete_rock_cycle(rock,receipt,reachable)
		check(not result.is_empty(),"Completed mining creates a standard ground resource")
	var kitchen: Definition = Definition.for_type(Type.FOOD)
	world._select_building_definition(kitchen)
	var site: RefCounted
	for offset in [Vector3(13,0,0),Vector3(-13,0,0),Vector3(0,0,13),Vector3(0,0,-13),Vector3(8,0,9),Vector3(-8,0,9)]:
		world.placement.update_world_position(point+offset)
		if world.placement.can_place():
			site=world._confirm_building_placement(); break
	check(site!=null and world.build_grid.occupied_cells(site.id).size()>0,"Normal construction creates a footprint on procedural terrain")
	world.game_time.advance(2.0)
	check(ticks==[before+1,before+2],"Normal simulation ticks resume after founding")
	world.free()
	await process_frame
	var old: Node=load("res://scenes/main_3d.tscn").instantiate()
	root.add_child(old)
	check(old.generated_map==null and old.ready_for_play and old.residents.size()==4 and old.navigation.bounds==Rect2(-64,-40,128,80),"Authored test map is still directly playable")
	old.free()
