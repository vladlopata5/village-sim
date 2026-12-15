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
			building(Types.FOOD,"kitchen","Грибы + топливо или мука + топливо + вода → 2 порции за 30 минут. Повар: 1; носильщик: 1."),
			building(Types.SAWMILL,"saw","Производство досок из брёвен."),
			building(Types.WEAVER_WORKSHOP,"loom","1 шерсть → 1 шерстяная ткань за 60 рабочих минут."),
			building(Types.TAILOR_WORKSHOP,"needle","3 шерстяные ткани → 1 шерстяная одежда за 120 рабочих минут."),
			building(Types.WINDMILL,"windmill","2 пшеницы → 1 мука за 60 рабочих минут. Мельник: 1; носильщик необязателен."),
			building(Types.POTTERY_WORKSHOP,"pottery","1 глина + 1 топливо → 1 кирпич за 30 рабочих минут."),
			building(Types.STONEMASON_WORKSHOP,"rock","1 камень → 1 каменный кирпич за 30 рабочих минут. Каменотёс: 1; носильщик: 1."),
		]},
		{"id":&"agriculture","title":"Сельское хозяйство","entries":[
			building(Types.FARM,"wheat","Полевые работы и обмолот: сноп → пшеница и солома. Фермер: 1; носильщик необязателен."),
			building(Types.SHEPHERD_HUT,"home","Содержание 8 животных. Пастух: 1; носильщик: 1 (необязателен)."),
		]},
		{"id":&"logistics","title":"Логистика","entries":[
			building(Types.STORAGE,"storage","Хранение ресурсов и работа носильщиков."),
			building(Types.WELL,"well","Общедоступный бесконечный источник воды. Набор — 10 минут."),
		]},
		{"id":&"settlement","title":"Поселение","entries":[
			building(Types.HOME,"home","Жильё и отдых жителей."),
		]},
		{"id":&"social","title":"Общественные","entries":[
			building(Types.DINING_HALL,"kitchen","6 мест для еды, 20 готовых порций простого тира. Носильщик: 1. Производства нет."),
			building(Types.BENCH,"home","2 общих места для еды, досуга и общения. Привлекательность досуга: 1000. Без работников."),
			building(Types.GAZEBO,"home","4 общих места для общения, еды и досуга. Привлекательность досуга: 1200."),
		]},
		{"id":&"decoration","title":"Декор","entries":[
			building(Types.FLOWERBED,"clay","Декоративная клумба. Без работников, производства и бонусов."),
		]},
	]
static func building(type: int, icon: String, description: String) -> Dictionary:
	var definition = Definition.for_type(type)
	return {"id":StringName("building_%d" % type),"action":&"building","definition":definition,"name":definition.display_name,"icon":icon,"description":description}
