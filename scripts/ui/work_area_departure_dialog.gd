extends PanelContainer
## Compact assignment choices. Main validates the captured objects on execution.
signal confirmed
var coordinator: Control
var warning: Label
var _caution: Label
var confirm_button: Button
var cancel_button: Button
var view_button: Button
var focus_button: Button
var _view_action: Callable
var _focus_action: Callable

func _ready() -> void:
	theme_type_variation = &"WindowPanel"
	var column := VBoxContainer.new()
	add_child(column)
	var heading := HBoxContainer.new()
	column.add_child(heading)
	warning = Label.new()
	warning.clip_text = true
	warning.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	warning.mouse_filter = Control.MOUSE_FILTER_PASS
	warning.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading.add_child(warning)
	cancel_button = _button(heading,"×",close)
	cancel_button.tooltip_text = "Закрыть меню"
	column.add_child(HSeparator.new())
	confirm_button = _button(column,"Назначить",confirmed.emit)
	_caution = Label.new()
	_caution.clip_text = true
	_caution.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_caution.mouse_filter = Control.MOUSE_FILTER_PASS
	column.add_child(_caution)
	view_button = _button(column,"Открыть карточку области",func():
		if _view_action.is_valid(): _view_action.call())
	focus_button = _button(column,"Показать на карте",func():
		if _focus_action.is_valid(): _focus_action.call())
	hide()

func _button(parent: Container, caption: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = caption
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.clip_text = true
	button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	button.focus_mode = Control.FOCUS_NONE
	button.flat = true
	button.pressed.connect(action)
	parent.add_child(button)
	return button

func open(caption: String, action: String = "", caution: String = "", disabled_reason: String = "") -> void:
	_view_action = Callable()
	_focus_action = Callable()
	warning.text = caption
	warning.tooltip_text = caption
	confirm_button.text = action
	confirm_button.tooltip_text = disabled_reason if not disabled_reason.is_empty() else action + ("\n" + caution if not caution.is_empty() else "")
	confirm_button.disabled = action.is_empty() or not disabled_reason.is_empty()
	confirm_button.visible = not action.is_empty()
	_caution.text = caution
	_caution.tooltip_text = caution
	_caution.visible = disabled_reason.is_empty() and not caution.is_empty()
	view_button.show()
	focus_button.show()
	coordinator.open_pointer_dialog(self, 290.0)

func inspect_with(view: Callable, focus: Callable, caption: String = "Открыть карточку области") -> void:
	view_button.text = caption
	view_button.tooltip_text = caption
	_view_action = view
	_focus_action = focus

func close() -> void:
	_view_action = Callable()
	_focus_action = Callable()
	coordinator.close_top_dialog(self)

func _input(event: InputEvent) -> void:
	if not visible or not event is InputEventMouseButton or not event.pressed: return
	if event.button_index not in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]: return
	if get_global_rect().has_point(event.position): return
	close()
	get_viewport().set_input_as_handled()
