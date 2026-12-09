extends RefCounted
## Sampling is bounded at every stage. No stage uses the game's global random stream.
const Grid = preload("res://scripts/build_grid.gd")
const Profile = preload("res://scripts/map_generation_profile.gd")
const Draft = preload("res://scripts/generated_map.gd")
const Balance = preload("res://scripts/balance_config.gd")
const Nav = preload("res://scripts/navigation_grid.gd")
const Coordinates = preload("res://scripts/world_3d/world_coordinates.gd")
const SourceAccess = preload("res://scripts/world_3d/natural_source_locations_3d.gd")
const Deposit = preload("res://scripts/rock_data.gd")
const TreeSource = preload("res://scripts/tree_data.gd")
const ATTEMPTS_PER_OBJECT := 64
const INDEX_CELL_COUNT := 8

static func stage_seed(seed_value: int, attempt: int, stage: String) -> int:
	return ("%d/%d/%s" % [seed_value,attempt,stage]).hash()

static func _stream(map: Draft, stage: String) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = stage_seed(map.seed_value,map.attempt,stage)
	return rng

func generate(seed_value: int, profile: Profile, camp_cells: Vector2i) -> Draft:
	if profile == null or not profile.valid() or camp_cells.x < 1 or camp_cells.y < 1: return null
	for attempt in profile.max_attempts:
		var map := Draft.new(profile.size_metres,seed_value,attempt)
		_landscape(map,profile,_stream(map,"landscape"))
		if not _camp_sites(map,profile,camp_cells): continue
		var plan := _resource_plan(map,profile,_stream(map,"resources"))
		if plan.is_empty(): continue
		var occupied := {}
		if not _objects(map,profile,plan,occupied,_stream(map,"objects")): continue
		if not _animals(map,profile,occupied,_stream(map,"animals")): continue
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
	var painted := {}
	for cell in map.sand: painted[cell] = true
	for index in _count(profile.dirt_patches,rng):
		var point := _random_cell(map,rng)
		var radius := rng.randf_range(profile.dirt_radius.x,profile.dirt_radius.y)/Grid.CELL_SIZE
		for y in range(-ceili(radius),ceili(radius)+1):
			for x in range(-ceili(radius),ceili(radius)+1):
				if Vector2(x,y).length() > radius*(1.0+0.16*sin(x+y+index)): continue
				var cell := point+Vector2i(x,y)
				if map.bank_at(cell) == Draft.Bank.WATER or painted.has(cell): continue
				painted[cell] = true
				map.dirt.append(cell)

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

static func _shore(index: int, rng: RandomNumberGenerator) -> Draft.Bank:
	if index == 0: return Draft.Bank.LARGE
	if index == 1: return Draft.Bank.SMALL
	return Draft.Bank.LARGE if rng.randf() < 0.72 else Draft.Bank.SMALL

func _resource_plan(map: Draft, profile: Profile, rng: RandomNumberGenerator) -> Dictionary:
	var forest: Array = []
	for index in _count(profile.forest_groups,rng):
		var bank := _shore(index,rng)
		var center := _center(map,bank,forest,profile.forest_radius.x/Grid.CELL_SIZE,rng)
		if center.x < 0: return {}
		forest.append({"cell":center,"bank":bank,"count":_count(profile.trees_per_forest,rng),
			"radius":rng.randf_range(profile.forest_radius.x,profile.forest_radius.y)/Grid.CELL_SIZE})
	var stone: Array = []
	for index in _count(profile.stone_groups,rng):
		var bank := _shore(index,rng)
		var center := _center(map,bank,stone,profile.stone_group_radius/Grid.CELL_SIZE*1.5,rng)
		if center.x < 0: return {}
		stone.append({"cell":center,"bank":bank,"count":_count(profile.stones_per_group,rng)})
	var clay_banks: Array = []
	for index in _count(profile.clay_deposits,rng): clay_banks.append(_shore(index,rng))
	var fungi: Array = []
	for index in _count(profile.mycelium_groups,rng):
		fungi.append({"bank":_shore(index,rng),"cells":_count(profile.mycelium_cells,rng),
			"mushrooms":_count(profile.mushrooms_per_group,rng),"near_forest":rng.randf() < 0.82})
	return {"forest":forest,"stone":stone,"clay":clay_banks,"fungi":fungi,"lone":_count(profile.lone_trees,rng)}

func _center(map: Draft, bank: int, others: Array, spacing: float, rng: RandomNumberGenerator) -> Vector2i:
	for attempt in ATTEMPTS_PER_OBJECT*2:
		var cell := _random_cell(map,rng)
		if not _bare_position(map,cell,bank,3): continue
		if others.any(func(other):return Vector2(other.cell).distance_to(Vector2(cell)) < spacing): continue
		return cell
	return Vector2i(-1,-1)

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

func _cluster(map: Draft, plan: Dictionary, count: int, radius: float, object_radius: float, occupied: Dictionary,
		rng: RandomNumberGenerator, forest: bool) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	var angle_offset := rng.randf_range(0,TAU)
	var grove := Vector2.RIGHT.rotated(angle_offset)*radius*0.4
	for attempt in count*ATTEMPTS_PER_OBJECT:
		if cells.size() == count: break
		var angle := rng.randf_range(0,TAU)
		var extent := sqrt(rng.randf())*radius
		if forest: extent *= 0.82+0.18*sin(angle*3.0+angle_offset)+0.12*cos(angle*5.0-angle_offset)
		var offset := Vector2.from_angle(angle)*extent
		if forest:
			offset.y *= 0.78
			offset = offset.rotated(angle_offset)
			if offset.distance_to(grove) < radius*0.23 or (offset.x > 0 and rng.randf() < 0.20): continue
		var cell: Vector2i = plan.cell+Vector2i(offset.round())
		if not _fits(map,occupied,cell,plan.bank,object_radius,not forest): continue
		if forest and cells.any(func(other):return Vector2i(other).distance_squared_to(cell) < 5): continue
		_claim(occupied,cell,object_radius)
		cells.append(cell)
	return cells

func _objects(map: Draft, profile: Profile, plan: Dictionary, occupied: Dictionary, rng: RandomNumberGenerator) -> bool:
	var tree_radius := Balance.TREE_PHYSICAL_RADIUS/Grid.CELL_SIZE
	var rock_radius := (Balance.ROCK_PHYSICAL_RADIUS+0.15)/Grid.CELL_SIZE
	for group in plan.forest:
		var cells := _cluster(map,group,group.count,group.radius,tree_radius,occupied,rng,true)
		if cells.size() != group.count: return false
		map.forest_groups.append(cells)
	for index in plan.lone:
		var found := false
		var bank := _shore(index,rng)
		for attempt in ATTEMPTS_PER_OBJECT:
			var cell := _random_cell(map,rng)
			if not _fits(map,occupied,cell,bank,tree_radius,false): continue
			if plan.forest.any(func(group):return Vector2(group.cell).distance_to(Vector2(cell)) < float(group.radius)+2): continue
			_claim(occupied,cell,tree_radius); map.lone_trees.append(cell); found = true; break
		if not found: return false
	for group in plan.stone:
		var cells := _cluster(map,group,group.count,profile.stone_group_radius/Grid.CELL_SIZE,rock_radius,occupied,rng,false)
		if cells.size() != group.count: return false
		map.stone_groups.append(cells)
	for index in plan.clay.size():
		var bank: int = plan.clay[index]
		var found := false
		for attempt in ATTEMPTS_PER_OBJECT*2:
			var cell := _random_cell(map,rng) if index % 5 == 4 else _near_river(map,profile,bank,rng)
			if not _fits(map,occupied,cell,bank,rock_radius,true): continue
			_claim(occupied,cell,rock_radius); map.clay.append(cell); found = true; break
		if not found: return false
	for group in plan.fungi:
		var cells := _fungi(map,plan.forest,group,occupied,rng)
		if cells.size() != group.cells: return false
		map.mycelium_groups.append(cells)
		for index in mini(group.mushrooms,cells.size()): map.mushrooms.append(cells[index])
	return true

static func _near_river(map: Draft, profile: Profile, bank: int, rng: RandomNumberGenerator) -> Vector2i:
	var along := rng.randi_range(4,map.channel.size()-5)
	var span := map.channel[along]
	var offset := ceili(rng.randf_range(profile.clay_distance_from_water.x,profile.clay_distance_from_water.y)/Grid.CELL_SIZE)
	var low := (bank == Draft.Bank.LARGE) == map.large_on_low_side
	return map.to_cell(span.x-offset if low else span.y+offset-1,along)

func _fungi(map: Draft, forest: Array, plan: Dictionary, occupied: Dictionary, rng: RandomNumberGenerator) -> Array[Vector2i]:
	var selected := Vector2i(-1,-1)
	var groves := forest.filter(func(row):return row.bank==plan.bank)
	for attempt in ATTEMPTS_PER_OBJECT*2:
		var cell := _random_cell(map,rng)
		if plan.near_forest and not groves.is_empty():
			var grove: Dictionary = groves[rng.randi_range(0,groves.size()-1)]
			var offset := Vector2.from_angle(rng.randf_range(0,TAU))*rng.randf_range(0.45,1.2)*float(grove.radius)
			cell = grove.cell+Vector2i(offset.round())
		if _fits(map,occupied,cell,plan.bank,0.72,true):
			selected = cell; break
	var cells: Array[Vector2i] = []
	if selected.x < 0: return cells
	for attempt in plan.cells*ATTEMPTS_PER_OBJECT:
		if cells.size() == plan.cells: break
		var cell := selected+Vector2i(rng.randi_range(-5,5),rng.randi_range(-4,4))
		if not _fits(map,occupied,cell,plan.bank,0.72,true): continue
		_claim(occupied,cell,0.32)
		cells.append(cell)
	return cells

func _animals(map: Draft, profile: Profile, occupied: Dictionary, rng: RandomNumberGenerator) -> bool:
	var non_grass := {}
	for cell in map.dirt+map.sand: non_grass[cell] = true
	for index in _count(profile.sheep_herds,rng):
		var bank := _shore(index,rng)
		var count := _count(profile.sheep_per_herd,rng)
		var offsets: Array[Vector2i] = [Vector2i.ZERO,Vector2i(-3,0),Vector2i(3,0),Vector2i(-2,3),Vector2i(2,-3),Vector2i(0,-4),Vector2i(0,4)]
		if count > offsets.size():
			for ring in range(2,ceili(sqrt(count))+1):
				for z in range(-ring,ring+1):
					for x in range(-ring,ring+1):
						if maxi(absi(x),absi(z))==ring: offsets.append(Vector2i(x,z)*3)
		var found := false
		for attempt in ATTEMPTS_PER_OBJECT*2:
			var center := _random_cell(map,rng)
			if not _bare_position(map,center,bank,9) or non_grass.has(center): continue
			var cells: Array[Vector2i] = []
			for offset in offsets:
				var cell: Vector2i = center+offset
				if non_grass.has(cell) or not _fits(map,occupied,cell,bank,2.0,true): continue
				cells.append(cell)
				if cells.size()==count: break
			if cells.size()!=count: continue
			for cell in cells: _claim(occupied,cell,Balance.SHEEP_NAV_RADIUS/Grid.CELL_SIZE)
			map.herds.append({"center":center,"cells":cells})
			found = true
			break
		if not found: return false
	return true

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
	for cells in [map.tree_cells(),map.stone_cells(),map.clay,map.mushrooms]:
		if not cells.any(func(cell):return map.bank_at(cell)==Draft.Bank.LARGE): return false
		if not cells.any(func(cell):return map.bank_at(cell)==Draft.Bank.SMALL): return false
	return map.camp_sites.size() == profile.min_camp_sites

func _connected_resources(map: Draft) -> bool:
	# The real navigation service validates the dry route network before scene materialization.
	var navigation := Nav.new(map.bounds)
	var water := {}
	for cell in map.water: water[cell] = true
	navigation.edit_terrain_cells(water)
	var sources := map.stone_cells()+map.clay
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
	var access := SourceAccess.new()
	access.navigation = navigation
	for group in [[map.stone_cells(),Deposit],[map.clay,Deposit],[map.tree_cells(),TreeSource]]:
		var reachable := false
		for cell in group[0]:
			if map.bank_at(cell) != Draft.Bank.LARGE: continue
			var source: RefCounted = group[1].new(&"map_validation",Coordinates.to_sim(navigation.cell_to_world(cell)))
			if access.resolve(source,Coordinates.to_sim(anchor)) is Vector2:
				reachable = true
				break
		if not reachable: return false
	return true
