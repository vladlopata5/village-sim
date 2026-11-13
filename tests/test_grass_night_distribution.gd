extends SceneTree
const Grass=preload("res://scripts/natural_grass.gd")
const Grid=preload("res://scripts/build_grid.gd")
const Clock=preload("res://scripts/game_time.gd")
var checks:=0
var failures:=0

class ScheduleProbe extends "res://scripts/natural_grass.gd":
	var chunk_count:=160
	var builds:=0
	var minute:=0
	var records: Array=[]
	func chunks() -> Array[Rect2i]:
		builds+=1
		var result: Array[Rect2i]=[]
		for index in chunk_count: result.append(Rect2i(Vector2i(index,0),Vector2i.ONE))
		return result
	func on_minute(now: int) -> void:
		minute=now; super.on_minute(now)
	func grow_chunk(chunk: Rect2i, _rng: RefCounted) -> Dictionary:
		records.append({"night":_night.x,"minute":minute,"index":chunk.position.x})
		# A nested minute notification must not replay this chunk or any later chunk.
		super.on_minute(minute)
		return {}

class LiveProbe extends "res://scripts/natural_grass.gd":
	var observations: Array=[]
	func grow_chunk(chunk: Rect2i, rng: RefCounted) -> Dictionary:
		var result:=super.grow_chunk(chunk,rng)
		observations.append(result)
		return result

func check(ok: bool, message: String) -> void:
	checks+=1
	if not ok: failures+=1; push_error(message)
func clock_at(minute: int=420) -> Node:
	var clock:=Clock.new(); root.add_child(clock); clock.set_process(false); clock.total_minutes=minute
	return clock
func _initialize() -> void:call_deferred("run")
func schedule_sizes() -> void:
	for count in [0,1,160,419,420,421,1001]:
		var clock:=clock_at(); var grass:=ScheduleProbe.new(Grid.new())
		grass.chunk_count=count; grass.setup(clock)
		grass.on_minute(1379)
		check(grass.builds==0 and grass.records.is_empty(),"No schedule construction or scan during daytime")
		var previous:=0; var per_minute: Array=[]
		for slot in 420:
			grass.on_minute(1380+slot)
			@warning_ignore("integer_division")
			var expected: int=count*(slot+1)/420
			check(grass.records.size()==expected,"Exact cumulative schedule for C=%d slot=%d"%[count,slot])
			per_minute.append(expected-previous); previous=expected
			grass.on_minute(1380+slot)
			check(grass.records.size()==expected,"Repeated minute and nested callback never duplicate work")
		check(grass.records.size()==count and grass.builds==1,"All chunks once before06:00; one geometry schedule")
		check(per_minute.max()-per_minute.min()<=1,"Per-minute counts differ by at most one")
		var first_order: Array=grass.records.map(func(entry):return entry.index)
		var sorted_order: Array=first_order.duplicate();sorted_order.sort()
		check(sorted_order==range(count),"Shuffled schedule contains every chunk exactly once")
		if count==160:
			var gaps: Array=[]
			for index in range(1,count): gaps.append(grass.records[index].minute-grass.records[index-1].minute)
			check(gaps.min()==2 and gaps.max()==3 and grass.records.back().minute==1799,"160 chunks every2–3 minutes, last at05:59")
		grass.on_minute(1800); grass.on_minute(2819)
		check(grass.records.size()==count and grass.builds==1,"No extra work at06:00 or during the day")
		grass.on_minute(2820); grass.on_minute(3239)
		check(grass.records.size()==2*count and grass.builds==2,"Following night has its own cursor and schedule")
		var next_order: Array=grass.records.slice(count).map(func(entry):return entry.index)
		var sorted_next: Array=next_order.duplicate();sorted_next.sort()
		check(sorted_next==range(count),"Next night still processes each chunk once")
		if count>1:check(next_order!=first_order,"Next night uses a fresh permutation")
		clock.free()
func time_flow() -> void:
	var clock:=clock_at(1379); var grass:=ScheduleProbe.new(Grid.new()); grass.chunk_count=160; grass.setup(clock)
	paused=true; clock.advance(100)
	check(grass.records.is_empty() and grass.builds==0,"Paused time never schedules or grows")
	paused=false
	for speed in Clock.SUPPORTED_SPEEDS:
		clock.set_speed(speed); clock.advance(1)
	@warning_ignore("integer_division")
	var due: int=160*(clock.total_minutes-1380+1)/420
	check(grass.records.size()==due,"Acceleration emits and accounts for every crossed game minute")
	clock.debug_skip_minutes(1440-clock.total_minutes)
	@warning_ignore("integer_division")
	due=160*61/420
	check(grass.records.size()==due and grass.builds==1,"Midnight stays in the same night")
	clock.debug_skip_minutes(1799-clock.total_minutes)
	check(grass.records.size()==160,"Last night minute completes all chunks")
	clock.debug_skip_minutes(1800-clock.total_minutes)
	check(grass.records.size()==160 and grass._night.x==2820,"Morning clears schedule without another scan")
	clock.free()
	clock=clock_at(); grass=ScheduleProbe.new(Grid.new()); grass.chunk_count=421; grass.setup(clock)
	grass.on_minute(1380+1440*3+200)
	@warning_ignore("integer_division")
	due=3*421+421*201/420
	check(grass.records.size()==due and grass.builds==4,"Direct jump catches up full nights and only due part of current night")
	var before: int=grass.records.size(); grass.on_minute(1380+1440*3+200)
	check(grass.records.size()==before,"Repeated jumped minute never replays work")
	clock.free()
func live_growth() -> void:
	var clock:=clock_at(); var grid:=Grid.new(Rect2(0,0,16,0.5))
	var grass:=LiveProbe.new(grid); var open: Array=[true]
	grass.allowed=func(cell):return cell.x<16 or open[0]
	grass.setup(clock); grass.on_minute(1380)
	check(grass.observations.is_empty(),"Beginning schedule does not cache or scan eligibility")
	var later_x: int=grass._night_chunks[1].position.x
	grass.allowed=func(cell):return cell.x<later_x or cell.x>=later_x+16 or open[0]
	grass.on_minute(1589)
	check(grass.observations.size()==1 and grass.observations[0].T==16,"First chunk uses current eligibility on its due minute")
	open[0]=false; grass.on_minute(1799)
	check(grass.observations.size()==2 and grass.observations[1].T==0,"Later terrain/building changes affect the later chunk; no stale T cache")
	clock.free()
	clock=clock_at(); grid=Grid.new(Rect2(0,0,17.5,16.5))
	var sequential:=Grass.new(grid); sequential.allowed=func(_cell):return true
	sequential.populate(); sequential.clear_cells(sequential.cells().slice(0,20)); sequential.setup(clock)
	var jumped:=Grass.new(grid); jumped.allowed=sequential.allowed; jumped.populate(); jumped.setup(clock)
	jumped.clear_cells(jumped.cells().slice(0,20)) # Exercise real regrowth, not only saturated chunks.
	for now in range(1380,1800+1440*3): sequential.on_minute(now)
	jumped.on_minute(1799+1440*3)
	check(sequential.cells()==jumped.cells() and sequential._random.state==jumped._random.state and sequential._order_random.state==jumped._order_random.state,"Static world with harvested cells: chronological and multi-night jump keep exact grass and both RNG streams")
	for chunk in sequential.chunks():
		var counts: Dictionary=sequential._counts(chunk)
		check(counts.G<=sequential.density_limit(counts.T),"Distribution preserves per-chunk density")
	clock.free()
func run() -> void:
	schedule_sizes(); time_flow(); live_growth()
	print("Grass night distribution: ",checks," checks; failures ",failures)
	quit(1 if failures else 0)
