extends RefCounted
## Presentation metadata only; recipes, geometry and capacity belong to Definition.
const Definition = preload("res://scripts/building_definition.gd")
const Types = preload("res://scripts/building_type.gd").Type
static func categories() -> Array:
	return [
		{"id":&"extraction","title":"Добыча","entries":[
			building(Types.LUMBERJACK_HUT,"tree","Рубка, сбор древесины и посадка деревьев при хижине."),
			building(Types.GATHERER_HUT,"basket","Сбор грибов и доставка их в хижину."),
			building(Types.CLAY_HUT,"clay","Добыча и сбор глины в рабочей области хижины."),
			building(Types.QUARRY,"rock","Добыча и сбор камня в рабочей области каменоломни."),
		]},
		{"id":&"production","title":"Производство","entries":[
			building(Types.FOOD,"kitchen","Готовит еду из грибов и печёт хлеб."),
			building(Types.SAWMILL,"saw","Производство досок из брёвен."),
			building(Types.WEAVER_WORKSHOP,"loom","Перерабатывает шерсть в ткань."),
			building(Types.TAILOR_WORKSHOP,"needle","Шьёт одежду из шерстяной ткани."),
			building(Types.WINDMILL,"windmill","Перемалывает пшеницу в муку."),
			building(Types.POTTERY_WORKSHOP,"pottery","Обжигает глиняный кирпич."),
			building(Types.STONEMASON_WORKSHOP,"rock","Обрабатывает камень, получая каменный кирпич."),
		]},
		{"id":&"agriculture","title":"Сельское хозяйство","entries":[
			building(Types.FARM,"wheat","Полевые работы и обмолот зерна."),
			building(Types.SHEPHERD_HUT,"home","Содержание овец и сбор шерсти."),
		]},
		{"id":&"logistics","title":"Логистика","entries":[
			building(Types.STORAGE,"storage","Хранение ресурсов и работа носильщиков."),
			building(Types.WELL,"well","Общий источник воды."),
		]},
		{"id":&"settlement","title":"Поселение","entries":[
			building(Types.HOME,"home","Жильё и отдых жителей."),
		]},
		{"id":&"social","title":"Общественные","entries":[
			building(Types.DINING_HALL,"kitchen","Место для общей трапезы."),
			building(Types.BENCH,"home","Место для еды, отдыха и общения."),
			building(Types.GAZEBO,"home","Крытое место для общения, еды и отдыха."),
		]},
		{"id":&"decoration","title":"Декор","entries":[
			building(Types.FLOWERBED,"clay","Клумба для украшения поселения."),
		]},
	]
static func building(type: int, icon: String, description: String) -> Dictionary:
	var definition = Definition.for_type(type)
	return {"id":StringName("building_%d" % type),"action":&"building","definition":definition,"name":definition.display_name,"icon":icon,"description":description}
