extends SceneTree
const Grass=preload("res://scripts/natural_grass.gd")
const Grid=preload("res://scripts/build_grid.gd")
const Clock=preload("res://scripts/game_time.gd")
const F=preload("res://tests/residents_ui_fixture.gd")
var checks:=0
var failures:=0
func check(ok: bool,message: String) -> void:
	checks+=1
	if not ok:failures+=1;push_error(message)
func model(size: Vector2i,seed_value: int=73819) -> RefCounted:
	var land=Grass.new(Grid.new(Rect2(Vector2.ZERO,Vector2(size)*.5)),seed_value)
	land.allowed=func(_cell):return true
	return land
func clock_at() -> Node:
	var clock=Clock.new();root.add_child(clock);clock.set_process(false);clock.total_minutes=420
	return clock
func _initialize() -> void:call_deferred("run")
func initial_density() -> void:
	var land=model(Vector2i(16,16))
	for row in [[0,0],[1,0],[4,0],[5,1],[8,1],[12,1],[13,2],[100,12],[256,31]]:
		check(land.density_limit(row[0])==row[1],"Rounded density boundaries: "+str(row))
	for size in [Vector2i(1,1),Vector2i(4,1),Vector2i(5,1),Vector2i(16,16),Vector2i(17,17),Vector2i(35,33)]:
		land=model(size);land.allowed=func(cell):return (cell.x+cell.y)%5!=0
		land.populate()
		for chunk in land.chunks():
			var counts: Dictionary=land._counts(chunk)
			check(counts.G==land.density_limit(counts.T),"Initial exact quota with irregular edges and unsuitable cells")
		check(land.cells().all(land.suitable),"No initial grass on excluded cells")
		var state: int=land._random.state;var before: Array=land.cells()
		land.populate()
		check(before==land.cells() and state==land._random.state,"Repeated population does not duplicate or consume draws when full")
	var first=model(Vector2i(32,32),123);first.populate()
	var second=model(Vector2i(32,32),123);second.populate()
	var other=model(Vector2i(32,32),124);other.populate()
	check(first.cells()==second.cells() and first._random.state==second._random.state,"Same seed repeats exact samples without replacement")
	check(first.cells()!=other.cells(),"Another seed changes positions instead of a fixed pattern")
	check(first.cells().size()==124,"Four full chunks contain31 tufts each")
func unchanged_and_recovery() -> void:
	var clock=clock_at();var land=model(Vector2i(16,16));land.populate();land.setup(clock)
	var initial: Array=land.cells();var growth_state: int=land._random.state
	for night in 5:
		land.on_minute(1800+night*1440)
		check(land.cells()==initial and land._random.state==growth_state,"Untouched full chunk creates nothing on night "+str(night))
	land.clear_cells(initial)
	land.on_minute(1800+5*1440)
	check(land.cells().size()>0 and land.cells().size()<=25 and land.cells().size()<31,"Finite attempts cannot instantly refill an emptied full chunk")
	var previous: int=land.cells().size()
	for night in range(6,15):
		land.on_minute(1800+night*1440)
		check(land.cells().size()>=previous and land.cells().size()<=31,"Gradual recovery remains capped")
		previous=land.cells().size()
	check(previous==31,"Repeated ordinary attempts eventually fill the quota")
	check(land.cells().any(func(cell):return cell not in initial),"Recovery can choose cells that never contained grass")
	clock.free()
func shrinking_land() -> void:
	var land=model(Vector2i(16,16));land.populate();var prior: Array=land.cells()
	land.allowed=func(cell):return cell.x<8
	var counts: Dictionary=land._counts(land.chunks()[0]);var state: int=land._random.state
	check(counts.T==128 and counts.G==31 and land.density_limit(counts.T)==15,"T ignores presence; G counts existing tufts even above a reduced limit")
	var result: Dictionary=land.grow_chunk(land.chunks()[0],land._random)
	land.populate()
	check(result.attempts==0 and land.cells()==prior and land._random.state==state,"Over-limit chunk consumes no draws and does not prune for density")
	land.revalidate(prior)
	check(land.cells()==prior.filter(land.suitable),"Ordinary surface invalidation removes only actually unsuitable grass")
func shuffled_streams() -> void:
	var clock=clock_at();var land=model(Vector2i(64,64),456);land.populate();land.setup(clock)
	var state: int=land._random.state;var schedule_state: int=land._order_random.state
	land.on_minute(1380)
	var first: Array=land._night_chunks.duplicate()
	check(first!=land.chunks() and first.size()==16,"A night starts with a shuffled geometry list")
	check(land._random.state==state and land._order_random.state!=schedule_state,"Shuffling consumes only its dedicated RNG")
	var replay=model(Vector2i(64,64),456);replay.populate();replay.setup(clock);replay.on_minute(1380)
	check(replay._night_chunks==land._night_chunks,"Same seed repeats exact schedule")
	land.on_minute(1800);land.on_minute(2820)
	check(land._night_chunks!=first and land._random.state==state,"A fresh night changes order without cell draws on saturated chunks")
	var direct=model(Vector2i(64,64),456);direct.populate();direct.setup(clock);direct.on_minute(2820)
	check(direct._night_chunks==land._night_chunks and direct._order_random.state==land._order_random.state,"A skipped night advances the order stream reproducibly")
	var before: int=land._order_random.state;land.on_minute(2820)
	check(land._order_random.state==before,"Repeated minute never reshuffles")
	clock.free()
func authored_map() -> void:
	var world=F.create(self,true);var land=world.natural_grass
	check(world.test_river_cells().size()==185 and world.rocks.filter(func(rock):return rock.resource_type==15).size()==3,"Existing river and three clay deposits remain")
	for chunk in land.chunks():
		var counts: Dictionary=land._counts(chunk)
		check(counts.G==roundi(counts.T*.12),"Actual test-map initial chunk exactly fills its quota")
	check(land.cells().all(world._grass_cell_allowed),"Real water, roads, buildings, rocks, trees and other placement exclusions respected")
	world.free()
func run() -> void:
	initial_density();unchanged_and_recovery();shrinking_land();shuffled_streams();authored_map()
	print("Grass density: ",checks," checks; failures ",failures)
	quit(1 if failures else 0)
