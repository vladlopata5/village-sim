extends RefCounted
## Sampling is bounded at every stage. No stage uses the game's global random stream.
const Grid = preload("res://scripts/build_grid.gd")
const Profile = preload("res://scripts/map_generation_profile.gd")
const Draft = preload("res://scripts/generated_map.gd")
const Properties = preload("res://scripts/map_terrain_properties.gd")
const Balance = preload("res://scripts/balance_config.gd")
const Nav = preload("res://scripts/navigation_grid.gd")
const Coordinates = preload("res://scripts/world_3d/world_coordinates.gd")
const SourceAccess = preload("res://scripts/world_3d/natural_source_locations_3d.gd")
const Deposit = preload("res://scripts/rock_data.gd")
const TreeSource = preload("res://scripts/tree_data.gd")
const COVERAGE_ATTEMPTS := 128
const DIRT_STEP := 23.0
const FOREST_STEP := 20.0
const SCATTERED_TREE_STEP := 7.5
const STONE_STEP := 28.0
const MYCELIUM_STEP := 24.0
const HERD_STEP := 36.0
const INDEX_CELL_COUNT := 8
const CLAY_GROUP_RADIUS_METRES := 2.5
const CLAY_GROUP_LIMIT := 4
const CARDINAL_OFFSETS := [Vector2i.LEFT,Vector2i.RIGHT,Vector2i.UP,Vector2i.DOWN]

static func stage_seed(seed_value: int, attempt: int, stage: String) -> int:
	return ("%d/%d/%s" % [seed_value,attempt,stage]).hash()

static func _stream(map: Draft, stage: String) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = stage_seed(map.seed_value,map.attempt,stage)
	return rng

func generate(seed_value: int, profile: Profile, camp_cells: Vector2i) -> Draft:
	if profile == null or not profile.valid() or camp_cells.x < 1 or camp_cells.y < 1: return null
	var properties := Properties.new(seed_value,profile.terrain_wavelengths)
	for attempt in profile.max_attempts:
		var map := Draft.new(profile.size_metres,seed_value,attempt)
		_landscape(map,profile,_stream(map,"landscape"))
		if not _camp_sites(map,profile,camp_cells): continue
		_dirt(map,profile,properties,_stream(map,"dirt"))
		var occupied := {}
		if not _solid_resources(map,profile,properties,occupied): continue
		if not _place_clay(map,profile,properties,occupied,_stream(map,"clay")): continue
		if not _place_fungi(map,profile,properties,occupied,_stream(map,"fungi")): continue
		if not _animals(map,profile,properties,occupied,_stream(map,"animals")): continue
		if _valid(map,profile) and _connected_resources(map): return map
	return null

static func _count(interval: Vector2i, rng: RandomNumberGenerator) -> int:
	return rng.randi_range(interval.x,interval.y)

func _landscape(map: Draft, profile: Profile, rng: RandomNumberGenerator) -> void:
	map.vertical = rng.randi_range(0,1) == 0
	map.large_on_low_side = rng.randi_range(0,1) == 0
	var cross := map.size.x if map.vertical else map.size.y
	var length := map.size.y if map.vertical else map.size.x
	var typical_width := (profile.river_width.x+profile.river_width.y)*0.5/Grid.CELL_SIZE
	var center := (cross-typical_width)*profile.large_bank_fraction+typical_width*0.5
	if not map.large_on_low_side: center = cross-center
	var bend := profile.river_meander/Grid.CELL_SIZE
	var phase := rng.randf_range(0,TAU)
	var width_phase := rng.randf_range(0,TAU)
	var bank_phase := rng.randf_range(0,TAU)
	for step in length:
		var t := float(step)/float(length-1)
		var sway := sin(t*TAU+phase)*0.74 + sin(t*TAU*2.0+width_phase)*0.26
		var width_mix := sin(t*TAU*2.0+width_phase)*0.5+0.5
		var width := roundi(lerpf(profile.river_width.x,profile.river_width.y,width_mix)/Grid.CELL_SIZE)
		var left := clampi(roundi(center+bend*sway-float(width)*0.5),4,cross-width-4)
		var span := Vector2i(left,left+width)
		map.channel.append(span)
		for cell in range(span.x,span.y): map.water.append(map.to_cell(cell,step))
		for low in [true,false]:
			var edge := sin(t*TAU*4.0+bank_phase+(0.0 if low else 2.7))
			if edge < -0.25: continue
			var sand_width := roundi(lerpf(profile.sand_width_cells.x,profile.sand_width_cells.y,clampf(edge,0,1)))
			for offset in sand_width:
				var position := span.x-1-offset if low else span.y+offset
				if position >= 0 and position < cross: map.sand.append(map.to_cell(position,step))

static func world_point(map: Draft, cell: Vector2i) -> Vector2:
	return map.bounds.position+(Vector2(cell)+Vector2.ONE*0.5)*Grid.CELL_SIZE

static func river_distance(map: Draft, cell: Vector2i) -> float:
	var across := cell.x if map.vertical else cell.y
	var span := map.channel[cell.y if map.vertical else cell.x]
	return absi(across-clampi(across,span.x,span.y-1))*Grid.CELL_SIZE

static func _chance(reference: float, suitability: float) -> float:
	return minf(1.0,reference*lerpf(0.12,1.88,suitability))

func _dirt(map: Draft, profile: Profile, properties: Properties, rng: RandomNumberGenerator) -> void:
	var painted := {}
	for cell in map.sand: painted[cell] = true
	_river_dirt(map,profile,painted,_stream(map,"river_dirt"))
	for point in _sites(map,DIRT_STEP,rng):
		if map.bank_at(point)==Draft.Bank.WATER: continue
		var wet := properties.moisture(world_point(map,point),river_distance(map,point))
		if rng.randf() < _chance(profile.dirt_density,wet):
			_paint_dirt(map,painted,point,rng.randf_range(profile.dirt_radius.x,profile.dirt_radius.y),rng.randf_range(0,TAU),false)
	# Even a tiny or unusually dry map keeps a separate patch that can remain clay-free.
	if _dirt_patches(map).size() >= 3: return
	for attempt in COVERAGE_ATTEMPTS:
		var point := _random_cell(map,rng)
		if map.bank_at(point)==Draft.Bank.WATER: continue
		if not _bare_position(map,point,map.bank_at(point),4): continue
		if map.dirt.any(func(cell):return cell.distance_squared_to(point)<144): continue
		_paint_dirt(map,painted,point,profile.dirt_radius.y,rng.randf_range(0,TAU),false)
		return

func _paint_dirt(map: Draft, painted: Dictionary, center: Vector2i, metres: float, phase: float, shore: bool) -> void:
	var radius := metres/Grid.CELL_SIZE
	var reach := ceili(radius*1.65)
	var bank := map.bank_at(center)
	var stretch := Vector2.ONE
	if shore: stretch = Vector2(1.0,0.8) if map.vertical else Vector2(0.8,1.0)
	for y in range(-reach,reach+1):
		for x in range(-reach,reach+1):
			var offset := Vector2(x,y)*stretch
			var angle := offset.angle()
			var rim := radius*(1.0+0.18*sin(3.0*angle+phase)+0.1*cos(2.0*angle-phase))
			if offset.length_squared() > rim*rim: continue
			var cell := center+Vector2i(x,y)
			if map.bank_at(cell) != bank or painted.has(cell): continue
			painted[cell] = true
			map.dirt.append(cell)

func _river_dirt(map: Draft, profile: Profile, painted: Dictionary, rng: RandomNumberGenerator) -> void:
	for low_side in [true,false]:
		var radius := rng.randf_range(profile.dirt_radius.x,profile.dirt_radius.y)/Grid.CELL_SIZE
		var reach := ceili(radius*1.65)
		var exposed: Array[Vector2i] = []
		# Use natural breaks in the sand so both terrain types keep their shoreline.
		for along in range(reach,map.channel.size()-reach):
			var span := map.channel[along]
			var edge := map.to_cell(span.x-1 if low_side else span.y,along)
			if not painted.has(edge): exposed.append(edge)
		if exposed.is_empty(): continue
		var edge := exposed[rng.randi_range(0,exposed.size()-1)]
		var inward := map.to_cell(-1 if low_side else 1,0)
		var center := edge+inward*floori(radius*0.45)
		_paint_dirt(map,painted,center,radius*Grid.CELL_SIZE,rng.randf_range(0,TAU),true)

static func _touches_river(map: Draft, cell: Vector2i) -> bool:
	var bounds := Rect2i(Vector2i.ZERO,map.size)
	for offset in CARDINAL_OFFSETS:
		var neighbour: Vector2i = cell+offset
		if bounds.has_point(neighbour) and map.bank_at(neighbour)==Draft.Bank.WATER: return true
	return false

static func _random_cell(map: Draft, rng: RandomNumberGenerator) -> Vector2i:
	return Vector2i(rng.randi_range(0,map.size.x-1),rng.randi_range(0,map.size.y-1))

func _camp_sites(map: Draft, profile: Profile, footprint: Vector2i) -> bool:
	# Reserve safe alternatives and entrance clearance, without limiting the player's choice to them.
	var box := footprint+Vector2i(6,11)
	var area := Rect2i(Vector2i(3,3),map.size-Vector2i(6,6))
	var cross := map.size.x if map.vertical else map.size.y
	var length := map.size.y if map.vertical else map.size.x
	for slot in profile.min_camp_sites:
		var along := roundi(lerpf(length*0.16,length*0.84,float(slot)/float(profile.min_camp_sites-1)))
		var found := false
		for fraction in [0.55,0.45,0.65]:
			var across := roundi(cross*fraction)
			if not map.large_on_low_side: across = cross-across
			var center := map.to_cell(across,along)
			var rect := Rect2i(center-Vector2i(Vector2(box)/2.0),box)
			if not area.encloses(rect) or map.camp_sites.any(func(other):return rect.intersects(other)): continue
			var dry := true
			for y in range(rect.position.y,rect.end.y):
				for x in range(rect.position.x,rect.end.x):
					if map.bank_at(Vector2i(x,y)) != Draft.Bank.LARGE: dry = false; break
				if not dry: break
			if dry: map.camp_sites.append(rect); found = true; break
		if not found: return false
	return true

func _sites(map: Draft, spacing: float, rng: RandomNumberGenerator) -> Array[Vector2i]:
	var stride := roundi(spacing/Grid.CELL_SIZE)
	var cells: Array[Vector2i] = []
	for y in range(0,map.size.y,stride):
		for x in range(0,map.size.x,stride):
			var cell := Vector2i(x+rng.randi_range(0,stride-1),y+rng.randi_range(0,stride-1))
			if Rect2i(Vector2i.ZERO,map.size).has_point(cell): cells.append(cell)
	return cells

static func _spaced(centers: Array[Vector2i], cell: Vector2i, distance: float) -> bool:
	var cells := distance/Grid.CELL_SIZE
	return not centers.any(func(other):return other.distance_squared_to(cell)<cells*cells)

func _groups(map: Draft, spacing: float, density: float, suitability: Callable, place: Callable,
		rng: RandomNumberGenerator) -> bool:
	var centers: Array[Vector2i] = []
	var present := {}
	for cell in _sites(map,spacing,rng):
		var bank := map.bank_at(cell)
		if bank == Draft.Bank.WATER or not _spaced(centers,cell,spacing*0.45): continue
		if rng.randf() >= _chance(density,suitability.call(cell)): continue
		if place.call(cell,bank):
			centers.append(cell)
			present[bank] = true
	# This floor only supplies a missing resource on a bank. Typical sites use the local density.
	for bank in [Draft.Bank.LARGE,Draft.Bank.SMALL]:
		if present.has(bank): continue
		for attempt in COVERAGE_ATTEMPTS:
			var cell := _random_cell(map,rng)
			if map.bank_at(cell)!=bank or not _spaced(centers,cell,spacing*0.45): continue
			if place.call(cell,bank):
				centers.append(cell)
				present[bank] = true
				break
		if not present.has(bank): return false
	return true

static func _bare_position(map: Draft, cell: Vector2i, bank: int, margin: int) -> bool:
	if not Rect2i(Vector2i.ONE*margin,map.size-Vector2i.ONE*margin*2).has_point(cell): return false
	return map.bank_at(cell) == bank

static func _bucket(cell: Vector2i) -> Vector2i:
	return Vector2i(floori(float(cell.x)/INDEX_CELL_COUNT),floori(float(cell.y)/INDEX_CELL_COUNT))

func _fits(map: Draft, occupied: Dictionary, cell: Vector2i, bank: int, radius: float, reserve_camp: bool) -> bool:
	var limit := ceili(radius)
	if not _bare_position(map,cell,bank,limit+2): return false
	for step in range(-limit,limit+1):
		var extent := ceili(sqrt(maxf(0.0,radius*radius-step*step)))
		if map.bank_at(cell+Vector2i(-extent,step)) != bank or map.bank_at(cell+Vector2i(extent,step)) != bank: return false
	if reserve_camp:
		var box := Rect2i(cell-Vector2i.ONE*limit,Vector2i.ONE*(2*limit+1))
		if map.camp_sites.any(func(site):return box.intersects(site)): return false
	var center := _bucket(cell)
	for y in range(-1,2):
		for x in range(-1,2):
			for entry in occupied.get(center+Vector2i(x,y),[]):
				if Vector2(cell).distance_squared_to(Vector2(entry.cell)) < pow(radius+float(entry.radius)+0.25,2): return false
	return true

func _claim(occupied: Dictionary, cell: Vector2i, radius: float) -> void:
	var key := _bucket(cell)
	if not occupied.has(key): occupied[key] = []
	occupied[key].append({"cell":cell,"radius":radius})

func _cluster(map: Draft, center: Vector2i, bank: int, count: int, radius: float, object_radius: float,
		occupied: Dictionary, rng: RandomNumberGenerator, forest: bool) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	var rotation := rng.randf_range(0,TAU)
	var clearing := Vector2.RIGHT.rotated(rotation)*radius*0.4
	var minimum_spacing := maxf(2.0*object_radius+0.25,sqrt(5.0) if forest else 0.0)
	for attempt in count*48:
		if cells.size()>=count: break
		var angle := rng.randf_range(0,TAU)
		var extent := sqrt(rng.randf())*radius
		if forest: extent *= 0.82+0.18*sin(angle*3.0+rotation)+0.12*cos(angle*5.0-rotation)
		var offset := Vector2.from_angle(angle)*extent
		if forest:
			offset.y *= 0.78
			offset = offset.rotated(rotation)
			if offset.distance_to(clearing) < radius*0.23: continue
		var cell := center+Vector2i(offset.round())
		if not _fits(map,occupied,cell,bank,object_radius,not forest): continue
		if cells.any(func(other):return other.distance_squared_to(cell)<minimum_spacing*minimum_spacing): continue
		cells.append(cell)
	return cells

func _solid_resources(map: Draft, profile: Profile, properties: Properties, occupied: Dictionary) -> bool:
	var tree_radius := Balance.TREE_PHYSICAL_RADIUS/Grid.CELL_SIZE
	var rock_radius := (Balance.ROCK_PHYSICAL_RADIUS+0.15)/Grid.CELL_SIZE
	var forest_rng := _stream(map,"forest")
	var forest_quality := func(cell: Vector2i): return properties.forest(world_point(map,cell))
	var grow_forest := func(cell: Vector2i, bank: int) -> bool:
		if not _bare_position(map,cell,bank,3): return false
		var density: float = forest_quality.call(cell)
		var interval := profile.trees_per_forest
		var count := roundi(lerpf(interval.x,interval.y,density))
		var radius := forest_rng.randf_range(profile.forest_radius.x,profile.forest_radius.y)/Grid.CELL_SIZE
		var trees := _cluster(map,cell,bank,count,radius,tree_radius,occupied,forest_rng,true)
		if trees.size()<interval.x: return false
		for tree in trees: _claim(occupied,tree,tree_radius)
		map.forest_groups.append(trees)
		return true
	if not _groups(map,FOREST_STEP,profile.forest_density,forest_quality,grow_forest,forest_rng): return false
	var scattered_rng := _stream(map,"scattered_trees")
	for cell in _sites(map,SCATTERED_TREE_STEP,scattered_rng):
		if scattered_rng.randf() >= _chance(profile.scattered_tree_density,forest_quality.call(cell)): continue
		var bank := map.bank_at(cell)
		if bank == Draft.Bank.WATER or not _fits(map,occupied,cell,bank,tree_radius+0.7,false): continue
		_claim(occupied,cell,tree_radius)
		map.lone_trees.append(cell)
	var stone_rng := _stream(map,"stone")
	var stone_quality := func(cell: Vector2i): return properties.stone(world_point(map,cell))
	var grow_stone := func(cell: Vector2i, bank: int) -> bool:
		if not _bare_position(map,cell,bank,3): return false
		var stones := _cluster(map,cell,bank,_count(profile.stones_per_group,stone_rng),
			profile.stone_group_radius/Grid.CELL_SIZE,rock_radius,occupied,stone_rng,false)
		if stones.size()<profile.stones_per_group.x: return false
		for stone in stones: _claim(occupied,stone,rock_radius)
		map.stone_groups.append(stones)
		return true
	return _groups(map,STONE_STEP,profile.stone_density,stone_quality,grow_stone,stone_rng)

func _dirt_patches(map: Draft) -> Array[Array]:
	var remaining := {}
	for cell in map.dirt: remaining[cell] = true
	var patches: Array[Array] = []
	for origin in map.dirt:
		if not remaining.erase(origin): continue
		var patch: Array[Vector2i] = [origin]
		var index := 0
		while index < patch.size():
			var cell := patch[index]
			for offset in CARDINAL_OFFSETS:
				var neighbour: Vector2i = cell+offset
				if remaining.erase(neighbour): patch.append(neighbour)
			index += 1
		patches.append(patch)
	return patches

func _clay_patch(map: Draft, patch: Array, properties: Properties, occupied: Dictionary, radius: float) -> Dictionary:
	var bank := map.bank_at(patch[0])
	var anchors: Array[Vector2i] = []
	var cells: Array[Vector2i] = []
	var best := 0.0
	for cell: Vector2i in patch:
		if not _fits(map,occupied,cell,bank,radius,true): continue
		cells.append(cell)
		best = maxf(best,properties.moisture(world_point(map,cell),river_distance(map,cell)))
	if cells.is_empty(): return {}
	for cell in cells:
		if properties.moisture(world_point(map,cell),river_distance(map,cell)) >= best-0.12:
			anchors.append(cell)
	var shore := patch.any(func(cell):return _touches_river(map,cell))
	return {"bank":bank,"cells":cells,"anchors":anchors,"quality":best,"shore":shore}

func _place_clay(map: Draft, profile: Profile, properties: Properties, occupied: Dictionary, rng: RandomNumberGenerator) -> bool:
	var patches := _dirt_patches(map)
	var radius := (Balance.ROCK_PHYSICAL_RADIUS+0.15)/Grid.CELL_SIZE
	var candidates: Array[Dictionary] = []
	var selected: Array[Dictionary] = []
	for patch in patches:
		var site := _clay_patch(map,patch,properties,occupied,radius)
		if site.is_empty(): continue
		candidates.append(site)
		var probability := _chance(profile.clay_density,site.quality)
		if site.shore: probability = minf(1.0,probability*1.55)
		if rng.randf() < probability: selected.append(site)
	for bank in [Draft.Bank.LARGE,Draft.Bank.SMALL]:
		if selected.any(func(site):return site.bank==bank): continue
		var best := {}
		for candidate in candidates:
			if candidate.bank!=bank: continue
			if best.is_empty() or candidate.quality>best.quality: best = candidate
		if best.is_empty(): return false
		selected.append(best)
	if selected.size()==patches.size():
		# Keep at least one patch available, without removing a bank's only clay site.
		for index in range(selected.size()-1,-1,-1):
			var bank: int = selected[index].bank
			if selected.filter(func(site):return site.bank==bank).size()>1:
				selected.remove_at(index)
				break
	if selected.size()==patches.size(): return false
	for site in selected:
		var anchor: Vector2i = site.anchors[rng.randi_range(0,site.anchors.size()-1)]
		if not _fits(map,occupied,anchor,site.bank,radius,true): continue
		var count := rng.randi_range(1,CLAY_GROUP_LIMIT)
		var group: Array[Vector2i] = [anchor]
		_claim(occupied,anchor,radius)
		for cell: Vector2i in site.cells:
			if group.size()>=count: break
			if Vector2(cell-anchor).length() * Grid.CELL_SIZE > CLAY_GROUP_RADIUS_METRES: continue
			if not _fits(map,occupied,cell,site.bank,radius,true): continue
			_claim(occupied,cell,radius)
			group.append(cell)
		map.clay_groups.append(group)
	return true

func _place_fungi(map: Draft, profile: Profile, properties: Properties, occupied: Dictionary, rng: RandomNumberGenerator) -> bool:
	var suitability := func(cell: Vector2i) -> float:
		var point := world_point(map,cell)
		return 0.48*properties.moisture(point,river_distance(map,cell))+0.52*properties.forest(point)
	var grow := func(center: Vector2i, bank: int) -> bool:
		if not _fits(map,occupied,center,bank,0.72,true): return false
		var count := _count(profile.mycelium_cells,rng)
		var cells: Array[Vector2i] = [center]
		for attempt in count*24:
			if cells.size()>=count: break
			var cell := center+Vector2i(rng.randi_range(-5,5),rng.randi_range(-4,4))
			if not _fits(map,occupied,cell,bank,0.72,true): continue
			if cells.any(func(other):return other.distance_squared_to(cell)<2): continue
			cells.append(cell)
		if cells.size()<profile.mycelium_cells.x: return false
		for cell in cells: _claim(occupied,cell,0.32)
		map.mycelium_groups.append(cells)
		for index in mini(_count(profile.mushrooms_per_group,rng),cells.size()): map.mushrooms.append(cells[index])
		return true
	return _groups(map,MYCELIUM_STEP,profile.mycelium_density,suitability,grow,rng)

func _animals(map: Draft, profile: Profile, properties: Properties, occupied: Dictionary, rng: RandomNumberGenerator) -> bool:
	var non_grass := {}
	for cell in map.dirt+map.sand: non_grass[cell] = true
	var openness := func(cell: Vector2i) -> float: return 1.0-properties.forest(world_point(map,cell))
	var grow := func(center: Vector2i, bank: int) -> bool:
		if non_grass.has(center) or not _fits(map,occupied,center,bank,5.0,true): return false
		var count := _count(profile.sheep_per_herd,rng)
		var cells: Array[Vector2i] = [center]
		for ring in range(1,ceili(sqrt(count))+1):
			for y in range(-ring,ring+1):
				for x in range(-ring,ring+1):
					if maxi(absi(x),absi(y))!=ring or cells.size()>=count: continue
					var cell := center+Vector2i(x,y)*3
					if not non_grass.has(cell) and _fits(map,occupied,cell,bank,2.0,true): cells.append(cell)
			if cells.size()>=count: break
		if cells.size()<profile.sheep_per_herd.x: return false
		for cell in cells: _claim(occupied,cell,Balance.SHEEP_NAV_RADIUS/Grid.CELL_SIZE)
		map.herds.append({"center":center,"cells":cells})
		return true
	return _groups(map,HERD_STEP,profile.herd_density,openness,grow,rng)

func _valid(map: Draft, profile: Profile) -> bool:
	var low := 0
	var high := 0
	var cross := map.size.x if map.vertical else map.size.y
	for index in map.channel.size():
		var span := map.channel[index]
		low += span.x
		high += cross-span.y
		if index > 0:
			var previous := map.channel[index-1]
			if maxi(previous.x,span.x) >= mini(previous.y,span.y): return false
	var big := float(low if map.large_on_low_side else high)/float(low+high)
	if absf(big-profile.large_bank_fraction) > 0.055: return false
	var river_dirt_banks := {}
	for cell in map.dirt:
		if _touches_river(map,cell): river_dirt_banks[map.bank_at(cell)] = true
	if river_dirt_banks.size() != 2: return false
	for cells in [map.tree_cells(),map.stone_cells(),map.clay_cells(),map.mushrooms]:
		if not cells.any(func(cell):return map.bank_at(cell)==Draft.Bank.LARGE): return false
		if not cells.any(func(cell):return map.bank_at(cell)==Draft.Bank.SMALL): return false
	return map.camp_sites.size() == profile.min_camp_sites

func _connected_resources(map: Draft) -> bool:
	# The real navigation service validates the dry route network before scene materialization.
	var navigation := Nav.new(map.bounds)
	var water := {}
	for cell in map.water: water[cell] = true
	navigation.edit_terrain_cells(water)
	var clay := map.clay_cells()
	var sources := map.stone_cells()+clay
	for index in sources.size():
		var center := Coordinates.world_plane(navigation.cell_to_world(sources[index]))
		var radius := Vector2.ONE*Balance.ROCK_PHYSICAL_RADIUS
		navigation.add_blocker(StringName(str(index)),Rect2(center-radius,radius*2.0))
	navigation.prepare_connectivity()
	var anchor := navigation.cell_to_world(map.camp_sites[0].get_center())
	for site in map.camp_sites:
		if not navigation.can_reach_point(anchor,navigation.cell_to_world(site.get_center())): return false
	var bank_access := false
	for step in range(2,map.channel.size()-2,5):
		var span := map.channel[step]
		var bank := map.to_cell(span.x-1 if map.large_on_low_side else span.y,step)
		if navigation.can_reach_point(anchor,navigation.cell_to_world(bank)):
			bank_access = true
			break
	if not bank_access: return false
	if not map.mushrooms.any(func(cell):return map.bank_at(cell)==Draft.Bank.LARGE and navigation.can_reach_point(anchor,navigation.cell_to_world(cell))): return false
	var access := SourceAccess.new()
	access.navigation = navigation
	for group in [[map.stone_cells(),Deposit],[clay,Deposit],[map.tree_cells(),TreeSource]]:
		var reachable := false
		for cell in group[0]:
			if map.bank_at(cell) != Draft.Bank.LARGE: continue
			var source: RefCounted = group[1].new(&"map_validation",Coordinates.to_sim(navigation.cell_to_world(cell)))
			if access.resolve(source,Coordinates.to_sim(anchor)) is Vector2:
				reachable = true
				break
		if not reachable: return false
	return true
