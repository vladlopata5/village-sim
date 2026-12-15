extends PanelContainer
# Presentation counters for focused UI diagnostics; never used by simulation.
var refresh_count := 0
@export var close_path: NodePath
var inventory_body: VBoxContainer
var equipment_label: Label
var equipment_quality: Label
var equipment_durability: Label
var durability_bar: ProgressBar
var _equipment_view: RefCounted
var clock: Node
@onready var moodlet_icons: HFlowContainer = _widget("Moodlets")
var _visible_moodlets := {}
var _moodlet_store: RefCounted
var _moodlet_rows: Array = []
const NeedMoodlets = preload("res://scripts/need_moodlet_rules.gd")
const MOODLET_NAMES = {"angry":"Разгневан", "well_fed":"Вкусно поел", "pride":"Гордость", "admiration":"Восхищение", "success_envy":"Зависть к чужому успеху", "work_satisfaction":"Удовлетворение от работы"}
var _refresh_elapsed := 0.0
func _widget(id: String) -> Node:
	return get_node(close_path) if id == "Close" else get_node("%" + id)

## The card reads the selection's data; it keeps no copy of resident fields.
const Trait = preload("res://scripts/trait_type.gd")
const Skill = preload("res://scripts/skill_type.gd")
const Assignment = preload("res://scripts/resident_assignment.gd")
const ResidentData = preload("res://scripts/resident_data.gd")
const Sex = preload("res://scripts/resident_sex.gd")
const Icon = preload("res://scripts/ui/resident_card_icon.gd")
const Links = preload("res://scripts/social_link_store.gd")
const Balance = preload("res://scripts/balance_config.gd")
const Result = preload("res://scripts/confirmed_game_result.gd")
const Family = preload("res://scripts/resident_family.gd")
const ResidentSelection = preload("res://scripts/resident_selection.gd")
const Profession = preload("res://scripts/resident_profession.gd")
const Activity = preload("res://scripts/resident_activity.gd")
const TRAIT_DETAILS := {
	Trait.Type.SOCIABLE: "Охотно ищет компанию.",
	Trait.Type.INTROVERTED: "Предпочитает уединение и знакомых собеседников.",
	Trait.Type.INDUSTRIOUS: "Охотно берётся за работу.",
	Trait.Type.LAZY: "Предпочитает дела, требующие меньше усилий.",
	Trait.Type.GLUTTON: "Любит поесть.",
	Trait.Type.RESTLESS: "Тянется к прогулкам и развлечениям.",
	Trait.Type.FOOLISH: "Склонен поступать чудаковато.",
	Trait.Type.PRUDENT: "Взвешивает свои решения.",
	Trait.Type.CARING: "Проявляет внимание к окружающим.",
	Trait.Type.HOTHEADED: "Сильнее меняет мнение под впечатлением от общения.",
	Trait.Type.CALM: "Медленнее меняет мнение о собеседниках.",
	Trait.Type.HASTY: "Работает быстрее и быстрее устаёт.",
	Trait.Type.DELIBERATE: "Работает неспешно и медленнее устаёт.",
	Trait.Type.CONSPIRACIST: "Ищет скрытые причины происходящего.",
	Trait.Type.GURU: "Склонен смотреть на происходящее отстранённо.",
}
var _need_icons: Array[Icon] = []
var _need_bar_icons: Array[Icon] = []
var _need_bars: Array[ProgressBar] = []
var _work_place_row: HBoxContainer
var _selection: ResidentSelection
var _control: RefCounted
var _links: Links
var _family: Family
var _assignment_resident: ResidentData
@onready var assignment_list: VBoxContainer = _widget("Assignments")
signal work_area_requested(resident_id: String)
var work_place_label: Label
enum WorkAction { ASSIGN_BUILDING, ASSIGN_AREA, CLEAR }
var workplace_menu: MenuButton
var workplace_target: Button
signal workplace_requested(resident_id: String)
signal invite_requested(person: ResidentData)
signal home_focus_requested(position: Vector2)
signal work_building_requested(id: StringName)
signal work_area_view_requested(id: StringName)
var profession_choice: OptionButton
var intent_label: Label
var summary_label: Label
@onready var home_label: Button = _widget("Home")
@onready var name_label: Label = _widget("Name")
@onready var age_label: Label = _widget("Age")
@onready var family_label: Label = _widget("Family")
@onready var traits_label: Label = _widget("Traits")
@onready var activity_label: Label = _widget("Activity")
@onready var close_button: Button = _widget("Close")

func _ready() -> void:
	hide()
	inventory_body=VBoxContainer.new();inventory_body.name="Inventory"
	get_node("%Content").add_child(inventory_body)
	for text in ["Одежда", "", "", ""]:
		var label:=Label.new();label.text=text;label.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART;inventory_body.add_child(label)
	equipment_label=inventory_body.get_child(1);equipment_quality=inventory_body.get_child(2);equipment_durability=inventory_body.get_child(3)
	durability_bar=ProgressBar.new();durability_bar.max_value=100;durability_bar.show_percentage=false;durability_bar.custom_minimum_size.y=14;inventory_body.add_child(durability_bar)
	visibility_changed.connect(_bind_equipment)
	_widget("Portrait").configure(&"portrait", 0, "")
	for icon_name in Icon.NEED_KINDS:
		var compact := _icon(30)
		_widget("NeedIcons").add_child(compact)
		_need_icons.append(compact)
		var row := HBoxContainer.new()
		_widget("NeedBars").add_child(row)
		var row_icon := _icon(26)
		row.add_child(row_icon)
		_need_bar_icons.append(row_icon)
		var bar := _progress_bar(9, Icon.GREEN)
		row.add_child(bar)
		_need_bars.append(bar)
	visibility_changed.connect(_bind_moodlets)
	summary_label = _widget("Summary")
	summary_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	profession_choice = OptionButton.new()
	profession_choice.fit_to_longest_item=false
	profession_choice.clip_text=true
	profession_choice.focus_mode = Control.FOCUS_NONE
	for profession in Profession.Type.values():
		profession_choice.add_item(Profession.display_name(profession), profession)
	profession_choice.item_selected.connect(_on_profession_selected)
	work_place_label = Label.new()
	work_place_label.clip_text = true
	work_place_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	work_place_label.mouse_filter = Control.MOUSE_FILTER_PASS
	work_place_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_work_place_row = HBoxContainer.new()
	_work_body().add_child(_work_place_row)
	_work_place_row.add_child(work_place_label)
	workplace_menu = MenuButton.new()
	workplace_menu.flat = false
	workplace_menu.tooltip_text = "Управление рабочим местом"
	workplace_menu.about_to_popup.connect(_prepare_work_menu)
	workplace_menu.get_popup().id_pressed.connect(_choose_work_action)
	_add_work_button(workplace_menu, &"gear")
	workplace_target = Button.new()
	workplace_target.tooltip_text = "Открыть рабочее место"
	workplace_target.pressed.connect(_open_work_place)
	_add_work_button(workplace_target, &"target")
	_work_body().add_child(profession_choice)
	intent_label = Label.new()
	intent_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_work_body().add_child(intent_label)
	_widget("SkillsToggle").toggled.connect(_show_full_skills)
	home_label.pressed.connect(_focus_home)
	get_node("%ClearHome").pressed.connect(_clear_home)
	_widget("InviteVisitor").pressed.connect(_invite_selected_visitor)

func bind_control(control: RefCounted) -> void:
	if _family != null:
		_family.kinship_changed.disconnect(_refresh_family)
		_family.romance_changed.disconnect(_on_romance_changed)
	if _control != null and _control.home_changed.is_connected(_on_home_changed): _control.home_changed.disconnect(_on_home_changed)
	if _control != null and _control.residents_changed.is_connected(_on_roster_changed): _control.residents_changed.disconnect(_on_roster_changed)
	if _control != null and _control.has_signal("work_assignment_changed") and _control.work_assignment_changed.is_connected(_work_changed): _control.work_assignment_changed.disconnect(_work_changed)
	if _control != null and _control.get("work_areas") != null and _control.get("work_areas").changed.is_connected(_areas_changed): _control.get("work_areas").changed.disconnect(_areas_changed)
	if _control != null and _control.get("work_areas") != null and _control.get("work_areas").presentation_changed.is_connected(_areas_changed): _control.get("work_areas").presentation_changed.disconnect(_areas_changed)
	if _control != null and _control.has_signal("building_name_changed"): _control.building_name_changed.disconnect(_on_building_name_changed)
	if _links != null:
		_links.transition_committed.disconnect(_on_link_transition)
	_control = control
	_links = control.get("social_links")
	if _links != null:
		_links.transition_committed.connect(_on_link_transition)
	_family = control.get("family")
	if _family != null:
		_family.kinship_changed.connect(_refresh_family)
		_family.romance_changed.connect(_on_romance_changed)
	if _control.has_signal("work_assignment_changed"): _control.work_assignment_changed.connect(_work_changed)
	if _control.has_signal("building_name_changed"): _control.building_name_changed.connect(_on_building_name_changed)
	if _control.get("work_areas") != null: _control.get("work_areas").changed.connect(_areas_changed)
	if _control.get("work_areas") != null: _control.get("work_areas").presentation_changed.connect(_areas_changed)
	_areas_changed()
	_control.residents_changed.connect(_on_roster_changed)
	_on_roster_changed()
	_control.home_changed.connect(_on_home_changed)
	_refresh_home()
	_refresh_assignments()

func _invite_selected_visitor() -> void:
	var person := _selection.selected_resident if _selection != null else null
	if person != null and person.is_visitor: invite_requested.emit(person)

func _on_profession_selected(index: int) -> void:
	if _control != null and _selection != null and _selection.selected_resident != null:
		_control.assign_profession(_selection.selected_resident.id, profession_choice.get_item_id(index))
	_refresh_work_place()
	_refresh()

func bind_selection(selection: ResidentSelection) -> void:
	if _selection != null and _selection.selection_changed.is_connected(_on_selection_changed): _selection.selection_changed.disconnect(_on_selection_changed)
	_selection = selection
	_selection.selection_changed.connect(_on_selection_changed)
	_on_selection_changed()

func _process(delta: float) -> void:
	if not is_visible_in_tree(): return
	_refresh_elapsed += delta
	if _refresh_elapsed < 0.25: return
	_refresh_elapsed = 0.0
	_refresh()
	_refresh_home()
	_refresh_work_place()
	if _widget("Bio").is_visible_in_tree(): _refresh_family()

func _refresh() -> void:
	refresh_count += 1
	if _selection == null or _selection.selected_resident == null:
		return
	var data: ResidentData = _selection.selected_resident
	summary_label.text = Profession.display_name(data.profession)
	name_label.text = data.resident_name + ("  ♀\uFE0E" if data.sex == Sex.Type.FEMALE else "  ♂\uFE0E")
	name_label.tooltip_text = Sex.display_name(data.sex)
	age_label.text = "Возраст: %d %s" % [data.age, _year_word(data.age)]
	age_label.tooltip_text = data.age_stage_name()
	if profession_choice.selected != -1 or profession_choice.text.is_empty():
		profession_choice.select(-1)
		profession_choice.text = "Сменить профессию"
	profession_choice.disabled = _control == null
	var intent = _control.current_intent(data.id) if _control != null else null
	var reason: String = String(intent.reason_id) if intent != null else ""
	var activity_text := _activity_text(data.activity)
	if reason == "vent_anger":
		activity_text = "Идёт выпустить злость" if data.activity == Activity.Type.MOVING else "Выпускает злость"
	elif data.activity == Activity.Type.MOVING:
		var intent_text := _intent_text(reason)
		if not intent_text.is_empty(): activity_text = intent_text
	activity_label.text = "Занятие: " + activity_text
	activity_label.tooltip_text = activity_label.text
	_refresh_states(data)
	refresh_work_task()

func _year_word(years: int) -> String:
	if years % 100 in range(11, 15): return "лет"
	if years % 10 == 1: return "год"
	return "года" if years % 10 in [2, 3, 4] else "лет"

func _icon(side: float) -> Icon:
	var icon := Icon.new()
	icon.custom_minimum_size = Vector2(side, side)
	return icon

func _progress_bar(height: float, color: Color) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.custom_minimum_size.y = height
	bar.mouse_filter = Control.MOUSE_FILTER_PASS
	var track := StyleBoxFlat.new()
	track.bg_color = Color("#273635")
	track.set_corner_radius_all(4)
	bar.add_theme_stylebox_override("background", track)
	var fill := track.duplicate() as StyleBoxFlat
	fill.bg_color = color
	bar.add_theme_stylebox_override("fill", fill)
	return bar

func _refresh_states(data: ResidentData) -> void:
	_widget("Mood").configure(&"mood", Icon.mood_level(data.mood), Icon.mood_hint(data.mood))
	for i in Icon.NEED_KINDS.size():
		var deficit: int = data.get_need(i).value
		var state := Icon.need_level(deficit)
		var description := Icon.need_hint(i, deficit)
		_need_icons[i].configure(Icon.NEED_KINDS[i], state, description)
		_need_bar_icons[i].configure(Icon.NEED_KINDS[i], state, description)
		_need_bars[i].value = 100 - deficit
		_need_bars[i].tooltip_text = description

func _activity_text(activity: Activity.Type) -> String:
	match activity:
		Activity.Type.TALKING: return "Разговаривает"
		Activity.Type.RELAXING: return "Развлекается"
		Activity.Type.RESTING: return "Отдыхает"
		Activity.Type.MOVING: return "Идёт"
		Activity.Type.SLEEPING: return "Спит"
		Activity.Type.WORKING: return "Работает"
		Activity.Type.EATING: return "Ест"
		Activity.Type.HAULING: return "Несёт груз"
		_: return "Бездельничает"

func _on_selection_changed() -> void:
	workplace_menu.get_popup().hide()
	_disconnect_need_signals()
	if _assignment_resident != null:
		_assignment_resident.assignments_changed.disconnect(_refresh_assignments)
		_assignment_resident.skill_changed.disconnect(_on_skill_changed)
		_assignment_resident.traits_changed.disconnect(_refresh_traits)
	_assignment_resident = _selection.selected_resident
	_bind_moodlets()
	_relationship_snapshot = [null]
	if _assignment_resident != null:
		_connect_need_signals()
		_assignment_resident.assignments_changed.connect(_refresh_assignments)
		_assignment_resident.skill_changed.connect(_on_skill_changed)
		_assignment_resident.traits_changed.connect(_refresh_traits)
	_bind_equipment()
	_refresh_skills()
	_refresh_traits()
	_on_roster_changed()
	_widget("Scroll").scroll_vertical = 0
	_refresh_assignments()
	_refresh_home()
	_refresh_work_place()
	_refresh()

func _refresh_assignments() -> void:
	assignment_rebuild_count += 1
	# Rebuild on assignment/selection events only, never from the per-frame card refresh.
	for child in assignment_list.get_children():
		assignment_list.remove_child(child)
		child.queue_free()
	if _assignment_resident == null: return
	for assignment in _assignment_resident.assignments:
		if assignment.state not in [Assignment.State.QUEUED, Assignment.State.ACTIVE, Assignment.State.SUSPENDED]: continue
		var row := VBoxContainer.new()
		row.add_theme_constant_override("separation", 2)
		row.set_meta("assignment_id", assignment.id)
		assignment_list.add_child(row)
		var description := Label.new()
		description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		description.text = _control.describe_assignment(_assignment_resident.id, assignment.id) if _control != null else "Поручение"
		row.add_child(description)
		var state_label := Label.new()
		state_label.text = _assignment_state_text(assignment.state)
		row.add_child(state_label)
		var cancel_button := Button.new()
		cancel_button.text = "Отменить"
		cancel_button.size_flags_horizontal = Control.SIZE_SHRINK_END
		cancel_button.add_theme_font_size_override("font_size", 14)
		cancel_button.focus_mode = Control.FOCUS_NONE
		cancel_button.disabled = _control == null
		cancel_button.pressed.connect(_cancel_assignment.bind(_assignment_resident.id, assignment.id))
		row.add_child(cancel_button)
	if assignment_list.get_child_count() == 0:
		var empty := Label.new()
		empty.text = "Поручений нет"
		assignment_list.add_child(empty)

func _cancel_assignment(resident_id: String, assignment_id: StringName) -> void:
	if _control != null: _control.cancel_assignment(resident_id, assignment_id)

func _assignment_state_text(state: Assignment.State) -> String:
	match state:
		Assignment.State.QUEUED: return "Ожидает"
		Assignment.State.ACTIVE: return "Выполняется"
		Assignment.State.SUSPENDED: return "Приостановлено"
		_: return ""

func _intent_text(reason: String) -> String:
	if reason == "vent_anger": return "Выпустить злость"
	var labels := {"chop_tree": "Рубка дерева", "plant_tree": "Посадка дерева", "mine_rock": "Добыча камня", "mine_clay": "Добыча глины", "recipe_work": "Производственная работа", "builder_wait_materials": "Ожидает строительные материалы", "builder_source": "Идёт за строительным материалом", "builder_delivery": "Доставляет материалы на стройку", "builder_site": "Строительная работа", "eat": "Идёт поесть", "social": "Идёт к собеседнику", "leisure": "Отдыхает", "wander": "Прогулка", "day_work": "Работа по расписанию", "night_home": "Возвращается домой", "night_outdoor": "Спит снаружи", "haul_source": "Идёт за грузом", "haul_destination": "Доставляет груз", "player_move": "Идёт по приказу игрока", "critical_sleep": "Восстанавливает силы", "rest": "Отдыхает"}
	return labels.get(reason, "")


func _on_home_changed(resident_id: String, _previous: StringName, _current: StringName) -> void:
	if _selection != null and _selection.selected_resident != null and _selection.selected_resident.id == resident_id: _refresh_home()

func _on_building_name_changed(id: StringName) -> void:
	if _assignment_resident == null: return
	if _assignment_resident.work_location_id == id: _refresh_work_place()
	var home := _current_home()
	if home != null and home.id == id: _refresh_home()

func _current_home() -> RefCounted:
	return _control.get_home(_assignment_resident.id) if _control != null and _assignment_resident != null else null

func _refresh_home() -> void:
	var home := _current_home()
	home_label.text = home.display_name if home != null else "Без жилья"
	home_label.disabled = home == null
	home_label.tooltip_text = "Переместить камеру к дому: " + home.display_name if home != null else ""
	if home != null:
		var household: RefCounted = _control.get_household(_assignment_resident.household_id)
		if household != null: home_label.tooltip_text += "\nДомохозяйство №%d" % household.local_index
	_widget("ClearHome").visible = home != null

func _focus_home() -> void:
	var home := _current_home()
	if home != null: home_focus_requested.emit(home.position)

func _on_skill_changed(_skill: int, _amount: int, _previous_rank: int) -> void:
	_refresh_skills()

func _refresh_skills() -> void:
	var visitor_skills: Label = _widget("VisitorSkills")
	visitor_skills.hide()
	var skills: Array = []
	if _assignment_resident != null:
		skills = Skill.Type.values().filter(func(skill): return _assignment_resident.get_skill_xp(skill) > 0)
		skills.sort_custom(func(first, second):
			var a := _assignment_resident.get_skill_xp(first)
			var b := _assignment_resident.get_skill_xp(second)
			return a > b if a != b else first < second)
	var best := skills.slice(0, 3)
	if _assignment_resident != null and _assignment_resident.is_visitor:
		var lines := PackedStringArray()
		for skill in best:
			lines.append("%s · %s" % [Skill.display_name(skill), Skill.rank_name(_assignment_resident.get_skill_rank(skill))])
		visitor_skills.text = "Навыки\n" + "\n".join(lines)
		visitor_skills.visible = not best.is_empty()
	_render_skills(_widget("Skills"), best)
	if _widget("SkillsToggle").button_pressed:
		_render_skills(_widget("FullSkills"), Skill.Type.values() if _assignment_resident != null else [])

func _show_full_skills(expanded: bool) -> void:
	_widget("SkillsToggle").text = "Свернуть список навыков" if expanded else "Все навыки"
	_widget("Skills").visible = not expanded
	_widget("FullSkills").visible = expanded
	if expanded and _assignment_resident != null:
		_render_skills(_widget("FullSkills"), Skill.Type.values())

func _render_skills(container: VBoxContainer, skills: Array) -> void:
	_clear_children(container)
	for skill in skills:
		var rank := _assignment_resident.get_skill_rank(skill)
		var row := HBoxContainer.new()
		container.add_child(row)
		var icon := _icon(28)
		row.add_child(icon)
		icon.configure(&"skill", 0, Skill.display_name(skill))
		var details := VBoxContainer.new()
		details.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(details)
		var label := Label.new()
		label.text = "%s · %s" % [Skill.display_name(skill), Skill.rank_name(rank)]
		label.add_theme_font_size_override("font_size", 13)
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		details.add_child(label)
		var bar := _progress_bar(6, Icon.GOLD)
		if rank == Skill.Rank.MASTER:
			bar.value = 100
			bar.tooltip_text = "Высший ранг"
		else:
			bar.value = 100 * inverse_lerp(Balance.SKILL_RANK_XP[rank], Balance.SKILL_RANK_XP[rank + 1], _assignment_resident.get_skill_xp(skill))
			bar.tooltip_text = "Прогресс до ранга «%s»" % Skill.rank_name(rank + 1)
		details.add_child(bar)

func _clear_children(container: Node) -> void:
	for child in container.get_children():
		container.remove_child(child)
		child.queue_free()

func _trait_detail(trait_type: Trait.Type) -> String:
	return Trait.adjective(trait_type, _assignment_resident.sex) + " — " + TRAIT_DETAILS[trait_type]

func _refresh_traits() -> void:
	_refresh_moodlets()
	var extra: HFlowContainer = _widget("ExtraTraits")
	_clear_children(extra)
	traits_label.text = ""
	traits_label.tooltip_text = ""
	_widget("VisitorTraits").text = ""
	if _assignment_resident == null: return
	var traits := _assignment_resident.traits
	traits_label.text = _assignment_resident.trait_description()
	traits_label.visible = not traits.is_empty()
	var details := PackedStringArray()
	var visitor_traits := PackedStringArray([traits_label.text])
	for i in traits.size():
		if i < 2:
			details.append(_trait_detail(traits[i]))
			continue
		var chip := Label.new()
		chip.text = Trait.adjective(traits[i], _assignment_resident.sex)
		chip.mouse_filter = Control.MOUSE_FILTER_PASS
		chip.tooltip_text = _trait_detail(traits[i])
		chip.add_theme_font_size_override("font_size", 12)
		chip.add_theme_color_override("font_color", Icon.BLUE)
		var pill := StyleBoxFlat.new()
		pill.bg_color = Icon.TILE
		pill.set_corner_radius_all(4)
		pill.content_margin_left = 7
		pill.content_margin_right = 7
		chip.add_theme_stylebox_override("normal", pill)
		extra.add_child(chip)
		visitor_traits.append(chip.text)
	traits_label.tooltip_text = "\n".join(details)
	_widget("VisitorTraits").text = "\n".join(visitor_traits)
	_widget("VisitorTraits").tooltip_text = "\n".join(traits.map(_trait_detail))

func _on_roster_changed() -> void:
	_refresh_family()

func _on_link_transition(receipt: Result) -> void:
	if _assignment_resident == null: return
	for person in receipt.snapshot().participants:
		if person.instance == _assignment_resident.get_instance_id():
			_refresh_family()
			return

func _on_romance_changed(first_id: String, second_id: String, _previous: Family.Romance, _current: Family.Romance) -> void:
	if _assignment_resident != null and _assignment_resident.id in [first_id, second_id]: _refresh_family()

func _refresh_family() -> void:
	var entries := {}
	var status := "Нет пары"
	if _family != null and _assignment_resident != null:
		var partner := _family.partner_of(_assignment_resident)
		if not partner.is_empty():
			var married := _family.romantic_status(_assignment_resident) == Family.Romance.MARRIED
			status = "В браке" if married else "В паре"
			var female: bool = partner.sex == Sex.Type.FEMALE
			var role := "Супруга" if female else "Супруг"
			if not married: role = "Партнёрша" if female else "Партнёр"
			_add_relation(entries, partner, role)
		for relative in _family.relatives_of(_assignment_resident):
			_add_relation(entries, relative, Family.kinship_name(relative.kind, relative.sex))
	if _links != null and _assignment_resident != null:
		for other in _links.linked_residents(_assignment_resident):
			var level := _links.get_level(_assignment_resident, other)
			_add_relation(entries, {"id": other.id, "name": other.resident_name, "instance": other.get_instance_id()}, Links.level_name(level), level)
	family_label.text = "Семья и отношения · " + status
	var snapshot := entries.values()
	snapshot.sort_custom(func(a, b): return a.name.naturalnocasecmp_to(b.name) < 0)
	if snapshot == _relationship_snapshot: return
	relationship_rebuild_count += 1
	_relationship_snapshot = snapshot
	var list: VBoxContainer = _widget("RelationshipLinks")
	_clear_children(list)
	for entry: Dictionary in snapshot:
		var button := Button.new()
		button.text = "%s · %s" % [entry.name, ", ".join(entry.titles)]
		button.tooltip_text = button.text
		button.clip_text = true
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.flat = true
		button.focus_mode = Control.FOCUS_NONE
		button.disabled = not entry.available
		if entry.level != 0:
			button.add_theme_color_override("font_color", Icon.GREEN if entry.level > 0 else Icon.RED)
		button.pressed.connect(_select_related.bind(entry.id, entry.instance))
		list.add_child(button)

func _add_relation(entries: Dictionary, person: Dictionary, title: String, level: int = 0) -> void:
	var current: RefCounted = _control.get_resident(person.id) if _control != null else null
	var available: bool = current != null and current.get_instance_id() == person.instance
	if not entries.has(person.instance):
		entries[person.instance] = {"id": person.id, "name": current.resident_name if available else person.name,
			"instance": person.instance, "available": available, "titles": PackedStringArray(), "level": 0}
	var row: Dictionary = entries[person.instance]
	row.titles.append(title)
	if level != 0: row.level = level

func _select_related(id: String, instance: int) -> void:
	var current: RefCounted = _control.get_resident(id) if _control != null else null
	if current != null and current.get_instance_id() == instance: _selection.select(current)

func _add_work_button(button: Button, pictogram: StringName) -> void:
	button.custom_minimum_size = Vector2(32, 29)
	_work_place_row.add_child(button)
	var icon := _icon(25)
	button.add_child(icon)
	icon.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	icon.configure(pictogram, 0, "")
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE

func _work_changed(_resident_id: String) -> void: _refresh_work_place()
func _areas_changed() -> void: _refresh_work_place()

func _can_assign_work_building(resident: ResidentData) -> bool:
	return resident.profession not in [Profession.Type.NONE, Profession.Type.BUILDER]

func _prepare_work_menu() -> void:
	var menu := workplace_menu.get_popup()
	menu.clear()
	var resident := _assignment_resident
	if resident == null or _control == null: return
	menu.add_item("Назначить здание", WorkAction.ASSIGN_BUILDING)
	menu.set_item_disabled(0, not _can_assign_work_building(resident))
	menu.add_item("Назначить область", WorkAction.ASSIGN_AREA)
	menu.set_item_disabled(1, not _control.can_assign_work_area(resident.id))
	if _work_place(resident) != null:
		menu.add_item("Снять назначение", WorkAction.CLEAR)

func _choose_work_action(action: int) -> void:
	var resident := _assignment_resident
	if resident == null or _control == null or _control.get_resident(resident.id) != resident: return
	match action:
		WorkAction.ASSIGN_BUILDING:
			if _can_assign_work_building(resident): workplace_requested.emit(resident.id)
		WorkAction.ASSIGN_AREA:
			if _control.can_assign_work_area(resident.id): work_area_requested.emit(resident.id)
		WorkAction.CLEAR:
			if _work_place(resident) != null: _control.clear_work_assignment(resident.id)

func _work_place(data: ResidentData) -> RefCounted:
	if _control == null or data == null: return null
	if not data.work_location_id.is_empty():
		var building: RefCounted = _control.get_building(data.work_location_id)
		if building != null: return building
	if data.work_area_id.is_empty(): return null
	var areas: RefCounted = _control.get("work_areas")
	return areas.get_area(data.work_area_id) if areas != null else null

func _open_work_place() -> void:
	var place := _work_place(_assignment_resident)
	if place == null: return
	if not _assignment_resident.work_location_id.is_empty() and _control.get_building(_assignment_resident.work_location_id) == place:
		work_building_requested.emit(place.id)
	else:
		work_area_view_requested.emit(place.id)

func _refresh_work_place() -> void:
	if work_place_label == null or _selection == null or _selection.selected_resident == null: return
	var data: ResidentData = _selection.selected_resident
	var place := _work_place(data)
	work_place_label.text = place.display_name if place != null else ""
	work_place_label.tooltip_text = work_place_label.text
	workplace_target.visible = place != null
	workplace_menu.disabled = _control == null

var job_provider: Callable
var _needs_connected: Array = []
var _relationship_snapshot: Array = [null]
var relationship_rebuild_count := 0
var assignment_rebuild_count := 0
func _work_body() -> VBoxContainer:
	return get_node("%WorkBody")
func apply_presentation(expanded: bool, tab: StringName) -> void:
	get_node("%Scroll").visible = expanded
	var visitor := _selection != null and _selection.selected_resident != null and _selection.selected_resident.is_visitor
	_widget("InviteVisitor").visible = visitor
	_widget("VisitorBio").visible = visitor
	for widget in [summary_label, activity_label, _widget("States")]: widget.visible = not visitor
	_widget("NeedIcons").visible = not (expanded and tab == &"bio")
	_widget("ResidentTabs").visible = expanded and not visitor
	get_node("%Bio").visible = not visitor and tab == &"bio"
	get_node("%Work").visible = not visitor and tab == &"work"
	if expanded and not visitor and tab == &"work":
		summary_label.add_theme_font_size_override("font_size", 20)
		summary_label.add_theme_color_override("font_color", Color(0.95, 0.83, 0.57))
	else:
		summary_label.add_theme_font_size_override("font_size", 15)
		summary_label.remove_theme_color_override("font_color")
		workplace_menu.get_popup().hide()
	inventory_body.visible = not visitor and tab == &"inventory"
	_bind_equipment()
	_bind_moodlets()

func _bind_moodlets() -> void:
	var selected: RefCounted = _selection.selected_resident if _selection != null else null
	var store: RefCounted = selected.moodlets if selected != null and is_visible_in_tree() and get_node("%Bio").visible and _widget("Scroll").visible else null
	if store == _moodlet_store: return
	if _moodlet_store != null and _moodlet_store.changed.is_connected(_refresh_moodlets): _moodlet_store.changed.disconnect(_refresh_moodlets)
	_moodlet_store = store
	if store != null: store.changed.connect(_refresh_moodlets)
	_refresh_moodlets()

func _refresh_moodlets(_entry_id: String = "") -> void:
	_moodlet_rows.clear()
	if _moodlet_store != null:
		for entry: Dictionary in _moodlet_store.find():
			var title := NeedMoodlets.display_name(entry.type, _assignment_resident.sex)
			if title.is_empty(): title = MOODLET_NAMES.get(entry.type, "Мудлет")
			title = str(entry.context.get("display_name", title))
			var description := str(entry.context.get("description", ""))
			var mood := 0.0
			var other_effect := 0
			for modifier: Dictionary in entry.modifiers:
				match modifier.get("channel"):
					"mood.offset": mood += float(modifier.value)
					"xp_double_chance": other_effect = 1
					"need_growth_rate": other_effect = int(signf(1.0 - float(modifier.multiplier)))
			var tone := int(signf(mood)) if not is_zero_approx(mood) else other_effect
			if description.is_empty():
				description = "Поднимает настроение." if mood > 0 else ("Снижает настроение." if mood < 0 else "Временное состояние жителя.")
			_moodlet_rows.append({"type":entry.type, "title":title, "description":description, "tone":tone,
				"created":entry.created_minute, "expiry":entry.expires_at_minute})
	_update_moodlet_times()

func _update_moodlet_times() -> void:
	if moodlet_icons == null: return
	var now: int = clock.total_minutes if clock != null else 0
	var visible_types := {}
	for row: Dictionary in _moodlet_rows:
		if now < row.created or (row.expiry != null and now >= row.expiry): continue
		var previous: Dictionary = visible_types.get(row.type,{})
		if previous.is_empty() or (previous.expiry != null and (row.expiry == null or row.expiry > previous.expiry)):
			visible_types[row.type] = row
	for type in _visible_moodlets.keys():
		if visible_types.has(type): continue
		var icon: Icon = _visible_moodlets[type]
		moodlet_icons.remove_child(icon)
		icon.queue_free()
		_visible_moodlets.erase(type)
	for row: Dictionary in visible_types.values():
		var icon: Icon = _visible_moodlets.get(row.type)
		if icon == null:
			icon = _icon(26)
			_visible_moodlets[row.type] = icon
			moodlet_icons.add_child(icon)
		var duration := "без срока" if row.expiry == null else "%d мин." % (row.expiry - now)
		icon.configure(&"moodlet", row.tone, "%s — %s\n%s" % [row.title, duration, row.description])
	moodlet_icons.visible = not visible_types.is_empty()

func _clear_home() -> void:
	if _control != null and _selection.selected_resident != null:
		_control.clear_household(_selection.selected_resident.id)
func _connect_need_signals() -> void:
	_assignment_resident.activity_changed.connect(_refresh)
	_assignment_resident.moodlets.modifiers_changed.connect(_refresh)
	for need in _assignment_resident.needs.values():
		need.changed.connect(_refresh)
		_needs_connected.append(need)
func _disconnect_need_signals() -> void:
	if _assignment_resident != null and _assignment_resident.moodlets.modifiers_changed.is_connected(_refresh): _assignment_resident.moodlets.modifiers_changed.disconnect(_refresh)
	for need in _needs_connected:
		if need.changed.is_connected(_refresh): need.changed.disconnect(_refresh)
	_needs_connected.clear()
	if _assignment_resident != null and _assignment_resident.activity_changed.is_connected(_refresh): _assignment_resident.activity_changed.disconnect(_refresh)
func refresh_work_task() -> void:
	if _assignment_resident == null or _control == null: return
	var intent = _control.current_intent(_assignment_resident.id)
	var reason: String = String(intent.reason_id) if intent != null else ""
	var job = job_provider.call(_assignment_resident.id) if job_provider.is_valid() else null
	if job != null and job.is_active():
		var destination = _control.get_building(job.destination_location_id)
		var title: String = destination.display_name if destination != null else "Место доставки"
		var stage: String = _intent_text(reason)
		if intent != null and not intent.resource_handling.is_empty(): stage = "Погрузка" if intent.resource_handling == &"loading" else "Разгрузка"
		intent_label.text = "Рабочая задача: %s ×%d → %s\n%s" % [preload("res://scripts/resource_type.gd").display_name(job.resource_type), job.amount, title, stage]
	else:
		var is_work := reason.begins_with("builder_") or reason in ["haul_source","haul_destination","chop_tree","plant_tree","mine_rock","mine_clay","recipe_work","day_work"]
		intent_label.text = _intent_text(reason) if is_work else ""
	intent_label.visible = not intent_label.text.is_empty()
func _exit_tree() -> void:
	if _moodlet_store != null and _moodlet_store.changed.is_connected(_refresh_moodlets): _moodlet_store.changed.disconnect(_refresh_moodlets)
	if _equipment_view!=null and _equipment_view.changed.is_connected(_refresh_equipment):_equipment_view.changed.disconnect(_refresh_equipment)
	_disconnect_need_signals()
	if _assignment_resident != null:
		for pair in [["assignments_changed",_refresh_assignments],["skill_changed",_on_skill_changed],["traits_changed",_refresh_traits]]:
			if _assignment_resident.is_connected(pair[0],pair[1]): _assignment_resident.disconnect(pair[0],pair[1])
	if _links != null:
		_links.transition_committed.disconnect(_on_link_transition)
	if _control != null:
		for pair in [["home_changed",_on_home_changed],["residents_changed",_on_roster_changed],["work_assignment_changed",_work_changed]]:
			if _control.is_connected(pair[0],pair[1]): _control.disconnect(pair[0],pair[1])
		if _control.get("work_areas") != null and _control.get("work_areas").changed.is_connected(_areas_changed): _control.get("work_areas").changed.disconnect(_areas_changed)
		if _control.get("work_areas") != null and _control.get("work_areas").presentation_changed.is_connected(_areas_changed): _control.get("work_areas").presentation_changed.disconnect(_areas_changed)
	if _selection != null and _selection.selection_changed.is_connected(_on_selection_changed): _selection.selection_changed.disconnect(_on_selection_changed)

func _bind_equipment() -> void:
	var selected: RefCounted=_selection.selected_resident if _selection!=null else null
	var equipment: RefCounted=selected.equipment if selected!=null and is_visible_in_tree() and inventory_body.visible and _widget("Scroll").visible else null
	if equipment==_equipment_view:return
	if _equipment_view!=null and _equipment_view.changed.is_connected(_refresh_equipment):_equipment_view.changed.disconnect(_refresh_equipment)
	_equipment_view=equipment
	if equipment!=null:equipment.changed.connect(_refresh_equipment)
	_refresh_equipment()
func _refresh_equipment() -> void:
	var item: RefCounted=_equipment_view.item() if _equipment_view!=null else null
	equipment_label.text="Одежда: отсутствует" if item==null else preload("res://scripts/resource_catalog.gd").get_display_name(item.resource_type)
	equipment_quality.text="Примитивные обмотки" if item==null else preload("res://scripts/resource_category.gd").display_name(preload("res://scripts/resource_catalog.gd").get_category(item.resource_type))
	equipment_durability.text="" if item==null else "Прочность: %d%%"%roundi(item.durability*100)
	durability_bar.visible=item!=null
	durability_bar.value=0 if item==null else item.durability*100
