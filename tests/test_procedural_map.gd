extends SceneTree

const Generator = preload("res://scripts/map_generator.gd")
const Profile = preload("res://scripts/map_generation_profile.gd")
const Map = preload("res://scripts/generated_map.gd")
const Grid = preload("res://scripts/build_grid.gd")
const Definition = preload("res://scripts/building_definition.gd")
const Type = preload("res://scripts/building_type.gd").Type
const Resources = preload("res://scripts/resource_type.gd").Type
const Coordinates = preload("res://scripts/world_3d/world_coordinates.gd")
const Foundation = preload("res://scripts/world_3d/camp_foundation.gd")
const Balance = preload("res://scripts/balance_config.gd")
const Clock = preload("res://scripts/game_time.gd")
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
		check(between(map.forest_groups.size(),profile.forest_groups) and map.forest_groups.all(func(group):return between(group.size(),profile.trees_per_forest)),"Forest distribution within authored ranges")
		check(between(map.lone_trees.size(),profile.lone_trees) and between(map.stone_groups.size(),profile.stone_groups) and map.stone_groups.all(func(group):return between(group.size(),profile.stones_per_group)),"Single trees and groups of deposits")
		check(between(map.clay.size(),profile.clay_deposits),"Five to eight clay deposits")
		check(between(map.mycelium_groups.size(),profile.mycelium_groups) and map.mycelium_groups.all(func(group):return between(group.size(),profile.mycelium_cells) and group.filter(func(cell):return cell in map.mushrooms).size()>=2),"Each mycelium group has ready mushrooms")
		check(between(map.herds.size(),profile.sheep_herds) and map.herds.all(func(herd):return between(herd.cells.size(),profile.sheep_per_herd)),"Sheep occur in open herds")
		validate_positions(map)
	check(signatures.size()==seed_values.size(),"Different seeds produce different maps")
	var first := generator.generate(104729,profile,footprint)
	var second := generator.generate(104729,profile,footprint)
	check(first!=null and second!=null and first.signature()==second.signature() and first.attempt==second.attempt,"Same seed reproduces every generated layer and retry")
	var streams := {}
	for stage in ["landscape","resources","objects","animals","grass","residents"]:
		streams[Generator.stage_seed(104729,0,stage)]=true
	check(streams.size()==6,"Stages own independent RNG sequences")
	profile.size_metres = Vector2i(96,144)
	var rectangle := generator.generate(104729,profile,footprint)
	check(rectangle!=null and rectangle.bounds.size==Vector2(96,144) and rectangle.size==Vector2i(192,288),"Non-square profile keeps the same resolution")
	profile.size_metres = Vector2i(4,4)
	check(generator.generate(104729,profile,footprint)==null,"Invalid dimensions fail before sampling")
	print("MAP_STAT ",JSON.stringify({"seeds":seed_values.size(),"signatures":signatures.size(),"attempts":attempts,"elapsed_us":Time.get_ticks_usec()-started_at}))

func validate_positions(map: Map) -> void:
	var resources := [map.tree_cells(),map.stone_cells(),map.clay,map.mushrooms]
	for cells in resources:
		check(cells.any(func(cell):return map.bank_at(cell)==Map.Bank.SMALL) and cells.any(func(cell):return map.bank_at(cell)==Map.Bank.LARGE),"Resources on both banks")
	var solids := []
	for cell in map.tree_cells(): solids.append([cell,Balance.TREE_PHYSICAL_RADIUS])
	for cell in map.stone_cells()+map.clay: solids.append([cell,Balance.ROCK_PHYSICAL_RADIUS])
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
	world.map_seed=104729
	world.map_profile=Profile.new()
	world.map_profile.transition_seconds=0.05
	root.add_child(world)
	world.game_logger.console_enabled=false
	var map: Map=world.generated_map
	check(map!=null and paused and not world.ready_for_play and world.residents.is_empty(),"Ship scene allows paused inspection with no settlement")
	if map==null: world.free(); return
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
	var point := Vector3.INF
	var cleared: Dictionary={}
	for tree in world.trees:
		var candidate := Coordinates.to_world(tree.position)
		var proposal: Dictionary=world.foundation._site(candidate)
		if not proposal.has("error") and not proposal.cleared.is_empty():
			point=proposal.center; cleared=proposal.cleared; break
	check(point.is_finite(),"At least one legal camp contains trees")
	if not point.is_finite(): world.free(); return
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
	check(world.foundation.state==Foundation.State.SETTLING or world.ready_for_play,"A real left-click starts camp setup")
	check(not world.foundation.confirm(point),"A second confirmation cannot re-found the camp")
	await create_timer(0.15,true,false,true).timeout
	check(world.ready_for_play and not paused and world.residents.size()==6 and world.residents.all(func(person):return person.is_adult()),"Transition ends with six adults and simulation running")
	check(world.game_time.total_minutes>=before+2*Clock.MINUTES_PER_DAY and world.game_time.total_minutes<before+2*Clock.MINUTES_PER_DAY+10,"The calendar advances two days without running a settlement")
	check(world.game_ui.info_panel.day_summary.text.begins_with("День 3"),"The HUD shows the founding date before the first simulation tick")
	var center: RefCounted=world.warehouse_data
	check(center!=null and center.is_built() and world.player_control.get_building(&"town_center")==center,"Only one built Town Center enters ordinary registries")
	if center==null: world.free();return
	var expected := Foundation.supply_amounts(world.map_profile.starting_food)
	for resource in expected:
		check(center.resources.get_amount(resource)==expected[resource],"Receives exact authored materials and food, without clearing yield")
	for id in cleared:
		check(not world.tree_views.has(id) and world.trees.all(func(tree):return tree.id!=id),"Cleared tree releases view, traversal and identity")
	var start: Vector3=world.resident_runtimes[0].view.global_position
	check(not world.navigation.can_reach_point(start,wrong_bank),"No path crosses the river without a bridge")
	var bank := false
	for source in world.water_sources.banks.values():
		var destination: Variant=world.water_sources.point(source)
		if destination is Vector2 and world.navigation.can_reach_point(start,Coordinates.to_world(destination)): bank=true;break
	check(bank,"Existing water access indexes the generated banks")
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
	world.free()
	await process_frame
	var old: Node=load("res://scenes/main_3d.tscn").instantiate()
	root.add_child(old)
	check(old.generated_map==null and old.ready_for_play and old.residents.size()==4 and old.navigation.bounds==Rect2(-64,-40,128,80),"Authored test map is still directly playable")
	old.free()
