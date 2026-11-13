extends SceneTree
const Grass=preload("res://scripts/natural_grass.gd")
const Grid=preload("res://scripts/build_grid.gd")
const Clock=preload("res://scripts/game_time.gd")
const B=preload("res://scripts/balance_config.gd")
var checks:=0
var failures:=0
class Draws extends RefCounted:
	var value:=0
	var calls:=0
	var high:=-1
	func randi_range(low: int, upper: int) -> int:
		calls+=1; high=upper
		return clampi(value,low,upper)
func check(ok: bool, message: String) -> void:
	checks+=1
	if not ok: failures+=1; push_error(message)
func model(size: Vector2i) -> RefCounted:
	var grass=Grass.new(Grid.new(Rect2(Vector2.ZERO,Vector2(size)*0.5)))
	grass.allowed=func(_cell): return true
	return grass
func _initialize() -> void: call_deferred("run")
func run() -> void:
	var g=model(Vector2i(17,17)); var chunks: Array=g.chunks()
	check(chunks.size()==4 and chunks.map(func(r):return r.size.x*r.size.y)==[256,16,16,1],"Existing cells,16x16 chunks and real edge sizes")
	var draws:=Draws.new()
	var result: Dictionary=g.grow_chunk(chunks[0],draws)
	check(result.N==256 and result.T==256 and result.G==0 and result.attempts==25,"N,T,G counted once,25 attempts for a complete chunk")
	check(draws.calls==25 and draws.high==255 and result.grown==1,"Repeated coordinate draws allowed, no retry for already grown cell")
	check(g.cells().size()==1 and g.has_grass(Vector2i.ZERO),"Other chunks are independent")
	result=g.grow_chunk(chunks[3],draws)
	check(result.N==1 and result.attempts==0 and result.grown==0,"Single-cell edge rounds its12-percent limit to zero")
	g=model(Vector2i(16,16)); g.allowed=func(cell):return cell.y==1 and cell.x in range(1,11)
	draws=Draws.new(); result=g.grow_chunk(g.chunks()[0],draws)
	check(result.T==10 and result.attempts==25 and result.grown==0 and draws.high==255,"Draw all cells, never draw only eligible cells or retry blocked coordinates")
	g=model(Vector2i(16,16))
	for index in 30: g._cells[Vector2i(index%16,floori(index/16.0))]=true
	draws=Draws.new(); draws.value=30; result=g.grow_chunk(g.chunks()[0],draws)
	check(result.G==30 and result.grown==1 and g.cells().size()==31 and draws.calls==1,"Rounded12-percent limit stops growth immediately")
	g=model(Vector2i(8,1)); g._cells[Vector2i.ZERO]=true
	draws=Draws.new(); result=g.grow_chunk(g.chunks()[0],draws)
	check(result.T==8 and result.G==1 and draws.calls==0,"G>=limit skips a saturated chunk without RNG")
	g=model(Vector2i(35,33)); g.allowed=func(cell): return cell.x%3!=0
	g.populate()
	check(g.cells().all(func(cell):return cell.x%3!=0),"Initial generation respects eligibility")
	for chunk in g.chunks():
		var counts: Dictionary=g._counts(chunk)
		check(counts.G==g.density_limit(counts.T),"Every initial chunk exactly fills the rounded12-percent limit")
	check(g.cells().size()>0 and g.cells().size()<35*33/3.0,"Moderate deterministic initial stock")
	var identical=model(Vector2i(35,33)); identical.allowed=g.allowed; identical.populate()
	check(identical.cells()==g.cells(),"Dedicated seed reproduces initial generation")
	var harvest_cell: Vector2i=g.cells()[0]
	check(g.reserve(harvest_cell,&"first") and not g.reserve(harvest_cell,&"second"),"Exclusive cell claim")
	g.release(&"first"); check(g.reserve(harvest_cell,&"second"),"Cancellation releases claim")
	var outputs: Array=[]
	check(g.harvest(harvest_cell,&"second",func():outputs.append(harvest_cell);return true),"Successful harvest commits output")
	check(not g.harvest(harvest_cell,&"second",func():outputs.append(harvest_cell);return true) and outputs.size()==1,"Repeated completion cannot create another product")
	harvest_cell=g.cells()[0]; g.reserve(harvest_cell,&"failed")
	check(not g.harvest(harvest_cell,&"failed",func():return false) and g.has_grass(harvest_cell) and not g.owned(harvest_cell,&"failed"),"No output space: grass retained, claim released, no success")
	harvest_cell=g.cells()[0]; g.reserve(harvest_cell,&"invalidated"); g.clear_cells([harvest_cell])
	check(not g.has_grass(harvest_cell) and not g.owned(harvest_cell,&"invalidated"),"Invalidation clears vegetation and reservation together")
	var clock:=Clock.new(); root.add_child(clock); clock.set_process(false)
	clock.total_minutes=420; g=model(Vector2i(16,16)); g.setup(clock)
	g.on_minute(1379); check(g.cells().is_empty(),"No growth before night")
	g.on_minute(1380)
	check(g.cells().is_empty(),"A single chunk is scheduled at the end, not all at23:00")
	g.on_minute(1799); var count: int=g.cells().size(); var rng_state: int=g._random.state
	check(count>0,"Scheduled growth completes before06:00")
	g.on_minute(1799); g.on_minute(1800)
	check(g.cells().size()==count and g._random.state==rng_state,"One growth pass per night, repeated callbacks consume no RNG")
	g.on_minute(1800+1440*4)
	check(g._night.x==1380+1440*5,"Skipped time processes crossed nights exactly once")
	var other=model(Vector2i(16,16)); clock.total_minutes=420; other.setup(clock)
	for day in 5: other.on_minute(1800+day*1440)
	check(other.cells()==g.cells() and other._random.state==g._random.state,"Jump and chronological nights are deterministic equivalents")
	clock.free()
	var empty=model(Vector2i(16,16)); empty.allowed=func(_point):return false
	draws=Draws.new(); result=empty.grow_chunk(empty.chunks()[0],draws)
	check(result.T==0 and result.G==0 and draws.calls==0,"No eligible land consumes no growth draws")
	clock=Clock.new(); root.add_child(clock); clock.set_process(false); clock.total_minutes=1379
	var paused_grass=model(Vector2i(16,16)); paused_grass.setup(clock)
	paused=true; clock.advance(20)
	check(clock.total_minutes==1379 and paused_grass.cells().is_empty(),"Pause emits no minutes or grass growth")
	paused=false; clock.set_speed(20); clock.advance(1)
	check(clock.total_minutes==1399 and paused_grass.cells().is_empty(),"Acceleration does not run a chunk before its scheduled minute")
	clock.debug_skip_minutes(1799-clock.total_minutes)
	check(not paused_grass.cells().is_empty(),"Accelerated calendar still completes night growth")
	clock.free()
	print("Natural grass: ",checks," checks; failures ",failures)
	quit(1 if failures else 0)
