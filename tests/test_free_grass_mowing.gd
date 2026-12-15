extends SceneTree
const AreaFixture = preload("res://tests/work_area_fixture.gd")
const F=preload("res://tests/residents_ui_fixture.gd")
const C=preload("res://scripts/world_3d/world_coordinates.gd")
const P=preload("res://scripts/resident_profession.gd").Type
const R=preload("res://scripts/resource_type.gd").Type
const Skill=preload("res://scripts/skill_type.gd").Type
const Trait=preload("res://scripts/trait_type.gd").Type
const Intent=preload("res://scripts/resident_intent.gd")
var checks:=0
var failures:=0
func check(ok: bool, message: String) -> void:
	checks+=1
	if not ok: failures+=1; push_error(message)
func _initialize() -> void: call_deferred("run")
func fixture() -> Dictionary:
	var world=F.create(self); world.roads.chance=0.0
	world.natural_grass.clear_cells(world.natural_grass.cells())
	var cell: Vector2i=world.build_grid.world_to_cell(Vector3(-10.25,0,22.25))
	check(world._grass_cell_allowed(cell),"Controlled grass cell is suitable")
	world.natural_grass._cells[cell]=true; world.natural_grass._notify([cell])
	var area=AreaFixture.create(world.work_areas, C.to_sim(world.build_grid.cell_to_world(cell)),C.length_to_sim(1.0))
	var actor=world.resident_runtimes[0]
	check(world.player_control.assign_profession(actor.data.id,P.FARMER) and world.player_control.assign_work_area(actor.data.id,area.id),"Farmer can use the existing personal-area UI/API")
	return {"world":world,"actor":actor,"cell":cell,"area":area}
func arrive(actor: Node) -> bool:
	for step in 20000:
		if actor.farmer.phase==actor.farmer.Phase.WORKING:return true
		if actor.farmer.phase==actor.farmer.Phase.NONE:return false
		actor.view._physics_process(0.05)
	return false
func straw(world: Node) -> int:
	var count:=0
	for drop in world.ground_resources.drops:
		if drop.resource_type==R.STRAW: count+=drop.amount
	return count
func run() -> void:
	var e:=fixture(); var w=e.world; var a=e.actor
	check(a.farmer.has_work() and a.decision._has_work(),"Actual free mowing available to ordinary WORK choice without a farm")
	check(w.player_control.assign_profession(a.data.id,P.FARMER) and a.data.work_area_id==e.area.id,"Reselecting same profession preserves personal area")
	var before: int=w.navigation.revision
	w.natural_grass._notify([e.cell]); w.grass_view.flush()
	check(w.navigation.revision==before and w.grass_view.multimesh.visible_instance_count==1,"Grass view does not alter navigation")
	check(a.farmer.request_work() and arrive(a),"Real navigation reaches claimed grass cell")
	var stale=a.farmer._intent
	w.ground_resources.added.connect(func(_drop):a.farmer._minute(w.game_time.total_minutes))
	w.game_time.advance(9)
	check(straw(w)==0 and a.data.get_skill_xp(Skill.FARMING)==0,"No premature product or XP")
	w.game_time.advance(1)
	check(straw(w)==1 and not w.natural_grass.has_grass(e.cell) and a.data.get_skill_xp(Skill.FARMING)==1,"Ten active minutes gives exactly one Straw and one Farming XP")
	a.farmer._arrived(stale); a.farmer._minute(w.game_time.total_minutes+10)
	check(straw(w)==1 and a.farmer.phase==a.farmer.Phase.NONE and w.natural_grass._claims.is_empty() and a.data.inventory.amount==0,"Repeated callbacks, no auto-haul, released ownership")
	w.free()
	for cause in ["cancel","trample","area","profession","removed","surface","road","needs"]:
		e=fixture(); w=e.world; a=e.actor
		check(a.farmer.request_work() and arrive(a),"Start cancellation case: "+cause)
		w.game_time.advance(4)
		match cause:
			"cancel": a.farmer.cancel()
			"trample": w.roads.set_trample_level(e.cell,1)
			"area": AreaFixture.update(w.work_areas, e.area.id,e.area.center+Vector2(1000,0),e.area.get_meta("fixture_radius"))
			"profession": w.player_control.assign_profession(a.data.id,P.MINER)
			"removed": w.player_control.unregister_resident(a.data.id)
			"surface": w.farm_fields.set_terrain([e.cell],w.farm_fields.Terrain.DIRT)
			"road": w.roads.add_road(e.cell)
			"needs": a.intents.force_set_intent(Intent.new(Intent.Type.NONE,&"need_rest",Vector2.ZERO,10000,false),10000)
		check(a.farmer.phase==a.farmer.Phase.NONE and w.natural_grass._claims.is_empty(),"Cancellation releases claims: "+cause)
		check(straw(w)==0 and a.data.get_skill_xp(Skill.FARMING)==0,"Interrupted mowing has no rewards: "+cause)
		w.free()
	e=fixture(); w=e.world; a=e.actor
	var other=w.resident_runtimes[1]
	w.player_control.assign_profession(other.data.id,P.FARMER); w.player_control.assign_work_area(other.data.id,e.area.id)
	check(a.farmer.request_work() and not other.farmer.has_work(),"Two farmers cannot claim the same grass cell")
	a.farmer.cancel(); check(other.farmer.request_work() and arrive(other),"Released cell can be used by another farmer")
	w.game_time.advance(10); check(straw(w)==1 and other.data.get_skill_xp(Skill.FARMING)==1 and a.data.get_skill_xp(Skill.FARMING)==0,"Finishing worker receives the only award")
	w.free()
	for profile in [[0,[],10],[2500,[],8],[10000,[],7],[0,[Trait.HASTY],9],[0,[Trait.DELIBERATE],12]]:
		e=fixture(); w=e.world; a=e.actor
		a.data._skill_xp[Skill.FARMING]=profile[0]; a.data.set_traits(profile[1])
		check(a.farmer.request_work() and arrive(a),"Start skill/trait speed case")
		w.game_time.advance(profile[2]-1); check(straw(w)==0,"Fractional progress waits for final whole minute")
		w.game_time.advance(1); check(straw(w)==1 and a.data.get_skill_xp(Skill.FARMING)==mini(profile[0]+1,10000),"Existing skill/trait rate, unchanged fixed XP and cap")
		w.free()
	e=fixture(); w=e.world; a=e.actor
	w.roads.chance=0.0; w.roads.visit(e.cell)
	check(w.natural_grass.has_grass(e.cell),"A failed trampling roll does not remove grass")
	w.roads.set_trample_level(e.cell,1)
	check(not w.natural_grass.has_grass(e.cell) and straw(w)==0,"Actual trampling removes grass without yield")
	w.free()
	e=fixture(); w=e.world; a=e.actor
	w.game_time.total_minutes=1016
	check(a.farmer.request_work() and arrive(a),"Start one accepted cell before shift end")
	w.game_time.advance(4)
	check(a.farmer.phase==a.farmer.Phase.WORKING and straw(w)==0,"Existing farm lifecycle allows accepted cell to finish after17")
	w.game_time.advance(6)
	check(straw(w)==1 and a.farmer.phase==a.farmer.Phase.NONE and not a.farmer.request_work(),"One completed cell, no ordinary new work after shift")
	w.free()
	world_conflicts()
	several_days()
	print("Free mowing: ",checks," checks; failures ",failures)
	quit(1 if failures else 0)

func world_conflicts() -> void:
	var e:=fixture(); var w=e.world; var a=e.actor
	var cell: Vector2i=e.cell
	var before: int=w.navigation.revision
	check(w.build_grid.validation_reason([cell]).is_empty() and w.navigation.is_world_walkable(w.build_grid.cell_to_world(cell)),"Grass permits building placement and walking")
	w.roads.chance=0; w.roads.visit(cell)
	check(w.navigation.revision==before and w.roads.execution_speed(cell,1.0)==1.0,"Grass adds no navigation speed effect")
	var farm=F.building(w,preload("res://scripts/building_type.gd").Type.FARM,w.build_grid.cell_to_world(cell))
	check(not w.natural_grass.has_grass(cell),"Building removes natural grass without preventing placement")
	w.player_control.assign_workplace(a.data.id,farm.id,P.FARMER)
	check(a.farmer.task().get("kind")!=&"MOW_GRASS","Assigned farmer keeps ordinary wheat/farm workflow")
	w.free()
	e=fixture(); w=e.world; a=e.actor
	check(a.farmer.request_work(),"Claim cell before construction starts")
	F.building(w,preload("res://scripts/building_type.gd").Type.FARM,w.build_grid.cell_to_world(e.cell))
	check(a.farmer.phase==a.farmer.Phase.NONE and w.natural_grass._claims.is_empty() and straw(w)==0,"Building during approach invalidates claim with no product")
	w.free()
	e=fixture(); w=e.world; a=e.actor
	w.logistics.sources.route_available=func(_from,_to):return false
	check(not a.farmer.has_work() and not a.farmer.request_work(),"Unreachable resource does not start repeated doomed movement")
	w.free()
	e=fixture(); w=e.world; a=e.actor
	check(a.farmer.request_work(),"Claim before target invalidation during approach")
	w.natural_grass.clear_cells([e.cell])
	check(a.farmer.phase==a.farmer.Phase.NONE and not a.farmer.has_work() and straw(w)==0,"Lost approach target cancels and does not create fictitious work")
	w.free()
	e=fixture(); w=e.world; a=e.actor
	var original: Callable=w.natural_grass.allowed
	w.natural_grass.allowed=func(_cell):return false
	check(not a.farmer.has_work() and not a.farmer.request_work(),"Unavailable grass is not work")
	w.natural_grass.allowed=original
	# A target still exists, but all output positions are unavailable.
	var points: Array=[]
	for offset in w.ground_resources._ordered_offsets(preload("res://scripts/balance_config.gd").GROUND_WORKER_PLACEMENT_RADIUS):
		var target: Vector2i=e.cell+offset
		if w.ground_resources.get_at(target)==null: w.ground_resources.try_place(R.LOG,1,target)
		points.append(target)
	# Drops themselves remove grass on their cells; restore a controlled resource so
	# the output preflight, rather than resource absence, is what rejects this offer.
	w.natural_grass._cells[e.cell]=true
	w.natural_grass.allowed=func(candidate):return candidate==e.cell
	check(not a.farmer.has_work() and not a.farmer.request_work() and straw(w)==0,"No legal output location does not start a doomed operation")
	w.free()
	e=fixture(); w=e.world; a=e.actor
	check(a.farmer.request_work() and arrive(a),"Output may become full after a valid start")
	w.game_time.advance(9)
	# Output callback failure is a technical race, tested through the real model.
	var owner: StringName=a.farmer._owner
	check(not w.natural_grass.harvest(e.cell,owner,func():return false),"Failed output retains vegetation")
	a.farmer._minute(w.game_time.total_minutes+1)
	check(a.farmer.phase==a.farmer.Phase.NONE and a.data.get_skill_xp(Skill.FARMING)==0 and straw(w)==0,"Failed completion has no award and releases job")
	w.free()

func several_days() -> void:
	var e:=fixture(); var w=e.world
	# Density is bounded when a chunk grows, not globally before its night slot.
	# Changes of eligible terrain between slots must not trigger pruning of grass.
	w.natural_grass.changed.connect(func(points):
		if points.is_empty() or not w.natural_grass.has_grass(points[0]):return
		for chunk in w.natural_grass.chunks():
			if not chunk.has_point(points[0]):continue
			var counts: Dictionary=w.natural_grass._counts(chunk)
			check(counts.G<=w.natural_grass.density_limit(counts.T),"Every actual chunk growth respects its current density limit"))
	var area=e.area
	AreaFixture.update(w.work_areas, area.id,area.center,C.length_to_sim(5))
	for a in w.resident_runtimes.slice(0,3):
		w.player_control.assign_profession(a.data.id,P.FARMER); w.player_control.assign_work_area(a.data.id,area.id)
	var daily: Array=[]
	for day in 4:
		w.game_time.debug_skip_minutes(posmod(420-w.game_time.total_minutes,1440))
		if day==0:
			for chunk in w.natural_grass.chunks(): w.natural_grass.grow_chunk(chunk,w.natural_grass._random)
		var before:=straw(w)
		for cycle in 6:
			var started:=0
			for a in w.resident_runtimes.slice(0,3):
				if a.farmer.request_work():
					started+=1; check(arrive(a),"Several farmers physically approach distinct claimed cells")
			if started==0:break
			w.game_time.advance(10)
			check(w.natural_grass._claims.is_empty(),"Daily cycle releases all mowing claims")
		daily.append(straw(w)-before)
		w.game_time.debug_skip_minutes(1800-w.game_time.total_minutes%1440) # Complete the distributed night by06:00.
		check(w.natural_grass._night.x>w.game_time.total_minutes,"All scheduled chunks finish before the next working day")
	check(daily[0]>0 and daily.slice(1).any(func(count):return count>0),"Mowing and regrowth support later days, without artificial work offers")
	print("Controlled four-day mowing yields: ",daily)
	w.free()
