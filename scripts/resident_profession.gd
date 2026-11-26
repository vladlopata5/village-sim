extends RefCounted
## Assigned profession is resident data, separate from permanent skill XP.
enum Type { NONE, PORTER, GATHERER, BUILDER, LUMBERJACK, SAWYER, MINER, COOK, SHEPHERD, WEAVER, TAILOR, FARMER, MILLER, CLAY_DIGGER, POTTER, STONEMASON }

static func display_name(profession: Type) -> String:
	match profession:
		Type.PORTER: return "Носильщик"
		Type.GATHERER: return "Собиратель"
		Type.BUILDER: return "Строитель"
		Type.LUMBERJACK: return "Лесоруб"
		Type.SAWYER: return "Пильщик"
		Type.MINER: return "Камнедобытчик"
		Type.COOK: return "Повар"
		Type.SHEPHERD: return "Пастух"
		Type.WEAVER: return "Ткач"
		Type.TAILOR: return "Портной"
		Type.FARMER: return "Фермер"
		Type.MILLER: return "Мельник"
		Type.CLAY_DIGGER: return "Глинокоп"
		Type.POTTER: return "Гончар"
		Type.STONEMASON: return "Каменотёс"
		_: return "Без профессии"

# Representative core operations. Their existing first skill is the professional skill;
# auxiliary delivery and secondary Crafting awards do not redefine the profession.
const Operations = preload("res://scripts/work_operation_skills.gd")
const PROFESSIONAL_OPERATIONS := {
	Type.PORTER: &"delivery", Type.GATHERER: &"gather_mushroom", Type.BUILDER: &"construction",
	Type.LUMBERJACK: &"chop_tree", Type.SAWYER: &"sawmill_plank", Type.MINER: &"mine_stone",
	Type.COOK: &"fried_mushroom", Type.SHEPHERD: &"shearing", Type.WEAVER: &"wool_cloth",
	Type.TAILOR: &"wool_clothing", Type.FARMER: &"plow", Type.MILLER: &"mill_flour",
	Type.CLAY_DIGGER: &"mine_clay", Type.POTTER: &"fire_brick", Type.STONEMASON: &"cut_stone_brick"
}
static func professional_skill(profession: Type) -> int:
	var operation: StringName = PROFESSIONAL_OPERATIONS.get(profession, &"")
	if Operations.OPERATIONS.has(operation): return Operations.OPERATIONS[operation][0]
	if Operations.RECIPES.has(operation): return Operations.RECIPES[operation][0]
	return -1 # NONE has no professional skill.
