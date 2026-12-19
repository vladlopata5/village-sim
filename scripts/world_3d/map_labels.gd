extends Node2D
## Screen-space names only. World hit tests, selection and object ownership stay in Main3D.
signal alt_changed
const OUTLINE := 4
const UI_CLEARANCE := 2.0

@export_range(12, 18) var font_size := 15

class Entry:
	var view: Node3D
	var resident: bool
	var text := ""
	var font_size := 0
	var line: TextLine
	var size := Vector2.ZERO

var alt_held := false:
	set(value):
		if alt_held == value: return
		alt_held = value
		alt_changed.emit()
var _camera: Camera3D
var _ui: Control
var _selection: Node
var _residents := {}
var _buildings := {}
var _by_view := {}
var _selected: Entry
var _hovered: Entry
var _screen: Rect2
var _obstacles: Array[Rect2]
var _visible := {}

func setup(camera: Camera3D, ui: Control, selection: Node) -> void:
	_camera = camera
	_ui = ui
	_selection = selection
	z_index = -1
	_selection.selection_changed.connect(_refresh_selection)
	get_window().focus_exited.connect(clear_transient_input)
	_refresh_selection()

func register(view: Node3D, id: StringName, resident: bool) -> void:
	var entries := _residents if resident else _buildings
	var entry := Entry.new()
	entry.view = view
	entry.resident = resident
	entries[id] = entry
	_by_view[view] = entry
	view.tree_exiting.connect(_remove.bind(view,id,resident),CONNECT_ONE_SHOT)
	if resident and _selection.selected_resident == view.resident_data:
		_selected = entry

func remove_resident(id: String) -> void:
	var entry: Entry = _residents.get(StringName(id))
	if entry != null: _remove(entry.view,StringName(id),true)

func _remove(view: Node3D, id: StringName, resident: bool) -> void:
	var entries := _residents if resident else _buildings
	var entry: Entry = _by_view.get(view)
	if entry == null: return
	_by_view.erase(view)
	if entries.get(id) == entry: entries.erase(id)
	if _selected == entry: _selected = null
	if _visible.erase(entry): queue_redraw()
	if _hovered == entry: _hovered = null

func _refresh_selection() -> void:
	var person: RefCounted = _selection.selected_resident
	_selected = _residents.get(StringName(person.id)) if person != null else null

func set_hover(view: Variant) -> void:
	_hovered = _by_view.get(view)

func clear_transient_input() -> void:
	alt_held = false
	_hovered = null

func observe_key(event: InputEventKey) -> void:
	if event.echo: return
	if event.keycode == KEY_ALT or event.physical_keycode == KEY_ALT:
		alt_held = event.pressed and not (event.ctrl_pressed or event.shift_pressed or event.meta_pressed) and not _ui.input_context.text_editing()
	elif event.pressed and event.alt_pressed:
		alt_held = false # Leave shortcuts and OS chords to their existing owners.

func _process(_delta: float) -> void:
	if _camera == null: return
	if alt_held and _ui.input_context.text_editing(): alt_held = false
	var needs_redraw := not _visible.is_empty()
	_visible.clear()
	if not alt_held and _hovered == null and _selected == null:
		if needs_redraw: queue_redraw()
		return
	_screen = get_viewport_rect()
	_obstacles = _ui.map_label_obstacles()
	if alt_held:
		for id in _residents: _offer(_residents[id])
		for id in _buildings: _offer(_buildings[id])
	else:
		if _selected != null: _offer(_selected)
		if _hovered != null and _hovered != _selected: _offer(_hovered)
	if needs_redraw or not _visible.is_empty(): queue_redraw()

func _offer(entry: Entry) -> void:
	var view := entry.view
	if not view.is_visible_in_tree(): return
	var anchor: Vector3 = view.map_label_anchor()
	if _camera.is_position_behind(anchor): return
	var screen := _camera.unproject_position(anchor)
	if not _screen.has_point(screen): return
	if entry.resident and not _camera.is_position_in_frustum(view.global_position + Vector3.UP * 0.75): return
	var text: String = view.resident_data.resident_name if entry.resident else view.map_label_text
	if text.is_empty(): return
	if entry.line == null or entry.text != text or entry.font_size != font_size:
		entry.text = text
		entry.font_size = font_size
		entry.line = TextLine.new()
		entry.line.add_string(text,ThemeDB.fallback_font,font_size)
		entry.size = entry.line.get_size()
	var size := entry.size
	var origin := Vector2(roundf(screen.x-size.x/2.0),roundf(screen.y-size.y))
	var rect := Rect2(origin,size).grow(OUTLINE + UI_CLEARANCE)
	for obstacle in _obstacles:
		if obstacle.intersects(rect): return
	_visible[entry] = origin

func _draw() -> void:
	for entry: Entry in _visible:
		var origin: Vector2 = _visible[entry]
		entry.line.draw_outline(get_canvas_item(),origin,OUTLINE,Color("#161a20"))
		entry.line.draw(get_canvas_item(),origin,Color.WHITE)
