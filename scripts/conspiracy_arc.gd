extends RefCounted
## Ending rules and presentation labels for this arc. The director owns slots and casts.
const Traits = preload("res://scripts/trait_type.gd").Type
const STATUS := "suspicious"
const THEMES := {
	"suspicion": ["Подозрительность", "Скрытый смысл", "Необычный знак", "Толкование знаков", "suspicion"],
	"investigation": ["Расследование", "Сбор улик", "Новая зацепка", "Проверка улик", "conviction"],
	"conspiracy_theory": ["Теория заговора", "Связь событий", "Объяснение теории", "Доводы о заговоре", ""],
	"paranoia": ["Паранойя", "Скрытые намерения", "Ощущение угрозы", "Опасения героя", "suspicion"],
	"enlightenment": ["Прозрение", "Пересмотр слухов", "Опровержение", "Проверка слухов", ""],
	"cult": ["Культ", "Круг сторонников", "Согласие сторонников", "Обсуждение учения", ""],
	"CONSPIRACIST": ["Конспиролог", "Поиск скрытых связей", "Подозрение", "Версия конспиролога", ""],
	"GURU": ["Гуру", "Смысл учения", "Отношение к учению", "Пояснение гуру", ""],
}

static func thought(id: String, state: Dictionary = {}) -> Dictionary:
	var topic: Array = THEMES[id]
	var thought_info := {"definition_id": id, "topic": topic[1]}
	var counter: String = topic[4]
	if not counter.is_empty():
		thought_info["counter"] = counter
		thought_info["value"] = state[counter]
	return thought_info

static func resident_theme(person: RefCounted) -> String:
	if person == null: return ""
	if person.has_trait(Traits.GURU): return "GURU"
	return "CONSPIRACIST" if person.has_trait(Traits.CONSPIRACIST) else ""

static func ending(story: Dictionary, hero: RefCounted, people: Array, minute: int, expired: bool) -> Dictionary:
	if hero == null: return {}
	var state: Dictionary = story.state
	match story.definition_id:
		"suspicion":
			if state.suspicion >= 5: return {"reason":"suspicion_confirmed","next":"investigation"}
			if state.suspicion <= -3: return {"reason":"suspicion_dismissed"}
		"investigation":
			if state.conviction >= 5: return {"reason":"conviction_confirmed","next":"conspiracy_theory"}
			if state.conviction <= -3: return {"reason":"conviction_rejected","next":"enlightenment"}
		"conspiracy_theory":
			if not expired: return {}
			var others := 0
			var suspicious := 0
			for resident in people:
				if resident == hero: continue
				others += 1
				if resident.moodlets.has_type(STATUS,minute): suspicious += 1
			state["suspicious_others"] = suspicious
			state["other_residents"] = others
			if others == 0 or suspicious * 10 < others:
				return {"reason":"conspiracy_isolated","next":"paranoia"}
			if suspicious * 10 <= others * 3:
				return {"reason":"conspiracy_doubted","next":"enlightenment"}
			return {"reason":"conspiracy_spread","next":"cult"}
		"paranoia":
			if state.suspicion <= 0: return {"reason":"paranoia_relented","next":"enlightenment"}
			if expired: return {"reason":"became_conspiracist","grant":Traits.CONSPIRACIST}
		"cult":
			if expired and hero.has_trait(Traits.FOOLISH): return {"reason":"became_guru","replace":Traits.GURU}
	return {}
