extends RefCounted
## Building-card widgets share a palette and catalog artwork.
const Goods = preload("res://scripts/resource_type.gd")
const Catalog = preload("res://scripts/resource_catalog.gd")
const GOOD := Color("#9fd59f")
const WARN := Color("#edcb82")
const BAD := Color("#ef9e90")
const BLUE := Color("#9ec5e3")
const TRACK := Color("#283940")
const SYMBOLS := ["■", "∞", "▣", "▣↑"]
static var _textures := {}

static func texture(name: String) -> Texture2D:
	if not _textures.has(name):
		_textures[name] = load("res://assets/ui/catalog/%s.svg" % name)
	return _textures[name]

static func resource_name(resource: int) -> String:
	return "Готовая еда" if resource == Goods.Type.FOOD else Goods.display_name(resource)

static func resource_texture(resource: int) -> Texture2D:
	var own: String = Catalog.get_definition(resource).get("icon", "")
	if not own.is_empty():
		if not _textures.has(own): _textures[own] = load(own)
		return _textures[own]
	var name: String = {
		Goods.Type.LOG: "tree", Goods.Type.PLANK: "saw", Goods.Type.STONE: "rock",
		Goods.Type.FOOD: "bread", Goods.Type.FRIED_MUSHROOM: "kitchen", Goods.Type.MUSHROOM: "basket",
		Goods.Type.WHEAT: "wheat", Goods.Type.SHEAF: "wheat", Goods.Type.STRAW: "wheat",
		Goods.Type.WOOL: "loom", Goods.Type.WOOL_CLOTH: "loom", Goods.Type.WOOL_CLOTHING: "needle",
		Goods.Type.WATER: "well",
	}.get(resource, "storage")
	return texture(name)

static func image(source: Texture2D, side: int = 20) -> TextureRect:
	var icon := TextureRect.new()
	icon.texture = source
	icon.custom_minimum_size = Vector2(side, side)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	icon.mouse_filter = Control.MOUSE_FILTER_PASS
	return icon

static func label(copy: String = "", size: int = 14) -> Label:
	var text := Label.new()
	text.text = copy
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.add_theme_font_size_override("font_size", size)
	return text

static func action(symbol: String, hint: String) -> Button:
	var button := Button.new()
	button.text = symbol
	button.tooltip_text = hint
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(28, 25)
	return button

static func resource_row(resource: int, copy: String, compact: bool = false) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_child(image(resource_texture(resource), 18 if compact else 21))
	var name := resource_name(resource)
	var caption := label(copy if compact else name + "  " + copy, 13 if compact else 14)
	if compact:
		caption.autowrap_mode = TextServer.AUTOWRAP_OFF
		caption.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	else:
		caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	caption.tooltip_text = name + " · " + copy
	caption.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(caption)
	row.get_child(0).tooltip_text = caption.tooltip_text
	return row

static func construction_cost(parent: Container, materials: Dictionary, icon_size: int = 13) -> void:
	for resource in materials:
		var group := HBoxContainer.new()
		group.add_theme_constant_override("separation", 2)
		group.mouse_filter = Control.MOUSE_FILTER_IGNORE
		parent.add_child(group)
		var icon := image(resource_texture(resource), icon_size)
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		group.add_child(icon)
		var amount := label(str(materials[resource]), 12)
		amount.autowrap_mode = TextServer.AUTOWRAP_OFF
		amount.mouse_filter = Control.MOUSE_FILTER_IGNORE
		group.add_child(amount)

static func bar() -> ProgressBar:
	var meter := ProgressBar.new()
	meter.custom_minimum_size.y = 7
	meter.show_percentage = false
	meter.step = 0.0
	meter.mouse_filter = Control.MOUSE_FILTER_PASS
	for item in ["background", "fill"]:
		var style := StyleBoxFlat.new()
		style.set_corner_radius_all(3)
		style.bg_color = TRACK if item == "background" else BLUE
		meter.add_theme_stylebox_override(item, style)
	return meter

static func update_bar(meter: ProgressBar, fraction: float, color: Color, hint: String) -> void:
	meter.value = clampf(fraction, 0, 1) * 100
	var fill: StyleBoxFlat = meter.get_theme_stylebox("fill")
	fill.bg_color = color
	meter.tooltip_text = hint

static func clear(container: Node) -> void:
	for child in container.get_children():
		container.remove_child(child)
		child.queue_free()

static func nonnegative_integer(text: String) -> Variant:
	var normalized := text.strip_edges()
	if normalized.length() > 18 or not normalized.is_valid_int(): return null
	var value := normalized.to_int()
	if value < 0: return null
	return value
