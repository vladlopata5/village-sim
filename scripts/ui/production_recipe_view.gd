extends VBoxContainer
## Editing buffers never issue production commands until the player finishes the field.
const Instance = preload("res://scripts/building_instance.gd")
const Style = preload("res://scripts/ui/building_card_style.gd")
const Mode = Instance.ProductionMode
const Batch = preload("res://scripts/production_batch.gd")
const Work = preload("res://scripts/work_progress.gd")
const STATE_NAMES = {Batch.State.PREPARING: "Подготовка", Batch.State.READY: "Ожидает работника", Batch.State.RUNNING: "Производится", Batch.State.PAUSED: "Приостановлено"}
const MODE_NAMES := ["Выключено", "Без ограничений", "Поддерживать запас", "Произвести заказ"]

var _building: Instance
var _control: RefCounted
var recipe: RefCounted
var _targets := {}
var _editing_mode := -1
var _pending_mode := -1
var _error := ""
var header: Button
var mode_indicator: Label
var details: VBoxContainer
var mode_buttons: Dictionary = {}
var amount_row: HBoxContainer
var amount_label: Label
var amount: LineEdit
var status: Label
var feedback: Label
var batches: Label

func setup(building: Instance, definition: RefCounted, control: RefCounted, targets: Dictionary) -> void:
	_building = building
	recipe = definition
	_control = control
	_targets = targets
	add_child(HSeparator.new())
	var heading := HBoxContainer.new()
	add_child(heading)
	var output: int = recipe.outputs.keys()[0]
	var icon := Style.image(Style.resource_texture(output), 26)
	icon.tooltip_text = Style.resource_name(output)
	heading.add_child(icon)
	header = Button.new()
	header.toggle_mode = true
	header.flat = true
	header.alignment = HORIZONTAL_ALIGNMENT_LEFT
	header.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.toggled.connect(_fold)
	heading.add_child(header)
	mode_indicator = Style.label()
	mode_indicator.autowrap_mode = TextServer.AUTOWRAP_OFF
	mode_indicator.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mode_indicator.mouse_filter = Control.MOUSE_FILTER_PASS
	heading.add_child(mode_indicator)
	details = VBoxContainer.new()
	add_child(details)
	if not recipe.inputs.is_empty(): _add_goods("Сырьё", recipe.inputs)
	_add_goods("Продукция", recipe.outputs)
	if not recipe.optional_outputs.is_empty(): _add_goods("Дополнительно, если есть место", recipe.optional_outputs)
	details.add_child(Style.label("%d рабочих мин." % recipe.work_required, 13))
	for key in recipe.consumables:
		var stock: RefCounted = _building.consumable_stocks.get(key)
		if stock != null:
			details.add_child(Style.label("%s ×%d" % [stock.display_name, recipe.consumables[key]]))
	var controls := HBoxContainer.new()
	details.add_child(controls)
	for id in [Mode.UNLIMITED, Mode.OFF, Mode.ORDER, Mode.MAINTAIN]:
		var button := Style.action(Style.SYMBOLS[id], MODE_NAMES[id])
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.toggle_mode = true
		button.pressed.connect(_choose_mode.bind(id))
		controls.add_child(button)
		mode_buttons[id] = button
	amount_row = HBoxContainer.new()
	details.add_child(amount_row)
	amount_label = Style.label()
	amount_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	amount_row.add_child(amount_label)
	amount = LineEdit.new()
	amount.custom_minimum_size.x = 80
	amount.max_length = 20
	amount.keep_editing_on_text_submit = true
	amount.placeholder_text = "Количество"
	amount.tooltip_text = "Количество применяется при завершении ввода"
	amount_row.add_child(amount)
	amount.text_changed.connect(_amount_edited)
	amount.text_submitted.connect(func(_text): _finish_amount())
	amount.focus_exited.connect(_finish_amount)
	status = Style.label("", 13)
	details.add_child(status)
	batches = Style.label("", 13)
	details.add_child(batches)
	feedback = Style.label("", 13)
	feedback.add_theme_color_override("font_color", Style.BAD)
	details.add_child(feedback)
	_fold(false)
	refresh()

func _add_goods(title: String, goods: Dictionary) -> void:
	details.add_child(Style.label(title, 13))
	for resource in goods:
		details.add_child(Style.resource_row(resource, "×%d" % goods[resource]))

func _fold(expanded: bool) -> void:
	details.visible = expanded
	_update_title()

func _update_title() -> void:
	header.text = ("▾ " if header.button_pressed else "▸ ") + " / ".join(recipe.outputs.keys().map(func(resource): return Style.resource_name(resource)))

func deactivate() -> void:
	_control = null
	_building = null

func _current_mode() -> int:
	return _pending_mode if _pending_mode >= 0 else _building.get_recipe_mode(recipe.id)

func _choose_mode(id: int) -> void:
	if _building == null or _control == null: return
	var settings := _building.get_recipe_settings(recipe.id)
	if settings.is_empty(): return
	if id == settings.mode:
		_pending_mode = -1
		_editing_mode = -1
		_error = ""
		amount.release_focus()
		refresh()
		return
	_editing_mode = -1
	amount.release_focus()
	_error = ""
	_pending_mode = -1
	if id in [Mode.ORDER, Mode.MAINTAIN] and not _targets.has(id):
		_pending_mode = id
	else:
		_apply(id, int(_targets.get(id, 0)) if id in [Mode.ORDER, Mode.MAINTAIN] else 0)
	refresh()
	if _pending_mode == id: amount.grab_focus()

func _amount_edited(_text: String) -> void:
	if _building == null: return
	if _editing_mode < 0: _editing_mode = _current_mode()
	_error = ""
	feedback.hide()

func _finish_amount() -> void:
	var id := _editing_mode
	_editing_mode = -1
	if _building == null or _control == null or id not in [Mode.ORDER, Mode.MAINTAIN]: return
	var value: Variant = Style.nonnegative_integer(amount.text)
	if value == null:
		if not amount.text.strip_edges().is_empty():
			_error = "Введите целое неотрицательное число."
	else:
		var settings := _building.get_recipe_settings(recipe.id)
		if not settings.is_empty() and (settings.mode != id or settings.target != value):
			_apply(id, value)
		else:
			_pending_mode = -1
	refresh()

func _apply(id: int, value: int) -> void:
	if _control.get_building(_building.id) != _building: return
	if id in [Mode.ORDER, Mode.MAINTAIN]:
		_targets[id] = value
	var result: Dictionary = _control.set_production_recipe(_building.id, recipe.id, id, value)
	_error = result.error
	if result.ok: _pending_mode = -1

func refresh() -> void:
	if _building == null: return
	var settings := _building.get_recipe_settings(recipe.id)
	if settings.is_empty(): return
	var current: int = settings.mode
	if current == Mode.MAINTAIN or settings.order:
		_targets[Mode.ORDER if settings.order else Mode.MAINTAIN] = settings.target
	var selected := _current_mode()
	var quantitative := selected in [Mode.MAINTAIN, Mode.ORDER]
	mode_indicator.text = Style.SYMBOLS[current]
	if current in [Mode.MAINTAIN, Mode.ORDER]:
		mode_indicator.text += "  %d" % settings.target
	mode_indicator.tooltip_text = MODE_NAMES[current]
	for id in mode_buttons:
		mode_buttons[id].set_pressed_no_signal(id == selected)
		mode_buttons[id].disabled = _control == null or not _building.is_built() or (id in [Mode.ORDER, Mode.MAINTAIN] and recipe.counted_product() < 0)
	amount_row.visible = quantitative or _editing_mode >= 0
	amount_label.text = "Запас в здании" if selected == Mode.MAINTAIN or _editing_mode == Mode.MAINTAIN else "Заказ"
	amount.editable = _control != null and _building.is_built()
	if _editing_mode < 0 and not amount.has_focus():
		amount.text = str(_targets[selected]) if _targets.has(selected) else ""
	elif _pending_mode >= 0 and _editing_mode < 0:
		amount.text = ""
	var lines := PackedStringArray()
	if settings.order:
		lines.append("Заказ: %d · Произведено: %d · Осталось: %d" % [settings.target, settings.produced, settings.remaining])
		if settings.excess > 0: lines.append("Превышение: %d" % settings.excess)
	status.text = "\n".join(lines)
	status.visible = not lines.is_empty()
	var active := PackedStringArray()
	for batch in _building.production_batches:
		if batch.recipe_id == recipe.id and not batch.is_terminal():
			var products := PackedStringArray()
			for resource in batch.outputs:
				products.append("%s ×%d" % [Style.resource_name(resource), batch.outputs[resource]])
			active.append("%s · %s: %s / %d мин." % [" + ".join(products), STATE_NAMES[batch.state], Work.display_minutes(batch.progress), batch.work_required])
	batches.text = "\n".join(active)
	batches.visible = not active.is_empty()
	feedback.text = _error
	feedback.visible = not _error.is_empty()
