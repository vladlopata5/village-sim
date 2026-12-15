extends RefCounted
## Samples walkable destinations once per order. Residents still plan their own paths.
const Grid = preload("res://scripts/navigation_grid.gd")
const C = preload("res://scripts/world_3d/world_coordinates.gd")
const MIN_SPACING := 0.82

static func plan(grid: Grid, origins: Dictionary, center: Vector3) -> Dictionary:
	if origins.is_empty() or not center.is_finite(): return {}
	var ids := origins.keys()
	ids.sort()
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([grid.world_to_cell(center),ids])
	var radius := maxf(1.75,sqrt(float(ids.size())) * 0.8)
	ids.sort_custom(func(a,b): return origins[a].distance_squared_to(center) < origins[b].distance_squared_to(center))
	var points := PackedVector3Array()
	var used_cells := {}
	for multiplier in [1.0,1.65,2.5]:
		_sample(grid,center,radius * multiplier,ids.size(),rng,points,used_cells)
		var destinations := _match(grid,origins,ids,points,center)
		if destinations.size() == ids.size(): return destinations
	return {}

static func _sample(grid: Grid, center: Vector3, radius: float, count: int, rng: RandomNumberGenerator, points: PackedVector3Array, used: Dictionary) -> void:
	var added := 0
	for attempt in maxi(180, count * 16):
		var angle := rng.randf() * TAU
		var distance := sqrt(rng.randf()) * radius
		var point := center + Vector3(cos(angle)*distance,0,sin(angle)*distance)
		if not grid.is_world_walkable(point): continue
		var cell := grid.world_to_cell(point)
		if not _spaced(point,cell,used): continue
		points.append(point)
		used[cell] = point
		added += 1
		if added >= count * 2: break

static func _spaced(point: Vector3, cell: Vector2i, used: Dictionary) -> bool:
	for y in range(-2,3):
		for x in range(-2,3):
			var other: Variant = used.get(cell + Vector2i(x,y))
			if other != null and point.distance_squared_to(other) < MIN_SPACING * MIN_SPACING: return false
	return true

static func _match(grid: Grid, origins: Dictionary, ids: Array, points: PackedVector3Array, center: Vector3) -> Dictionary:
	if points.size() < ids.size(): return {}
	var taken := {}
	var result := {}
	for id: String in ids:
		var origin: Vector3 = origins[id]
		var best := -1
		var score := INF
		for i in points.size():
			if taken.has(i): continue
			var point := points[i]
			var distance := origin.distance_squared_to(point) + 0.15 * center.distance_squared_to(point)
			if distance < score and grid.can_reach_point(origin,point):
				best = i
				score = distance
		if best < 0: return {}
		taken[best] = true
		result[id] = C.to_sim(points[best])
	return result
