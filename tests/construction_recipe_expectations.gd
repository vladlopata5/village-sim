extends RefCounted
## Independent expected balance; production reads BuildingDefinition, never this fixture.
const T = preload("res://scripts/building_type.gd").Type
const R = preload("res://scripts/resource_type.gd").Type
const COSTS = {
	T.BENCH: {R.LOG:1,R.PLANK:1},
	T.DINING_HALL: {R.LOG:6,R.STONE:2,R.STRAW:4},
	T.GATHERER_HUT: {R.LOG:6,R.STONE:1,R.STRAW:4},
	T.LUMBERJACK_HUT: {R.LOG:8,R.STRAW:4},
	T.CLAY_HUT: {R.LOG:4,R.STONE:2,R.STRAW:4},
	T.QUARRY: {R.LOG:2,R.STONE:3,R.STRAW:4},
	T.SHEPHERD_HUT: {R.LOG:4,R.PLANK:4,R.STRAW:8},
	T.HOME: {R.LOG:6,R.STONE:2,R.STRAW:4},
	T.FOOD: {R.LOG:4,R.STONE:2,R.CLAY:1,R.STRAW:4},
	T.STORAGE: {R.LOG:8,R.STONE:4,R.STRAW:4},
	T.WELL: {R.LOG:4,R.STONE:4},
	T.SAWMILL: {R.LOG:8,R.STONE:4,R.STRAW:4},
	T.FARM: {R.LOG:6,R.STONE:2,R.STRAW:6},
	T.WINDMILL: {R.LOG:4,R.PLANK:5,R.STONE:4,R.STRAW:4},
	T.WEAVER_WORKSHOP: {R.LOG:4,R.PLANK:6,R.STONE:2,R.STRAW:8},
	T.TAILOR_WORKSHOP: {R.LOG:6,R.PLANK:5,R.STONE:2,R.STRAW:8},
	T.POTTERY_WORKSHOP: {R.LOG:4,R.PLANK:4,R.STONE:2,R.CLAY:4},
	T.STONEMASON_WORKSHOP: {R.LOG:4,R.PLANK:4,R.STONE:4,R.STRAW:8},
	T.GAZEBO: {R.LOG:4,R.PLANK:2,R.STRAW:4},
	T.FLOWERBED: {R.PLANK:1,R.STONE:1},
}

# Synthetic one-material tests isolate existing ownership/timing, not type stages.
static func prepare_source(container: RefCounted) -> bool:
	# Controlled integration supply; ordinary new-game warehouse quotas are unchanged.
	var categories=preload("res://scripts/resource_category.gd").Type
	return container.set_category_quotas({categories.PLANK:30,categories.STRAW:10,categories.CLAY:5,categories.STONE_BRICK:5})
static func single_stage(definition: RefCounted) -> void:
	definition.construction_stages.clear()
	definition.construction_stages.append(preload("res://scripts/construction_stage.gd").new(&"fixture","Строительство",definition.construction_requirements,definition.construction_work_required,&"complete"))
static func complete(site: RefCounted, activate: bool = true) -> void:
	for index in range(site.definition.construction_stages.size()+1):
		if site.can_complete_construction():break
		var stage: RefCounted=site.current_construction_stage()
		for resource in stage.materials:
			var missing: int=site.get_uncovered_construction_amount(resource)
			if missing>0:assert(site.add_delivered_material(resource,missing))
		assert(site.add_construction_work(site.current_work_remaining()))
	if activate:assert(site.complete_construction())
