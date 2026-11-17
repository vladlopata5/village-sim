extends RefCounted
## Read-only candidates for one LEISURE start. Ownership remains in BuildingUse3D.
const C=preload("res://scripts/world_3d/world_coordinates.gd")
const Purpose=preload("res://scripts/building_slot_purpose.gd").Type
const HERE_WEIGHT:=500.0
const DISTANCE_PENALTY:=100.0
static func weight(bonus: float, distance: float) -> float:
	if not is_finite(bonus) or not is_finite(distance) or distance<0:return 0.0
	return maxf(0.0,HERE_WEIGHT+bonus-DISTANCE_PENALTY*distance)
static func collect(buildings: Array, locations: RefCounted, uses: RefCounted, navigation: RefCounted, origin: Vector3) -> Array:
	var options: Array=[{"id":&"","option_weight":HERE_WEIGHT}]
	if not origin.is_finite() or not navigation.is_world_walkable(origin):return options
	for building in buildings:
		if not building.is_built() or not building.definition.allows_leisure:continue
		if uses.choices(building.id,Purpose.VISITOR,origin).is_empty():continue
		var point: Variant=locations.get_position(building.id)
		if not point is Vector2:continue
		var target:=C.to_world(point)
		var bonus: float=building.definition.leisure_bonus
		if weight(bonus,origin.distance_to(target))<=0:continue # Lower bound only, before pathfinding.
		var raw: PackedVector3Array=navigation.find_raw_path(origin,target)
		var path: PackedVector3Array=navigation.smooth_path(raw)
		if path.is_empty() or not navigation.is_raw_path_walkable(path):continue
		var length:=0.0
		for index in range(1,path.size()):length+=path[index-1].distance_to(path[index])
		var value:=weight(bonus,length)
		if value<=0:continue
		# Cache only this selection's raw route; the executor validates revision/origin.
		options.append({"id":building.id,"point":point,"distance":length,"option_weight":value,"prepared":{"navigation_id":navigation.get_instance_id(),"revision":navigation.revision,"start":origin,"target":target,"raw":raw}})
	return options # One row per object, regardless of free place count.
