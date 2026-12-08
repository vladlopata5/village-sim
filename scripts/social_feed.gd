extends PanelContainer
## Short-lived UI output, independent from game-time diary history.
const Balance = preload("res://scripts/balance_config.gd")

var messages: Array = []
var _column: VBoxContainer
var _scroll: ScrollContainer
func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	anchor_top = 1.0
	anchor_bottom = 1.0
	offset_left = 16
	offset_right = 576
	offset_top = -220
	offset_bottom = -118
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_scroll.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_scroll)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_column = VBoxContainer.new()
	_column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_column)
	visible = false
func add_message(text: String) -> Label:
	if text.is_empty(): return null
	var row:=VBoxContainer.new()
	row.mouse_filter=Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation",2)
	var label := Label.new()
	label.text = text
	label.custom_minimum_size.x = 0
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", 13)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(label)
	_column.add_child(row)
	_column.move_child(row,0)
	messages.append(label)
	while messages.size() > Balance.SOCIAL_FEED_MAX_MESSAGES: expire_message(messages[0])
	visible = true
	call_deferred("_show_latest")
	var timer := Timer.new()
	timer.one_shot = true
	timer.wait_time = Balance.SOCIAL_FEED_LIFETIME_SECONDS
	add_child(timer)
	# Keep the existing timer hierarchy; clean up evicted timers with their labels.
	label.set_meta("expiry_timer",weakref(timer))
	var label_reference: WeakRef = weakref(label)
	timer.timeout.connect(func():
		var expired: Label = label_reference.get_ref()
		if expired != null: expire_message(expired)
		timer.queue_free())
	timer.start()
	return label # Stable UI identity; ChatController stores only a WeakRef.

func has_message(label: Object) -> bool:
	return is_instance_valid(label) and not label.is_queued_for_deletion() and label in messages

func set_reactions(label: Label, counts: Array) -> bool:
	if not has_message(label) or counts.size()!=Balance.CHAT_REACTION_SYMBOLS.size(): return false
	var parts: PackedStringArray=[]
	for index in counts.size():
		if not counts[index] is int or counts[index]<0: return false
		if counts[index]>0: parts.append("%s %d" % [Balance.CHAT_REACTION_SYMBOLS[index],counts[index]])
	if parts.is_empty(): return false
	var row: Node=label.get_parent()
	if row.has_node("Reactions"): return false # Whole set is revealed once, never accumulated.
	var reactions:=Label.new()
	reactions.name="Reactions"
	reactions.mouse_filter=Control.MOUSE_FILTER_IGNORE
	reactions.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	reactions.add_theme_font_size_override("font_size",12)
	# The default game face lacks some emoji; use installed OS emoji fonts for this row only.
	var font: Font=label.get_theme_font("font")
	if not Balance.CHAT_REACTION_SYMBOLS.all(func(symbol):return font.has_char(symbol.unicode_at(0))):
		var emoji:=SystemFont.new()
		emoji.font_names=PackedStringArray(["Segoe UI Emoji","Noto Color Emoji","Apple Color Emoji","Noto Emoji"])
		reactions.add_theme_font_override("font",emoji)
	reactions.text="   ".join(parts)
	var topic: String = label.get_meta("chat_reaction_topic","")
	if not topic.is_empty():
		reactions.mouse_filter = Control.MOUSE_FILTER_PASS
		reactions.tooltip_text = "Тема реакции · " + topic
	row.add_child(reactions)
	call_deferred("_show_latest")
	return true

func expire_message(label: Label) -> void:
	if not label in messages: return
	var timer_reference: WeakRef = label.get_meta("expiry_timer",null)
	var timer: Timer = timer_reference.get_ref() if timer_reference!=null else null
	if timer!=null: timer.queue_free()
	messages.erase(label)
	var row: Node=label.get_parent()
	_column.remove_child(row)
	row.queue_free()
	visible = not messages.is_empty()

func _show_latest() -> void:
	_scroll.scroll_vertical = 0
