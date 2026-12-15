extends Control
## Temporary card pictograms share a tile, palette, and coordinate system.
const TILE := Color("#263637")
const INK := Color("#dfede7")
const GREEN := Color("#9fd59f")
const GOLD := Color("#edcb82")
const RED := Color("#ef9e90")
const BLUE := Color("#9ec5e3")

const StateText = preload("res://scripts/resident_state_text.gd")
const NEED_KINDS := [&"hunger", &"fatigue", &"social", &"leisure"]
const NEED_TITLES := ["Голод", "Усталость", "Общение", "Досуг"]
const MOOD_TITLES := ["Очень плохое", "Плохое", "Обычное", "Хорошее", "Отличное"]
const SOCIAL_TITLES := ["Достаточно общения", "Хочется поговорить", "Не хватает общения", "Сильно не хватает общения"]
const LEISURE_TITLES := ["Достаточно досуга", "Хочется развлечься", "Не хватает досуга", "Сильно не хватает досуга"]

static func mood_level(value: float) -> int:
	var level := 0
	for limit in [25, 40, 60, 75]:
		if value >= limit: level += 1
	return level

static func need_level(deficit: int) -> int:
	return mini(floori(deficit / 25.0), 3)

static func mood_hint(value: float) -> String:
	return "Настроение: " + MOOD_TITLES[mood_level(value)]

static func need_hint(index: int, deficit: int) -> String:
	var description: String
	match index:
		0: description = StateText.hunger_description(deficit)
		1: description = StateText.fatigue_description(deficit)
		2: description = SOCIAL_TITLES[need_level(deficit)]
		3: description = LEISURE_TITLES[need_level(deficit)]
	return NEED_TITLES[index] + ": " + description

var kind: StringName
var state: int

func configure(icon: StringName, level: int, description: String) -> void:
	tooltip_text = description
	mouse_filter = MOUSE_FILTER_PASS
	if kind != icon or state != level:
		kind = icon
		state = level
		queue_redraw()

func _draw() -> void:
	var side := minf(size.x, size.y)
	draw_set_transform((size - Vector2.ONE * side) * 0.5, 0.0, Vector2.ONE * side / 32.0)
	draw_circle(Vector2(16, 16), 15, TILE, true, -1, true)
	match kind:
		&"portrait":
			draw_circle(Vector2(16, 12), 5, BLUE, true, -1, true)
			draw_arc(Vector2(16, 26), 8, PI, TAU, 20, BLUE, 4, true)
		&"mood":
			var color: Color = [RED, RED, GOLD, GREEN, GREEN][state]
			draw_arc(Vector2(16, 16), 10, 0, TAU, 32, color, 1.5, true)
			for x in [12, 20]:
				draw_circle(Vector2(x, 13), 1.2, color, true, -1, true)
			var curve := float(state - 2) * 1.7
			draw_polyline(PackedVector2Array([Vector2(11, 19), Vector2(14, 19 + curve), Vector2(18, 19 + curve), Vector2(21, 19)]), color, 1.5, true)
		&"hunger":
			draw_circle(Vector2(12, 17), 6, RED, true, -1, true)
			draw_circle(Vector2(20, 17), 6, RED, true, -1, true)
			draw_line(Vector2(16, 13), Vector2(18, 7), GREEN, 2, true)
			if state >= 1: draw_circle(Vector2(24, 13), 5, TILE, true, -1, true)
			if state >= 2: draw_circle(Vector2(23, 21), 5, TILE, true, -1, true)
			if state >= 3: draw_circle(Vector2(9, 13), 6, TILE, true, -1, true)
		&"fatigue":
			if state <= 1:
				draw_circle(Vector2(16, 16), 5, GOLD, true, -1, true)
				for i in range(8 if state == 0 else 4):
					var ray := Vector2.from_angle(TAU * i / 8)
					draw_line(Vector2(16, 16) + ray * 7, Vector2(16, 16) + ray * 10, GOLD, 1.5, true)
			else:
				draw_circle(Vector2(16, 16), 8, BLUE, true, -1, true)
				draw_circle(Vector2(19 + (state - 2) * 2, 12), 7, TILE, true, -1, true)
		&"social":
			for i in range(4 - state):
				var center := Vector2(10 + (i % 2) * 11, 10 + (i / 2.0 - (i % 2) / 2.0) * 11)
				draw_circle(center, 4.1, BLUE, false, 1.2, true)
				draw_line(center + Vector2(-2, 3), center + Vector2(-3, 5), BLUE, 1.2, true)
		&"leisure":
			var flower := Vector2(16 + state * 2.0, 12 + state * 2.0)
			draw_line(Vector2(15, 25), flower, GREEN if state < 2 else GOLD, 1.5, true)
			for i in range(5 - state):
				draw_circle(flower + Vector2.from_angle(TAU * i / 5) * 4, 2.3, RED if state < 2 else GOLD, true, -1, true)
			draw_circle(flower, 1.8, GOLD, true, -1, true)
		&"moodlet":
			var color := GREEN if state > 0 else (RED if state < 0 else GOLD)
			draw_arc(Vector2(16, 16), 9, 0, TAU, 28, color, 1.4, true)
			draw_line(Vector2(11, 16), Vector2(21, 16), color, 1.7, true)
			if state > 0: draw_line(Vector2(16, 11), Vector2(16, 21), color, 1.7, true)
			if state == 0: draw_circle(Vector2(16, 16), 3, color, true, -1, true)
		&"skill":
			draw_polyline(PackedVector2Array([Vector2(8, 19), Vector2(16, 11), Vector2(24, 19)]), GOLD, 1.8, true)
			draw_polyline(PackedVector2Array([Vector2(8, 23), Vector2(16, 15), Vector2(24, 23)]), GREEN, 1.5, true)
		&"female":
			draw_arc(Vector2(16, 11), 5, 0, TAU, 24, INK, 1.8, true)
			draw_line(Vector2(16, 16), Vector2(16, 26), INK, 1.8, true)
			draw_line(Vector2(12, 21), Vector2(20, 21), INK, 1.8, true)
		&"male":
			draw_arc(Vector2(13, 19), 5, 0, TAU, 24, INK, 1.8, true)
			draw_line(Vector2(16.5, 15.5), Vector2(23, 9), INK, 1.8, true)
			draw_polyline(PackedVector2Array([Vector2(18, 9), Vector2(23, 9), Vector2(23, 14)]), INK, 1.8, true)
		&"gear":
			draw_arc(Vector2(16, 16), 7, 0, TAU, 28, INK, 2, true)
			draw_arc(Vector2(16, 16), 3, 0, TAU, 20, INK, 1.6, true)
			for i in range(8):
				var tooth := Vector2.from_angle(TAU * i / 8)
				draw_line(Vector2(16, 16) + tooth * 7, Vector2(16, 16) + tooth * 10, INK, 2.5, true)
		&"target":
			draw_arc(Vector2(16, 16), 7, 0, TAU, 24, INK, 1.5, true)
			for i in range(4):
				var ray := Vector2.from_angle(TAU * i / 4)
				draw_line(Vector2(16, 16) + ray * 5, Vector2(16, 16) + ray * 10, INK, 1.5, true)
