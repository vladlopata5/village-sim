extends RefCounted
enum Type { MALE, FEMALE }

static func display_name(sex: Type) -> String:
	return "Женский" if sex == Type.FEMALE else "Мужской"
