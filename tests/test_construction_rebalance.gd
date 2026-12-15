extends "res://tests/test_staged_builder.gd"
const AreaFixture = preload("res://tests/work_area_fixture.gd")
class NoGrain extends RefCounted:
	func randf() -> float:return 0.99 # Straw/transport scenario excludes discovery rewards.
const Expected=preload("res://tests/construction_recipe_expectations.gd")
const Coord=preload("res://scripts/world_3d/world_coordinates.gd")
const Layouts=preload("res://scripts/world_3d/building_layouts_3d.gd")
const Slot=preload("res://scripts/world_3d/building_slot_3d.gd")
const Skill=preload("res://scripts/skill_type.gd").Type
func definitions() -> void:
	var times: Dictionary={T.HOME:180,T.FOOD:240,T.STORAGE:240,T.GATHERER_HUT:180,T.LUMBERJACK_HUT:180,T.SAWMILL:240,T.QUARRY:180,T.SHEPHERD_HUT:180,T.WEAVER_WORKSHOP:180,T.TAILOR_WORKSHOP:240,T.FARM:240,T.WINDMILL:180,T.WELL:120,T.CLAY_HUT:180,T.POTTERY_WORKSHOP:180,T.STONEMASON_WORKSHOP:180,T.GAZEBO:120,T.FLOWERBED:30,T.DINING_HALL:240,T.BENCH:30}
	check(Expected.COSTS.size()==20,"All20 buildable types have approved independent recipes")
	for type in Expected.COSTS:
		var definition=D.for_type(type)
		check(definition.construction_requirements==Expected.COSTS[type] and definition.validate_construction_stages(),"Exact approved quantities, all stages balance")
		check(definition.construction_work_required==times[type] and definition.max_builders==2,"Work volumes and builder counts unchanged")
		var count:=1 if type in [T.FLOWERBED,T.BENCH] else 2 if type==T.GAZEBO else 3
		check(definition.construction_stages.size()==count,"Approved variable stage count")
		var instance=B.new(&"probe",definition,Vector2.ZERO,B.State.UNDER_CONSTRUCTION)
		for stage in definition.construction_stages:
			for resource in stage.materials: check(instance.add_delivered_material(resource,stage.materials[resource]),"Current stage accepts exact approved supply")
			check(instance.add_construction_work(stage.work_minutes),"Every step, including empty, requires actual work")
		check(instance.can_complete_construction() and instance.construction_delivered==Expected.COSTS[type],"Each resource counted once and full work ends building")
	for type in [T.HOME,T.FOOD,T.LUMBERJACK_HUT]:
		var definition=D.for_type(type); var plan=definition.upgrades[0]
		var cost: Dictionary={R.LOG:4,R.PLANK:6,R.BRICK:4} if type==T.HOME else {R.LOG:4,R.PLANK:6,R.STONE_BRICK:2}
		check(plan.construction_requirements==cost and plan.is_valid() and plan.construction_work_required==180 and plan.construction_stages.size()==3 and plan.max_builders==2,"Exact three upgrade recipes and unchanged work")
	var town=D.for_type(T.TOWN_CENTER)
	check(town.construction_requirements.is_empty() and town.construction_work_required==240 and not town.player_buildable,"Town Center unchanged")
	for type in [T.GATHERER_HUT,T.LUMBERJACK_HUT,T.CLAY_HUT,T.QUARRY,T.SHEPHERD_HUT]:
		var definition=D.for_type(type); var layout=Layouts.create(definition)
		check(definition.footprint_cells==(Vector2i(12,8) if type==T.SHEPHERD_HUT else Vector2i(8,6)) and Layouts.validate(layout,definition),"Approved footprint and authored slot geometry")
		layout.free()
func small_buildings() -> void:
	for type in [T.GAZEBO,T.FLOWERBED]:
		var world=F.create(self); var site=place(world,type,Vector3(-12,0,16))
		supply(world,site); var actors=workers(world)
		world.game_time.set_speed(20); await drive(world,site,actors)
		check(site.is_built() and site.construction_delivered==Expected.COSTS[type],"One/two-stage objects complete through real builders and deliveries")
		world.free(); await process_frame
func empty_excavation() -> void:
	var world=F.create(self); var site=place(world,T.WELL,Vector3(-12,0,16))
	world.game_time.set_speed(1)
	var actor=workers(world,1)[0]
	check(world.warehouse_data.resources.get_amount(R.LOG)==0 and world.warehouse_data.resources.get_amount(R.STONE)==0,"No materials are supplied to excavation fixture")
	check(site.current_construction_stage().materials.is_empty() and site.ready_for_structural_work() and world._request_work(actor),"Empty-material first step is ordinary available builder work")
	for step in 20000:
		actor.view._physics_process(.05)
		if actor.builder.phase==BuildPhase.BUILDING:break
	check(actor.builder.phase==BuildPhase.BUILDING,"Builder physically reaches excavation")
	world.game_time.advance(59)
	check(site.construction_progress==59 and site.construction_stage_index()==0 and site.construction_delivered.values().all(func(q):return q==0),"59-minute excavation remains unfinished without any delivered material")
	world.game_time.advance(1)
	check(site.construction_progress==60 and site.construction_stage_index()==1 and site.construction_delivered.values().all(func(q):return q==0) and not site.ready_for_structural_work(),"Minute60 ends excavation, then real stone blocks further work")
	check(actor.data.get_skill_xp(Skill.CONSTRUCTION)==20,"Empty-material work retains60-person-minute XP rule")
	world.free(); await process_frame
func map_and_clay() -> void:
	var world=F.create(self,true); var river: Array=world.test_river_cells()
	check(not river.is_empty() and not world.water_sources.candidates().is_empty(),"Authored river creates existing water/bank sources")
	for cell in river:
		check(world.farm_fields.terrain(cell)==world.farm_fields.Terrain.WATER and not world.navigation.is_cell_walkable(cell),"Every river cell is WATER and impassable")
		check(not world.natural_grass.has_grass(cell) and not world.build_grid.validation_reason([cell]).is_empty(),"Water has no harvestable grass and rejects buildings")
		check(world.build_grid.occupant(cell).is_empty() and not world.runtime_placement_blockers.static_cell_occupied(cell,world.build_grid),"River does not replace a building or natural obstacle")
	var deposits: Array=world.rocks.filter(func(rock):return String(rock.id).begins_with("starter_clay_"))
	check(deposits.size()==3 and deposits.reduce(func(total,deposit):return total+deposit.stock,0)==30,"Three ordinary clay deposits supply30 units on normal startup")
	var actor=world.resident_runtimes[0]; var origin: Vector2=actor.view.get_sim_position()
	for deposit in deposits:
		check(deposit.resource_type==R.CLAY and world.rock_locations.resolve(deposit,origin) is Vector2,"Every clay deposit is reachable from the settlement")
	check(world.rock_locations.resolve(world.rocks[0],origin) is Vector2 and world.tree_locations.resolve(world.trees[0],origin) is Vector2,"Stone and forest remain reachable")
	world.debug_spawn=null # Prove the extraction below has no debug dependency.
	var area=AreaFixture.create(world.work_areas, deposits[0].position,Coord.length_to_sim(12))
	check(world.player_control.assign_profession(actor.data.id,P.CLAY_DIGGER) and world.player_control.assign_work_area(actor.data.id,area.id),"Ordinary free clay assignment through existing API")
	var miner=actor.get_node("Miner")
	check(miner.has_work() and miner.request_work(),"Actual clay job starts without F10")
	var source=miner.rock; var old_stock: int=source.stock
	for step in 20000:
		actor.view._physics_process(.05)
		if miner.mining:break
	check(miner.mining and world.navigation.is_world_walkable(Coord.to_world(miner.target)),"Worker uses reachable dry approach beside river")
	world.game_time.advance(60)
	var clay: int=world.ground_resources.drops.filter(func(drop):return drop.resource_type==R.CLAY).reduce(func(n,drop):return n+drop.amount,0)
	check(source.stock==old_stock-1 and clay==1 and actor.data.get_skill_xp(Skill.MINING)==8,"Existing mining yields one physical clay and normal XP")
	world.free(); await process_frame
func straw_before_farm() -> void:
	var world=F.create(self); world.roads.chance=0
	var actor=world.resident_runtimes[0]; var area=AreaFixture.create(world.work_areas, Coord.to_sim(Vector3(-10,0,23)),Coord.length_to_sim(4))
	actor.farmer.grain_rng=NoGrain.new()
	check(world.player_control.assign_profession(actor.data.id,P.FARMER) and world.player_control.assign_work_area(actor.data.id,area.id),"Free farmer before any farm exists")
	for cycle in 6:
		check(actor.farmer.request_work(),"Actual generated grass available in personal region")
		for step in 20000:
			actor.view._physics_process(.05)
			if actor.farmer.phase==actor.farmer.Phase.WORKING:break
		world.game_time.advance(10)
	var straw: int=world.ground_resources.drops.filter(func(drop):return drop.resource_type==R.STRAW).reduce(func(n,drop):return n+drop.amount,0)
	check(straw==6 and actor.data.inventory.amount==0 and actor.data.get_skill_xp(Skill.FARMING)==6,"Six real mows create six ordinary ground Straw, no autotransport")
	var site=place(world,T.FARM,Vector3(-12,0,16))
	world.warehouse_data.resources.add(R.LOG,6); world.warehouse_data.resources.add(R.STONE,2)
	var actors: Array=[]
	for index in [1,2]:
		var builder=world.resident_runtimes[index]; world.player_control.assign_profession(builder.data.id,P.BUILDER); actors.append(builder)
	world.game_time.set_speed(20); await drive(world,site,actors)
	check(site.is_built() and site.get_delivered_amount(R.STRAW)==6,"Ordinary construction picks up actual mown Straw and builds first farm")
	world.free(); await process_frame
func gatherer_staffing() -> void:
	var world=F.create(self); var hut=F.building(world,T.GATHERER_HUT,Vector3(-12,0,16))
	check(hut.definition.worker_capacity==2 and hut.definition.porter_capacity==0 and hut.resources.get_capacity(R.MUSHROOM)==5,"Gatherer staffing changed, stock and radius preserved")
	for index in 2: check(world.player_control.assign_workplace(world.resident_runtimes[index].data.id,hut.id,P.GATHERER),"Two real Gatherers can be assigned")
	check(not world.player_control.assign_workplace(world.resident_runtimes[2].data.id,hut.id,P.GATHERER) and not world.player_control.assign_workplace(world.resident_runtimes[2].data.id,hut.id,P.PORTER),"Third Gatherer and own Porter rejected")
	hut.resources.add(R.MUSHROOM,1)
	check(world.warehouse_data.resources.set_category_quotas({C.PLANK:45,C.MUSHROOM:5}),"Normal user-adjustable receiving quota allows external mushroom export")
	var porter=world.resident_runtimes[2]; world.player_control.assign_workplace(porter.data.id,world.warehouse_data.id,P.PORTER)
	var job=world.logistics.claim_best_job(porter.data.id)
	check(job!=null and job.resource_type==R.MUSHROOM and world.logistics.start_claimed_job(job,porter.data.id),"External warehouse Porter finds and exports mushrooms through ordinary selection")
	for step in 18000:
		if world.logistics.get_job(porter.data.id)==null:break
		Step.move_3d(porter,.05); world.game_time.advance(.05)
	check(hut.resources.get_amount(R.MUSHROOM)==0 and world.warehouse_data.resources.get_amount(R.MUSHROOM)==1,"Same courier slot supports complete external physical delivery")
	world.free(); await process_frame
func run() -> void:
	definitions(); await small_buildings(); await empty_excavation(); await map_and_clay(); await straw_before_farm(); await gatherer_staffing()
	print("Construction rebalance: ",checks," checks, ",failures," failures")
	quit(1 if failures else 0)
