extends RefCounted
## Harvestable vegetation on BuildGrid cells, independent from terrain and wheat.
const Balance = preload("res://scripts/balance_config.gd")
const Clock = preload("res://scripts/game_time.gd")
signal changed(cells: Array)
var geometry: RefCounted
var allowed: Callable
var revision := 0
var _cells: Dictionary = {}
var _claims: Dictionary = {}
var _random := RandomNumberGenerator.new()
var _order_random := RandomNumberGenerator.new()
var _night := Vector2i.ZERO
var _night_chunks: Array[Rect2i] = [] # Geometry schedule only; never cached T/G/cells.
var _cursor := 0
var _scheduled := false
var _advancing := false

func _init(grid: RefCounted, seed_value: int = Balance.GRASS_SEED) -> void:
	geometry = grid; _random.seed = seed_value
	_order_random.seed = seed_value ^ Balance.GRASS_CHUNK_ORDER_SEED
func cells() -> Array: return _cells.keys()
func has_grass(cell: Vector2i) -> bool: return _cells.has(cell)
func suitable(cell: Vector2i) -> bool:
	return Rect2i(Vector2i.ZERO,geometry.grid_size()).has_point(cell) and allowed.is_valid() and allowed.call(cell)
func available(cell: Vector2i) -> bool: return has_grass(cell) and not _claims.has(cell) and suitable(cell)
func owned(cell: Vector2i, owner: StringName) -> bool: return has_grass(cell) and not owner.is_empty() and _claims.get(cell,&"")==owner
func reserve(cell: Vector2i, owner: StringName) -> bool:
	if owner.is_empty() or not available(cell): return false
	_claims[cell]=owner; revision+=1
	return true
func release(owner: StringName) -> void:
	for cell in _claims.keys():
		if _claims[cell]==owner: _claims.erase(cell); revision+=1
func _notify(points: Array) -> void:
	if points.is_empty(): return
	revision+=1; changed.emit(points)
func clear_cells(points: Array) -> void:
	var removed: Array=[]
	for cell in points:
		if not _cells.erase(cell): continue
		_claims.erase(cell); removed.append(cell)
	_notify(removed)
func revalidate(points: Array) -> void:
	clear_cells(points.filter(func(cell): return has_grass(cell) and not suitable(cell)))
func harvest(cell: Vector2i, owner: StringName, output: Callable) -> bool:
	if not owned(cell,owner) or not suitable(cell) or not output.is_valid(): return false
	# Consume before GroundResources callbacks: a nested completion cannot harvest twice.
	_cells.erase(cell); _claims.erase(cell)
	var committed: bool=output.call()
	if not committed and suitable(cell): _cells[cell]=true
	_notify([cell])
	return committed
func chunks() -> Array[Rect2i]:
	var result: Array[Rect2i]=[]
	var size: Vector2i=geometry.grid_size()
	for y in range(0,size.y,Balance.GRASS_CHUNK_SIZE):
		for x in range(0,size.x,Balance.GRASS_CHUNK_SIZE):
			result.append(Rect2i(Vector2i(x,y),Vector2i(mini(Balance.GRASS_CHUNK_SIZE,size.x-x),mini(Balance.GRASS_CHUNK_SIZE,size.y-y))))
	return result
func _counts(chunk: Rect2i) -> Dictionary:
	var eligible := 0; var present := 0
	for y in range(chunk.position.y,chunk.end.y):
		for x in range(chunk.position.x,chunk.end.x):
			var cell:=Vector2i(x,y)
			if has_grass(cell): present+=1
			if suitable(cell):
				eligible+=1
	return {"N":chunk.size.x*chunk.size.y,"T":eligible,"G":present}
func density_limit(eligible: int) -> int:
	return roundi(eligible*Balance.GRASS_DENSITY)
func populate() -> void:
	for chunk in chunks():
		var counts:=_counts(chunk); var free: Array[Vector2i]=[]; var added: Array=[]
		var missing:=maxi(0,density_limit(counts.T)-counts.G)
		if missing==0:continue
		for y in range(chunk.position.y,chunk.end.y):
			for x in range(chunk.position.x,chunk.end.x):
				var cell:=Vector2i(x,y)
				if not has_grass(cell) and suitable(cell):free.append(cell)
		# Partial Fisher-Yates: uniformly sample free eligible cells without replacement.
		for index in mini(missing,free.size()):
			var chosen:=_random.randi_range(index,free.size()-1)
			var cell:=free[chosen];free[chosen]=free[index];free[index]=cell
			_cells[cell]=true;added.append(cell)
		_notify(added)
func grow_chunk(chunk: Rect2i, random: RefCounted) -> Dictionary:
	# One scan per chunk per night; attempts draw coordinates from ALL valid cells.
	var counts:=_counts(chunk)
	var result: Dictionary=counts.duplicate(); result.attempts=0; result.grown=0
	var limit:=density_limit(counts.T); var added: Array=[]
	if counts.G>=limit: return result
	for attempt in maxi(1,floori(counts.N/10.0)):
		if counts.G>=limit: break
		var index: int=random.randi_range(0,counts.N-1)
		var cell:=chunk.position+Vector2i(index%chunk.size.x,floori(float(index)/chunk.size.x))
		result.attempts+=1
		if has_grass(cell) or not suitable(cell): continue
		_cells[cell]=true; counts.G+=1; added.append(cell)
	result.grown=added.size(); _notify(added)
	return result
func setup(clock: Node) -> void:
	_night=clock.night_interval_at_or_after(clock.total_minutes)
	clock.minute_changed.connect(on_minute)
func _shuffle_chunks() -> void:
	# Scheduling consumes its own stream, never the cell-selection RNG.
	for index in range(_night_chunks.size()-1,0,-1):
		var chosen:=_order_random.randi_range(0,index)
		var chunk:=_night_chunks[index]
		_night_chunks[index]=_night_chunks[chosen];_night_chunks[chosen]=chunk
func on_minute(now: int) -> void:
	if _advancing or now<_night.x or _night.y<=_night.x: return
	_advancing=true
	while _night.x<=now:
		if not _scheduled:
			_night_chunks=chunks();_shuffle_chunks();_cursor=0;_scheduled=true
		# Inclusive minute slots23:00..05:59: exact cumulative integer arithmetic.
		var duration:=_night.y-_night.x
		var elapsed:=clampi(now-_night.x+1,0,duration)
		@warning_ignore("integer_division")
		var target:=_night_chunks.size()*elapsed/duration
		while _cursor<target:
			var chunk:=_night_chunks[_cursor]
			_cursor+=1 # Consume before grow_chunk publishes any callbacks.
			grow_chunk(chunk,_random)
		if now<_night.y: break
		# Keep the calendar helper's boundaries, shifted by the existing day length.
		_night+=Vector2i.ONE*Clock.MINUTES_PER_DAY
		_night_chunks.clear(); _cursor=0; _scheduled=false
	_advancing=false
